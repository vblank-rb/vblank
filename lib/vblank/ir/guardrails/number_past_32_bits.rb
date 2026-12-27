# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a whole number that a game keeps and 32 bits cannot hold:
        #
        # > 10000000000 does not fit in a game, which keeps a whole number in 32 bits. The game
        # > keeps its low 32 bits, 1410065408. To fix this, use a number from -2147483648 to
        # > 4294967295. If you mean to keep only some of its bits, mask the result with `&`.
        #
        # A number from 2147483648 to 4294967295 is kept as its bits (a mask, a colour, a hash)
        # and reads as the signed number with those bits, so it is not warned about. Nor is one
        # the same expression masks, as in `(t * 0x100000001B3) & 0xFFFF`: the game cuts it, and
        # the game says so. A number only the build reads is Ruby's and is whole.
        #
        #--
        # A warning and not an error: the low bits are often what a game wants, as in a hash or
        # a random step of its own, and nothing here tells those apart from a slip.
        #++
        class NumberPast32Bits
          NAME = :number_past_32_bits
          PLAIN_NAME = "a number past 32 bits"

          def detect(program)
            program.walk.filter_map do |node|
              next unless node.kind == :int && !node.value.between?(Int32::MIN, Int32::MASK) && !masked?(node)

              Finding.new(check: NAME, severity: :warning, message: message_for(node.value), node: statement_with_line(node))
            end
          end

          private

          # Is +node+ part of an expression that keeps only some of its bits?
          def masked?(node)
            node = node.parent while node.parent && !(node.parent.kind == :binop && node.parent.op == :&) && node.parent.category == :value
            node.parent&.kind == :binop && node.parent.op == :&
          end

          # The statement the number is part of, which is the node the builder gave a line.
          def statement_with_line(node)
            node = node.parent while node.source.nil? && node.parent
            node
          end

          def message_for(number)
            "#{number} does not fit in a game, which keeps a whole number in 32 bits. The game keeps its " \
              "low 32 bits, #{Int32.wrap(number)}. To fix this, use a number from #{Int32::MIN} to " \
              "#{Int32::MASK}. If you mean to keep only some of its bits, mask the result with `&`."
          end
        end
      end
    end
  end
end
