# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error the game raises as it plays: a `raise`, or one Ruby raises itself (a divide by
        # 0, a method nil lacks), which stops the game with Ruby's words
        # where the line runs. Only the plain Ruby compiler records one. Where every path from
        # power-on reaches it, the game can never play, so the build stops:
        #
        # > The game stops every time it plays, on its first pass: game.rb:7: never ready
        # > (<error class>). To fix this, change the line that the message names.
        #
        # Anywhere else it is a warning, since the line may never run:
        #
        # > The game can stop as it plays: game.rb:7: too far (<error class>). Ruby raises this
        # > error when the line runs. Make sure that the line cannot run, or the game stops there.
        #
        # A stop under a test of a number being 0, inside a test of the same number not being 0 that nothing has
        # changed it since, can never run: a divide the game guards (`x / d if d != 0`) is not warned of.
        #
        # A check of a number the game works out, such as a place in an Array, is
        # at most lines of its kind and fails at few, so it is not said.
        #
        # One line is said once, however many times it stands in the program: the
        # build writes out the body of a loop of a known count.
        #
        #--
        # The game's stop is IR::Nodes::Stop, and a check of a number the game works out is its +checked+ kind.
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
          TOPIC = :data

          # Statements of control that hand on to the next line, or only declare a routine.
          PASSED_KINDS = %i[wait_vblank timer_start timer_stop func].freeze

          # The kinds of statement that hold no control of their own.
          PLAIN_CATEGORIES = %i[var draw sound data list].freeze

          def detect(program)
            certain = certain_stops(program)
            unreachable = unreachable_stops(program)
            found = program.walk.select { |node| node.kind == :stop }.filter_map do |stop|
              next if unreachable.any? { |each| each.equal?(stop) }

              if certain.any? { |each| each.equal?(stop) }
                Finding.new(check: NAME, severity: :error, message: every_time_message(stop.message), node: stop)
              elsif !stop.checked
                Finding.new(check: NAME, severity: :warning, message: can_stop_message(stop.message), node: stop)
              end
            end
            found.uniq(&:message)
          end

          def every_time_message(words)
            "The game stops every time it plays, on its first pass: #{sentence(words)} To fix this, change the line that the message names."
          end

          def can_stop_message(words)
            "The game can stop as it plays: #{sentence(words)} Ruby raises this error when the line runs. " \
              "Make sure that the line cannot run, or the game stops there."
          end

          private

          # +words+ with one full stop at their end, whether or not they came with one.
          def sentence(words) = "#{words.delete_suffix('.')}."

          # What a test says of a number: its expression, the variables it reads, whether it is 0 where the test holds (+zero+) and
          # where it does not (+else_zero+, nil where the test says nothing of it: the other side of `x > 0` is `x <= 0`).
          ZeroFact = Data.define(:expression, :names, :zero, :else_zero)

          # The stops no run reaches: each under a test that is the number 0, which never holds,
          # or under one that says a number is 0 where an outer test says it is not, or the other
          # way, with nothing changing the variables it reads between the two.
          def unreachable_stops(program)
            found = []
            find_unreachable(program.children, [], found)
            found
          end

          # Walks +statements+, in turn, with the +facts+ the tests around them give. A fact is dropped once a statement
          # may change a variable it reads.
          def find_unreachable(statements, facts, found)
            statements.each do |statement|
              if statement.kind == :if && int_of?(statement.cond, 0)
                statement.children.each { |line| found.concat(line.walk.select { |node| node.kind == :stop }) }
                find_unreachable(statement.else&.children || [], facts, found)
              elsif statement.kind == :if
                fact = zero_fact(statement.cond)
                enter(statement.children, fact, facts, found)
                enter(statement.else&.children || [], other_side_of(fact), facts, found)
              else
                find_unreachable(statement.children, facts, found)
              end
              facts = facts.select { |each| Unchanging.left_alone_by?(statement, each.names) }
            end
          end

          # The lines of one side of a test, which holds +fact+ there (nil where the test says nothing of the kind).
          def enter(lines, fact, facts, found)
            return find_unreachable(lines, facts, found) if fact.nil?

            if facts.any? { |each| each.zero != fact.zero && each.expression.same_shape?(fact.expression) }
              lines.each { |line| found.concat(line.walk.select { |node| node.kind == :stop }) }
            else
              find_unreachable(lines, [*facts, fact], found)
            end
          end

          # What +test+ says of a number's being 0, where it is `x == 0` or `x != 0` of an expression of variables.
          def zero_fact(test)
            return nil unless test.kind == :binop

            expression, then_zero, else_zero = zero_reading(test)
            return nil if expression.nil?
            return nil unless expression.walk.all? { |node| %i[var_ref int binop].include?(node.kind) }

            ZeroFact.new(expression: expression, names: expression.walk.select { |node| node.kind == :var_ref }.map(&:name).uniq,
                         zero: then_zero, else_zero: else_zero)
          end

          # The expression a test compares with 0, and what the test says of it being 0 on each side: `x == 0` and `x != 0`,
          # and `x > 0`, `x >= 1`, `x < 0`, `x <= -1` (and the same with 0 first), which say it is not 0 where they hold and
          # nothing where they do not.
          def zero_reading(test)
            lhs = test.lhs
            rhs = test.rhs
            return [lhs, true, false] if test.op == :== && int_of?(rhs, 0)
            return [lhs, false, true] if test.op == :!= && int_of?(rhs, 0)
            return [lhs, false, nil] if (test.op == :> && int_of?(rhs, 0)) || (test.op == :>= && int_of?(rhs, 1))
            return [lhs, false, nil] if (test.op == :< && int_of?(rhs, 0)) || (test.op == :<= && int_of?(rhs, -1))
            return [rhs, false, nil] if (test.op == :< && int_of?(lhs, 0)) || (test.op == :<= && int_of?(lhs, 1))
            return [rhs, false, nil] if (test.op == :> && int_of?(lhs, 0)) || (test.op == :>= && int_of?(lhs, -1))

            nil
          end

          # What the other side of the test of +fact+ says, nil where it says nothing.
          def other_side_of(fact) = fact.nil? || fact.else_zero.nil? ? nil : fact.with(zero: fact.else_zero)

          def int_of?(node, value) = node.kind == :int && node.value == value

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
