# frozen_string_literal: true

module VBlank
  module Effects
    module Packs
      # Screen fades
      #
      # `fade_out` takes the screen to a colour over a number of frames, `fade_in` brings it back,
      # and `flash_screen` is the hit flash, which is a fade that starts full and runs the other way.
      # Use them for a scene change, a game over or a hit. Call one once, at the moment the change
      # begins, and the framework walks the amount for you on every frame from there. The picture is
      # not redrawn and nothing is lost: it is all still there under the colour.
      #
      # ```ruby picture=loop frames=90
      # VBlank.game "FADE", consoles: %i[gba] do
      #   screen :tiled, backdrop: rgb(3, 4, 7)
      #   image :lamp, "#" => rgb(31, 20, 4),
      #                "o" => :yellow do
      #     full = "#" * 32 + "\n"
      #     band = "#" * 8 + "o" * 16 + "#" * 8
      #     full * 8 + (band + "\n") * 16 +
      #       full * 8
      #   end
      #   sprite :lamp, at: [104, 64]
      #   frame = 0
      #   game_loop do
      #     frame = (frame + 1) % 90
      #     # dark over half a second, a pause,
      #     # then back over half a second
      #     fade_out frames: 30 if frame == 1
      #     fade_in frames: 30 if frame == 46
      #   end
      # end
      # ```
      #
      # ```ruby
      # fade_out                  # to black, over half a second
      # state = GAME_OVER if fade_level == 100
      # fade_in
      # ```
      #--
      # Screen fade — the scene change, and the hit flash that is the same thing in a
      # hurry. Fade out to hand over to a game-over screen, fade in when play begins,
      # flash white when something lands.
      #
      # This is the pair {Effects} names in its own documentation: `fade` moves the
      # picture toward a color and is kernel, because the display does it in a register.
      # Walking that amount over frames is not — it is a few variables and a routine that
      # runs each frame, so it lives here, written in the same verbs a game is written in.
      #
      # Why the level holds a fraction. The amount runs 0 to 100 and a fade lasts tens of
      # frames, so a whole-number step would be 3 for a thirty-frame fade — and 3 a frame
      # reaches 100 in thirty-four frames, not thirty. Saying `frames: 30` and taking
      # thirty-four is the kind of small lie that makes two effects drift apart when a
      # game tries to line them up. A variable that holds a fraction steps by exactly
      # 100/29 and lands on the last frame, so the number an author writes is the number
      # they get.
      #
      # Why the color is a branch rather than a variable handed to `fade`. The display
      # picks brighten-toward-white or darken-toward-black with two bits of a register,
      # so there is no hardware reason it cannot be worked out as the game runs — the IR
      # simply settles it while building today. Until that changes, one routine covers
      # both by testing which is wanted; that is two compares on a frame that is fading
      # and nothing at all on a frame that is not.
      #
      # And why any other color is one more branch. Black and white are a brightness
      # change, which is what `fade` is. Red is not: mixing a color in is a different
      # piece of the display, and that is `tint`. Both take an amount from 0 to 100 and
      # both leave the picture untouched underneath, so the ramp above them is the same
      # one — only the verb the branch reaches for changes. Each color a game asks for
      # earns a branch of its own, because a color is settled while building; a game asks
      # for one or two, and the routine only ever runs one of them.
      #++
      module ScreenFade
        # The hidden state, named with the framework's underscore prefix so a game's own
        # variables can never collide with it.
        LEVEL = :__fade_level     # :nodoc: How far toward the color, 0.0 to 100.0
        TARGET = :__fade_target   # :nodoc: Where the ramp is heading
        STEP = :__fade_step       # :nodoc: How far it moves each frame
        COLOR = :__fade_color     # :nodoc: Which color owns the screen right now
        ACTIVE = :__fade_active   # :nodoc: 1 while the ramp is running
        ROUTINE = :__fade_tick  # :nodoc:

        BLACK = 0  # :nodoc:
        WHITE = 1  # :nodoc:
        COLORS = { black: BLACK, white: WHITE }.freeze  # :nodoc:
        FIRST_TINT = 2 # :nodoc: Every other color takes the next code after these two
        # The codes of black and white going by channel (`by_channel: true`). A code has one look:
        # a color's plain code goes by share, and its code here by channel.
        BY_CHANNEL_CODES = { black: 64, white: 65 }.freeze  # :nodoc:

        # Which way a fade by channel counts its steps, kept only in a game that has one.
        FORM = :__fade_form # :nodoc:
        BY_FORM = 0         # :nodoc:
        BACK_BY_FORM = 1    # :nodoc:

        FULL = 100.0 # :nodoc: The amount at which nothing of the picture shows through

        # TARGET starts here rather than at 0, and that is not arbitrary: it is what lets
        # the guardrail below tell a real `fade_in` from the declaration. A fade_in writes
        # exactly 0, a fade_out writes 100, and nothing else in a program writes this
        # variable — so a program with no 0 written anywhere faded out and stayed there.
        # The value itself is never used: the routine only runs once a fade has set both a
        # target and its step.
        NEVER_FADED = -1.0  # :nodoc:

        DEFAULT_FRAMES = 30 # :nodoc: Half a second — a scene change, not a blink
        FLASH_FRAMES = 6    # :nodoc: A hit, which wants to be over before it is read as a fade

        # How many frames the display's own fade can step through without showing a level
        # twice: one for each of its levels. A game with a fade longer than this walks the
        # colors instead (see #fade_amount).
        DISPLAY_LEVELS = IR::Backends::FadeSteps::DISPLAY + 1  # :nodoc:

        # Fades the screen out, toward black for a scene change or toward white for a whiteout.
        #
        # Call it once, at the moment the change begins. The picture is not redrawn and nothing is
        # lost. It is all still there under the colour, and `fade_in` brings it back untouched.
        # A second call while a fade runs turns it round from where it is, for both looks. A fade by
        # channel that is turned round part way goes back over the steps that it came by.
        #
        # Give the length in seconds, or in frames where it must match something counted in frames.
        #
        # ```ruby
        # fade_out                                # to black, over half a second
        # fade_out :black, duration: 1.5          # a slow one, in seconds
        # fade_out :white, frames: 10             # exactly ten frames
        # fade_out :red, duration: 0.2            # a redout, for a death
        # ```
        #
        # `under:` places the fade in the stack instead of over the whole screen. It names a layer,
        # and that layer and everything in front of it stay as they are. Fade the game out to a
        # game-over screen and leave the score showing:
        #
        # ```ruby
        # fade_out under: :ui
        # ```
        #
        # `inside:` and `outside:` hold it to a rectangle of the screen instead, as `fade` takes
        # them: fade the view out and keep the status bar under it. `fade_in` with no arguments comes
        # back the same way, so the layer or the rectangle is given once. A layer or a rectangle
        # cannot be asked for together with a colour other than black or white, and that is an error
        # that says why.
        #
        # ```ruby
        # fade_out inside: [0, 0, 240, 128]
        # ```
        #
        # ### Channel by channel
        #
        # `by_channel: true` fades the way many console games do. Red, green and blue each move by
        # the same number of their 31 steps, so toward white the bright colours arrive first, and
        # toward black the dim ones do. `fade_in` brings the screen back the same way. It goes to
        # black or white, and the whole screen.
        #
        # ```ruby
        # fade_out :white, duration: 0.5, by_channel: true
        # fade_out :white, frames: 31, by_channel: true    # or to the frame: each step shows once
        # ```
        #
        # A game that wants a rhythm of its own moves the steps itself, with `fade`:
        #
        # ```ruby
        # fade :white, by: step
        # ```
        #
        # Every console makes a fade by channel. The one screen that cannot is the Advance's plain
        # `screen :bitmap`, so there write `screen :bitmap, tear_free: true`.
        #
        # * `color` - the colour to fade toward. The default is black.
        # * `duration:` - how long the fade takes, in seconds. The default is half a second.
        # * `frames:` - how long it takes, in frames, instead of `duration:`.
        # * `under:` - a layer the fade sits under. The default is the whole screen.
        # * `inside:` - the rectangle `[x, y, width, height]` the fade is held to.
        # * `outside:` - the rectangle the fade leaves alone.
        # * `by_channel:` - fade each of red, green and blue by steps. The default is false.
        #--
        # Black and white are a brightness change, which is what the kernel's `fade` is. Any other
        # colour is a `tint`, so each colour a game asks for earns a branch of its own.
        #++
        def fade_out(color = :black, frames: nil, duration: nil, under: nil, inside: nil,
                     outside: nil, by_channel: false)
          refuse_unclear_by_channel!(:fade_out, by_channel)
          start_fade(color, FULL, frames, duration, under: under,
                                                    rectangle: fade_rectangle(inside, outside),
                                                    by_channel: by_channel)
        end

        # Brings the screen back from a fade. It is the other half of `fade_out`, and the one that is
        # easy to forget.
        #
        # With no arguments it comes back in the colour it faded to, so a scene change is two words
        # and no bookkeeping.
        #
        # ```ruby
        # fade_in                    # back the way it went out
        # fade_in duration: 0.2      # back faster than it left
        # fade_in frames: 12         # or to the frame
        # ```
        #
        # After a `fade_out` with `by_channel: true`, a `fade_in` with no colour comes back channel
        # by channel. Where a game fades a colour by channel, a `fade_in` that names the colour says
        # which look: `fade_in :white, by_channel: true` or `by_channel: false`.
        #
        # * `color` - a colour. Leave it out to keep the current one.
        # * `duration:` - how long it takes, in seconds. Left out, it takes as long as the fade
        #   out did.
        # * `frames:` - how long it takes, in frames.
        # * `by_channel:` - `true` or `false`, given with a colour only.
        def fade_in(color = nil, frames: nil, duration: nil, by_channel: nil)
          unless by_channel.nil?
            refuse_unclear_by_channel!(:fade_in, by_channel)
            refuse_by_channel_without_color!(by_channel) unless color
          end
          start_fade(color, 0.0, frames, duration, default: nil, by_channel: by_channel)
          if color && by_channel.nil?
            colors_faded_in_without_look << color
            lines_faded_in_without_look << Messages::AuthorSource.at_author_line
          end
          nil
        end

        # Flashes the whole screen and lets it fall back, as the impact effect for a hit, a score or
        # a life lost.
        #
        # Any colour works. Red is the one a game reaches for most: a white flash reads as
        # "something happened" and a red one reads as "that hurt". Pair it with `shake_screen` for a
        # hit that is felt as well as seen. Calling it again restarts the flash, so repeated hits keep
        # flashing.
        #
        # Give the length in seconds, or in frames where it must match something counted in frames.
        #
        # ```ruby
        # flash_screen                            # a short white flash
        # flash_screen :red                       # took damage
        # flash_screen :black, duration: 0.1      # a blink, in seconds
        # flash_screen :black, frames: 4          # a blink of exactly four frames
        # flash_screen duration: 0.3, by_channel: true   # falls back channel by channel
        # ```
        #
        # * `color` - the colour to flash. The default is white.
        # * `duration:` - how long the flash lasts, in seconds.
        # * `frames:` - how long it lasts, in frames. The default is 6.
        # * `under:` - a layer the flash sits under. The default is the whole screen.
        # * `inside:` - the rectangle the flash is held to.
        # * `outside:` - the rectangle the flash leaves alone.
        # * `by_channel:` - fall back channel by channel, as `fade_out` tells. The default is false.
        def flash_screen(color = :white, frames: nil, duration: nil, under: nil, inside: nil,
                         outside: nil, by_channel: false)
          refuse_unclear_by_channel!(:flash_screen, by_channel)
          state = screen_fade_state
          state[:level] = FULL # start full, so the first frame shown is the bright one
          start_fade(color, 0.0, frames, duration, default: FLASH_FRAMES, under: under,
                                                   rectangle: fade_rectangle(inside, outside),
                                                   by_channel: by_channel)
        end

        # Reads how far the screen is faded right now: 0 is the picture as drawn and 100 is nothing
        # but the colour.
        #
        # It is what makes a scene change writable. `fade_out` leaves the screen dark on purpose, so
        # whatever is drawn next is invisible until something brings it back. The order a game wants
        # is to fade out, then switch screens, then fade in, and the middle step has to wait for the
        # first to arrive. Reading the level is how it waits. It is a number and not a yes or no,
        # because halfway through is a real place to act too.
        #
        # ```ruby
        # leaving = 0
        # if lives <= 0 then fade_out; leaving = 1 end # start dimming
        # if leaving == 1
        #   if fade_level == 100                       # and once it is dark,
        #     state = GAME_OVER                        # switch, and bring the
        #     fade_in                                  # new screen up
        #     leaving = 0
        #   end
        # end
        # ```
        def fade_level
          screen_fade_state[:level]
        end

        # The guardrails this pack brings with it, forwarded to the guardrail registry by
        # Effects.register_pack — so they only ever report on a build that has these verbs.
        def self.checks = CHECKS

        # A warning about a game that fades the screen and has no `game_loop`:
        #
        # > This game fades the screen with `fade_out`, `fade_in` or `flash_screen`, but it has
        # > no `game_loop`. A fade changes the screen a little on every frame, so it needs frames
        # > to run on. With no game loop there are none, and the screen never changes. To fix
        # > this, put the game in a `game_loop`.
        #
        # A fade takes the screen a little further toward its colour each frame, as each turn of
        # the `game_loop` ends. Without a game loop the call looks right and the screen never
        # changes. Put the game's frames in a `game_loop`.
        #
        #--
        # A fade is an amount walked a little further every frame, so it only exists over
        # time. The framework runs that walk at the frame boundary a `game_loop` gives it.
        # With no game loop there is no boundary and the walk never runs: the call sets its
        # target, nothing ever reads it, and the screen never changes.
        #++
        class NeedsGameLoop
          NAME = :fade_needs_game_loop  # :nodoc:
          PLAIN_NAME = "a fade with no frames to run on"  # :nodoc:
          TOPIC = :effects  # :nodoc:

          MESSAGE =  # :nodoc:
            "This game fades the screen with `fade_out`, `fade_in` or `flash_screen`, " \
            "but it has no `game_loop`. A fade changes the screen a little on every " \
            "frame, so it needs frames to run on. With no game loop there are none, and " \
            "the screen never changes. To fix this, put the game in a `game_loop`."

          def detect(program)
            return [] unless declared?(program)
            return [] if called?(program)

            [IR::Guardrails::Finding.new(check: NAME, severity: :warning, message: MESSAGE,
                                         node: author_call_site(program) || :program)]
          end

          private

          # Each of these walks the whole tree, not only the statements under each other: an
          # `if` keeps its else branch beside it rather than under it, so a fade written down
          # an else branch is reached only that way.
          def declared?(program)
            program.walk.any? { |node| node.kind == :func && node.name == ROUTINE }
          end

          def called?(program)
            program.walk.any? { |node| node.kind == :call && node.target == ROUTINE }
          end

          # Where the author wrote the fade. The routine is the framework's and carries no
          # line, but the target it set was recorded at the call site — every write of it
          # but the declaration's, NEVER_FADED, the one below nothing.
          def author_call_site(program)
            program.walk.find do |node|
              node.kind == :set && node.var == TARGET && !(node.value.kind == :int && node.value.value.negative?)
            end
          end
        end

        # A warning about a game that fades the screen out and never fades it back in:
        #
        # > This game calls `fade_out` and never calls `fade_in`. A full fade blends the whole
        # > picture into one color, so nothing shows through it. The game is still running behind
        # > a flat screen. To fix this, call `fade_in` when the screen must come back.
        #
        # A full fade hides everything: the game, its sprites, and any text drawn afterwards. The
        # game runs and draws all it meant to, and the screen is one flat colour, which makes this
        # hard to spot. The usual cause is a fade out for a change of scene with no fade back in.
        # Call `fade_in` (or `flash_screen`) where the screen must come back.
        #
        #--
        # The library's own FadeNeverLifted check cannot see this one. It reads the amount
        # off a `fade` written by the author, and deliberately says nothing when that
        # amount is a variable — which is exactly what a fade over time is. So this reads
        # the pack's own target instead: `fade_out` writes the full amount, `fade_in` and
        # `flash_screen` write zero, and nothing else writes that variable at all.
        #++
        class FadedOutNeverIn
          NAME = :faded_out_never_in  # :nodoc:
          PLAIN_NAME = "a fade out with no fade in"  # :nodoc:
          TOPIC = :effects  # :nodoc:

          MESSAGE =  # :nodoc:
            "This game calls `fade_out` and never calls `fade_in`. A full fade blends " \
            "the whole picture into one color, so nothing shows through it. The game is " \
            "still running behind a flat screen. To fix this, call `fade_in` when the " \
            "screen must come back."

          def detect(program)
            # The whole tree, so a fade_in down an else branch is seen (see NeedsGameLoop).
            targets = program.walk.select { |node| node.kind == :set && node.var == TARGET }
            return [] if targets.empty?
            return [] if targets.any? { |node| fades_back_in?(node) }

            [IR::Guardrails::Finding.new(check: NAME, severity: :warning, message: MESSAGE,
                                         node: targets.last)]
          end

          private

          # A target of exactly zero is a `fade_in` or a `flash_screen`. The declaration
          # writes NEVER_FADED, which is negative, so it cannot be mistaken for one.
          def fades_back_in?(node)
            node.value.kind == :int && node.value.value.zero?
          end
        end

        private

        # Point the ramp at a new target and set it running. The one path all three verbs
        # take, so they cannot drift apart.
        #
        # A color of nil keeps whatever the screen is already fading toward, which is what
        # lets `fade_in` be written on its own: it comes back the way it went out. A
        # `default:` of nil does the same for the speed, and only `fade_in` passes one —
        # a bare `fade_out` or `flash_screen` takes its own length, so a quick flash
        # cannot make the next scene change a blink, nor a slow fade make a flash linger.
        #
        # +rectangle+ is `{ inside: [...] }` or `{ outside: [...] }`, the word `fade` is given.
        def start_fade(color, target, frames, duration, default: DEFAULT_FRAMES, under: nil,
                       rectangle: nil, by_channel: nil)
          refuse_colored_fade_kept_in_place!(color, under, rectangle)
          refuse_by_channel_beside!(color, under, rectangle, by_channel)
          # The same refusal `fade` makes, said here at the author's line rather than where the
          # routine's body is built.
          if (kept = rectangle || @fade_rectangle)
            refuse_fade_area_beside!(under || @fade_place, kept[:inside], kept[:outside])
          end
          set_fade_layer!(under) if under
          set_fade_rectangle!(rectangle) if rectangle
          state = screen_fade_state
          if color
            code = by_channel ? BY_CHANNEL_CODES.fetch(color) : fade_color_code(color)
            state[:color] = code
            fade_codes_written << code
          end
          @fade_counts ||= { form: var(FORM, BY_FORM, width: :byte) } if by_channel
          state[:target] = target
          if frames || duration || default
            state[:step] = FULL / fade_step_count(frames, duration, default)
          else
            @fade_without_length = true
          end
          state[:active] = 1
          nil
        end

        # The fade's variables and the routine that walks them, declared once however many
        # places in the game fade. The handles live on the builder, so the second call
        # finds them rather than declaring a second fade.
        #
        # The order inside matters. The level is applied first and moved after, so the
        # first frame of a fade shows the level the screen is actually at — nothing yet
        # for a fade out, and full brightness for a flash, which is the frame a flash
        # exists for. Moving first would spend that frame part of the way there and a
        # flash would never be seen at its brightest.
        #
        # Once the level reaches its target the routine stops writing, and the display
        # holds the last amount it was given — which is what keeps a screen faded out
        # until something fades it back in, for no work per frame.
        def screen_fade_state
          @screen_fade_state ||= begin
            level = var LEVEL, 0.0
            target = var TARGET, NEVER_FADED
            step = var STEP, FULL / [DEFAULT_FRAMES - 1, 1].max
            color = var COLOR, BLACK
            active = var ACTIVE, 0

            # The body is built once the game is written, not here — so by the time it
            # runs, every color the game asked for is known and each has its branch.
            once_a_frame(ROUTINE) do
              amount = fade_amount(level)
              refuse_fade_in_of_unsaid_look!
              # A fade by channel has made the whole steps of 31 that its way holds: the level times
              # 31, then divided by 100. The division is written as a shift by two and a multiply by
              # 41 over 1024, which is exact for every number it can be given here, and keeps the
              # division routine out of a game that divides nowhere else.
              if active == 1
                # The color starts as black's plain code. Where this routine has no branch for it,
                # give it a by-channel code: the level is at nought then, where every code shows the
                # picture as drawn, and the write is what lifts a `fade` line of the game's own.
                unless fade_branch?(BLACK)
                  color = fade_rest_code if color == BLACK
                end
                # A fade by channel counts its steps one way going out (`by:`) and another
                # coming back (`back_by:`), and the two are the same picture only at the ends. So
                # the form changes there and nowhere else: a fade turned round part way goes back
                # over the steps that it came by.
                if fades_by_channel?
                  @fade_counts[:form] = BY_FORM if level == 0.0
                  @fade_counts[:form] = BACK_BY_FORM if level == FULL
                end
                if fade_branch?(BLACK)
                  if color == BLACK
                    fade :black, amount_toward_black(amount),
                         under: @fade_place, **(@fade_rectangle || {})
                  end
                end
                if fade_branch?(BY_CHANNEL_CODES[:black])
                  if color == BY_CHANNEL_CODES[:black]
                    if @fade_counts[:form] == BACK_BY_FORM
                      fade :black, back_by: (((FULL - level) * Graphics::Color::CHANNEL_STEPS).to_i >> 2) * 41 >> 10
                    else
                      fade :black, by: ((level * Graphics::Color::CHANNEL_STEPS).to_i >> 2) * 41 >> 10
                    end
                  end
                end
                if fade_branch?(WHITE)
                  if color == WHITE
                    fade :white, amount, under: @fade_place, **(@fade_rectangle || {})
                  end
                end
                if fade_branch?(BY_CHANNEL_CODES[:white])
                  if color == BY_CHANNEL_CODES[:white]
                    if @fade_counts[:form] == BACK_BY_FORM
                      fade :white, back_by: (((FULL - level) * Graphics::Color::CHANNEL_STEPS).to_i >> 2) * 41 >> 10
                    else
                      fade :white, by: ((level * Graphics::Color::CHANNEL_STEPS).to_i >> 2) * 41 >> 10
                    end
                  end
                end
                fade_tint_colors.each_with_index do |tint_color, i|
                  tint tint_color, amount if color == FIRST_TINT + i
                end
                if level == target
                  active = 0
                else
                  level += (target - level).clamp(-step, step)
                end
              end
            end

            { level: level, target: target, step: step, color: color, active: active }
          end
        end

        # Does the routine have a branch for +code+? A game that fades by channel nowhere has
        # black's and white's, whichever colors it names. One that does has a branch for each code
        # some line writes, and no other.
        def fade_branch?(code)
          return fade_codes_written.include?(code) if fades_by_channel?

          code == BLACK || code == WHITE
        end

        def fades_by_channel?
          BY_CHANNEL_CODES.values.any? { |code| fade_codes_written.include?(code) }
        end

        # A by-channel code this routine has a branch for, in a game that fades by channel.
        def fade_rest_code = BY_CHANNEL_CODES.values.find { |code| fade_codes_written.include?(code) }

        # The color codes the game's lines write. An Array, not a Set: the compiler walks this pack
        # as game code, and game code has no Set.
        def fade_codes_written
          @fade_codes_written ||= []
        end

        # The colors a `fade_in` names with no `by_channel:`.
        def colors_faded_in_without_look
          @colors_faded_in_without_look ||= []
        end

        # Where each of those was written, in the same order: the refusal comes when the routine is
        # built, which is long after that line.
        def lines_faded_in_without_look
          @lines_faded_in_without_look ||= []
        end

        def refuse_by_channel_without_color!(by_channel)
          raise ArgumentError, "`fade_in` takes `by_channel:` only with a color. With no color it " \
                               "comes back the way the screen went out. To fix this, leave out " \
                               "`by_channel:`, or name the color, as in " \
                               "`fade_in :white, by_channel: #{by_channel}`."
        end

        # A `fade_in` that names a color and no look cannot be guessed where the game fades that
        # color by channel.
        def refuse_fade_in_of_unsaid_look!
          color = COLORS.keys.find do |each|
            colors_faded_in_without_look.include?(each) &&
              fade_codes_written.include?(BY_CHANNEL_CODES[each])
          end
          return unless color

          raise ArgumentError, "`fade_in :#{color}` gives no `by_channel:`, and this game also fades " \
                               ":#{color} by channel. To fix this, give `by_channel: true` or " \
                               "`by_channel: false`, or leave out the color." \
                               "#{lines_faded_in_without_look[colors_faded_in_without_look.index(color)]}"
        end

        def refuse_unclear_by_channel!(verb, by_channel)
          # Asked by class, which is settled while the game is built: a comparison of a number
          # the game works out would itself be worked out as the game runs.
          return if by_channel.is_a?(TrueClass) || by_channel.is_a?(FalseClass)

          given = Messages::PlainWords.words_for_given(by_channel)
          raise ArgumentError, "`#{verb}` takes `by_channel: true or false`, written in the game. You " \
                               "gave #{given}. To fix this, write true or false.#{Messages::AuthorSource.at_author_line}"
        end

        # A fade by channel reaches every color on the screen, and goes to black or white alone. A
        # game has one screen fade, so a place given by any verb is every verb's.
        def refuse_by_channel_beside!(color, under, rectangle, by_channel)
          if by_channel && color && !COLORS.key?(color)
            raise ArgumentError, "A fade with `by_channel: true` goes to black or white, and " \
                                 "this one goes to #{color.inspect}. To fix this, give :black or " \
                                 ":white, or remove `by_channel:`."
          end
          held = under || @fade_place || rectangle || @fade_rectangle
          return unless held && (by_channel || fades_by_channel?)

          word = under || @fade_place ? "under:" : "#{(rectangle || @fade_rectangle).keys.first}:"
          raise ArgumentError, "A fade with `by_channel: true` is of the whole screen, and this " \
                               "game also has `#{word}` on its screen fade. To fix this, remove " \
                               "`#{word}`, or remove `by_channel:`."
        end

        # What the ramp hands to `fade`: the level with its fraction, when the game has a
        # fade too long for the display's own steps, and the whole percentage otherwise.
        #
        # The display fades in seventeen levels, so a fade over more frames than that shows
        # some of them twice and the picture changes every other frame. Handed the fraction,
        # `fade` walks the colors instead, one of 257 levels a frame (see IR::Fading). That
        # costs a blend per declared color on each frame the fade moves, so a game whose
        # fades are all short keeps the display's fade, which costs nothing.
        #
        # A display that dims (Console::Description#fades_by_brightness) always takes the fraction. Its
        # brightness is a level of sixteen that a whole percentage, gone through the seventeen
        # levels of a blend first, would not land on evenly.
        #
        # Asked when the routine's body is built, after the whole game is written, so every
        # fade the game asks for is counted.
        def fade_amount(level)
          longest_fade_frames > DISPLAY_LEVELS || console.fades_by_brightness ? level : level.to_i
        end

        # Why a fade to black on a display that dims is nudged. The ramp lands on each brightness to
        # the last bit of its fraction, then 256ths and level fifteenths each drop what is left over,
        # so a level the ramp reaches exactly reads as the one below it. Going down that holds a level
        # a frame too long, and going up it skips one. This is a little more than the most those two
        # can lose, and less than any fade of a frame or more moves between two levels.
        BRIGHTNESS_NUDGE = 0.4  # :nodoc:

        def amount_toward_black(amount) = console.fades_by_brightness ? amount + BRIGHTNESS_NUDGE : amount

        # The most frames any fade in this game can take.
        #
        # A bare `fade_out` or `flash_screen` records its own length like any other. A bare
        # `fade_in` keeps the speed of the fade before it — and when no fade has run yet,
        # that is the default half second. Which comes first depends on how the game is
        # played, so nothing at build time can rule the default out. So a bare `fade_in`
        # counts the default.
        def longest_fade_frames
          longest = @fade_longest || 0
          @fade_without_length ? [longest, DEFAULT_FRAMES].max : longest
        end

        def record_fade_length(count)
          @fade_longest = [@fade_longest || 0, count].max
        end

        # How many frames the ramp is shown over, counting the first and the last. One
        # fewer step than that gets from one end to the other, so the level lands exactly
        # on the target on the final frame rather than a hair short of it — the same
        # reckoning the pulse pack makes for the same reason.
        #
        # A display that dims takes one step for each frame instead. It has fifteen moves from full to
        # black, and a game with a fade of its own counts those: fifteen frames is a level a frame and
        # thirty is a level every second frame, up or down. So there, a length that is a multiple of
        # the moves holds every level alike (Console::Description#fades_by_brightness).
        def fade_step_count(frames, duration, default)
          raise ArgumentError, "a fade takes frames: or duration:, not both." if frames && duration

          count = if duration
                    fade_seconds_in_frames(duration)
                  else
                    frames || default
                  end
          unless DSL::Whole.positive?(count)
            raise ArgumentError,
                  "a fade needs a positive whole number of frames. You gave #{Messages::PlainWords.words_for_given(frames || duration)}."
          end

          record_fade_length(count)
          (console.fades_by_brightness ? count : [count - 1, 1].max).to_f
        end

        # Where this game's screen fade sits, and there is one of it.
        #
        # The pack is one ramp — one level, one color, one routine that walks them — and
        # its place in the stack is the same kind of thing: what a game means by "the
        # screen fading". Set on any of the verbs, it holds for all of them, so a
        # `fade_out under: :ui` is undone by a plain `fade_in`.
        #
        # Two different places is a friendly error rather than a choice, and the reason is
        # in the console: there is one set of blend registers, so two fades at two depths
        # cannot both be in force. A game that really wants that is writing two effects,
        # not one, and `fade` itself takes `under:` per call for it.
        def set_fade_layer!(under)
          if @fade_place && @fade_place != under
            raise ArgumentError,
                  "This game already fades under :#{@fade_place}, and now asks for :#{under}. " \
                  "A game has one screen fade, and it sits in one place. To fix this, use " \
                  "the same layer for every `fade_out` and `flash_screen`, or call `fade` " \
                  "yourself for a second one."
          end
          @fade_place = under
        end

        # The rectangle a verb was given, as the word `fade` takes it, or nil for none. A wrong
        # one is refused here, at the line the author wrote it, with `fade`'s own words.
        def fade_rectangle(inside, outside)
          return nil if inside.nil? && outside.nil?

          refuse_fade_area_beside!(nil, inside, outside)
          word, rect = inside ? [:inside, inside] : [:outside, outside]
          refuse_fade_area_shape!(word, rect)
          { word => rect }
        end

        # The rectangle this game's screen fade is held to, set once for all the verbs, for the
        # same reason as the layer above: one ramp, one place.
        def set_fade_rectangle!(rectangle)
          if @fade_rectangle && @fade_rectangle != rectangle
            raise ArgumentError,
                  "This game already holds its screen fade to #{fade_rectangle_words(@fade_rectangle)}, and " \
                  "now asks for #{fade_rectangle_words(rectangle)}. A game has one screen fade, and it sits " \
                  "in one place. To fix this, give every `fade_out` and `flash_screen` the same rectangle, " \
                  "or call `fade` yourself for a second one."
          end
          @fade_rectangle = rectangle
        end

        def fade_rectangle_words(rectangle) = rectangle.map { |word, rect| "`#{word}: #{rect.inspect}`" }.first

        def fade_seconds_in_frames(duration)
          unless duration.is_a?(Numeric) && duration.positive?
            raise ArgumentError,
                  "a fade needs a positive duration in seconds. You gave #{Messages::PlainWords.words_for_given(duration)}."
          end

          (duration * Builder::ControlFlow::FRAMES_PER_SECOND).round
        end

        # This color's code in the hidden variable the routine branches on. Black and
        # white have fixed ones, because the display brightens toward them and that is a
        # different verb; every other color earns the next code the first time the game
        # asks for it, and keeps it.
        def fade_color_code(color)
          return COLORS.fetch(color) if COLORS.key?(color)

          resolved = Graphics::Color.resolve(color)
          fade_tint_colors << resolved unless fade_tint_colors.include?(resolved)
          FIRST_TINT + fade_tint_colors.index(resolved)
        end

        # The colors this game fades toward that are not black or white, in the order it
        # asked for them. Read by the routine when its body is built.
        def fade_tint_colors
          @fade_tint_colors ||= []
        end

        # A colored fade cannot be placed in the stack, and the reason is the display
        # rather than this pack. Putting an effect at a depth works by hiding it from what
        # sits in front, and the console can hide only a brightness change that way — a
        # color mixed in reaches the whole picture however it is asked for.
        #
        # A game has one screen fade, so this asks about the whole game and not one call:
        # either order of the two — a color then a layer, or a layer then a color — leaves
        # the same game asking for something the console cannot show.
        #
        # A fade held to a rectangle is the same: the display's window can keep only its
        # brightness change to one part of the screen.
        def refuse_colored_fade_kept_in_place!(color, under, rectangle)
          wanted = color unless color.nil? || COLORS.key?(color)
          wanted ||= fade_tint_colors.first
          return unless wanted

          if (place = under || @fade_place)
            raise ArgumentError,
                  "This game fades under :#{place}, and it also fades toward " \
                  "#{wanted.inspect}. The console can put only a fade to :black or :white " \
                  "at a place in the stack. Every other color mixes into the whole picture. " \
                  "To fix this, fade to :black or :white, or drop `under:` from every fade " \
                  "in this game."
          end
          return unless (rect = rectangle || @fade_rectangle)

          raise ArgumentError,
                "This game holds its screen fade to #{fade_rectangle_words(rect)}, and it also fades " \
                "toward #{wanted.inspect}. The console can hold only a fade to :black or :white to part " \
                "of the screen. Every other color mixes into the whole picture. To fix this, fade to " \
                ":black or :white, or drop `inside:` and `outside:` from every fade in this game."
        end

        # Down here because the check classes it names are declared above it.
        CHECKS = Ractor.make_shareable([NeedsGameLoop.new, FadedOutNeverIn.new])  # :nodoc:
      end
    end
  end
end
