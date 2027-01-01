# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a place of the setting up holds once a statement the console runs has run, where the
    # build knows it: `lives = level` in a routine the line calls leaves 2 where `level` holds 2,
    # in Ruby and on the console alike, so the local takes that plain value.
    #
    # The statements recorded are run over what each place is known to hold, starting from what
    # the setup locals hold plainly on that line. Arithmetic and comparisons are the
    # interpreter's (IR::Int32, IR::PureValues).
    #
    # ### What is unknown
    #
    # * A draw, a button, a clock, a List, and all that is made from one.
    # * A test of something unknown: each side runs, and a place keeps a value both sides leave.
    # * A loop with a known number of turns keeps only what its last turn leaves for certain: the
    #   places it writes are unknown as that turn starts. A loop of 0 turns writes nothing. A
    #   `stop_when`, a `break`, a `next` or an unknown number of turns leaves what it writes unknown.
    # * A routine that calls itself, and a statement with a write or a call inside that is none
    #   of these.
    #
    # Method: constant propagation, by running the statements on what is known, as abstract
    # interpretation does (Cousot and Cousot, 1977).
    module KnownWrites
      Known = Data.define(:value)

      UNKNOWN = :unknown

      # A statement or a value, copied off the tree so that a later build can run it: two that
      # were built alike are equal. +writes+ is the variable it writes, +given+ the value Ruby
      # gave that write, as a one-item Array, and +attrs+ its operands, a Step where one is a node.
      Step = Data.define(:kind, :writes, :callees, :attrs, :children, :given)

      # The place a variable keeps: +kept+ is a local of the game block, or the key of another
      # place; +part+ is :value, or :absent for the flag that says nil; +kind+ is :number, :flag,
      # or :other for a number the build does not read back.
      Slot = Data.define(:kept, :part, :kind)

      # What a variable holds: +raw+ is its number, nil where unknown, and +given+ the value Ruby
      # gave it, as a one-item Array, nil where Ruby gave none.
      Cell = Data.define(:raw, :given) do
        def self.plain(raw) = new(raw: raw, given: nil)
      end

      NOTHING = Cell.plain(nil)

      # The Step of +node+, with the values of +given+, a Hash by node. The words of a `stop` are
      # left out: they write nothing, and can hold an object's address (`#<Row:0x000...>`), which is
      # another in each build, so no two would be equal.
      def self.step(node, given)
        operand = IR::Unchanging::VARIABLE_WRITERS[node.kind]
        kept = node.kind == :stop ? node.attrs.except(:message) : node.attrs
        attrs = kept.to_h { |name, value| [name, value.is_a?(IR::Node) ? step(value, given) : value] }
        Step.new(kind: node.kind, writes: operand && node.operand_named(operand), callees: node.callees.to_a,
                 attrs: attrs, children: node.children.map { |child| step(child, given) },
                 given: given.key?(node) ? [given[node]] : nil)
      end

      # One run of statements. +routine+ answers the Steps of the routine it is given the name
      # of, or nil, and +start+ the Cell a variable holds before the first statement.
      class Run
        include IR::PureValues

        # The variables written so far, each with its Cell.
        attr_reader :cells

        def initialize(routine:, start:)
          @routine = routine
          @start = start
          @cells = {}
          @calling = Set.new
        end

        def cell(name) = @cells.fetch(name) { @start.call(name) }

        def run(steps) = steps.each { |step| run_one(step) }

        # Every variable +step+ can write, the routines it calls included.
        def written_by(step, found = Set.new, reached = Set.new)
          found << step.writes if step.writes
          step.callees.each do |name|
            @routine.call(name)&.each { |inner| written_by(inner, found, reached) } if reached.add?(name)
          end
          lines_in(step).each { |inner| written_by(inner, found, reached) }
          found
        end

        private

        def run_one(step)
          return run_call(step) if step.kind == :call

          case step.kind
          when :if then run_branch(step)
          # A `repeat` writes its own number, which is why it is asked before the writes.
          when :repeat then run_repeat(step)
          else step.writes ? @cells[step.writes] = written_cell(step) : forget(step)
          end
        end

        def forget(step) = written_by(step).each { |name| @cells[name] = NOTHING }

        def run_call(step)
          step.callees.each do |name|
            body = @routine.call(name)
            next forget(step) unless body && @calling.add?(name)

            run(body)
            @calling.delete(name)
          end
        end

        def written_cell(step)
          case step.kind
          when :set
            value = step.attrs[:value]
            # A copy of one place to another keeps what Ruby gave the first.
            cell = value.is_a?(Step) && value.kind == :var_ref ? cell(value.attrs[:name]) : Cell.plain(number(value))
            step.given ? cell.with(given: step.given) : cell
          when :add, :sub
            was = cell(step.writes).raw
            by = number(step.attrs[:operand])
            Cell.plain(was && by && eval_binop(step.kind == :add ? :+ : :-, was, by))
          else NOTHING
          end
        end

        # The number the value +value+ works out to, or nil where it is not known.
        def number(value)
          case value
          when Integer then IR::Int32.wrap(value)
          when Symbol then cell(value).raw
          when Step then worked_out(value)
          end
        end

        def worked_out(step)
          return IR::Int32.wrap(step.attrs[:value]) if step.kind == :int
          return cell(step.attrs[:name]).raw if step.kind == :var_ref

          operands = step.attrs.values_at(*operand_names(step.kind)).map { |each| number(each) }
          return if operands.empty? || operands.include?(nil)

          case step.kind
          when :neg then IR::Int32.neg(*operands)
          when :bit_not then IR::Int32.bit_not(*operands)
          when :absolute then operands.first.negative? ? IR::Int32.neg(*operands) : operands.first
          when :clamped then clamp_value(*operands)
          when :binop then eval_binop(step.attrs[:op], *operands)
          when :mul_fix then IR::Int32.mul_fix(*operands, step.attrs[:fraction_bits])
          when :div_fix then IR::Int32.div_fix(*operands, step.attrs[:fraction_bits])
          when :shift_right then IR::Int32.shift_right(*operands, step.attrs[:bits])
          end
        end

        # The operands of a value of +kind+ that is worked out from them alone, none for another.
        def operand_names(kind)
          case kind
          when :neg, :bit_not, :absolute, :shift_right then %i[operand]
          when :clamped then %i[operand min max]
          when :binop, :mul_fix, :div_fix then %i[lhs rhs]
          else []
          end
        end

        def run_branch(step)
          other = step.attrs[:else]&.children || []
          test = number(step.attrs[:cond])
          return run(test.zero? ? other : step.children) if test

          before = @cells.dup
          run(step.children)
          first, @cells = @cells, before.dup
          run(other)
          second = @cells
          @cells = (first.keys | second.keys).to_h do |name|
            left, right = [first, second].map { |side| side.fetch(name) { @start.call(name) } }
            [name, left.eql?(right) ? left : NOTHING]
          end
        end

        def run_repeat(step)
          count = number(step.attrs[:count])
          stop = step.attrs[:stop_when]
          # Zero is a loop with no `stop_when`.
          ends_early = !(stop.kind == :int && stop.attrs[:value].zero?) || jumps?(step)
          return forget(step) unless count && !ends_early
          return unless count.positive?

          forget(step)
          run(step.children)
          @cells[step.attrs[:index]] = NOTHING
        end

        # A test's other side is among its operands, not its children.
        def jumps?(step) = IR::LoopJumps::KINDS.include?(step.kind) || lines_in(step).any? { |each| jumps?(each) }

        def lines_in(step) = [*step.children, *step.attrs.values.grep(Step)]
      end

      # What the local +slots+ names is left with after +run+: nil where nothing wrote it, Known,
      # or UNKNOWN. +slots+ is its variables, each [name, Slot].
      def self.value_left(run, slots)
        return unless slots.any? { |name, _| run.cells.key?(name) }

        absent = slots.find { |_, slot| slot.part == :absent }&.first
        if absent
          flag = run.cell(absent).raw
          return UNKNOWN unless flag
          return Known.new(nil) unless flag.zero?
        end
        name, slot = slots.find { |_, each| each.part == :value }
        name ? value_of(run.cell(name), slot.kind) : UNKNOWN
      end

      def self.value_of(cell, kind)
        return Known.new(cell.given.first) if cell.given
        return UNKNOWN unless cell.raw

        case kind
        when :number then Known.new(cell.raw)
        when :flag then [0, 1].include?(cell.raw) ? Known.new(cell.raw == 1) : UNKNOWN
        else UNKNOWN
        end
      end

      # The Cell a variable that keeps +slot+ holds, where its local holds +held+.
      def self.start_of(slot, held)
        return NOTHING unless SetupWrites.plain?(held)
        return Cell.plain(held.nil? ? 1 : 0) if slot.part == :absent

        raw =
          case slot.kind
          when :number then held if held.is_a?(Integer)
          when :flag then held == true ? 1 : 0 if [true, false].include?(held)
          end
        Cell.new(raw: raw && IR::Int32.wrap(raw), given: [held])
      end
    end
  end
end
