# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    # A `next` written as a statement of a walk's body, made the test it stands for, mixed into
    # Walk: `next if done` and the lines after it are those lines `unless done`. Built so, the game
    # holds no jump, and the walk costs what the same walk written with `unless` costs.
    #
    # A `next` with no such shape stays a jump: one inside a `case` of the body, or one where the
    # lines after it would have to be written twice (`if a; next if b; end` with lines to follow).
    module GuardNext
      private

      # +body+, the lines of a walk's block, with each `next` that is a statement of the walk written
      # as a test, and nil where no line is left.
      def without_next(body)
        return body unless body.is_a?(Prism::StatementsNode) && jump_of_block?(body, Prism::NextNode)

        Source.remembered(:without_next, body) { lines_node(lines_without_next(body.body)) }
      end

      def lines_without_next(lines)
        lines.each_with_index do |line, at|
          return lines.take(at) if bare_next?(line)
          next unless jump_of_block?(line, Prism::NextNode)

          placed = guard_without_next(line, lines.drop(at + 1))
          return placed ? [*lines.take(at), placed] : lines
        end
        lines
      end

      # The test at +line+ with its `next` gone and +rest+, the lines after it, on the side that
      # goes on to them. Nil where +line+ is no `if` or `unless`, or +rest+ would be written on both
      # sides.
      def guard_without_next(line, rest)
        sides = sides_of(line) or return
        leaving = sides.map { |side| !side.empty? && bare_next?(side.last) }
        return if leaving.none? && !rest.empty?

        sides = sides.zip(leaving).map do |side, leaves|
          next lines_without_next(side[0...-1]) if leaves

          lines_without_next(leaving.any? ? side + rest : side)
        end
        if_with_sides(line, *sides)
      end

      def bare_next?(node) = node.is_a?(Prism::NextNode) && node.arguments.nil?

      # The lines of the two sides of +line+, an `if` or `unless`: those run where it takes its own
      # side, and those run otherwise. An `elsif` is the one line of the other side.
      def sides_of(line)
        other = case line
                when Prism::IfNode then line.subsequent
                when Prism::UnlessNode then line.else_clause
                else return
                end
        return if jump_of_block?(line.predicate, Prism::NextNode)

        others = other.is_a?(Prism::IfNode) ? [other] : other&.statements&.body
        [line.statements&.body || [], others || []]
      end

      # +line+ again with +own+ and +others+ as its two sides. Where nothing is left on its own side,
      # it is the opposite test over the other, as a game writes `unless`.
      def if_with_sides(line, own, others)
        written_if = line.is_a?(Prism::IfNode)
        written_if, own, others = [!written_if, others, []] if own.empty? && !others.empty?
        kind = written_if ? Prism::IfNode : Prism::UnlessNode
        shape = line.instance_of?(kind) ? line : Prism.parse(written_if ? "if x\nend" : "unless x\nend").value.statements.body.first
        other_side = others.empty? ? nil : Prism.parse("if x\nelse\nend").value.statements.body.first.subsequent.copy(statements: lines_node(others))
        shape.copy(node_id: line.node_id, location: line.location, predicate: line.predicate, statements: lines_node(own),
                   (written_if ? :subsequent : :else_clause) => other_side)
      end

      def lines_node(lines)
        return if lines.empty?

        Prism.parse("x").value.statements.copy(body: lines, location: lines.first.location.join(lines.last.location))
      end
    end
  end
end
