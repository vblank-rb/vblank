# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error for an `every` or an `after` above the `game_loop`:
        #
        # > `every` is above the `game_loop`. A line there runs once, as the game starts, so it
        # > cannot count frames. To fix this, move the `every` line into the `game_loop`, or into
        # > a scene or a routine that the loop runs.
        #
        # Both count the passes that reach their line, so the line must be one the game comes
        # back to.
        #
        #--
        # Only the program's own lines before the loop are asked, and what tests and areas hold
        # there. A routine (a `func`, a scene, a job, a `once_a_frame`), a timer's handler and a
        # `repeat` run at other times than their line, so what they hold is left alone. A program
        # with no `game_loop` has nothing for a line to be above.
        #++
        class TimerAboveGameLoop
          NAME = :timer_above_game_loop
          PLAIN_NAME = "an every or after above the game loop"
          TOPIC = :speed

          # Kinds whose code does not run at the moment their line is reached.
          RUN_ELSEWHERE_KINDS = %i[func on_timer repeat].freeze

          def detect(program)
            loop_at = program.children.index { |statement| statement.kind == :loop }
            return [] unless loop_at

            timers_in(program.children.take(loop_at)).map do |timer|
              Finding.new(check: NAME, severity: :error, message: message(timer.kind), node: timer)
            end
          end

          private

          # The `every` and `after` nodes that +statements+ run as they are reached.
          def timers_in(statements)
            statements.flat_map do |statement|
              next [statement] if %i[every after].include?(statement.kind)
              next [] if RUN_ELSEWHERE_KINDS.include?(statement.kind)

              timers_in(statement.statement_bodies)
            end
          end

          def message(verb)
            "`#{verb}` is above the `game_loop`. A line there runs once, as the game starts, so it cannot count " \
              "frames. To fix this, move the `#{verb}` line into the `game_loop`, or into a scene or a routine that " \
              "the loop runs."
          end
        end
      end
    end
  end
end
