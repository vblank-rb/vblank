# frozen_string_literal: true

module VBlank
  module IR
    # Does a routine set a variable before it reads it, and before it ends, whichever way a run
    # goes through it? The standard name is definite assignment analysis.
    #
    # RoutineFlows and HandedOverSlots ask a question much like it, and take every test to go both
    # ways. This one follows flags as well, which the standard method does not do: that part is our
    # own.
    #
    # A method's `return` is built as a flag: the flag is set to 1 where the game returns, and each
    # line after it is guarded by a test that the flag is still 0. A plain reading of the tests
    # would find a way past all of them that sets nothing, which no run can take. So each way
    # through keeps the numbers its flags hold, and a test of a flag goes only the way that number
    # sends it. Each flag that holds one of two numbers doubles the ways, so a routine with too
    # many of them is not followed to its end, and the answer is no.
    class DefiniteAssignment
      include PureValues

      MOST_PATHS_FOLLOWED = 64

      # One way to have reached a line: the flags whose numbers are known, and whether the variable
      # has been set.
      Path = Data.define(:known, :assigned)

      # +flags+ are the variables whose number a call can not change. Only those that an `if`'s
      # test reads can send a way through anywhere.
      def initialize(routine, flags:)
        @routine = routine
        @flags = flags & names_tested_in(routine)
      end

      def set_before_read?(variable)
        @variable = variable
        catch(:refused) { walk(@routine.children, Set[Path.new(known: {}, assigned: false)]).all?(&:assigned) } || false
      end

      private

      def names_tested_in(routine)
        routine.walk.select { |node| node.kind == :if }
               .flat_map { |node| node.cond.walk.select { |inner| inner.kind == :var_ref }.map(&:name) }.to_set
      end

      def walk(lines, paths) = lines.reduce(paths) { |reached, line| step(line, reached) }

      def step(line, paths)
        reached = case line.kind
                  when :set
                    refuse_unassigned_read!(line.value, paths)
                    paths.to_set { |path| after_set(line, path) }
                  when :if then branch(line, paths)
                  else after_unfollowed_line(line, paths)
                  end
        throw :refused if reached.size > MOST_PATHS_FOLLOWED

        reached
      end

      # A way through that has set the variable can do nothing to change the answer, so what its
      # flags hold is forgotten and all such ways are one.
      def after_set(line, path)
        return Path.new(known: {}, assigned: true) if path.assigned || line.var == @variable

        flag_set = line.value.kind == :int && @flags.include?(line.var)
        known = flag_set ? path.known.merge(line.var => line.value.value) : path.known.except(line.var)
        Path.new(known: known, assigned: false)
      end

      def branch(line, paths)
        refuse_unassigned_read!(line.cond, paths)
        into = Set.new
        past = Set.new
        paths.each do |path|
          number = number_on(line.cond, path.known)
          into << path unless number == 0
          past << path if number.nil? || number == 0
        end
        past = walk(line.else.children, past) if line.else
        walk(line.children, into) | past
      end

      # A line of any other kind is not followed: it reads all that it names. The lines it holds can
      # run or not, and any number of times, so nothing they set counts after it.
      def after_unfollowed_line(line, paths)
        throw :refused if mentions?(line) && !paths.all?(&:assigned)

        line.operand_nodes.each { |operand| refuse_unassigned_read!(operand, paths) }
        changed = line.walk.reject { |node| node.kind == :var_ref }.flat_map { |node| UnneededCopies.names_in(node) }
        paths = paths.to_set { |path| Path.new(known: path.known.except(*changed), assigned: path.assigned) }
        walk(line.children, paths)
        paths
      end

      def refuse_unassigned_read!(node, paths)
        return if paths.all?(&:assigned)

        throw :refused if node.walk.any? { |inner| mentions?(inner) }
      end

      def mentions?(node) = UnneededCopies.names_in(node).include?(@variable)

      # The number +node+ comes to where +known+ has each flag's number, or nil.
      def number_on(node, known)
        case node.kind
        when :int then node.value
        when :var_ref then known[node.name]
        when :binop then combined(node.op, number_on(node.lhs, known), number_on(node.rhs, known))
        end
      end

      def combined(op, left, right)
        return eval_binop(op, left, right) if left && right
        return 0 if op == :and && (left == 0 || right == 0)

        1 if op == :or && [left, right].any? { |side| side && side != 0 }
      end
    end
  end
end
