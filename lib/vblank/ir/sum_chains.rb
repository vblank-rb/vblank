# frozen_string_literal: true

module VBlank
  module IR
    # Which variables of a program are worked out from which, and whether giving two of them one
    # variable would have it worked out from itself by a sum.
    #
    # `a = x + 1` and `b = a + 1` hold two small numbers, however often they run. Kept in one
    # variable with x, b makes `x = a + 1` and `a = x + 1`, and read as a program that is a count
    # that never ends: what each really holds is as small as before, but no proof of its range
    # (Backends::NumberRanges) can say so, and a console that kept each in one or two bytes then
    # keeps both in four. So where a variable is proven narrow, IR::SharedSlots leaves such a pair
    # apart.
    #
    # Method: ours. Compilers that keep each value under a name of its own while they work out
    # ranges, and share registers after, never meet this. Here the ranges are worked out by each
    # console's build, once the variables are shared.
    class SumChains
      # The operators whose answer can be past both of its sides.
      GROWING_OPERATORS = %i[+ - * <<].freeze

      # The operators whose answer is never past what its side gives (a shift down, a divide).
      # Of any other (a test, a mask, a remainder) the answer is held whatever its sides are.
      PASSING_OPERATORS = %i[>> /].freeze

      def initialize(program)
        @made_from = Hash.new { |all, name| all[name] = Hash.new(false) } # name => {what it is made from => does it grow?}
        @goes_into = Hash.new { |all, name| all[name] = Hash.new(false) }
        program.walk { |node| note(node) }
      end

      # Would one variable for +one+ and +other+ be worked out from itself by a sum?
      def loop_if_joined?(one, other)
        sum_reaches?(one, other, @goes_into) || sum_reaches?(one, other, @made_from)
      end

      # Notes that +name+ is kept in +into+'s variable from now on.
      def join(name, into)
        [[@made_from, @goes_into], [@goes_into, @made_from]].each do |edges, back|
          (edges.delete(name) || {}).each do |other, grows|
            back[other].delete(name)
            other = into if other == name
            edges[into][other] |= grows
            back[other][into] |= grows
          end
        end
      end

      private

      def note(node)
        case node.kind
        when :set then note_value(node.value, node.var, grows: false)
        when :add, :sub then note_value(node.operand, node.var, grows: true)
        when :copy then link(node.src, node.dest, grows: false)
        end
      end

      def note_value(value, into, grows:)
        return link(value.name, into, grows: grows) if value.kind == :var_ref
        return unless value.kind == :binop

        growing = GROWING_OPERATORS.include?(value.op)
        return unless growing || PASSING_OPERATORS.include?(value.op)

        [value.lhs, value.rhs].each { |side| note_value(side, into, grows: grows || growing) }
      end

      def link(from, into, grows:)
        @goes_into[from][into] |= grows
        @made_from[into][from] |= grows
      end

      # Does a chain of +edges+ lead from +from+ to +to+, with a sum on the way?
      def sum_reaches?(from, to, edges)
        seen = Set.new
        waiting = [[from, false]]
        until waiting.empty?
          name, grown = waiting.pop
          next unless edges.key?(name)

          edges.fetch(name).each do |next_name, grows|
            step = [next_name, grown || grows]
            return true if step == [to, true]

            waiting << step if seen.add?(step)
          end
        end
        false
      end
    end
  end
end
