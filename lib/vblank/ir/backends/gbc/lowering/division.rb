# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        class Lowering
          # Dividing by a number written in the game, without the runtime's divide of any two numbers.
          # Mixed into Lowering.
          #
          # The SM83 has no divide and no multiply, so rt_div32 and rt_mod32 do long division a binary
          # digit at a time, the remainder and the divisor four bytes each in memory, and the setting
          # up of both numbers' signs around it. When the divisor is written in the game, most of that
          # is known before the game runs:
          #
          # - A power of two is a shift and an AND, written where the sum is.
          # - A BYTE, 3 to 255, is the same long division with what is over held in one register and
          #   the divisor in another (Runtime::Int32#emit_divide_by_byte), which a game carries only
          #   when it divides so. That is the divisor of most of a game's divides: ten for each digit of
          #   a score, sixty for a minute.
          #
          # A reciprocal (IR::ConstantDivisor) needs a multiply of two 32-bit numbers, which here is a
          # routine of its own slower than the division it would stand in for. (A score need not be
          # divided at all when it is kept as decimal digits, two to a byte, which is what the
          # processor's DAA instruction is for.) 1 and -1 are the number or the number turned round.
          # Any other divisor still goes to the runtime, and so does 0.
          module Division
            private

            # `/` by a number written in the program, when it is one worked out here: true when done so.
            def emit_divide_by_number(node)
              divisor = folded(node.rhs)
              size = divisor&.abs
              bits = size && ConstantDivisor.shift_bits(size)
              return false unless bits || byte_divisor?(size)

              value(node.lhs)
              if bits
                emit_quotient_by_power_of_two(bits, size)
              elsif byte_sized?(node.lhs)
                emit_byte_divided_by_byte(size, :quotient, proven_range(node.lhs).end)
              elsif half_with_reciprocal?(node.lhs, size)
                emit_half_divided_by_byte(size, :quotient, proven_range(node.lhs).end)
              else
                @divides_by_written_bytes = true
                @asm.load(:a, size)
                @asm.call("rt_div32_by_byte")
              end
              @asm.call("rt_neg32") if divisor.negative?
              true
            end

            # `%` by a number written in the program, when it is one worked out here, with Int32.mod's
            # meaning: the sign of the divisor. What is left by the size, from nought up, is counted down
            # from the divisor for a negative one unless it is nought: 1 % -16 is -15. True when done so.
            def emit_remainder_by_number(node)
              divisor = folded(node.rhs)
              size = divisor&.abs
              bits = size && ConstantDivisor.shift_bits(size)
              return false unless bits || byte_divisor?(size)

              if bits
                value(Build.binop(:&, node.lhs, Build.int(size - 1)))
              elsif byte_sized?(node.lhs)
                value(node.lhs)
                emit_byte_divided_by_byte(size, :remainder, proven_range(node.lhs).end)
              elsif half_with_reciprocal?(node.lhs, size)
                value(node.lhs)
                emit_half_divided_by_byte(size, :remainder, proven_range(node.lhs).end)
              else
                @divides_by_written_bytes = true
                value(node.lhs)
                @asm.load(:a, size)
                @asm.call("rt_mod32_by_byte")
              end
              emit_size_taken_unless_zero(size) if divisor.negative?
              true
            end

            # Is +node+ proven a number from nought up to 255, so that BCDE holds it in E alone?
            def byte_sized?(node) = proven_within?(node, 0..0xFF)

            # Is +node+ proven a number from nought up to 65535, and is there a multiplier that
            # divides every such number up to its proven last by +size+ (#half_reciprocal)? Then
            # BCDE holds it in DE alone.
            def half_with_reciprocal?(node, size)
              proven_within?(node, 0..0xFFFF) && !half_reciprocal(size, proven_range(node).end).nil?
            end

            # BCDE, a number of two bytes in DE, divided by the byte +size+, 3 to 255: the quotient
            # or what is over (+answer+), in DE. B and C stay nought.
            #
            # The quotient is the number times a multiplier, shifted down, as
            # #emit_byte_divided_by_byte has it, but the product is up to 24 bits, so it is added
            # up in A and HL together: A is doubled with the carry out of HL (ADC A,A), and the
            # carry of each add of DE goes into it (ADC A,0). That is a few cycles a bit of the
            # multiplier where the four-byte long divide (rt_div32_by_byte) takes the eight digits
            # of each of two bytes. The remainder is the number less the quotient times +size+,
            # which fits 16 bits.
            def emit_half_divided_by_byte(size, answer, most)
              multiplier, shift = half_reciprocal(size, most)
              if answer == :remainder
                @asm.load(:b, :d)
                @asm.load(:c, :e)
              end
              @asm.load(:h, :d)
              @asm.load(:l, :e)
              @asm.xor_a(:a)
              (multiplier.bit_length - 2).downto(0) do |bit|
                @asm.add_hl(:hl)
                @asm.adc_a(:a)
                next unless multiplier[bit] == 1

                @asm.add_hl(:de)
                @asm.adc_a(0)
              end
              # The quotient is the top 16 bits of the product, A:H, moved down by +shift+ less
              # the byte L that is dropped.
              (shift - 8).times do
                @asm.srl(:a)
                @asm.rr(:h)
              end
              @asm.load(:d, :a)
              @asm.load(:e, :h)
              return unless answer == :remainder

              @asm.load(:h, :d)
              @asm.load(:l, :e)
              emit_bytes_multiplied(size, from: :quotient)
              @asm.load(:a, :c)
              @asm.sub_a(:l)
              @asm.load(:e, :a)
              @asm.load(:a, :b)
              @asm.sbc_a(:h)
              @asm.load(:d, :a)
              @asm.load(:b, 0)
              @asm.load(:c, 0)
            end

            # [multiplier, shift] with +number+ * multiplier >> shift the quotient of +number+ by
            # +size+ for every number from nought to +most+, the product under 2**24 and the shift
            # from 8 to 24; nil where none is. Worked out once for each (size, most): the check is
            # every number.
            def half_reciprocal(size, most)
              @half_reciprocals ||= {}
              @half_reciprocals.fetch([size, most]) do
                @half_reciprocals[[size, most]] = (8..24).each do |shift|
                  multiplier = ((1 << shift) + size - 1) / size
                  next if most * multiplier >= (1 << 24)
                  next unless (0..most).all? { |number| (number * multiplier) >> shift == number / size }

                  break [multiplier, shift]
                end.then { |found| found.is_a?(Array) ? found : nil }
              end
            end

            # BCDE, a number of a byte in E, divided by the byte +size+, 3 to 255: the quotient or
            # what is over (+answer+), in E. B, C and D stay nought.
            #
            # Where a multiplier exists, the quotient is the number times it, shifted down: the same
            # reciprocal IR::ConstantDivisor works out for 32 bits, here for a number of a byte, so
            # the product fits 16 bits and is added up in HL a bit of the multiplier at a time.
            # Where none fits, only the byte's own eight digits are brought down (rt_byte_digits),
            # where rt_div32_by_byte goes through the four bytes of the number.
            def emit_byte_divided_by_byte(size, answer, most)
              recipe = byte_reciprocal(size, most)
              return emit_byte_divided_by_digits(size, answer) unless recipe

              multiplier, shift = recipe
              @asm.load(:c, :e) if answer == :remainder
              emit_bytes_multiplied(multiplier, from: :number)
              @asm.load(:a, :h)
              (shift - 8).times { @asm.srl(:a) }
              @asm.load(:e, :a)
              return unless answer == :remainder

              @asm.load(:h, 0)
              @asm.load(:l, :a)
              emit_bytes_multiplied(size, from: :quotient)
              @asm.load(:a, :c)
              @asm.sub_a(:l)
              @asm.load(:e, :a)
              @asm.load(:c, 0)
            end

            # HL = DE times +number+, the bits of +number+ added in from the top: HL doubled and DE
            # added for each. DE is the number to start with, HL a copy (+from+ :number), or the
            # quotient already in HL and E (+from+ :quotient).
            def emit_bytes_multiplied(number, from:)
              if from == :number
                @asm.load(:h, :d)
                @asm.load(:l, :e)
              end
              (number.bit_length - 2).downto(0) do |bit|
                @asm.add_hl(:hl)
                @asm.add_hl(:de) if number[bit] == 1
              end
            end
            # [multiplier, shift] with +number+ * multiplier >> shift the quotient of +number+ by
            # +size+ for every number from nought to +most+, the product under 65536 and the shift
            # from 8 to 16; nil where none is.
            def byte_reciprocal(size, most)
              (8..16).each do |shift|
                multiplier = ((1 << shift) + size - 1) / size
                next if most * multiplier > 0xFFFF

                exact = (0..most).all? { |number| (number * multiplier) >> shift == number / size }
                return [multiplier, shift] if exact
              end
              nil
            end

            def emit_byte_divided_by_digits(size, answer)
              @divides_by_written_bytes = true
              @asm.xor_a(:a)
              @asm.load(:h, size)
              @asm.load(:l, :e)
              @asm.call("rt_byte_digits")
              @asm.load(:e, answer == :quotient ? :l : :a)
            end

            # A divisor rt_div32_by_byte takes: one that fits a byte and is no power of two.
            def byte_divisor?(size) = size&.between?(3, 0xFF) && !ConstantDivisor.shift_bits(size)

            # BCDE divided by 2**+bits+ (+size+, 1 for none), truncating toward nought. A shift right
            # rounds toward minus infinity, so a number below nought has one less than the size added
            # first: -7 / 2 is (-7 + 1) >> 1, which is -3.
            def emit_quotient_by_power_of_two(bits, size)
              return if bits.zero?

              positive = fresh("positive")
              @asm.bit(7, :b)
              @asm.jump_relative(:z, positive)
              emit_bytes_added(size - 1)
              @asm.label(positive)
              emit_shift_in_place(:>>, bits)
            end

            # BCDE less +size+, unless it is nought.
            def emit_size_taken_unless_zero(size)
              zero = fresh("zero")
              emit_upper_bytes_or
              @asm.or_a(:e)
              @asm.jump_relative(:z, zero)
              emit_bytes_added(Int32.neg(Int32.wrap(size)))
              @asm.label(zero)
            end

            # +number+ added to BCDE a byte at a time, the carry walked up.
            def emit_bytes_added(number)
              BCDE_LOW_FIRST.each_with_index do |register, i|
                @asm.load(:a, register)
                byte = (number >> (8 * i)) & 0xFF
                i.zero? ? @asm.add_a(byte) : @asm.adc_a(byte)
                @asm.load(register, :a)
              end
            end
          end
        end
      end
    end
  end
end
