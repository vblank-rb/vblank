# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error the game raises as it plays: a `raise`, or one Ruby raises itself (a divide by
        # 0, a method nil lacks), which stops the game with Ruby's words where the line runs
        # (IR::Nodes::Stop). Where every path from power-on reaches it, the game can never play,
        # so the build stops:
        #
        # > The game stops every time it plays, on its first pass: game.rb:7: never ready
        # > (RuntimeError). To fix this, change the line that the message names.
        #
        # Anywhere else it is a warning, since the line may never run:
        #
        # > The game can stop as it plays: game.rb:7: too far (RuntimeError). Ruby raises this
        # > error when the line runs. Make sure that the line cannot run, or the game stops there.
        #
        #--
        # Every path from power-on: a stop among the program's own statements, or among those of
        # the game loop written there, with no test, loop or routine around it. A stop after a
        # `halt`, or after a call of a routine, which may halt, is only warned of.
        #++
        class StopFromPowerOn
          NAME = :stop_from_power_on
          PLAIN_NAME = "an error the game raises as it plays"

          def detect(program)
            certain = certain_stops(program)
            program.walk.select { |node| node.kind == :stop }.map do |stop|
              if certain.any? { |each| each.equal?(stop) }
                Finding.new(check: NAME, severity: :error, message: every_time_message(stop.message), node: stop)
              else
                Finding.new(check: NAME, severity: :warning, message: can_stop_message(stop.message), node: stop)
              end
            end
          end

          def every_time_message(words)
            "The game stops every time it plays, on its first pass: #{words}. To fix this, change the line that the message names."
          end

          def can_stop_message(words)
            "The game can stop as it plays: #{words}. Ruby raises this error when the line runs. " \
              "Make sure that the line cannot run, or the game stops there."
          end

          private

          # The stops reached on every path from power-on: the program's statements in order, and
          # those of a game loop among them, up to the first that can leave the path.
          def certain_stops(program)
            found = []
            reached(program.children, found)
            found
          end

          # The statements of +statements+ that run in turn, each stop among them noted in +found+,
          # walking into a game loop's body. False where the path can end before them.
          def reached(statements, found)
            statements.each do |statement|
              case statement.kind
              when :stop then return !found.push(statement)
              when :halt, :call then return false
              when :loop then return false unless reached(statement.children, found)
              end
            end
            true
          end
        end
      end
    end
  end
end
