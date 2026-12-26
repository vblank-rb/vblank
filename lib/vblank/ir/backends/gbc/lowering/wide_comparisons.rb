# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        class Lowering
          # A number of two bytes or four compared with a variable, each byte read where it is kept.
          # Mixed into Lowering.
          #
          # The runtime's rt_cmp32 compares any two numbers, and for that it wants both worked out
          # in full, keeps three registers on the stack and subtracts all four bytes. Two numbers
          # are equal only where every byte is, so the console's way is to compare the lowest byte
          # with one `cp` and leave at the first that differs, which for two different numbers is
          # nearly always that one (Pan Docs, "CPU Instruction Set"). An order takes all four bytes,
          # one subtraction carried upward, with no call and nothing kept.
          #
          # A variable kept in a byte or two (KeptVariables) has no upper bytes in memory: they are
          # its sign, which is nought for one proven never below nought.
          module WideComparisons
            private

            # An equality (==, !=) with a variable on one side at least: [the other side, the
            # variable], or nil. Two sides that each fit a byte are SmallNumbers' to compare.
            def equality_with_variable(condition)
              return nil unless binop?(condition, :==) || binop?(condition, :!=)

              sides = [condition.lhs, condition.rhs]
              return nil if sides.any? { |side| folded(side) }

              variables = sides.select { |side| any_variable_named(side) }.sort_by { |side| variable_byte_count(any_variable_named(side)) }
              return nil if variables.empty?

              return nil if %i[byte signed_byte].include?(small_sides_width(*sides))

              narrower = variables.first
              [sides.find { |side| !side.equal?(narrower) } || narrower, any_variable_named(narrower)]
            end

            # How many bytes the variable +name+ is kept in.
            def variable_byte_count(name) = kept_bytes(name) || 4

            # The zero flag set when +operand+'s number is the variable +name+'s, a variable that
            # +operand+ names being kept in as many bytes or more. Two numbers that each fit the
            # same two bytes are equal where those are. The first byte that differs ends it, so the
            # flag is the last comparison's either way. A clobbers HL.
            def emit_zero_when_equal_to_variable(operand, name)
              differs = fresh("differs")
              place = kept_place_of(name)
              other = any_variable_named(operand)
              bytes = small_sides_width(operand, Build.var_ref(name)) ? 2 : 4
              width = [variable_byte_count(name), bytes].min
              if other
                bytes = [variable_byte_count(other), bytes].min
              else
                bytes == 2 ? low_value(operand, 2) : value(operand)
              end
              @asm.load(:hl, other ? kept_place_of(other) : place)
              width.times do |i|
                last = i == bytes - 1
                @asm.load(:a, other ? [place + i] : BCDE_LOW_FIRST[i])
                @asm.cp_a([:hl])
                @asm.jump_relative(:nz, differs) unless last
                @asm.inc(:hl) unless last || (!other && i == width - 1)
              end
              if width < bytes
                emit_zero_when_sign_extended(width...bytes, below_nought: !never_below_nought?(name), in_memory: !other.nil?)
              end
              @asm.label(differs)
            end

            # The zero flag set when the bytes +upper+ of a number are only the sign of the ones
            # below them, A holding the highest of those: read from HL on, or in the registers of
            # BCDE.
            def emit_zero_when_sign_extended(upper, below_nought:, in_memory:)
              last = upper.max
              if below_nought
                @asm.rla
                @asm.sbc_a(:a)
                done = fresh("upper_differs")
                upper.each do |i|
                  @asm.cp_a(in_memory ? [:hl] : BCDE_LOW_FIRST[i])
                  next if i == last

                  @asm.jump_relative(:nz, done)
                  @asm.inc(:hl) if in_memory
                end
                return @asm.label(done)
              end

              @asm.xor_a(:a)
              upper.each do |i|
                @asm.or_a(in_memory ? [:hl] : BCDE_LOW_FIRST[i])
                @asm.inc(:hl) if in_memory && i < last
              end
            end

            # An ordering of a value against a variable kept in a byte or two and never below
            # nought, either side: as #ordering_with_variable, [the value, the variable, whether the
            # ordering holds when the value is below it], or nil.
            def ordering_with_kept_variable(condition)
              return nil unless condition.is_a?(Node) && condition.kind == :binop && %i[< >=].include?(condition.op)

              name = kept_variable_named(condition.rhs)
              [condition.lhs, name, condition.op == :<] if name && never_below_nought?(name) && !folded(condition.lhs)
            end

            # The carry set when +operand+'s number is below the variable +name+'s, one kept narrow
            # and never below nought: the subtraction carried up its four bytes, with the top byte's
            # sign bit turned over so the negative numbers come below the rest. A clobbers H and L.
            def emit_carry_when_below_kept_variable(operand, name)
              value(operand)
              @asm.load(:a, :b)
              @asm.xor_a(0x80)
              @asm.load(:b, :a)
              @asm.load(:hl, kept_place_of(name))
              @asm.load(:a, :e)
              @asm.sub_a([:hl])
              @asm.load(:a, :d)
              if kept_bytes(name) == 2
                @asm.inc(:hl) # which moves no flag, so the borrow is kept
                @asm.sbc_a([:hl])
              else
                @asm.sbc_a(0)
              end
              @asm.load(:a, :c)
              @asm.sbc_a(0)
              @asm.load(:a, :b)
              @asm.sbc_a(0x80)
            end

            # The carry set when the variable +kept+, narrow and never below nought, is below the
            # variable +name+, one of four bytes: every byte read where it is and nothing worked out
            # first. A load moves no flag, so the borrow is carried past each. Clobbers B, H and L.
            def emit_carry_when_kept_below_variable(kept, name)
              @asm.load(:a, [place_of(name) + 3])
              @asm.xor_a(0x80)
              @asm.load(:b, :a)
              @asm.load(:hl, place_of(name))
              3.times do |i|
                i < kept_bytes(kept) ? @asm.load(:a, [kept_place_of(kept) + i]) : @asm.load(:a, 0)
                emit_byte_sum(:-, [:hl], carried: !i.zero?)
                @asm.inc(:hl) unless i == 2
              end
              @asm.load(:a, 0x80)
              @asm.sbc_a(:b)
            end

            # The carry set when +one+ is below the variable +name+, both proven from nought to
            # 65535: two bytes subtracted, each read where it is kept, with no sign bit to turn
            # over.
            def emit_carry_when_half_below_variable(one, name)
              variable = any_variable_named(one)
              low_value(one, 2) unless variable
              @asm.load(:hl, kept_place_of(name))
              @asm.load(:a, variable ? [kept_place_of(variable)] : :e)
              @asm.sub_a([:hl])
              if variable
                variable_byte_count(variable) == 1 ? @asm.load(:a, 0) : @asm.load(:a, [kept_place_of(variable) + 1])
              else
                @asm.load(:a, :d)
              end
              return @asm.sbc_a(0) if variable_byte_count(name) == 1

              @asm.inc(:hl)
              @asm.sbc_a([:hl])
            end

            # A sum, a difference, an AND, an OR or an XOR of a value with a variable kept narrow
            # and never below nought, on the right, or on either side where the two may be turned
            # round: its bytes read where they are and nought for the ones above, where the
            # runtime's routine wants it worked out in full and pushed. True when it was done so. A
            # clobbers HL.
            def emit_sum_with_kept_variable(node)
              return false unless WrittenNumbers::LOW_SUM_OPS.include?(node.op)

              # The two sides are told apart by place: `x + x` can be one node twice.
              sides = [node.lhs, node.rhs]
              at = node.op == :- ? 1 : sides.index { |side| positive_kept_variable(side) }
              name = at && positive_kept_variable(sides[at]) or return false

              value(sides[1 - at])
              @asm.load(:hl, kept_place_of(name))
              width = kept_bytes(name)
              BCDE_LOW_FIRST.each_with_index do |register, i|
                next if i >= width && byte_kept_by?(node.op, 0)
                next @asm.load(register, 0) if i >= width && node.op == :&

                @asm.inc(:hl) if i.between?(1, width - 1)
                @asm.load(:a, register)
                emit_byte_sum(node.op, i < width ? [:hl] : 0, carried: !i.zero?)
                @asm.load(register, :a)
              end
              true
            end

            # The variable +node+ names, one kept in a byte or two and never below nought, or nil.
            def positive_kept_variable(node)
              name = kept_variable_named(node)
              name if name && never_below_nought?(name)
            end

            def never_below_nought?(name) = proven_within?(Build.var_ref(name), 0..0x7FFF_FFFF)
          end
        end
      end
    end
  end
end
