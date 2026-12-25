# frozen_string_literal: true

module VBlank
  module IR
    # Which of a set of sprites one pass can show at once: the largest such set, by what each
    # sprite weighs.
    #
    # A console that hands out the rows of its sprite table on every pass needs a row only for a
    # sprite that shows. A game that shows one of five messages in one place declares the letters
    # of all five, and shows the letters of one. So what has to fit is not every sprite declared.
    #
    # The answer is worked out from the statements of the game:
    #
    # - The arms of one `if` (and so of an `elsif` chain, and of a `case` written as one) never
    #   both show, so they count as the largest arm.
    # - Tests of one variable against different fixed values count as the largest value's, when
    #   no line between them writes the variable.
    # - Everything else adds. When unsure, count both.
    #
    # A routine that one call alone runs is read where it is called, so a method that draws a
    # message counts with the branch that calls it.
    #
    # A sprite counts as part of an arm or a test only where its own visibility holds that test,
    # which is what the console asks when it places the sprites. A sprite that a line shows and
    # leaves up (`sprite.show`) holds no such test, so the arms that show sprites add them.
    #
    # The test with a write between is counted twice although the console asks both tests at one
    # time, after the pass: it must not count less if a line's test is one day kept as it was
    # where the line ran.
    #
    # The Game Boy Advance does not ask. Its build settles a row of the sprite table for every
    # sprite, written by that sprite's own code, so a hidden sprite cannot share a row with a
    # shown one without writing over it (SpriteRows.plan).
    #
    # Method: dynamic programming over the statement tree, the largest of parts that cannot show
    # together and the sum of the rest. Ours.
    class ShownTogether
      def initialize(program)
        @program = program
        @routines = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        @read_at_call = routines_one_call_runs
        @written = {}.compare_by_identity # by statement, the variables it can write
        @written_in_routine = {}
      end

      # The names of the sprites of +names+ that the pass showing the most of them shows, by the
      # weight the block gives a name.
      def largest(names, &weight)
        @wanted = names.to_h { |name| [name, true] }
        @met = {}
        @weight = weight
        shown = of_block(@program.children)
        shown + names.reject { |name| @met.key?(name) }
      end

      private

      # What the statements of one block can show: each adds, but for tests of one variable.
      def of_block(statements)
        shown = []
        tests = {} # by variable, what the tests of each value show
        statements.each do |statement|
          next if statement.kind == :func && @read_at_call.key?(statement.name)

          written = written_by(statement)
          tests.keys.each { |name| shown.concat(heaviest(tests.delete(name).values)) if written.include?(name) }
          name, value = value_test(statement)
          if name && !written.include?(name)
            by_value = (tests[name] ||= {})
            by_value[value] = by_value.fetch(value, []) + of_statement(statement)
          else
            shown.concat(of_statement(statement))
          end
        end
        tests.each_value { |by_value| shown.concat(heaviest(by_value.values)) }
        shown
      end

      def of_statement(statement)
        case statement.kind
        when :object then of_object(statement)
        when :if then of_arms(statement)
        else of_block(statements_in(statement))
        end
      end

      def of_object(node)
        @met[node.name] = true
        @wanted.key?(node.name) ? [node.name] : []
      end

      def of_arms(test)
        arms = [of_block(test.children), test.else ? of_block(test.else.children) : []]
        one_arm_shows?(test) ? heaviest(arms) : arms.first + arms.last
      end

      # The routines named once in the whole program, by a call: what they draw shows only when
      # that call runs.
      def routines_one_call_runs
        named = @program.walk.flat_map { |node| Reach.routines_named([node]).map { |name| [name, node.kind] } }
        once = named.group_by(&:first).select { |_name, uses| uses.map(&:last) == [:call] }
        @routines.slice(*once.keys)
      end

      def statements_in(statement)
        routine = statement.kind == :call && @read_at_call[statement.target]
        routine ? routine.children : statement.children
      end

      def heaviest(sets) = sets.max_by { |names| names.sum { |name| @weight.call(name) } }

      # Does every sprite of each arm show only where the test says that arm runs? Then no pass
      # shows sprites of both.
      def one_arm_shows?(test)
        cond = test.cond
        return false unless same_answer_twice?(cond)

        sprites_hold?(test.children) { |factor| factor.same_shape?(cond) } &&
          (test.else.nil? || sprites_hold?(test.else.children) { |factor| negation?(factor, cond) })
      end

      # The variable and value of a test such as `if @message == :one` with no `else`, whose
      # sprites show only while it holds. Nil for any other statement.
      def value_test(statement)
        return unless statement.kind == :if && (statement.else.nil? || statement.else.children.empty?)

        cond = statement.cond
        return unless cond.kind == :binop && cond.op == :== && cond.lhs.kind == :var_ref && cond.rhs.kind == :int
        return unless sprites_hold?(statement.children) { |factor| factor.same_shape?(cond) }

        [cond.lhs.name, cond.rhs.value]
      end

      # Does the visibility of every sprite under +statements+ hold a test the block accepts?
      def sprites_hold?(statements, &test)
        statements.all? do |statement|
          statement.walk.all? do |node|
            case node.kind
            when :object then ShownTogether.factors(node.active).any?(&test)
            when :call then sprites_hold?(@read_at_call[node.target]&.children || [], &test)
            else true
            end
          end
        end
      end

      def negation?(factor, cond)
        factor.kind == :binop && factor.op == :== && factor.rhs.kind == :int && factor.rhs.value.zero? &&
          factor.lhs.same_shape?(cond)
      end

      # A random draw answers differently each time it is asked. These do not.
      def same_answer_twice?(cond)
        Unchanging.value?(cond) { |part| part.kind == :list_get && Unchanging.value?(part.index) }
      end

      # Every variable +statement+ can write, in it or in a routine it calls.
      def written_by(statement)
        @written[statement] ||= statement.walk.each_with_object({}) do |node, written|
          Movement.written_by(node).each { |name| written[name] = true }
          Reach.routines_named([node]).each { |name| written.merge!(written_in_routine(name)) }
        end
      end

      def written_in_routine(name)
        @written_in_routine.fetch(name) do
          @written_in_routine[name] = {} # a routine that calls itself adds nothing the second time
          routine = @routines[name]
          @written_in_routine[name] = routine ? written_by(routine) : {}
        end
      end

      # The parts of a sprite's visibility, all of which must hold for it to show: what is
      # multiplied together (Builder#gated_by_open_conditions).
      def self.factors(node)
        return [node] unless node.kind == :binop && node.op == :*

        factors(node.lhs) + factors(node.rhs)
      end
    end
  end
end
