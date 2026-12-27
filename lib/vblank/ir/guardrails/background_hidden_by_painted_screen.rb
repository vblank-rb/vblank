# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A `background` line that can run while a painted screen is up, on a console that shows
        # nothing of it over that screen, where the interpreter shows the background over it. A
        # Game Boy Color hides every such line. A Game Boy Advance hides one the game loop runs, and
        # shows one a scene runs. It is a warning, not an error: a menu that puts a map up as it
        # leaves for a tiled screen plays right.
        #
        # > The `background` line of :<name> can run while a painted screen is up. If it does, a Game
        # > Boy Color shows nothing of the background over that screen. It shows when a tiled screen is
        # > up again.
        #
        # To fix this, call that line only from a scene with a tiled screen.
        #
        #--
        # Which lines can run on which screen is Backends::PaintedPutUps's answer, and which of them
        # a console hides is Console::Description#background_lines_hidden_while_painted.
        #++
        class BackgroundHiddenByPaintedScreen
          NAME = :background_hidden_by_painted_screen
          PLAIN_NAME = "a background that a painted screen does not show"
          TOPIC = :backgrounds

          def detect(program)
            return [] unless program.kind == :program

            hidden = program.described_build.background_lines_hidden_while_painted
            return [] if hidden == :none

            put_ups = Backends::PaintedPutUps.of(program)
            program.walk.select { |node| node.kind == :background }
                   .select { |bg| hidden?(put_ups, bg, hidden) }
                   .map { |bg| finding(bg, hidden, program.described_console.title) }
          end

          private

          def hidden?(put_ups, bg, hidden)
            case hidden
            when :every_line then put_ups.can_run_while_painted?(bg)
            when :outside_scenes then put_ups.game_loop_can_run_while_painted?(bg)
            end
          end

          def finding(bg, hidden, title)
            Finding.new(check: NAME, severity: :warning, node: bg, message: warning_message(bg.name, hidden, title))
          end

          def warning_message(name, hidden, title)
            start = "The `background` line of :#{name} can run while a painted screen is up. If it does, a " \
                    "#{title} shows nothing of the background over that screen. It shows when a " \
                    "tiled screen is up again. "
            case hidden
            when :every_line then "#{start}Call that line only from a scene with a tiled screen."
            when :outside_scenes
              "#{start}To show it over the painted screen, call the line from the scene of that screen. To show it " \
              "on tiled screens only, call the line from a scene with a tiled screen."
            end
          end
        end
      end
    end
  end
end
