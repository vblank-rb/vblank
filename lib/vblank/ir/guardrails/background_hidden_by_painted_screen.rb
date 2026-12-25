# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A `background` line that can run while a painted screen is up. A Game Boy Color leaves
        # the painted picture as it is there, where the interpreter shows the background over it.
        # It is a warning, not an error: a menu that puts a map up as it leaves for a tiled screen
        # plays right.
        #
        # > The `background` line of :<name> can run while a painted screen is up. If it does, a Game
        # > Boy Color shows nothing of the background over that screen. It shows when a tiled screen is
        # > up again.
        #
        # To fix this, call that line only from a scene with a tiled screen.
        #
        #--
        # Which lines can run on which screen is Backends::PaintedPutUps's answer.
        #++
        class BackgroundHiddenByPaintedScreen
          NAME = :background_hidden_by_painted_screen
          PLAIN_NAME = "a background that a painted screen does not show"

          def detect(program)
            return [] unless program.kind == :program && program.described_build.hides_backgrounds_while_painted

            put_ups = Backends::PaintedPutUps.of(program)
            program.walk.select { |node| node.kind == :background }
                   .select { |bg| put_ups.can_run_while_painted?(bg) }
                   .map { |bg| finding(bg) }
          end

          private

          def finding(bg)
            Finding.new(check: NAME, severity: :warning, node: bg, message: warning_message(bg.name))
          end

          def warning_message(name)
            "The `background` line of :#{name} can run while a painted screen is up. If it does, a " \
              "Game Boy Color shows nothing of the background over that screen. It shows when a " \
              "tiled screen is up again. Call that line only from a scene with a tiled screen."
          end
        end
      end
    end
  end
end
