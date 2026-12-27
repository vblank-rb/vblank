# frozen_string_literal: true

module VBlank
  module Effects
    module Packs
      # The iris scene change
      #
      # `iris_out` closes a circle on a point until the screen is black, so that the scene can be
      # swapped while nobody can see it, and `iris_in` opens the circle again. It is the pair to
      # `fade_out` and `fade_in`, and is called the same way. It closes the game's own light, the
      # one `spotlight` makes. A game with a lantern has one light already, so the iris takes that
      # light down to nothing and, on the way back, gives it back as big and as dark as it was. A
      # game with no light gets one that reaches past the screen and darkens nothing, which is what
      # the iris opens back to.
      #
      # ```ruby picture=loop frames=120
      # VBlank.game "IRIS", consoles: %i[gba] do
      #   screen :tiled, backdrop: rgb(3, 4, 7)
      #   image(:hero, "#" => :yellow) do
      #     "################\n" * 16
      #   end
      #   sprite :hero, at: [112, 76]
      #   draw_text "CLEAR", 106, 62, :cyan
      #   frame = 0
      #   game_loop do
      #     frame = (frame + 1) % 120
      #     # a circle closes on the hero,
      #     # then opens again
      #     if frame == 1
      #       iris_out at: [120, 80], frames: 50
      #     end
      #     iris_in frames: 50 if frame == 60
      #   end
      # end
      # ```
      #
      # ```ruby
      # iris_out at: [hero.x + 8, hero.y + 8]
      # room.show_map next_room if iris_shut?
      # iris_in
      # ```
      #--
      # The iris — the scene change where a circle closes on a point until the screen is
      # black, the scene is swapped while nobody can see it, and the circle opens again.
      #
      # `spotlight` is kernel: the display darkens the picture outside a window it is told
      # the shape of, a row at a time. Closing that light over frames is not — it is a few
      # variables and a routine that runs each frame — so it lives here, written in the same
      # verbs a game is written in, the pair to `fade_out` / `fade_in` and `pixelate_out` /
      # `pixelate_in`, and called the same way.
      #
      # It closes the game's own light. A game with a lantern has one light already, and the
      # display has room for one; so the iris takes that light down to nothing and, on the way
      # back, gives it back as big and as dark as it was. A game with no light gets one that
      # reaches past the screen and darkens nothing (see Builder#spotlight), which is what the
      # iris opens back to.
      #
      # A light that shows nothing outside it (`spotlight outside: :nothing`) is closed the same
      # way: the darkness of 100 a walk sets is that light switched on, and the darkness of 0 it
      # opens back to is the light off. That light darkens nothing, so an iris on it shares a
      # scene with a see-through layer (see Builder#spotlight).
      #
      # What is walked is the radius, held as a number with a fraction so a walk of any length
      # lands on the last frame asked for, as the pixelate's is. It runs between nothing and
      # about the farthest corner of the screen from the point — never short of it, and never
      # far past it — so the circle is seen moving from the first frame to the last.
      #++
      module Iris
        # The hidden state, named with the framework's underscore prefix.
        SIZE = :__iris_size        # :nodoc: How far the circle reaches now, a fraction
        TARGET = :__iris_target    # :nodoc: Where the walk is heading
        STEP = :__iris_step        # :nodoc: How far it moves each frame
        ACTIVE = :__iris_active    # :nodoc: 1 while the walk is running
        SHUT = :__iris_shut        # :nodoc: 1 once a walk out has arrived
        RADIUS = :__iris_radius    # :nodoc: The light's own radius, to give back
        DARK = :__iris_dark        # :nodoc: The light's own darkness, to give back
        REACH = :__iris_reach      # :nodoc: How far the farthest corner is, which a walk starts and ends at
        ROUTINE = :__iris_tick  # :nodoc:

        # TARGET starts here, which is what lets the guardrail below tell a real `iris_in`
        # from the declaration: nothing else writes this variable.
        NEVER_WALKED = -1.0  # :nodoc:

        DEFAULT_FRAMES = 30 # :nodoc: Half a second — a scene change, not a blink

        # Closes a circle on a point until the screen is black.
        #
        # Call it once, at the moment the change begins, and the framework walks the circle in on
        # every frame from there.
        #
        # Give the length in seconds, or in frames where it must match something counted in frames.
        #
        # ```ruby
        # iris_out                          # on the middle of the light, over half a second
        # iris_out at: [hero.x + 8, hero.y + 8]
        # iris_out duration: 1.0            # slower, in seconds
        # iris_out frames: 20               # exactly twenty frames
        # ```
        #
        # A walk can be given in pixels, the way a game copying another one gives it: `from:` is the
        # size the circle starts at and `by:` is how many pixels it shrinks every frame, in place of
        # `frames:` or `duration:`. The first step is taken on the frame the walk is called, so the
        # light holds `from` less `by` at the end of that frame, and `iris_shut?` is true from the
        # frame the size reaches 0. A size set in a frame is drawn on the next picture, as a sprite's
        # place is.
        #
        # ```ruby
        # iris_out at: [120, 80], from: 150, by: 4    # 146, 142 ... 2, then shut at 0
        # ```
        #
        # * `at:` - the point the circle closes on, as `[x, y]` in screen pixels. Either half can be
        #   worked out as the game runs. Left out, it closes on wherever the light already is.
        # * `duration:` - how long the walk takes, in seconds.
        # * `frames:` - how long it takes, in frames, instead of `duration:`.
        # * `from:` - the size the circle starts at, in pixels.
        # * `by:` - how many pixels it shrinks each frame, instead of `frames:`.
        def iris_out(at: nil, frames: nil, duration: nil, from: nil, by: nil)
          note_verb_written(:iris_out)
          refuse_walk_in_pixels_and_frames!(by, frames, duration)
          light = spotlight
          state = iris_state(light)
          light.move_to(*at) if at
          keep_light_to_give_back(light, state)
          state[:target] = 0.0
          light.dark = 100
          state[:shut] = 0
          state[:active] = 1
          if by
            state[:size] = (from || light.radius).to_f
            first_step_in_pixels(light, state, -by, Builder::Spotlights::LARGEST.to_f) do
              state[:active] = 0
              state[:shut] = 1
            end
          else
            state[:size] = (from || light.radius).clamp(0, state[:reach]).to_f
            state[:step] = state[:size] / WalkLength.steps(frames, duration, DEFAULT_FRAMES, "an iris")
          end
          nil
        end

        # Opens the circle again, back to the light the game had before. It is the other half of
        # `iris_out`.
        #
        # With nothing closed before it, the screen starts black and the circle opens from nothing,
        # which is how a game opens on an iris.
        #
        # Give the length in seconds, or in frames where it must match something counted in frames.
        #
        # ```ruby
        # iris_in                  # out from where it closed, over half a second
        # iris_in duration: 0.2    # faster, in seconds
        # iris_in frames: 10       # exactly ten frames
        # iris_in dark: 0          # and come back to no darkness: out of the cave, into daylight
        # ```
        #
        # `radius:` and `dark:` are the light it opens back to, where that is not the light it
        # closed from, since a scene change is often from a dark place to a light one. Either can be
        # worked out as the game runs. Onto a light that darkens nothing, the circle opens all the way
        # past the corners instead of stopping at the light's own size.
        #
        # Given in pixels, it opens `by:` pixels every frame, and once the circle passes `to:` the
        # light is let go, given back as it was or as `radius:` and `dark:` set it. As with
        # `iris_out`, the first step is taken on the frame it is called.
        #
        # ```ruby
        # iris_in by: 4, to: 150, dark: 0    # 4, 8 ... 148, then the whole picture
        # ```
        #
        # * `duration:` - how long it takes, in seconds.
        # * `frames:` - how long it takes, in frames, instead of `duration:`.
        # * `radius:` - the light's radius once it is open.
        # * `dark:` - how dark outside the light is once it is open.
        # * `by:` - how many pixels it grows each frame, instead of `frames:`.
        # * `to:` - the size it opens to before it lets the light go.
        def iris_in(frames: nil, duration: nil, radius: nil, dark: nil, by: nil, to: nil)
          note_verb_written(:iris_in)
          refuse_walk_in_pixels_and_frames!(by, frames, duration)
          light = spotlight
          state = iris_state(light)
          if state[:active] == 0 && state[:shut] == 0
            keep_light_to_give_back(light, state)
            state[:size] = 0.0
            light.radius = 0
            light.dark = 100
          end
          state[:radius] = radius if radius
          state[:dark] = dark if dark
          if to && by
            # The first size a step at a time PAST +to+, which is where the walk lets go: a size
            # the steps land on exactly is still shown, as the game being copied shows it.
            state[:target] = state[:size] + ((((to - state[:size].to_i) / by) + 1) * by).to_f
          elsif to
            state[:target] = to
          else
            if state[:dark] == 0
              state[:target] = state[:reach].to_f
            else
              state[:target] = state[:radius].clamp(0, state[:reach]).to_f
            end
          end
          state[:shut] = 0
          state[:active] = 1
          if by
            first_step_in_pixels(light, state, by, state[:target]) { let_light_go(light, state) }
          else
            state[:step] = (state[:target] - state[:size]).abs / WalkLength.steps(frames, duration, DEFAULT_FRAMES, "an iris")
          end
          nil
        end

        # Asks whether the circle has closed. It is true from the frame a walk out arrives until the
        # next `iris_in`.
        #
        # It makes a scene change writable, the way `fade_level` does for a fade: swap the scene
        # while the screen is black. The test holds for two frames running, one on each side of the
        # swap, so keep a flag of your own to act once.
        #
        # ```ruby
        # if iris_shut? then room.show_map next_room; iris_in end
        # ```
        def iris_shut?
          note_verb_written(:iris_shut?)
          iris_state(spotlight)[:shut] == 1
        end

        def self.checks = CHECKS

        # A warning about a game that closes the iris and never opens it again:
        #
        # > This game calls `iris_out` and never calls `iris_in`. The circle closes and the screen
        # > stays black. The game is still running behind it. To fix this, call `iris_in` when the
        # > picture must come back.
        #
        # The game runs on behind a black screen, so nothing looks broken but the picture. Call
        # `iris_in` where the picture must come back, for example after the scene changes while
        # `iris_shut?` is true.
        class IrisOutNeverIn
          NAME = :iris_out_never_in  # :nodoc:
          PLAIN_NAME = "an iris out with no iris in"  # :nodoc:
          TOPIC = :effects  # :nodoc:

          MESSAGE =  # :nodoc:
            "This game calls `iris_out` and never calls `iris_in`. The circle closes and the " \
            "screen stays black. The game is still running behind it. To fix this, call " \
            "`iris_in` when the picture must come back."

          def detect(program)
            writes = program.walk.select { |node| node.kind == :set && node.var == TARGET }
            outs = writes.select { |node| node.value.kind == :int && node.value.value.zero? }
            return [] if outs.empty? || writes.any? { |node| node.value.kind != :int }

            [IR::Guardrails::Finding.new(check: NAME, severity: :warning, message: MESSAGE, node: outs.last)]
          end
        end

        private

        # The first step of a walk given in pixels, taken on the frame the walk is called, as the
        # game being copied takes it: the light holds the first size at the end of that frame and
        # draws it on the next picture. The walk's own routine runs where each frame starts, so
        # by the time the game calls the walk this frame's has already run; it shows the size it
        # is left holding and then moves it on, so that is the size after the first.
        #
        # A walk whose first step already reaches where it is going has arrived on that frame,
        # as the game's does: the block decides what arriving is — shut, or the light let go.
        def first_step_in_pixels(light, state, step, high, &arrived)
          state[:size] = (state[:size] + step).clamp(0.0, high)
          light.radius = state[:size].to_i
          if state[:size] == state[:target]
            arrived.call
          else
            state[:size] = (state[:size] + step).clamp(0.0, high)
          end
          state[:step] = step.abs
        end

        # The light given back once a walk in arrives: as it was, or as `iris_in` asked for.
        def let_light_go(light, state)
          state[:active] = 0
          light.radius = state[:radius]
          light.dark = state[:dark]
        end

        # A walk is given in pixels a frame or in how long it takes, not both: the two would each
        # set how far the circle moves every frame.
        def refuse_walk_in_pixels_and_frames!(by, frames, duration)
          return unless by && (frames || duration)

          said = frames ? "`frames:`" : "`duration:`"
          raise ArgumentError,
                "This iris gives `by:` and #{said}. Each one says how far the circle moves every frame, " \
                "so it can have one of the two. To fix this, remove #{said}, or remove `by:`."
        end

        # The light as it is now, kept to give back when the circle opens — unless a walk is
        # already running or the circle is shut, when what the light holds is the iris's own
        # and the light to give back was kept before. And how far the farthest corner of the
        # screen is from the light's middle, which a walk starts from and opens to.
        def keep_light_to_give_back(light, state)
          if state[:active] == 0 && state[:shut] == 0
            state[:radius] = light.radius
            state[:dark] = light.dark
          end
          state[:reach] = corner_reach(light)
        end

        # How far the farthest corner is, without a square root. Across and down to it are
        # the longer and the shorter of two sides; the longer plus half the shorter is never
        # less than the corner's distance and at most an eighth more, which is close enough
        # that the circle is moving on screen from the first frame of a walk. The middle is
        # the screen's the game is built for.
        def corner_reach(light)
          middle_x, middle_y = console.middle
          across = (light.x - middle_x).abs + middle_x
          down = (light.y - middle_y).abs + middle_y
          apart = (across - down).abs
          longer = (across + down + apart) >> 1
          shorter = (across + down - apart) >> 1
          longer + (shorter >> 1) + 1
        end

        # The walk's variables and the routine that moves it, declared once however many
        # places in the game iris. The radius is shown and then moved, the order the screen
        # fade keeps, so the frame a walk out arrives on is a frame showing the circle shut.
        def iris_state(light)
          @iris_state ||= begin
            size = var SIZE, 0.0
            target = var TARGET, NEVER_WALKED
            step = var STEP, 1.0
            active = var ACTIVE, 0
            shut = var SHUT, 0
            radius = var RADIUS, 0
            dark = var DARK, 0
            reach = var REACH, 0

            once_a_frame(ROUTINE) do
              if active == 1
                light.radius = size.to_i
                if size == target
                  active = 0
                  if target == 0.0
                    shut = 1
                  else
                    light.radius = radius
                    light.dark = dark
                  end
                else
                  size += (target - size).clamp(-step, step)
                end
              end
            end

            { size: size, target: target, step: step, active: active, shut: shut, radius: radius, dark: dark,
              reach: reach }
          end
        end

        # Down here because the check class it names is declared above it.
        CHECKS = Ractor.make_shareable([IrisOutNeverIn.new])  # :nodoc:
      end
    end
  end
end
