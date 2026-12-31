# frozen_string_literal: true

require "set"

module VBlank
  module RubyCompiler
    # Which routines of the finished program can write a name, a variable or an Array, and which
    # lines call each.
    #
    # Method: a summary of what each routine writes, as RPython's WriteAnalyzer keeps
    # (docs/research/ruby-compiler-prior-art.md, 7).
    class NameWrites
      # +unbuilt_calls+ are the lines that will call a routine and do not yet (a `call` of a
      # Symbol whose dispatch the build makes later), by the routine's name. The program is read
      # once, so an object of this is made where the program it is asked about is built.
      def initialize(program, unbuilt_calls = {})
        @routines = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        @callers = {}
        program.walk.each { |node| node.callees.each { |name| (@callers[name] ||= []) << node } }
        # A routine no line calls runs when the console says so: a timer's.
        @handlers = @routines.keys.reject { |name| @callers.key?(name) }
        @unbuilt_calls = unbuilt_calls
      end

      # The lines that call the routine +name+.
      def callers_of(name) = [*@callers[name], *@unbuilt_calls[name]]

      # Can running +statement+ write one of +names+, in itself or in a routine it calls?
      def can_write?(statement, names, followed = Set.new)
        statement.walk.any? do |node|
          writes_one_of?(node, names) ||
            (node.respond_to?(:callees) && node.callees.any? { |callee| routine_can_write?(callee, names, followed) })
        end
      end

      # Can a routine that no line calls write one of +names+, at any moment?
      def handler_can_write?(names) = @handlers.any? { |name| routine_can_write?(name, names, Set.new) }

      # Does +node+ itself write one of +names+, variables and Arrays alike?
      private def writes_one_of?(node, names)
        written = [node.own_variables_written, node.own_lists_written, node.own_lists_resized]
        names.any? { |name| written.any? { |found| found.include?(name) } }
      end

      private def routine_can_write?(name, names, followed)
        routine = @routines[name]
        !routine.nil? && !followed.add?(name).nil? && can_write?(routine, names, followed)
      end
    end

    # Whether the tests of the game's own let one name through to a line: `unless t == :none` around
    # it, or `return if t == :none` above it, keeps :none out. The lines are walked backwards from
    # the line, and on from each line that calls the routine the line is in, so a test round every
    # call counts too. Each test is worked out with the name's number in place of the value the line
    # reads and every other value not known.
    #
    # A test is proof only while the value it asked about is the one the line reads: once a line
    # between them can set it, the name is let through, unless that line sets one name for sure.
    # A jump is proof only where it always runs once its test holds. In every doubt the name is
    # let through, as a warning too many is better than a game that stops without one.
    class GameTestsOnWay
      include IR::PureValues

      COMPARISONS = %i[== != < > <= >=].freeze
      JUMPS = %i[break_repeat next_repeat stop].freeze
      LOOPS = %i[loop repeat].freeze

      # The values that are a copy of a value kept elsewhere, which a test can be asked of.
      COPIED = %i[var_ref list_get table_get].freeze

      # +writes+ is the program's NameWrites, +variable+ what the line reads its name from and
      # +number+ the name's number.
      def initialize(writes, variable, number)
        @writes = writes
        @value = IR::Build.var_ref(variable)
        @number = number
        @tests_above = [] # each test the line is under, with whether it must hold for the line to run
        @set_nearer = [] # the variables each node of the lines nearer the line writes
      end

      # Without +through_calls+ only the tests of the routine the line is in count.
      def let_through?(line, through_calls: true)
        return true if @writes.handler_can_write?(names_read)

        walk_back(line, through_calls ? [] : nil)
      end

      def initialize_copy(source)
        super
        @tests_above = @tests_above.dup
        @set_nearer = @set_nearer.dup
      end

      protected

      # +followed+ are the routines the walk has come out of, or nil where it stays in one.
      def walk_back(line, followed)
        statement = line
        while (parent = statement.parent)
          return true if parent.kind == :func && !followed

          statements_before(parent, statement).reverse_each do |earlier|
            answer = settled_by(earlier)
            return answer unless answer.nil?
          end
          return through_calls?(parent, followed) if parent.kind == :func

          return false if test_keeps_out?(parent, statement)
          # A loop's next round runs what is below the line before it comes to the line again.
          return true if LOOPS.include?(parent.kind) && parent.children.any? { |child| @writes.can_write?(child, names_read) }

          statement = parent
        end
        true
      end

      private

      # Does any line that calls +routine+ let the name through? A call that comes back round to a
      # routine already walked out of adds nothing: the other lines that call it tell.
      def through_calls?(routine, followed)
        return false if followed.include?(routine.name)

        calls = @writes.callers_of(routine.name)
        calls.empty? || calls.any? { |call| dup.walk_back(call, [*followed, routine.name]) }
      end

      # The statements of +parent+ above +statement+, and none for an `else`, which is beside them.
      def statements_before(parent, statement)
        return [] if parent.kind == :if && statement.equal?(parent.else)

        parent.children.take_while { |each| !each.equal?(statement) }
      end

      # The variables and Arrays the value is read from.
      def names_read = @value.walk.filter_map { |node| node.name if node.kind == :var_ref || node.kind == :list_get }

      # True where +earlier+ lets the name through whatever is above it, false where it keeps the
      # name out, and nil where what is above it decides.
      def settled_by(earlier)
        return follow_set(earlier) if sets_value?(earlier)

        left = numbers_left_by(earlier)
        return left.include?(@number) if left
        return true if @writes.can_write?(earlier, names_read)
        return false if leaves_first?(earlier)

        earlier.walk.each { |node| @set_nearer << node.own_variables_written }
        nil
      end

      def sets_value?(statement) = @value.kind == :var_ref && statement.kind == :set && statement.var == @value.name

      # The numbers the value can be after +branch+, where each of its two sides always sets one
      # of its own, as a ternary does; nil where that is not sure.
      def numbers_left_by(branch)
        return unless @value.kind == :var_ref && branch.kind == :if && branch.else

        sides = [branch.children, branch.else.children].map { |side| numbers_left_on(side) }
        sides.flatten(1) if sides.all?
      end

      def numbers_left_on(side)
        last = side.reverse_each.find { |statement| @writes.can_write?(statement, names_read) }
        return unless last

        sets_value?(last) && last.value.kind == :int ? [last.value.value] : numbers_left_by(last)
      end

      # The value is set by +statement+, which always runs: to one name, so that name alone comes
      # through, or to a copy of another value, which the tests above are then asked about.
      def follow_set(statement)
        return statement.value.value == @number if statement.value.kind == :int
        return true unless COPIED.include?(statement.value.kind)

        @value = statement.value
        true if @writes.handler_can_write?(names_read)
      end

      # Is +parent+ a test or a loop's condition that does not hold as it must, for the name, to
      # run +statement+?
      def test_keeps_out?(parent, statement)
        test, must_hold =
          case parent.kind
          when :if then [parent.cond, !statement.equal?(parent.else)]
          when :repeat then [parent.stop_when, false]
          end
        return false unless test

        @tests_above << [test, must_hold]
        contradicted?(test, must_hold, {})
      end

      def contradicted?(test, must_hold, flags)
        answer = worked_out(test, flags)
        !answer.nil? && answer.zero? == must_hold
      end

      # Does +earlier+ keep the line from running for the name: a test that always leaves where
      # it holds for the name, or that sets a flag a test the line is under then asks, as a
      # `return` does?
      def leaves_first?(earlier)
        return false unless earlier.kind == :if

        flags = {}
        jumps?(earlier, flags) || @tests_above.any? { |test, must_hold| contradicted?(test, must_hold, flags) }
      end

      # Does the side of +branch+ that runs for the name always jump? +flags+ gets the numbers
      # that side always sets.
      def jumps?(branch, flags)
        answer = worked_out(branch.cond, {})
        return false if answer.nil?

        side = answer.zero? ? branch.else&.children.to_a : branch.children
        side.any? do |child|
          if child.kind == :set && child.value.kind == :int && !set_nearer?(child.var)
            flags[child.var] = child.value.value
          end
          JUMPS.include?(child.kind) || (child.kind == :if && jumps?(child, flags))
        end
      end

      def set_nearer?(variable) = @set_nearer.any? { |written| written.include?(variable) }

      # What +value+ is when the line's value is the name, or nil where that is not known.
      def worked_out(value, flags)
        return @number if value.kind == @value.kind && value.to_h == @value.to_h

        case value.kind
        when :int then value.value
        when :var_ref then flags[value.name]
        when :binop then joined(value.op, worked_out(value.lhs, flags), worked_out(value.rhs, flags))
        end
      end

      def joined(op, left, right)
        case op
        when *COMPARISONS then left && right && eval_binop(op, left, right)
        when :and then joined_and(left, right)
        when :or then joined_or(left, right)
        end
      end

      def joined_and(left, right)
        return 0 if left&.zero? || right&.zero?

        1 if left && right
      end

      def joined_or(left, right)
        return 1 if left&.nonzero? || right&.nonzero?

        0 if left && right
      end
    end
  end
end
