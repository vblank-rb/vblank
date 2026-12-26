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
    # A line of words holds, in place of its test, a flag it sets as it runs (Builder::WordLines).
    # A run of the scene or the game loop sets it at most once, so a flag set under an arm stands
    # for the arm's test. It does not inside a loop, whose rounds can run one arm and then another.
    # A line under an `every` or `after` that an `if` holds shows only where the run also noted
    # reaching the block, and where the block's own last run set the line's flag. So the note stands
    # for the arm the block is in, and the flag for an arm inside the block.
    # Where a run can wait part way, a wait shows the lines it has passed as this run left them, and
    # those it can no longer reach as not drawn (Builder::WordLines). So the arms of one `if` still
    # count as one, and tests in different `if`s do too, but not with a wait between them: there the
    # line below still shows what the last run drew.
    #
    # Two arms count as one only where the sprites of both are held the same way: by the test,
    # which is asked as they are placed, or by the flags, set as the lines ran. A sprite held by
    # the test and one held by a flag can show together.
    #
    # The test with a write between is counted twice: each line's words show what its test was
    # where the line ran.
    #
    # The Game Boy Advance does not ask. Its build settles a row of the sprite table for every
    # sprite, written by that sprite's own code, so a hidden sprite cannot share a row with a
    # shown one without writing over it (SpriteRows.plan).
    #
    # Method: dynamic programming over the statement tree, the largest of parts that cannot show
    # together and the sum of the rest. Ours.
    class ShownTogether
      # The kinds of flag that show the words of a line, and those of a run that can wait part way.
      WORD_FLAGS = %w[shown held gated gated_held].freeze
      WAITING_WORD_FLAGS = %w[held gated_held].freeze

      def initialize(program)
        @program = program
        @reach_noted_for = reach_noted_for_flags
        @routines = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        @read_at_call = routines_one_call_runs
        @rounds = 0 # how deep in statements that can run more than once a pass
        @written = {}.compare_by_identity # by statement, the variables it can write
        @written_in_routine = {}
        @waiting_routines = {}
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
        tests = {} # by variable and how its sprites are held, what the tests of each value show
        statements.each do |statement|
          next if statement.kind == :func && @read_at_call.key?(statement.name)

          written = written_by(statement)
          waits = waits?(statement)
          ended = tests.keys.select { |name, held| written.include?(name) || (waits && held == :waiting_flag) }
          ended.each { |key| shown.concat(heaviest(tests.delete(key).values)) }
          name, value, held = value_test(statement)
          if name && !written.include?(name) && !(waits && held == :waiting_flag)
            by_value = (tests[[name, held]] ||= {})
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
        when :repeat then in_rounds { of_block(statement.children) }
        when :loop then of_loop(statement)
        else of_block(statements_in(statement))
        end
      end

      # The game loop's run is one pass, and a loop inside it can run its statements many times.
      def of_loop(loop)
        return of_block(loop.children) if loop.parent.equal?(@program)

        in_rounds { of_block(loop.children) }
      end

      def in_rounds
        @rounds += 1
        yield
      ensure
        @rounds -= 1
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

      # Does every sprite of each arm show only where the test says that arm runs, held the same
      # way in both? Then no pass shows sprites of both.
      def one_arm_shows?(test)
        cond = test.cond
        return false unless same_answer_twice?(cond)

        held = ways_held(test.children, flags: WORD_FLAGS) { |factor| factor.same_shape?(cond) }
        return held.any? unless test.else

        held.intersect?(ways_held(test.else.children, flags: WORD_FLAGS) { |factor| negation?(factor, cond) })
      end

      # The ways every sprite under +statements+ is held to their arm: :test, by the test the block
      # accepts, :flag, by a flag of +flags+ a line under them sets as it runs. None, one or both.
      def ways_held(statements, flags:, &test)
        ran = words_ran_under(statements, flags)
        ways = []
        ways << :test if sprites_hold?(statements, &test)
        ways << :flag if sprites_hold?(statements) { |factor| flag_of?(factor, ran, flags) }
        ways
      end

      # Is +factor+ the flag, of the kinds +flags+, that shows one of the lines of words of +ran+?
      def flag_of?(factor, ran, flags)
        return false unless factor.kind == :var_ref

        kind, parts = Messages::MadeNames.read(factor.name)
        return false unless kind == :words_part && flags.include?(parts[:part])

        ran.include?(parts[:number]) || ran.include?(@reach_noted_for[factor.name])
      end

      # For each flag that shows a line only where its `every` or `after` was reached, the note of
      # reaching it, as #words_ran_by names it.
      def reach_noted_for_flags
        @program.walk.each_with_object({}) do |node, noted|
          next unless node.kind == :set && node.value.kind == :binop && node.value.lhs.kind == :var_ref

          kind, parts = Messages::MadeNames.read(node.value.lhs.name)
          noted[node.var] = "reached #{parts[:number]}" if kind == :words_part && parts[:part] == "reached"
        end
      end

      # The numbers of the lines of words that run under +statements+, and in the routines one
      # call alone runs. None inside a loop: a flag set in one round still stands in the next.
      def words_ran_under(statements, flags)
        return [] if @rounds.positive?

        statements.flat_map do |statement|
          statement.walk.flat_map do |node|
            case node.kind
            when :set then words_ran_by(node, flags)
            when :call then words_ran_under(@read_at_call[node.target]&.children || [], flags)
            else []
            end
          end
        end
      end

      # The number of the line of words +set+ marks as run, or the block it notes as reached, or
      # none.
      def words_ran_by(set, flags)
        kind, parts = Messages::MadeNames.read(set.var)
        return [] unless kind == :words_part && set.value.kind == :int && set.value.value == 1
        return ["reached #{parts[:number]}"] if parts[:part] == "reached"

        parts[:part] == "ran" || flags.include?(parts[:part]) ? [parts[:number]] : []
      end

      # The variable and value of a test such as `if @message == :one` with no `else`, whose
      # sprites show only while it holds, and how they are held: :test, :flag, or :waiting_flag for
      # the lines of a run that can wait part way. Nil for any other statement.
      def value_test(statement)
        return unless statement.kind == :if && (statement.else.nil? || statement.else.children.empty?)

        cond = statement.cond
        return unless cond.kind == :binop && cond.op == :== && cond.lhs.kind == :var_ref && cond.rhs.kind == :int
        ways = ways_held(statement.children, flags: WORD_FLAGS) { |factor| factor.same_shape?(cond) }
        return if ways.empty?

        held = ways.first == :flag && waiting_words?(statement.children) ? :waiting_flag : ways.first
        [cond.lhs.name, cond.rhs.value, held]
      end

      # Is every sprite under +statements+ shown by the flag of a line whose run can wait part way?
      def waiting_words?(statements)
        ran = words_ran_under(statements, WAITING_WORD_FLAGS)
        sprites_hold?(statements) { |factor| flag_of?(factor, ran, WAITING_WORD_FLAGS) }
      end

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

      # Can +statement+ wait for a frame, in it or in a routine it calls?
      def waits?(statement)
        statement.walk.any? do |node|
          node.kind == :wait_vblank || Reach.routines_named([node]).any? { |name| routine_waits?(name) }
        end
      end

      def routine_waits?(name)
        @waiting_routines.fetch(name) do
          @waiting_routines[name] = false # a routine that calls itself adds nothing the second time
          routine = @routines[name]
          @waiting_routines[name] = !routine.nil? && waits?(routine)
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
