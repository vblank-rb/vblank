# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a whole number that a game keeps and 32 bits cannot hold:
        #
        # > 10000000000 does not fit in a game, which keeps a whole number in 32 bits. The game
        # > keeps its low 32 bits, 1410065408. To fix this, use a number from -2147483648 to
        # > 2147483647. If you mean to keep only some of its bits, mask the result with `&`.
        #
        # A number from 2147483648 to 4294967295 is kept as its bits (a mask, a colour, a hash)
        # and reads as the signed number with those bits, so it is not warned about. The words do
        # not offer one, since a test reads it as below zero. A number only the build reads is
        # Ruby's and is whole.
        #
        # Nor is one the same expression masks, as in `(t * 0x100000001B3) & 0xFFFF`: the game
        # cuts it, and the game says so. The low bits of a sum, a product, a shift up or another
        # mask come from the low bits of its numbers alone, so the mask keeps what the whole
        # numbers give. A divide or a shift down between the two reads the high bits, and warns.
        #
        #--
        # A warning and not an error: the low bits are often what a game wants, as in a hash or
        # a random step of its own, and nothing here tells those apart from a slip.
        #++
        class NumberPast32Bits
          NAME = :number_past_32_bits
          PLAIN_NAME = "a number past 32 bits"
          TOPIC = :data

          def detect(program)
            program.walk.filter_map do |node|
              next unless node.kind == :int && !node.value.between?(Int32::MIN, Int32::MASK) && !masked?(node)

              Finding.new(check: NAME, severity: :warning, message: message_for(node.value), node: statement_with_line(node))
            end
          end

          private

          # The operations whose low bits come from the low bits of their operands alone.
          LOW_BITS_OPERATIONS = %i[+ - * << | ^].freeze

          # Is +node+ part of an expression that keeps only some of its low bits, with nothing on
          # the way there that reads the bits above them?
          def masked?(node)
            parent = node.parent
            return false unless parent
            return true if keeps_low_bits_of?(parent, node)

            (parent.kind == :neg || (parent.kind == :binop && LOW_BITS_OPERATIONS.include?(parent.op))) && masked?(parent)
          end

          # Is +node+ a mask of +operand+: `&`, or the remainder of dividing it by a power of two?
          def keeps_low_bits_of?(node, operand)
            return false unless node.kind == :binop
            return true if node.op == :&

            node.op == :% && node.lhs.equal?(operand) && power_of_two?(node.rhs)
          end

          def power_of_two?(node) = node.kind == :int && node.value.positive? && node.value <= Int32::MAX && (node.value & (node.value - 1)).zero?

          # The statement the number is part of, which is the node the builder gave a line.
          def statement_with_line(node)
            node = node.parent while node.source.nil? && node.parent
            node
          end

          def message_for(number)
            "#{number} does not fit in a game, which keeps a whole number in 32 bits. The game keeps its " \
              "low 32 bits, #{Int32.wrap(number)}. To fix this, use a number from #{Int32::MIN} to " \
              "#{Int32::MAX}. If you mean to keep only some of its bits, mask the result with `&`."
          end
        end
      end
    end
  end
end
