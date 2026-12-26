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
    # - The tests of a block's lines say what values each variable can have where each line shows
    #   (AllowedValues): `==` and `!=` a fixed value, `true` or `false`, and these joined with
    #   `&&`, `||` and `!`. Two lines whose values of one variable do not meet never show together,
    #   when no line between them writes that variable.
    # - A local set to such a test says what the test does, where it is set on every pass and
    #   nothing it reads is written before the line reads it: between the two for a line of words,
    #   and at any point after the local for a sprite asked as it is placed.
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
    #
    # A build asks several times over (a question for each crowded row), so what a statement answers
    # by itself is kept from one question to the next (Facts). Each node is read once, its answer
    # made from those of the nodes under it.
    #
    # Must not be asked again after the program's tree changes: make another.
    class ShownTogether
      # The kinds of flag that show the words of a line, and those of a run that can wait part way.
      WORD_FLAGS = %w[shown held gated gated_held].freeze
      WAITING_WORD_FLAGS = %w[held gated_held].freeze

      # Lines of one block that show only where a test holds: what the test says of its variables
      # (AllowedValues, by [variable, how often it had been written, how the sprites are held]), and
      # the sprites they draw.
      Tested = Data.define(:allowed, :names)

      # A local set to a test: the test, the statement that set it, and how often each variable it
      # reads, and the local, had been written once it was set.
      Definition = Data.define(:test, :statement, :writes)

      # What a node can do, in it and under it, and in the routines it calls: the variables it can
      # write, whether it can wait for a frame, the sprites it draws, whether it sets a local to a
      # test, and the lines of words and reached blocks it notes, as [which note, its number].
      # The sprites, the tests and the notes of a routine count for a call only where that call
      # alone runs it.
      Facts = Data.define(:written, :waits, :objects, :sets_test, :words)

      NOTHING = Facts.new(written: {}.freeze, waits: false, objects: [].freeze, sets_test: false, words: [].freeze)

      # How many choices of a value one block's tests are tried with, before the rest just add.
      MOST_CHOICES = 1000

      def initialize(program)
        @program = program
        @reach_noted_for = reach_noted_for_flags
        @routines = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        @read_at_call = routines_one_call_runs
        @rounds = 0 # how deep in statements that can run more than once a pass
        @scenes = @routines.slice(*Movement.scene_dispatch_tests(program).keys) # the routines a pick of a scene runs
        @facts = {}.compare_by_identity          # by node
        @routine_facts = {}                      # by routine name
        @held_by = {}.compare_by_identity        # by sprite, the parts of its visibility
        @made_names = {}                         # by variable, what MadeNames reads in its name
        @choices_taken = {}.compare_by_identity  # by a statement nothing shows from, what walking it took of MOST_CHOICES
      end

      # The names of the sprites of +names+ that the pass showing the most of them shows, by the
      # weight the block gives a name.
      def largest(names, &weight)
        @wanted = names.to_h { |name| [name, true] }
        @met = {}
        @weight = weight
        @writes = Hash.new(0) # by variable, the writes of it walked past
        @waits = 0            # the statements that can wait for a frame, walked past
        @definitions = {}     # by local, the Definition it was last set to
        @choices = MOST_CHOICES
        shown = of_block(@program.children, every_pass: true)
        shown + names.reject { |name| @met.key?(name) }
      end

      private

      # What the statements of one block can show: each adds, but for lines whose tests cannot
      # hold together. +every_pass+ is whether the block runs on every pass, so that a local it
      # sets is what a line reading it later finds.
      def of_block(statements, every_pass:)
        shown = []
        tested = []
        statements.each do |statement|
          next if statement.kind == :func && @read_at_call.key?(statement.name)

          found = facts(statement)
          @waits += 1 if found.waits
          allowed = allowed_by(statement, found.written, found.waits)
          names = if found.objects.empty? && !found.sets_test
                    walk_once(statement, every_pass: every_pass)
                  else
                    of_statement(statement, every_pass: every_pass)
                  end
          allowed.empty? ? shown.concat(names) : tested << Tested.new(allowed: allowed, names: names)
          note_definition(statement) if every_pass
          found.written.each_key { |name| @writes[name] += 1 }
        end
        shown + of_tested(tested)
      end

      def facts(node)
        @facts[node] ||= begin
          found = [own_facts(node)]
          node.children.each { |child| found << facts(child) }
          node.operand_nodes.each { |operand| found << facts(operand) }
          merge_facts(found)
        end
      end

      # What +node+ does of itself, and by the routines it calls.
      def own_facts(node)
        writes = Movement.written_by(node)
        names = node.callees
        return NOTHING if writes.empty? && names.empty? && !%i[wait_vblank object set].include?(node.kind)

        written = writes.to_h { |name| [name, true] }
        called = names.map { |name| [name, routine_facts(name)] }
        called.each { |_, routine| written.merge!(routine.written) }
        read_here = called.select { |name, _| node.kind == :call && @read_at_call.key?(name) }.map(&:last)
        waits = node.kind == :wait_vblank || called.any? { |_, routine| routine.waits }
        objects = node.kind == :object ? [node] : read_here.flat_map(&:objects)
        sets_test = (node.kind == :set && test?(node.value)) || read_here.any?(&:sets_test)
        words = read_here.flat_map(&:words)
        note = node.kind == :set && word_note(node)
        words += [note] if note
        return NOTHING if written.empty? && !waits && objects.empty? && !sets_test && words.empty?

        Facts.new(written: written, waits: waits, objects: objects, sets_test: sets_test, words: words)
      end

      def merge_facts(found)
        found = found.reject { |facts| facts.equal?(NOTHING) }
        return found.first || NOTHING if found.size < 2

        Facts.new(written: found.each_with_object({}) { |facts, written| written.merge!(facts.written) },
                  waits: found.any?(&:waits), objects: found.flat_map(&:objects),
                  sets_test: found.any?(&:sets_test), words: found.flat_map(&:words))
      end

      # A routine that calls itself adds nothing the second time.
      def routine_facts(name)
        @routine_facts.fetch(name) do
          @routine_facts[name] = NOTHING
          routine = @routines[name]
          @routine_facts[name] = routine ? facts(routine) : NOTHING
        end
      end

      def test?(value) = value.kind == :binop && %i[== != and or].include?(value.op)

      # Walks +statement+, which draws no sprite and sets no local to a test, on the first question
      # alone: after that, all it leaves behind is what it took of the choices a block's tests are
      # tried with. The writes and the waits inside it are counted by the block it is in, once for
      # the whole statement.
      def walk_once(statement, every_pass:)
        if (taken = @choices_taken[statement])
          @choices -= taken
          return []
        end

        before = @choices
        names = of_statement(statement, every_pass: every_pass)
        @choices_taken[statement] = before - @choices unless @choices.negative?
        names
      end

      def of_statement(statement, every_pass:)
        case statement.kind
        when :object then of_object(statement)
        when :if then of_arms(statement)
        when :repeat then in_rounds { of_block(statement.children, every_pass: false) }
        when :loop then of_loop(statement, every_pass)
        when :func then keeping_definitions { of_block(statement.children, every_pass: runs_every_pass?(statement, every_pass)) }
        else of_block(statements_in(statement), every_pass: runs_every_pass?(statement, every_pass))
        end
      end

      # The game loop's run is one pass, and a loop inside it can run its statements many times.
      def of_loop(loop, every_pass)
        return of_block(loop.children, every_pass: every_pass) if loop.parent.equal?(@program)

        in_rounds { of_block(loop.children, every_pass: every_pass) }
      end

      def in_rounds
        @rounds += 1
        yield
      ensure
        @rounds -= 1
      end

      # The block, what it sets locals to forgotten after it: a routine walked on its own, a
      # scene's, sets them on its own scene's passes alone.
      def keeping_definitions
        around = @definitions.dup
        yield
      ensure
        @definitions = around
      end

      # Does the block of +statement+ run on every pass its sprites can show? The loop of the game
      # does, and a routine one call alone runs where the call does. A scene's routine does on every
      # pass of its scene, and its sprites show on no other.
      def runs_every_pass?(statement, around)
        case statement.kind
        when :loop, :call then around
        when :func then @scenes.key?(statement.name)
        else false
        end
      end

      def of_object(node)
        @met[node.name] = true
        @wanted.key?(node.name) ? [node.name] : []
      end

      def of_arms(test)
        arms = [of_block(test.children, every_pass: false), test.else ? of_block(test.else.children, every_pass: false) : []]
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

        kind, parts = made_name(factor.name)
        return false unless kind == :words_part && flags.include?(parts[:part])

        ran.include?(parts[:number]) || ran.include?(@reach_noted_for[factor.name])
      end

      # For each flag that shows a line only where its `every` or `after` was reached, the note of
      # reaching it, as #words_ran_under names it.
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
          facts(statement).words.filter_map do |part, number|
            next "reached #{number}" if part == "reached"

            number if part == "ran" || flags.include?(part)
          end
        end
      end

      def made_name(name) = @made_names[name] ||= Messages::MadeNames.read(name)

      # What +set+ notes of a line of words as it runs, or of a block as it is reached: [which note,
      # its number], or nil.
      def word_note(set)
        kind, parts = made_name(set.var)
        [parts[:part], parts[:number]] if kind == :words_part && set.value.kind == :int && set.value.value == 1
      end

      # What the test of +statement+ says, for an `if` that draws in one arm alone (an `if` with
      # no `else`, or an `unless`), whose sprites show only while its arm would run. Empty for any
      # other statement, and for the variables +written+ in it.
      #
      # Each variable is named with how often it had been written, and with how the sprites are held
      # to the arm, :test or :flag: lines held one way are only told apart from lines held the same
      # way. A line whose run can wait part way shows what the last run drew until its flag is set
      # again, so it is named with the waits passed too, and says nothing where it can wait itself.
      def allowed_by(statement, written, waits)
        return {} unless statement.kind == :if

        drawing, other = [statement.children, statement.else&.children || []]
        negated = drawing.empty?
        drawing, other = [other, drawing] if negated
        return {} unless other.empty?

        cond = statement.cond
        ways = ways_held(drawing, flags: WORD_FLAGS) do |factor|
          negated ? negation?(factor, cond) : factor.same_shape?(cond)
        end
        return {} if ways.empty?

        held = ways.first == :flag && waiting_words?(drawing) ? [:flag, @waits] : ways.first
        return {} if held.is_a?(Array) && waits

        said = AllowedValues.of(cond, negated: negated) { |name| definition(name, read_on_line: held != :test) }
        said.reject { |name, _| written.key?(name) }.transform_keys { |name| [name, @writes[name], held] }
      end

      # Keeps what the local +statement+ sets was set to, where that is a test.
      def note_definition(statement)
        return unless statement.kind == :set

        test = statement.value
        return unless test?(test)

        reads = test.walk.filter_map { |node| node.name if node.kind == :var_ref }
        return if reads.include?(statement.var)

        writes = reads.to_h { |name| [name, @writes[name]] }.merge(statement.var => @writes[statement.var] + 1)
        @definitions[statement.var] = Definition.new(test: test, statement: statement, writes: writes)
      end

      # The test the local +name+ was last set to, or nil where it can no longer say what the local
      # holds. A line of words shows what was so where the line ran (+read_on_line+), so nothing can
      # be written between the two; the variable of a local no later line reads can hold another
      # local after that. A sprite held by its test is asked as it is placed, after the pass, so
      # nothing can be written after the local at all.
      def definition(name, read_on_line:)
        kept = @definitions[name] or return

        current = kept.writes.all? do |read, count|
          read_on_line ? @writes[read] == count : last_write(read) <= position(kept.statement)
        end
        kept.test if current
      end

      # Where each statement that runs stands in the order they run, and the last of those that
      # writes each variable.
      def run_order
        @run_order ||= begin
          positions = {}.compare_by_identity
          written = {}
          in_run_order(@program.children) do |statement|
            here = positions[statement] = positions.length
            Movement.written_by(statement).each { |name| written[name] = here }
            next if statement.kind == :call && @read_at_call.key?(statement.target)

            Reach.routines_named([statement]).each { |name| routine_facts(name).written.each_key { |var| written[var] = here } }
          end
          [positions, written]
        end
      end

      # The statements of +statements+ and inside them, each where it runs: a routine where it is
      # called, a scene's where its scene is picked.
      def in_run_order(statements, &block)
        statements.each do |statement|
          next if statement.kind == :func

          yield statement
          in_run_order(run_inside(statement), &block)
        end
      end

      def run_inside(statement)
        case statement.kind
        when :if then [*statement.children, *statement.else&.children]
        when :case then statement.clauses.flat_map { |_, target| @scenes[target]&.children || [] }
        else statements_in(statement)
        end
      end

      def position(statement) = run_order.first.fetch(statement)
      def last_write(name) = run_order.last.fetch(name, -1)

      # The largest of what the lines of +tested+ can show at once: those that say nothing of a
      # variable add, those that share none are apart, and the rest are tried with each value of
      # the variable most of them name.
      def of_tested(tested)
        free, named = tested.partition { |line| line.allowed.empty? }
        free.flat_map(&:names) + sharing(named).flat_map { |group| of_sharing(group) }
      end

      # +tested+ in groups that name no variable of one another's.
      def sharing(tested)
        tested.reduce([]) do |groups, line|
          joined, apart = groups.partition { |group| group.any? { |other| other.allowed.keys.intersect?(line.allowed.keys) } }
          apart << (joined.flatten(1) << line)
        end
      end

      def of_sharing(group)
        return group.first.names if group.length == 1

        key = group.flat_map { |line| line.allowed.keys }.tally.max_by(&:last).first
        choices = choices_of(group, key)
        @choices -= choices.length
        return group.flat_map(&:names) if @choices.negative?

        heaviest(choices.map { |there| of_tested(there.map { |line| line.with(allowed: line.allowed.except(key)) }) })
      end

      # For each value +key+ can have that changes which lines of +group+ show, those lines.
      def choices_of(group, key)
        sets = group.filter_map { |line| line.allowed[key] }
        values = sets.flat_map(&:values).uniq
        choices = values.map { |value| group.select { |line| line.allowed[key]&.allows?(value) != false } }
        (choices << group.select { |line| line.allowed[key]&.allows_other? != false }).uniq
      end

      # Is every sprite under +statements+ shown by the flag of a line whose run can wait part way?
      def waiting_words?(statements)
        ran = words_ran_under(statements, WAITING_WORD_FLAGS)
        sprites_hold?(statements) { |factor| flag_of?(factor, ran, WAITING_WORD_FLAGS) }
      end

      # Does the visibility of every sprite under +statements+ hold a test the block accepts?
      def sprites_hold?(statements, &test)
        statements.all? do |statement|
          facts(statement).objects.all? { |node| (@held_by[node] ||= ShownTogether.factors(node.active)).any?(&test) }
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

      # The parts of a sprite's visibility, all of which must hold for it to show: what is
      # multiplied together (Builder#gated_by_open_conditions).
      def self.factors(node)
        return [node] unless node.kind == :binop && node.op == :*

        factors(node.lhs) + factors(node.rhs)
      end
    end
  end
end
