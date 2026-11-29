# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error the game raises as it plays: a `raise`, or one Ruby raises itself (a divide by
        # 0, a method nil lacks), which stops the game with Ruby's words where the line runs
        # (IR::Nodes::Stop). Only the plain Ruby compiler records one. Where every path from
        # power-on reaches it, the game can never play, so the build stops:
        #
        # > The game stops every time it plays, on its first pass: game.rb:7: never ready
        # > (RuntimeError). To fix this, change the line that the message names.
        #
        # Anywhere else it is a warning, since the line may never run:
        #
        # > The game can stop as it plays: game.rb:7: too far (RuntimeError). Ruby raises this
        # > error when the line runs. Make sure that the line cannot run, or the game stops there.
        #
        # A check of a number the game works out, such as a place in an Array (Nodes::Stop +checked+), is
        # at most lines of its kind and fails at few, so it is not said.
        #
        #--
        # Every path from power-on: the program's own statements, and those of the game loop
        # written there, in order. A statement is passed only where it is proven to hand on to
        # the next line: a set, a draw, a sound, a declaration, a wait, and a test whose sides are
        # proven the same way. Anything else ends the path, so a stop after it is only warned of:
        # a halt, a call (the routine may halt), a loop the game runs (it may never end), a case,
        # a timer's handler, and a stop under a test. Where the walk cannot tell, the stop is a
        # warning, never an error.
        #++
        class StopFromPowerOn
          NAME = :stop_from_power_on
          PLAIN_NAME = "an error the game raises as it plays"

          # Statements of control that hand on to the next line, or only declare a routine.
          PASSED_KINDS = %i[wait_vblank timer_start timer_stop func].freeze

          # The kinds of statement that hold no control of their own.
          PLAIN_CATEGORIES = %i[var draw sound data list].freeze

          def detect(program)
            certain = certain_stops(program)
            program.walk.select { |node| node.kind == :stop }.filter_map do |stop|
              if certain.any? { |each| each.equal?(stop) }
                Finding.new(check: NAME, severity: :error, message: every_time_message(stop.message), node: stop)
              elsif !stop.checked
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

          # The stops reached on every path from power-on.
          def certain_stops(program)
            found = []
            reached(program.children, found)
            found
          end

          # The statements of +statements+ that run in turn, each stop among them noted in +found+,
          # walking into a game loop's body. True only where every one is proven to hand on to
          # the next line, so false at a stop and wherever the path can end or stay.
          def reached(statements, found)
            statements.each do |statement|
              case statement.kind
              when :stop then return !found.push(statement)
              when :loop then return false unless reached(statement.children, found)
              else return false unless passes_on?(statement)
              end
            end
            true
          end

          # Whether +statement+, run, always hands on to the line after it. A test does where
          # both its sides do, with no stop in either, which are not certain stops.
          def passes_on?(statement)
            return true if PASSED_KINDS.include?(statement.kind)
            return statement.statement_bodies.none?(&:statement?) if PLAIN_CATEGORIES.include?(statement.category)
            return false unless statement.kind == :if

            unsure = []
            reached(statement.children, unsure) && (statement.else.nil? || reached(statement.else.children, unsure))
          end
        end
      end
    end
  end
end
