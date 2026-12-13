# frozen_string_literal: true

module VBlank
  module IR
    # A counted loop that reads its turn number as `i % n` and `i / n` for a number n written in
    # the program steps a column and a row beside the turn instead of dividing every turn: the
    # column goes up by one at the end of a turn and wraps at n, taking the row up by one. A game
    # that fills a grid of cells in one loop, `360.times { |i| draw i % 20, i / 20 }`, asks for
    # exactly this, and a console with no divide (the Color's SM83) pays hundreds of cycles for
    # each divide it would otherwise work out.
    #
    # A divisor that is a power of two is left to the lowerings, which shift or mask for it.
    #
    # The turn number goes from nought, so its quotient and remainder by n are the row and column
    # those counters hold. A loop that leaves out the rest of a turn with `next` is left alone,
    # since the step at the turn's end would be skipped.
    module StepsBesideTurn
      module_function

      # What a lowering needs of a loop this pass stepped: the variables holding the column and the
      # row, and the number the column wraps at.
      Stepped = Data.define(:column, :row, :size)

      # The column and row +loop+ was stepped with by #apply!, read back from the shape it was
      # given, or nil for a loop it was not applied to. The loop starts at column and row nought:
      # the statements that set them are the two before it. A loop with a column and no row (only
      # `i % n` was read) answers nil, since a lowering that keeps a place by the pair needs both.
      def stepped_by(loop)
        return unless loop.kind == :repeat && loop.index && loop.parent

        add, wrap = loop.children.last(2)
        return unless add && wrap && add.kind == :add && add.operand.kind == :int && add.operand.value == 1

        column = add.var
        prefix = "#{loop.index}_column_of_"
        return unless column.to_s.start_with?(prefix)

        size = column.to_s.delete_prefix(prefix).to_i
        return unless wraps_at?(wrap, column, size) && wrap.children.size == 2

        row = :"#{loop.index}_row_of_#{size}"
        Stepped.new(column: column, row: row, size: size) if starts_at_nought?(loop, column, row)
      end

      def wraps_at?(wrap, column, size)
        cond = wrap.kind == :if && wrap.cond
        cond && cond.kind == :binop && cond.op == :>= && cond.lhs.kind == :var_ref && cond.lhs.name == column &&
          cond.rhs.kind == :int && cond.rhs.value == size
      end

      def starts_at_nought?(loop, column, row)
        siblings = loop.parent.children
        at = siblings.index(loop)
        return false if at.nil? || at < 2

        siblings[at - 2, 2].zip([column, row]).all? do |set, name|
          set.kind == :set && set.var == name && set.value.kind == :int && set.value.value.zero?
        end
      end

      # Rewrites each `repeat` under +program+ that reads its turn number divided or taken the
      # remainder of by one written number, declaring the variables it steps with through
      # +declare+ (a block taking the variable's name).
      def apply!(program, &declare)
        program.walk.select { |node| node.kind == :repeat }.each { |loop| step_beside!(loop, &declare) }
      end

      def step_beside!(loop, &declare)
        index = loop.index
        return unless index && loop.parent && !LoopJumps.next_in?(loop)

        sizes = reads_in(loop, index).map { |read| read.rhs.value }.uniq
        return unless sizes.one?

        size = sizes.first
        column = :"#{index}_column_of_#{size}"
        row = :"#{index}_row_of_#{size}"
        quotients = replace_reads(loop, index, size, :/, row)
        remainders = replace_reads(loop, index, size, :%, column)
        [column, (row if quotients.positive?)].compact.each(&declare)
        put_steps_in(loop, size, column, (row if quotients.positive?)) if quotients.positive? || remainders.positive?
      end

      # The nodes in +loop+'s turns that divide or take the remainder of +index+ by a written number
      # from 2 up: `i % n`, `i / n`, and `(i - i % n) / n`, which is how the compiler writes the
      # quotient of a number that may be negative.
      def reads_in(loop, index)
        loop.children.flat_map { |child| child.walk.to_a }.select do |node|
          node.kind == :binop && (remainder_of?(node, index) || quotient_of?(node, index)) &&
            node.parent&.attrs&.any? { |_name, held| held.equal?(node) }
        end
      end

      # Is +size+ a written number worth stepping for? One that is a power of two is not: every
      # lowering already shifts or masks for it, which costs less than the steps do
      # (ConstantDivisor.shift_bits).
      def stepped_size?(size)
        size.kind == :int && size.value >= 2 && ConstantDivisor.shift_bits(size.value).nil?
      end

      def remainder_of?(node, index)
        node.op == :% && node.lhs.kind == :var_ref && node.lhs.name == index && stepped_size?(node.rhs)
      end

      def quotient_of?(node, index)
        return false unless node.op == :/ && stepped_size?(node.rhs)

        lhs = node.lhs
        return lhs.name == index if lhs.kind == :var_ref

        lhs.kind == :binop && lhs.op == :- && lhs.lhs.kind == :var_ref && lhs.lhs.name == index &&
          lhs.rhs.kind == :binop && remainder_of?(lhs.rhs, index) && lhs.rhs.rhs.value == node.rhs.value
      end

      # Puts a read of +name+ in place of each quotient (+op+ `/`) or remainder (`%`) read by
      # +size+, and says how many it did.
      def replace_reads(loop, index, size, op, name)
        found = reads_in(loop, index).select do |read|
          read.rhs.value == size && (op == :% ? remainder_of?(read, index) : quotient_of?(read, index))
        end
        found.each { |read| read.parent.replace_operand(read, Build.var_ref(name)) }
        found.size
      end

      # The row goes up by one as the column wraps. Where the loop's count is written in the
      # program the last turn's row is known, (count - 1) / n, and the step is made only while the
      # row is below it (`row += 1 if row < last`): the row never gets there, so the game's
      # answers are the same, and the build can prove the row stays within a byte
      # (Backends::GuardedSteps), which the Color's processor reads and steps in one load.
      def row_step(loop, size, row)
        return Build.add(row, 1) unless loop.count.kind == :int

        last = (loop.count.value - 1) / size
        Build.if_(Build.binop(:<, Build.var_ref(row), Build.int(last)), Build.add(row, 1))
      end

      def put_steps_in(loop, size, column, row)
        parent = loop.parent
        at = parent.children.index(loop)
        [Build.set(column, 0), (Build.set(row, 0) if row)].compact.each_with_index do |start, i|
          parent.children.insert(at + i, start)
          start.parent = parent
        end
        wrap = [Build.set(column, 0), (row_step(loop, size, row) if row)].compact
        stepping = [Build.add(column, 1), Build.if_(Build.binop(:>=, Build.var_ref(column), Build.int(size)), *wrap)]
        stepping.each do |statement|
          loop.children << statement
          statement.parent = loop
        end
      end
    end
  end
end
