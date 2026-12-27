# frozen_string_literal: true

module VBlank
  module Effects
    module Packs
      # Screen shake
      #
      # `shake_screen` is the impact effect for a hit, an explosion or a life lost. The jitter
      # alternates and is not random, so the same hit shakes the same way every time. It is added to
      # your own `camera`, so a game that scrolls keeps its view under a shake. Afterwards the
      # picture is put back exactly where it was.
      #
      # ```ruby picture=loop frames=60
      # VBlank.game "SHAKE", consoles: %i[gba] do
      #   screen :tiled, backdrop: rgb(3, 4, 7)
      #   image :crate, "#" => :orange,
      #                 "+" => :yellow do
      #     side = "#" * 16 + "\n"
      #     face = "##" + "+" * 12 + "##\n"
      #     side * 2 + face * 12 + side * 2
      #   end
      #   image :ground, "=" => rgb(8, 12, 8) do
      #     ("=" * 32 + "\n") * 8
      #   end
      #   sprite :ground, at: [88, 88]
      #   sprite :ground, at: [120, 88]
      #   sprite :crate, at: [104, 72]
      #   sprite :crate, at: [120, 72]
      #   sprite :crate, at: [112, 56]
      #   frame = 0
      #   game_loop do
      #     frame = (frame + 1) % 60
      #     # a hard knock once a second, and
      #     # still between knocks
      #     if frame == 25
      #       shake_screen intensity: 3, frames: 10
      #     end
      #   end
      # end
      # ```
      #
      # ```ruby
      # shake_screen intensity: 3, duration: 0.2   # a fifth of a second
      # shake_screen intensity: 3, frames: 8       # exactly eight frames
      # ```
      #--
      # Screen shake — the impact effect for a hit, an explosion, a life lost.
      #
      # This is the worked example of what a pack is (see {Effects} for the rule).
      # Every line below is written in DSL verbs — `var`, `once_a_frame`, `if`, the
      # same ones a game is written in, and `emit_camera_offset`, the one `camera` of
      # VBlank's own, which adds to where the game's camera is (Builder::Drawing).
      # Nothing here knows what an IR node is, and no backend knows this file exists.
      # That is the whole point: the shake runs on the console and in the reference
      # interpreter because `camera` already does, and it cost neither of them a line.
      #
      # What it does with those verbs: keep four variables, and move the camera a
      # little further each frame, alternating sides, until the count runs out — then
      # put the picture back exactly where it was. That last step is the one that
      # matters. A shake that does not restore leaves the whole game off centre with a
      # stripe of backdrop down one edge, forever.
      #
      # On a tiled screen the camera is the backgrounds' scroll and the sprites' places, all
      # moved together (Builder::Drawing#camera), so the shake needs nothing of its own there.
      #
      # The jitter alternates rather than being random, which makes it repeatable: the
      # same hit shakes the same way every time, and both backends agree frame for
      # frame.
      #++
      module ScreenShake
        # The hidden variables the shake runs on, and the routine that drives them.
        # Named with the framework's underscore prefix so they can never collide with
        # a game's own variables.
        LEFT = :__shake_left       # :nodoc: Frames of shaking still to run (-1 = settled)
        POWER = :__shake_power     # :nodoc: How far to move, in pixels
        DIRECTION = :__shake_dir   # :nodoc: +1 / -1, flipped every frame to make the jitter
        OFFSET = :__shake_offset   # :nodoc: This frame's offset, power * direction
        ROUTINE = :__shake_tick  # :nodoc:

        # Shakes the screen, as the impact effect for a hit, an explosion or a life lost.
        #
        # Set how hard and how long, and the framework does the rest. It jitters the camera for you
        # every frame from here on, then puts the picture back exactly where it was. You call this
        # once, at the moment of impact, and nothing else. Calling it again while a shake runs
        # restarts it, so repeated hits keep shaking and do not queue up.
        #
        # Give the length in seconds, or in frames where it must match something counted in frames.
        #
        # ```ruby
        # shake_screen intensity: 3, duration: 0.2  # a fifth of a second of shaking
        # shake_screen intensity: 3, frames: 8      # exactly eight frames
        # ```
        #
        # * `intensity:` - how far the picture moves, in pixels. The default is 2.
        # * `duration:` - how long to shake, in seconds.
        # * `frames:` - how long to shake, in frames, instead of `duration:`. The default is 8.
        def shake_screen(intensity: 2, frames: nil, duration: nil)
          count = shake_screen_frames(frames, duration)
          unless DSL::Whole.positive?(intensity)
            raise ArgumentError,
                  "shake_screen needs a positive whole number for intensity. " \
                  "You gave #{Messages::PlainWords.words_for_given(intensity)}."
          end

          shake = screen_shake_state
          shake[:left] = count
          shake[:power] = intensity
        end

        # The guardrails this pack brings with it. Effects.register_pack forwards them
        # to the guardrail registry, so the footgun below is only ever reported for a
        # build that loaded this pack.
        def self.checks = CHECKS

        # A warning about a game that shakes the screen and has no `game_loop`:
        #
        # > This game shakes the screen with `shake_screen`, but it has no `game_loop`. A shake
        # > moves the picture a small amount on every frame, so it needs frames to run on. With no
        # > game loop there are none, and the screen never moves. To fix this, put the game in a
        # > `game_loop`.
        #
        # A shake moves the picture a little, a different way each frame, then puts it back. The
        # framework does that once a frame, as each turn of the `game_loop` ends. Without a game
        # loop the call to `shake_screen` looks right and the screen stays still. Put the game's
        # frames in a `game_loop`.
        #
        #--
        # A shake works by moving the picture a small amount, a different way each
        # frame, and then putting it back — so it is spread over time by definition.
        # The framework runs that for you once per frame, at the frame boundary a
        # `game_loop` provides. A program with no game loop has no boundary, so the
        # routine is never reached: `shake_screen` sets its counter, nothing ever
        # reads it, and the screen sits perfectly still.
        #
        # Read structurally rather than from build-time bookkeeping: the shake routine
        # is declared as soon as anything shakes, and a call to it is placed at each
        # frame boundary. A declared routine with no call to it is exactly this bug.
        #++
        class NeedsGameLoop
          NAME = :shake_needs_game_loop  # :nodoc:
          PLAIN_NAME = "a shake with no frames to run on"  # :nodoc:
          TOPIC = :effects  # :nodoc:

          MESSAGE =  # :nodoc:
            "This game shakes the screen with `shake_screen`, but it has no " \
            "`game_loop`. A shake moves the picture a small amount on every frame, " \
            "so it needs frames to run on. With no game loop there are none, and the " \
            "screen never moves. To fix this, put the game in a `game_loop`."

          def detect(program)
            return [] unless declared?(program)
            return [] if called?(program)

            [IR::Guardrails::Finding.new(check: NAME, severity: :warning, message: MESSAGE,
                                         node: author_call_site(program) || :program)]
          end

          private

          def declared?(program)
            program.each.any? { |node| node.kind == :func && node.name == ROUTINE }
          end

          def called?(program)
            program.each.any? { |node| node.kind == :call && node.target == ROUTINE }
          end

          # Where the author wrote `shake_screen`. The routine itself is the
          # framework's and carries no line, but the counter it sets was recorded at
          # the call site, so that is the line to send them to.
          def author_call_site(program)
            program.each.find { |node| node.kind == :set && node.var == LEFT }
          end
        end

        private

        # Declare the shake's variables and its per-frame routine, once, however many
        # places in the game shake the screen. The handles are kept on the builder, so
        # the second `shake_screen` finds them rather than declaring a second shake.
        #
        # The routine owns the camera while a shake lasts: it flips the direction,
        # moves the picture that far, and counts down. The settle branch comes first so
        # the last shaking frame is really shown — the branch below it takes the count
        # to zero, and only the next frame puts the picture back. Once settled the
        # count goes negative, so a game that is not shaking does no work at all.
        def screen_shake_state
          @screen_shake_state ||= begin
            left = var LEFT, -1 # settled: nothing to undo yet
            power = var POWER, 0
            direction = var DIRECTION, 1
            offset = var OFFSET, 0

            once_a_frame(ROUTINE) do
              if left == 0
                emit_camera_offset 0, 0
                left -= 1 # -> -1, so this never runs again until the next shake
              end
              if left > 0
                direction = -direction
                offset = power * direction
                emit_camera_offset offset, offset
                left -= 1
              end
            end

            { left: left, power: power }
          end
        end

        # How many frames to shake for, from whichever unit the caller used.
        def shake_screen_frames(frames, duration)
          raise ArgumentError, "shake_screen takes frames: or duration:, not both." if frames && duration

          if duration
            in_frames = (duration * Builder::ControlFlow::FRAMES_PER_SECOND).round if duration.is_a?(Numeric)
            unless in_frames&.positive?
              raise ArgumentError,
                    "shake_screen needs a positive duration in seconds. You gave #{Messages::PlainWords.words_for_given(duration)}."
            end
            return in_frames
          end

          frames ||= 8 # a short, punchy default
          unless DSL::Whole.positive?(frames)
            raise ArgumentError,
                  "shake_screen needs a positive whole number of frames. You gave #{Messages::PlainWords.words_for_given(frames)}."
          end
          frames
        end

        # Down here because the check classes it names are declared above it.
        CHECKS = Ractor.make_shareable([NeedsGameLoop.new])  # :nodoc:
      end
    end
  end
end
