# frozen_string_literal: true

module VBlank
  module IR
    # What a value worked out from known numbers alone comes to. The reference interpreter
    # includes it, and so does the plain Ruby compiler, which works out a few while it builds
    # (RubyCompiler::KnownWrites), so the two can not differ.
    module PureValues
      private

      # Arithmetic routes through Int32 (signed 32-bit wraparound); comparisons
      # use signed ordering and yield 1/0, so a condition is simply "non-zero".
      def eval_binop(op, lhs, rhs)
        case op
        when :+ then Int32.add(lhs, rhs)
        when :- then Int32.sub(lhs, rhs)
        when :* then Int32.mul(lhs, rhs)
        when :/ then Int32.div(lhs, rhs)
        when :% then Int32.mod(lhs, rhs)
        # Bit by bit, on the 32 bits behind the number (see Int32's own note on
        # what a shift count outside 0...32 does).
        when :& then Int32.bit_and(lhs, rhs)
        when :| then Int32.bit_or(lhs, rhs)
        when :^ then Int32.bit_xor(lhs, rhs)
        when :<< then Int32.shift_left(lhs, rhs)
        when :>> then Int32.shift_right(lhs, rhs)
        when :> then flag_int(Int32.cmp(lhs, rhs) > 0)
        when :< then flag_int(Int32.cmp(lhs, rhs) < 0)
        when :>= then flag_int(Int32.cmp(lhs, rhs) >= 0)
        when :<= then flag_int(Int32.cmp(lhs, rhs) <= 0)
        when :== then flag_int(Int32.cmp(lhs, rhs).zero?)
        when :!= then flag_int(!Int32.cmp(lhs, rhs).zero?)
        # Condition composition: operands are already 0/1, so combine them.
        when :and then flag_int(!lhs.zero? && !rhs.zero?)
        when :or then flag_int(!lhs.zero? || !rhs.zero?)
        else raise ProgramError, "unknown binary operator #{op.inspect}"
        end
      end

      # Held at the floor, then at the ceiling — in that order, so a floor the game has
      # worked out to above its ceiling gives the ceiling, as the console's two
      # compare-and-replace steps do (see GBA::Expressions#eval_clamped).
      def clamp_value(value, min, max)
        [[value, min].max, max].min
      end

      def flag_int(flag)
        flag ? 1 : 0
      end
    end
  end
end
