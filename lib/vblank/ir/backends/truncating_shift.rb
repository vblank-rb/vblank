# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # The shift that takes a fraction's whole part rounding toward zero, as `to_i` and
      # `truncate` do. A shift right rounds down, so a number below zero has the bits it shifts
      # out added to it first: the tree is `(x + ((x >> 31) & mask)) >> bits`, where `x >> 31` is
      # -1 below zero and 0 otherwise, and `mask` is +bits+ ones.
      #
      # A lowering with no cheap way to make that mask and add it (no barrel shifter) knows the
      # tree by this, and branches over the add for a number that is not below zero.
      module TruncatingShift
        module_function

        # The variable +node+, a shift right, takes the whole part of, or nil when the shift is
        # not that one.
        def number_of(node)
          sum = node.operand
          return unless sum.kind == :binop && sum.op == :+ && sum.lhs.kind == :var_ref

          number = sum.lhs
          number if rounding_add?(sum.rhs, number, (1 << node.bits) - 1)
        end

        # Is +add+ `(number >> 31) & mask`?
        def rounding_add?(add, number, mask)
          add.kind == :binop && add.op == :& && written?(add.rhs, mask) &&
            add.lhs.kind == :binop && add.lhs.op == :>> && written?(add.lhs.rhs, 31) &&
            add.lhs.lhs.same_shape?(number)
        end

        # Is +node+ the number +value+ written in the program?
        def written?(node, value) = node.kind == :int && node.value == value
      end
    end
  end
end
