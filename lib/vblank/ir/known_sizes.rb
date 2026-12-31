# frozen_string_literal: true

module VBlank
  module IR
    # A check the game's own lines have already answered, left out of a finished tree.
    #
    # A line that adds to an Array checks first that the Array is not full, and a line that reads its last item checks
    # that it is not empty. Both are a test of one number, the Array's size, followed by a stop. Where the lines before the
    # check set that number, or tested it, the check cannot fail: an Array made empty and pushed three times has a size
    # of 3, and one whose size was tested a few lines up is not empty. This follows each routine's lines from the top,
    # keeping what is known of each variable and each list cell (a list at a place written out) that the lines wrote or
    # tested, and takes out an `if test then stop` whose test it knows is false.
    #
    # ### What is known, and for how long
    #
    # Each variable or cell holds a range of numbers, or nothing is known of it. A set gives a variable the range of what
    # it was given; a test that stops the game gives the lines after it the range the test leaves; a test that does not
    # stop gives each side its own range, and the lines after both know the range that covers the two. A routine's lines
    # start knowing nothing, since it may be called from anywhere.
    #
    # What a line may write is read from its kind. A kind not listed here (a call, a wait, a verb with effects of its own)
    # is taken to write anything, and everything known is forgotten after it. A loop forgets what its block writes before
    # the block, since the block's second turn follows its first, and again after it. A variable or list that something
    # outside the main flow names (a timer's handler) is never known at all, and neither is a variable that holds a fraction.
    #
    # Ranges stay inside 32 bits, and a sum that does not is not known, so no answer here rests on a number wrapping round.
    module KnownSizes
      LOW = -(2**31)
      HIGH = (2**31) - 1

      # The statements that change a list, by its `name`, and nothing else.
      LIST_WRITERS = %i[list_set list_push list_drop list_new list_fill].freeze

      # What a pass over one program holds: the names nothing may be known of, and the answer to whether a variable holds a
      # fraction (whose scale this does not know).
      # +prove+ is asked, with the test as a block, before a check is left out: it answers the block's answer, or false.
      # +prove_floors+ is asked the same way before a rounded-down divide is written as a plain one, or is nil for none.
      # +variable_slots+ and +list_slots+ are the variables and lists that keep only what fits
      # their slot, by name, each with the first and last number it holds. A number given to one
      # that does not fit is not what a read finds.
      Context = Data.define(:outside, :fraction_var, :prove, :narrow_lists, :prove_floors, :run_ranges,
                            :prove_run, :variable_slots, :list_slots)

      # What a statement writes: variables and lists, by name.
      Effects = Data.define(:variables, :lists)

      NO_EFFECTS = Effects.new(variables: [].freeze, lists: [].freeze)

      # The ranges known now: of variables by name, and of cells by the list's name and the place.
      class Known
        attr_reader :variables, :cells

        def initialize(variables = {}, cells = {})
          @variables = variables
          @cells = cells
        end

        def initialize_copy(other)
          super
          @variables = other.variables.dup
          @cells = other.cells.dup
        end

        # Take on what +other+ knows, and nothing else.
        def assign(other)
          @variables = other.variables
          @cells = other.cells
        end

        # What is known after a line that wrote +effects+, or may have written anything where that is nil.
        def forget(effects)
          if effects.nil?
            @variables = {}
            @cells = {}
          else
            effects.variables.each { |name| @variables.delete(name) }
            @cells = @cells.reject { |(list, _), _| effects.lists.include?(list) }
          end
        end

        # What both this and +other+ know: each range widened to cover the two.
        def join(other)
          joined = Known.new
          @variables.each { |name, range| joined.variables[name] = KnownSizes.cover(range, other.variables.fetch(name)) if other.variables.key?(name) }
          @cells.each { |key, range| joined.cells[key] = KnownSizes.cover(range, other.cells.fetch(key)) if other.cells.key?(key) }
          joined
        end
      end

      module_function

      # Leave out each checked `if ... stop` of +program+ that cannot fail, and answer how many. +outside+ is the names
      # outside the main flow (UnneededCopies.names_outside_main_flow), or nil where there is no telling, which leaves all.
      # +fraction_var+ answers whether a variable holds a fraction. +kept_widths+ ({name => width})
      # is the variables kept narrow and +unsigned_half_lists+ the lists of
      # `width: :unsigned_half`: each is cut to its slot by statements written after this pass.
      # +prove+ is asked for each check, with the proof that it cannot fail as a block, and gives the block's answer where the caller allows the shortcut.
      #
      # The same ranges also let a divide that Ruby rounds down, which a game writes as the number
      # less its remainder, divided exactly (`(n - n % d) / d`), be written as the plain divide
      # where +prove_floors+ allows it: a number of 0 or more and a divisor above 0 round the same
      # way down and toward zero, and the plain divide is one instruction fewer than the remainder
      # and the subtraction. The number may be a variable or a
      # sum, where the ranges of the whole run (+run_ranges+) show that it is 0 or more and the same
      # at both reads.
      #
      # +run_ranges+, where given, is a block that answers the NumberRanges of the program (the range
      # each variable stays in through the whole run), made at most once. A game's own check of two
      # ends in order, which stops the game where they are not, is left out where those ranges rule
      # its test out, such as a ceiling that only ever holds numbers from the floor up.
      def drop!(program, outside, fraction_var:, prove:, prove_floors: nil, run_ranges: nil, prove_run: nil,
                kept_widths: {}, unsigned_half_lists: [])
        return 0 if outside.nil?

        # A list of bytes or halves keeps the low bits of what is put in it, so what a line put in
        # one is not what a read finds.
        narrow = program.walk.select { |node| node.kind == :list_new && ![nil, :word].include?(node.width) }.map(&:name)
        variable_slots = kept_widths.to_h { |name, width| [name, [KeptWidths.lowest(width), KeptWidths.highest(width)]] }
        list_slots = unsigned_half_lists.to_h { |name| [name, [0, 0xFFFF]] }
        context = Context.new(outside: outside, fraction_var: fraction_var, prove: prove, narrow_lists: narrow,
                              prove_floors: prove_floors, run_ranges: run_ranges && Memo.new(run_ranges),
                              prove_run: prove_run, variable_slots: variable_slots, list_slots: list_slots)
        program.children.dup.sum do |routine|
          %i[func loop].include?(routine.kind) ? Pass.new(context).run(routine.children) : 0
        end
      end

      # A block's answer, worked out the first time it is asked for.
      class Memo
        def initialize(block) = @block = block

        def call = @answer ||= @block.call
      end

      def cover(one, other) = [[one.first, other.first].min, [one.last, other.last].max]

      # Follows the lines of one routine.
      class Pass
        COMPARISONS = %i[< <= > >= == !=].freeze

        def initialize(context)
          @context = context
          @dropped = 0
        end

        # Follows +statements+ from a start that knows nothing, and answers how many checks it left out.
        def run(statements)
          lines(statements, Known.new)
          @dropped
        end

        private

        # The lines in order, with +known+ changing as each runs. Answers :stops where the game stops in them.
        def lines(statements, known)
          statements.dup.each do |statement|
            return :stops if line(statement, known) == :stops
          end
          :goes_on
        end

        def line(statement, known)
          write_plain_divides(statement, known, except: repeat_test_names(statement)) if @context.prove_floors
          case statement.kind
          when :set then set_line(statement, known)
          when :list_set then list_set_line(statement, known)
          when :list_push then list_push_line(statement, known)
          when :if then if_line(statement, known)
          when :repeat then repeat_line(statement, known)
          when :stop then return :stops
          else other_line(statement, known)
          end
          :goes_on
        end

        # The operands of +statement+ (not the lines it holds), each divide in them that rounds down written plain where the
        # numbers known before the line allow it.
        def write_plain_divides(statement, known, except: [])
          statement.attrs.each do |name, operand|
            next unless operand.is_a?(Node) && operand.value? && !except.include?(name)

            plain = plain_divides(operand, known)
            statement.set_operand(name, plain) unless plain.equal?(operand)
          end
        end

        # A repeat's count is worked out once, before the first round. Its stop test is worked out again before every
        # round, so it is written plain in #repeat_line, from what is known after the block's writes are forgotten.
        def repeat_test_names(statement) = statement.kind == :repeat ? %i[stop_when] : []

        # +node+ with each divide inside it that rounds down, `(n - n % d) / d`, written `n / d` where n is 0 or more and d a
        # number above 0 written in the program.
        def plain_divides(node, known)
          return node unless node.kind == :binop

          lhs = plain_divides(node.lhs, known)
          rhs = plain_divides(node.rhs, known)
          node.set_operand(:lhs, lhs) unless lhs.equal?(node.lhs)
          node.set_operand(:rhs, rhs) unless rhs.equal?(node.rhs)
          number = floored_number(node) or return node
          return node unless @context.prove_floors.call { whole_number_of_0_or_more?(number, known) || never_negative_same_twice_in_run?(number) }

          Build.binop(:/, number, node.rhs)
        end

        # n of `(n - n % d) / d` where d is a number above 0 written in the program, or nil for any other node.
        def floored_number(node)
          return nil unless node.op == :/ && node.rhs.kind == :int && node.rhs.value.positive?

          taken = node.lhs
          return nil unless taken.kind == :binop && taken.op == :- && taken.rhs.kind == :binop && taken.rhs.op == :%

          remainder = taken.rhs
          same = taken.lhs.same_shape?(remainder.lhs)
          same && remainder.rhs.kind == :int && remainder.rhs.value == node.rhs.value ? taken.lhs : nil
        end

        def whole_number_of_0_or_more?(number, known)
          return false unless number.kind == :var_ref
          return false if @context.fraction_var.call(number.name) || !tracked?(number.name)

          range = known.variables[number.name]
          !range.nil? && range.first >= 0
        end

        # Is +number+, a variable or a sum, 0 or more through the whole run, and the same each time
        # it is read? The lines before it often show nothing: a turn number times 3, a count kept to
        # its low bits, a variable another routine writes.
        def never_negative_same_twice_in_run?(number) = !@context.run_ranges.nil? && @context.run_ranges.call.never_negative_and_same_twice?(number)

        def set_line(statement, known)
          name = statement.var
          range = range_of(statement.value, known)
          known.forget(Effects.new(variables: [name], lists: []))
          return unless tracked?(name) && !@context.fraction_var.call(name)

          known.variables[name] = range if range && fits?(range, @context.variable_slots[name])
        end

        # Does a slot holding +slot+'s numbers, nil for a whole word, keep every number of +range+?
        def fits?(range, slot) = slot.nil? || (range.first >= slot.first && range.last <= slot.last)

        def list_set_line(statement, known)
          list = statement.name
          return unless tracked?(list)

          place = statement.index
          if place.kind == :int
            known.cells.delete([list, place.value])
            range = range_of(statement.value, known) unless @context.narrow_lists.include?(list)
            known.cells[[list, place.value]] = range if range && fits?(range, @context.list_slots[list])
          else
            reach = range_of(place, known)
            known.cells.reject! { |(name, at), _| name == list && (at.is_a?(Integer) && (reach.nil? || at.between?(*reach))) }
          end
        end

        # An item put at the end: the list is one longer than it was, where the lines before knew its length.
        def list_push_line(statement, known)
          list = statement.name
          before = known.cells[[list, :len]]
          known.forget(Effects.new(variables: [], lists: [list]))
          return unless tracked?(list) && before

          longer = [before.first + 1, before.last + 1]
          known.cells[[list, :len]] = longer if longer.last <= HIGH
        end

        def if_line(statement, known)
          cond = statement.cond
          if guard?(statement) || (@context.run_ranges && lone_stop?(statement))
            return drop_guard(statement) if @context.prove.call { truth_of(cond, known) == false } || always_false_in_run?(cond)

            refine(known, cond, false)
            return
          end

          then_known = known.dup
          refine(then_known, cond, true)
          then_end = lines(statement.children, then_known)
          other_known = known.dup
          refine(other_known, cond, false)
          other_end = statement.else ? lines(statement.else.children, other_known) : :goes_on
          known.assign(joined(then_known, then_end, other_known, other_end))
        end

        # A test with no other side, whose one line is a stop for a number the game works out.
        def guard?(statement)
          statement.else.nil? && statement.children.one? && statement.children.first.kind == :stop && statement.children.first.checked
        end

        # A test with no other side whose one line is a stop of any kind: a divide's check of its
        # divisor, the game's own check of two ends in order. It is left out where the lines before
        # it, or the ranges of the whole run, show that it cannot fail.
        def lone_stop?(statement)
          statement.else.nil? && statement.children.one? && statement.children.first.kind == :stop
        end

        # Is the comparison +cond+ false whatever each variable holds, given the range each stays
        # in through the whole run? Only a plain comparison of two numbers. A fraction's range is
        # of the number it is kept as, and the two sides of a comparison are kept at one scale.
        # A button test is no comparison.
        def always_false_in_run?(cond)
          return false unless @context.run_ranges && @context.prove_run
          return false unless cond.kind == :binop && COMPARISONS.include?(cond.op)
          @context.prove_run.call do
            ranges = @context.run_ranges.call
            sides = [cond.lhs, cond.rhs].map { |side| ranges.range_of_value(side)&.then { |range| [range.begin, range.end] } }
            compared(cond.op, *sides) == false
          end ? true : false
        end

        def drop_guard(statement)
          statement.parent.children.delete(statement)
          @dropped += 1
        end

        def joined(then_known, then_end, other_known, other_end)
          return other_known if then_end == :stops
          return then_known if other_end == :stops

          then_known.join(other_known)
        end

        # A loop's block runs again after it ends, so what it writes is not known inside it either.
        def repeat_line(statement, known)
          effects = effects_of(statement.children)
          known.forget(effects && Effects.new(variables: [*effects.variables, statement.index], lists: effects.lists))
          write_plain_divides(statement, known, except: %i[count]) if @context.prove_floors
          inside = known.dup
          note_turn_range(statement, inside, effects)
          lines(statement.children, inside)
        end

        # Inside a counted loop of a count written in the program, whose lines never write the turn
        # number, the turn number is from 0 up to the count less one.
        def note_turn_range(statement, known, effects)
          count = statement.count
          index = statement.index
          return unless effects && count.kind == :int && count.value.positive? && !effects.variables.include?(index)
          return if !tracked?(index) || @context.fraction_var.call(index)

          known.variables[index] = [0, count.value - 1]
        end

        # A line this does not follow: what it may write is forgotten, and the lines it holds are followed as routines of
        # their own, since nothing is known where they start.
        def other_line(statement, known)
          lines(statement.children, Known.new) unless statement.children.empty?
          lines(statement.else.children, Known.new) if statement.branching? && statement.else
          known.forget(effects_of([statement], descend: false))
        end

        # What +statements+ write, taken together, or nil where one may write anything. +descend+ is whether to read
        # the lines they hold too.
        def effects_of(statements, descend: true)
          variables = []
          lists = []
          statements.each do |statement|
            nodes = descend ? statement.each.to_a : [statement]
            nodes.each do |node|
              written = writes_of(node)
              return nil if written.nil?

              variables.concat(written.variables)
              lists.concat(written.lists)
            end
          end
          Effects.new(variables: variables, lists: lists)
        end

        # What +node+ itself writes, as Effects, or nil where it may write anything.
        def writes_of(node)
          kind = node.kind
          return NO_EFFECTS if kind == :if || kind == :stop || node.value? || Unchanging::ONLY_DRAWING.include?(kind) || Unchanging::LOOP_JUMPS.include?(kind)
          return Effects.new(variables: [node.operand_named(Unchanging::VARIABLE_WRITERS.fetch(kind))], lists: []) if Unchanging::VARIABLE_WRITERS.key?(kind)
          return Effects.new(variables: [], lists: [node.name]) if LIST_WRITERS.include?(kind)

          nil
        end

        def tracked?(name) = !@context.outside.include?(name)

        # --- what is known of a number ---

        # The range of numbers +node+ may hold, or nil where it is not known.
        def range_of(node, known)
          case node.kind
          when :int then [node.value, node.value]
          when :var_ref then known.variables[node.name]
          when :list_get then node.index.kind == :int ? known.cells[[node.name, node.index.value]] : nil
          when :list_len then known.cells[[node.name, :len]]
          when :binop then sum_range(node, known)
          end
        end

        def sum_range(node, known)
          return nil unless %i[+ -].include?(node.op)

          lhs = range_of(node.lhs, known) or return nil
          rhs = range_of(node.rhs, known) or return nil
          range = node.op == :+ ? [lhs.first + rhs.first, lhs.last + rhs.last] : [lhs.first - rhs.last, lhs.last - rhs.first]
          range.all? { |end_of| end_of.between?(LOW, HIGH) } ? range : nil
        end

        # Is the test +cond+ true or false whatever the numbers in their ranges are? Nil where it is not known.
        def truth_of(cond, known)
          return nil unless cond.kind == :binop

          case cond.op
          when :and then and_truth(truth_of(cond.lhs, known), truth_of(cond.rhs, known))
          when :or then or_truth(truth_of(cond.lhs, known), truth_of(cond.rhs, known))
          when *COMPARISONS then compared(cond.op, range_of(cond.lhs, known), range_of(cond.rhs, known))
          end
        end

        def and_truth(one, other) = one == false || other == false ? false : (one && other ? true : nil)
        def or_truth(one, other) = one == true || other == true ? true : (one == false && other == false ? false : nil)

        def compared(op, lhs, rhs)
          return nil if lhs.nil? || rhs.nil?

          case op
          when :< then below(lhs, rhs, strictly: true)
          when :<= then below(lhs, rhs, strictly: false)
          when :> then below(rhs, lhs, strictly: true)
          when :>= then below(rhs, lhs, strictly: false)
          when :== then equal_ranges(lhs, rhs)
          when :!= then equal_ranges(lhs, rhs).then { |same| same.nil? ? nil : !same }
          end
        end

        def below(small, big, strictly:)
          return true if strictly ? small.last < big.first : small.last <= big.first
          return false if strictly ? small.first >= big.last : small.first > big.last

          nil
        end

        def equal_ranges(lhs, rhs)
          return true if lhs.first == lhs.last && lhs == rhs
          return false if lhs.last < rhs.first || rhs.last < lhs.first

          nil
        end

        # Narrows what is known after the test +cond+ came out +truth+.
        def refine(known, cond, truth)
          return unless cond.kind == :binop

          case cond.op
          when :and then (refine(known, cond.lhs, true) && refine(known, cond.rhs, true)) if truth
          when :or then (refine(known, cond.lhs, false) && refine(known, cond.rhs, false)) unless truth
          when *COMPARISONS then refine_comparison(known, cond, truth)
          end
        end

        def refine_comparison(known, cond, truth)
          held = reference_of(cond.lhs) or return
          against = range_of(cond.rhs, known) or return
          allowed = allowed_range(cond.op, truth, against) or return
          current = known_range(known, held) || [LOW, HIGH]
          narrowed = [[current.first, allowed.first].max, [current.last, allowed.last].min]
          return if narrowed.first > narrowed.last

          store_range(known, held, narrowed)
        end

        # What a number compared with +against+ must lie in for the comparison to come out +truth+, or nil.
        def allowed_range(op, truth, against)
          op = { :< => :>=, :<= => :>, :> => :<=, :>= => :<, :== => :!=, :!= => :== }.fetch(op) unless truth
          case op
          when :< then [LOW, against.last - 1]
          when :<= then [LOW, against.last]
          when :> then [against.first + 1, HIGH]
          when :>= then [against.first, HIGH]
          when :== then against
          end
        end

        # The variable or cell +node+ reads that may be known, as [:variable, name] or [:cell, list, place], or nil.
        def reference_of(node)
          if node.kind == :var_ref
            tracked?(node.name) && !@context.fraction_var.call(node.name) ? [:variable, node.name] : nil
          elsif node.kind == :list_get && node.index.kind == :int
            tracked?(node.name) ? [:cell, node.name, node.index.value] : nil
          elsif node.kind == :list_len
            tracked?(node.name) ? [:cell, node.name, :len] : nil
          end
        end

        def known_range(known, held) = held.first == :variable ? known.variables[held[1]] : known.cells[[held[1], held[2]]]

        def store_range(known, held, range)
          held.first == :variable ? known.variables[held[1]] = range : known.cells[[held[1], held[2]]] = range
        end
      end
    end
  end
end
