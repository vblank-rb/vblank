# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # Evaluating value nodes (arithmetic, comparisons, data, input reads).
        class Expressions
          # The values this part works out (Lowering#values_written_by), each by its own method.
          VALUE_KINDS = %i[
            int var_ref neg binop bit_not absolute clamped mul_fix div_fix shift_right chance
            players_connected local_player data_byte table_get read_scanline held pressed pulled
          ].freeze

          def emit_value(node)
            case node.kind
            when :int then eval_int(node)
            when :var_ref then eval_var_ref(node)
            when :neg then eval_neg(node)
            when :binop then eval_binop(node)
            when :bit_not then eval_bit_not(node)
            when :absolute then eval_absolute(node)
            when :clamped then eval_clamped(node)
            when :mul_fix then eval_mul_fix(node)
            when :div_fix then eval_div_fix(node)
            when :shift_right then eval_shift_right(node)
            when :chance then eval_chance(node)
            when :players_connected then eval_players_connected(node)
            when :local_player then eval_local_player(node)
            when :data_byte then eval_data_byte(node)
            when :table_get then eval_table_get(node)
            when :read_scanline then eval_read_scanline(node)
            when :held then eval_held_node(node)
            when :pressed then eval_pressed_node(node)
            when :pulled then emit_value(Build.pulled_as_held(node))
            else raise LoweringError, "no writer here for #{node.kind.inspect}"
            end
          end

          include Console::Hardware

          def initialize(emitter:, primitives:, lowering:, divide:, tables:)
            @emitter = emitter
            @primitives = primitives
            @lowering = lowering
            @divide = divide
            @tables = tables
          end

          def eval_int(node) = @emitter.emit_number(ACC, Int32.wrap(node.value))
          def eval_var_ref(node) = @primitives.load_var(ACC, node.name)

          def eval_neg(node)
            @lowering.value(node.operand)
            @emitter.emit(ASM.rsb_imm(ACC, ACC, 0))
          end

          # A chance is "the random draw is below the threshold" — evaluate it as
          # exactly that comparison.
          def eval_chance(node) = @lowering.value(chance_comparison(node))
          def chance_comparison(node) = Build.binop(:<, node.draw, Build.int(node.percent))
          # The Advance has one controller, so one player is connected, always: one move.
          def eval_players_connected(_node) = @emitter.emit_number(ACC, 1)

          # A cartridge is played by one person, the first player.
          def eval_local_player(_node) = @emitter.emit_number(ACC, 1)
          def eval_held_node(node) = eval_held(node.button)
          def eval_pressed_node(node) = eval_pressed(node.button)
          # Read VCOUNT — the scanline being drawn right now (0..227) — into the
          # accumulator. A halfword load straight from the display's scanline register.
          def eval_read_scanline(_node = nil)
            @emitter.emit_number(TMP, REG_VCOUNT)
            @emitter.emit(ASM.load_halfword(ACC, TMP))
          end

          # Read one byte of a named blob: point the address register at the blob,
          # then load the byte at its fixed index into the accumulator.
          def eval_data_byte(node)
            @emitter.emit_load_data_address(ADDR, node.name)
            @emitter.emit(ASM.ldrb_offset(ACC, ADDR, node.index))
          end

          # Read table[index] into the accumulator: evaluate the index, make it safe
          # (wrap a power-of-two table with a mask, clamp any other size), scale it to a
          # byte offset, add the table's base address, and load the element — with a
          # signed load when the table is signed, so the sign is restored.
          def eval_table_get(node)
            info = @tables.fetch(node.name) do
              raise LoweringError, "read of undefined table #{node.name.inspect}"
            end
            @lowering.value(node.index)                               # r0 = index
            emit_hold_index(info) unless node.in_range # the builder's own sums keep it inside (Nodes::TableGet)
            shift = { 1 => 0, 2 => 1, 4 => 2 }.fetch(info.elem_bytes)
            if shift == 2
              # A word is read in one instruction that scales the index itself, and through r1, so the
              # variables' address in r12 is left where it was.
              @emitter.emit_load_data_address(TMP, node.name)             # r1 = table base
              @emitter.emit(ASM.ldr_reg_lsl(ACC, TMP, ACC, 2))            # r0 = table[index]
              return
            end

            @emitter.emit(ASM.lsl_imm(ACC, ACC, shift)) unless shift.zero?  # r0 = index * elem_bytes
            @emitter.emit_load_data_address(TMP, node.name)               # r1 = table base
            @emitter.emit(ASM.add_reg(ADDR, TMP, ACC))                      # r12 = &table[index]
            emit_table_load(info)                                  # r0 = element
          end

          # The index in the accumulator held to the table +info+: wrapped where its length is a
          # power of two, held to its ends where it is not.
          def emit_hold_index(info)
            if info.pow2
              @primitives.emit_and_const(ACC, ACC, info.count - 1, TMP) # wrap: index & (count - 1)
            else
              emit_clamp_acc(0, info.count - 1)                    # clamp: 0..count-1
            end
          end

          # Load the element at ADDR into the accumulator, picking the load that matches
          # the element width and signedness. The signed loads (ldrsb/ldrsh) sign-extend
          # into the whole register; a word already fills it.
          def emit_table_load(info)
            case [info.elem_bytes, info.signed]
            when [1, false] then @emitter.emit(ASM.ldrb_offset(ACC, ADDR, 0))
            when [1, true]  then @emitter.emit(ASM.ldrsb(ACC, ADDR))
            when [2, false] then @emitter.emit(ASM.load_halfword(ACC, ADDR))
            when [2, true]  then @emitter.emit(ASM.ldrsh(ACC, ADDR))
            else @emitter.emit(ASM.ldr(ACC, ADDR))
            end
          end

          # Clamp the accumulator into [low, high] in place, each bound a compare and a move made only
          # when it is past: no jump, which costs the processor two cycles more than an instruction
          # skipped, and no label, after which nothing is known about the registers.
          def emit_clamp_acc(low, high)
            emit_bound_acc(low, :lt)
            emit_bound_acc(high, :gt)
          end

          # The accumulator set to +bound+ where it is past it (+past+, :lt or :gt): a written number
          # the instruction can carry rides in it, any other is built in TMP first.
          def emit_bound_acc(bound, past)
            if bound >= 0 && ASM.encode_rotated_immediate(bound)
              @emitter.emit(ASM.cmp_imm(ACC, bound))
              @emitter.emit(ASM.mov_imm_cond(past, ACC, bound))
            else
              @emitter.emit_number(TMP, bound)
              @emitter.emit(ASM.cmp_reg(ACC, TMP))
              @emitter.emit(ASM.mov_reg_cond(past, ACC, TMP))
            end
          end

          # Evaluate lhs and rhs and combine them, the two sides in r0 and r1. Which side is in
          # which makes no difference to an operation that gives the same answer either way
          # round; what must have them in order goes through #emit_sides_in_order.
          def eval_binop(node)
            held = @primitives.held_product_register(node)
            return @emitter.emit(ASM.mov_reg(ACC, held)) if held

            node = constant_on_right(node)
            return if emit_constant_binop(node)

            case node.op
            when :- then emit_subtract(node)
            when :<<, :>>, :/, :% then emit_operation_in_order(node)
            when *COMPARISONS.keys then emit_comparison_as_number(node)
            else emit_commutative_operation(node)
            end
          end

          # The shifts and the divide routine take the left side in r1 and the right in r0.
          def emit_operation_in_order(node)
            emit_sides_in_order(node)
            case node.op
            when :<< then emit_shift_by_value(:left)
            when :>> then emit_shift_by_value(:right)
            when :/ then emit_division
            else emit_modulo
            end
          end

          # An operation that gives the same answer whichever side is in which register.
          def emit_commutative_operation(node)
            emit_sides(node)
            @emitter.emit(case node.op
                          when :+ then ASM.add_reg(ACC, TMP, ACC)
                          when :* then ASM.mul(ACC, TMP, ACC)
                          # Both sides of a join are already 0/1, so a bitwise and/or gives the
                          # combined 0/1. And the program's own bit operations: the chip does each
                          # in one instruction, which is why reading packed data costs what it reads.
                          when :and, :& then ASM.and_reg(ACC, TMP, ACC)
                          when :or, :| then ASM.orr_reg(ACC, TMP, ACC)
                          when :^ then ASM.eor_reg(ACC, TMP, ACC)
                          else raise LoweringError, "unknown operator #{node.op.inspect}"
                          end)
          end

          def emit_subtract(node)
            return if emit_subtract_from_constant(node)

            left, right = emit_sides(node)
            @emitter.emit(ASM.sub_reg(ACC, left, right))
          end

          # n - x for a small n: one reverse subtract, the number riding inside the instruction
          # (GBATEK, "ARM Opcodes: Data Processing", RSB), where `100 - i` would otherwise load
          # the 100 into a register of its own. What a counted loop's stepping number comes to when
          # it falls by one a round (PlainRuby::Counts::KnownRounds).
          def emit_subtract_from_constant(node)
            value = @primitives.const_int(node.lhs)
            return false unless value && SMALL_NUMBERS.cover?(value)

            source = emit_operand(node.rhs)
            @lowering.measure_value(node.lhs) { @emitter.emit(ASM.rsb_imm(ACC, source, value)) }
            true
          end

          # What a side costs is mostly where the other one waits. A side that is a variable or a
          # number is one load, which touches nothing but the register it loads, so the other side
          # can stay in r0 while it happens. Only two sides that each have to be worked out need
          # the stack, since working one out can use every scratch register. The stack keeps
          # arbitrarily nested expressions correct without a register allocator, at two
          # instructions for each pair.
          #
          # A left side that is one load is read after the right has been worked out, the
          # opposite of the order the game wrote, so the right must be a side that changes nothing.
          #
          # @return [Array(Integer, Integer)] the register holding the left side, then the right
          def emit_sides(node)
            lhs = node.lhs
            rhs = node.rhs
            if one_load?(rhs)
              # Left worked out into r0, then the right loaded straight into r1: r0 is untouched.
              @lowering.value(lhs)
              emit_one_load(TMP, rhs)
              [ACC, TMP]
            elsif one_load?(lhs) && Expressions.changes_nothing?(rhs)
              # Right worked out into r0, then the left loaded into r1, which is why the right
              # must change nothing: the game wrote the left first.
              @lowering.value(rhs)
              emit_one_load(TMP, lhs)
              [TMP, ACC]
            else
              # Both need working out. The left waits on the stack, since working out the right
              # may use any scratch register, and comes back into r1.
              @lowering.value(lhs)
              @emitter.emit(ASM.push(ACC))
              @lowering.value(rhs)
              @emitter.emit(ASM.pop(TMP))
              [TMP, ACC]
            end
          end

          # #emit_sides, with the left side always in r1 and the right in r0.
          def emit_sides_in_order(node)
            return emit_sides(node) unless one_load?(node.rhs)

            @lowering.value(node.lhs)
            @emitter.emit(ASM.mov_reg(TMP, ACC))
            emit_one_load(ACC, node.rhs)
          end

          # Lists, which knows where each list's slots are (Lists#fixed_slot_read?).
          attr_writer :lists

          # A variable, a number, or a list's slot written in the program, each one load.
          def one_load?(node)
            node.kind == :var_ref || !@primitives.const_int(node).nil? || @lists&.fixed_slot_read?(node) || false
          end

          def emit_one_load(reg, node)
            @lowering.measure_value(node) do
              fixed = @primitives.const_int(node)
              if fixed
                @emitter.emit_number(reg, fixed)
              elsif node.kind == :list_get
                @lists.emit_fixed_slot_load(reg, node)
              else
                @primitives.load_var(reg, node.name)
              end
            end
          end

          # A value that can be left unread, or read later, with no difference to the game.
          def self.changes_nothing?(node) = IR::Unchanging.value?(node) { |part| Primitives.const_int(part) }

          # Branch to +label+ when +cond+ comes out as +holds+, with no 0 or 1 made on the way. A
          # compare leaves its answer in the chip's flags, and a branch reads them, so working the
          # answer into a register to test it again costs five instructions and tells the branch
          # nothing it did not know.
          #
          # A test turned round is the same test branching the other way.
          #
          # A join of two tests is two tests, when the second can go unread. One side alone settles
          # a join: a false one settles `and`, a true one `or`. If that is the answer branched on,
          # either side may take the branch. If not, the first side settling it jumps past the
          # second, and only the second can take the branch.
          def emit_branch_when(cond, holds:, to:)
            @lowering.measure_value(cond) do
              test = cond.kind == :chance ? chance_comparison(cond) : cond
              if turned_round?(test) then emit_branch_when(test.lhs, holds: !holds, to: to)
              elsif (compare = unsigned_compare(test)) then emit_branch_on_unsigned_compare(compare, holds, to)
              elsif (size = power_of_two_tested(test)) then emit_branch_on_bits_past(test, size, holds, to)
              elsif comparison?(test) then emit_branch_on_comparison(test, holds, to)
              elsif skippable_join?(test) then emit_branch_on_join(test, holds, to)
              else emit_branch_on_value(test, holds, to)
              end
            end
          end

          # Both ends of a place in one compare. Read unsigned, a number below nought is bigger than any that
          # is not, so `n >= 0 && n < size` is `n < size` unsigned, and `n < 0 || n >= size` is its opposite
          # (GBATEK, "ARM Opcodes: Data Processing" and "ARM Condition Field"). +compare+ is the comparison
          # to make unsigned, and the test is its answer.
          def emit_branch_on_unsigned_compare(compare, holds, label)
            when_true, when_false = UNSIGNED_COMPARISONS.fetch(compare.op)
            emit_compare_setting_flags(compare)
            @emitter.emit_branch(:bcond, label, cond: holds ? when_true : when_false)
          end

          # The comparison that, made unsigned, answers as +test+ does, where +test+ asks whether a number is in
          # a run from nought up, or nil: `n >= 0 && n < size` and `n < 0 || n >= size`.
          def unsigned_compare(test)
            return nil unless join?(test) && comparison?(test.lhs) && comparison?(test.rhs) && Expressions.changes_nothing?(test)

            ends = [test.lhs, test.rhs]
            sign = ends.find { |one| sign_test?(one, join: test.op) } or return nil
            other = ends.find { |one| !one.equal?(sign) }
            other if far_end_test?(other, join: test.op) && sign.lhs.same_shape?(other.lhs)
          end

          # Is +test+ the near end of a run from nought: `n >= 0` of two tests that must both hold, or `n < 0`
          # of two of which one must?
          def sign_test?(test, join:)
            fixed = @primitives.const_int(test.rhs)
            join == :and ? [[:>=, 0], [:>, -1]].include?([test.op, fixed]) : [[:<, 0], [:<=, -1]].include?([test.op, fixed])
          end

          # Is +test+ the far end, against a number that is never below nought?
          def far_end_test?(test, join:)
            return false unless (join == :and ? %i[< <=] : %i[>= >]).include?(test.op)

            fixed = @primitives.const_int(test.rhs)
            fixed ? !fixed.negative? : test.rhs.kind == :list_len
          end

          # The same for a size that is a power of two, asked by its bits: `n & -8` is nought for 0 to 7 and for
          # no other number.
          def emit_branch_on_bits_past(test, size, holds, label)
            number = emit_operand(test.lhs.lhs)
            @lowering.measure_value(test.rhs) { @emitter.emit(ASM.cmp_imm(number, size)) }
            @emitter.emit_branch(:bcond, label, cond: holds == (test.op == :!=) ? :hs : :lo)
          end

          # The size that +test+ asks such a question of, or nil.
          def power_of_two_tested(test)
            return nil unless comparison?(test) && %i[== !=].include?(test.op) && @primitives.const_int(test.rhs)&.zero?

            masked = test.lhs
            return nil unless masked.kind == :binop && masked.op == :&

            size = -(@primitives.const_int(masked.rhs) || 0)
            size if size.positive? && size.nobits?(size - 1) && size <= Int32::MAX
          end

          def comparison?(node) = node.kind == :binop && COMPARISONS.key?(node.op)
          def join?(node) = node.kind == :binop && %i[and or].include?(node.op)
          def skippable_join?(node) = join?(node) && Expressions.changes_nothing?(node.rhs)

          # `test == 0` is how `!`, `unless` and `while` turn a test round. A plain number compared
          # with nought is not one: that is an ordinary comparison, and shorter as one.
          def turned_round?(node)
            return false unless node.kind == :binop && node.op == :== && @primitives.const_int(node.rhs)&.zero?

            test = node.lhs
            comparison?(test) || join?(test) || test.kind == :chance
          end

          def emit_branch_on_comparison(test, holds, label)
            when_true, when_false = COMPARISONS.fetch(test.op)
            emit_compare_setting_flags(test)
            @emitter.emit_branch(:bcond, label, cond: holds ? when_true : when_false)
          end

          def emit_branch_on_join(join, holds, label)
            answer_one_side_settles = join.op == :or
            if holds == answer_one_side_settles
              emit_branch_when(join.lhs, holds: holds, to: label)
              emit_branch_when(join.rhs, holds: holds, to: label)
            else
              past = @emitter.gensym
              emit_branch_when(join.lhs, holds: !holds, to: past)
              emit_branch_when(join.rhs, holds: holds, to: label)
              @emitter.place_label(past)
            end
          end

          def emit_branch_on_value(node, holds, label)
            @lowering.value(node)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, label, cond: holds ? :ne : :eq)
          end

          # Set the flags from lhs - rhs. A small number on the right rides inside the compare.
          def emit_compare_setting_flags(node)
            fixed = @primitives.const_int(node.rhs)
            if fixed && SMALL_NUMBERS.cover?(fixed)
              @lowering.value(node.lhs)
              @lowering.measure_value(node.rhs) { @emitter.emit(ASM.cmp_imm(ACC, fixed)) }
            else
              left, right = emit_sides(node)
              @emitter.emit(ASM.cmp_reg(left, right))
            end
          end

          # What an instruction can carry inside itself in every case.
          SMALL_NUMBERS = (0..0xFF)

          # Shift by a count the game works out. r1 holds the number, r0 the count.
          #
          # The chip shifts by a register directly, and its own rule for a big count is
          # nearly the one the IR promises: it reads the LOW BYTE of the count, so 32 or
          # more empties the number, and a negative count — whose low byte is a large
          # number — empties it too. Nearly, because a count of exactly 256 has a low
          # byte of zero and would shift by nothing at all.
          #
          # Comparing UNSIGNED settles both ends in one stroke. Every count outside
          # 0...32, negative ones included, reads as huge that way and is pinned at 32,
          # which is the count that empties the number. Two instructions, no branch.
          def emit_shift_by_value(direction)
            @emitter.emit(ASM.cmp_imm(ACC, Int32::BITS))
            @emitter.emit(ASM.mov_imm_cond(:hs, ACC, Int32::BITS))
            @emitter.emit(if direction == :left
                            ASM.mov_reg_lsl_reg(ACC, TMP, ACC)
                          else
                            ASM.mov_reg_asr_reg(ACC, TMP, ACC) # down, keeping the sign
                          end)
          end

          # Every bit of a number the other way round — one instruction, which is why
          # this is its own node rather than an exclusive-or with all ones.
          def eval_bit_not(node)
            @lowering.value(node.operand)
            @emitter.emit(ASM.mvn_reg(ACC, ACC))
          end

          # How far a number is from nought: turned round only when it is below nought, which
          # the chip does in one instruction that runs only when the compare found "less".
          def eval_absolute(node)
            @lowering.value(node.operand)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit(ASM.rsb_imm_cond(:lt, ACC, ACC, 0))
          end

          # A number held inside a range: the floor if it is below it, then the ceiling if it
          # is above that — the order the `clamp` statement takes, which lowers through here.
          # An end that is the farthest a whole number reaches is not tested (ClampEnds).
          def eval_clamped(node)
            @lowering.value(node.operand)
            emit_clamp_acc_bound(node.min, cond: :ge) if ClampEnds.floor_tested?(node.min)   # below the floor? take the floor
            emit_clamp_acc_bound(node.max, cond: :le) if ClampEnds.ceiling_tested?(node.max) # above the ceiling? take the ceiling
          end

          # Replace r0 with +bound+ unless the comparison against it already holds.
          #
          # A bound the program works out as it runs is evaluated with the value being held
          # waiting on the stack, the same way a binary operation holds one side while it
          # computes the other. A bound that is a plain number skips all that and loads
          # straight into a register.
          def emit_clamp_acc_bound(bound, cond:)
            if (fixed = @primitives.const_int(bound))
              @emitter.emit_number(TMP, fixed)
            else
              @emitter.emit(ASM.push(ACC))         # hold the value being clamped
              @lowering.value(bound)               # r0 = the bound
              @emitter.emit(ASM.mov_reg(TMP, ACC)) # r1 = the bound
              @emitter.emit(ASM.pop(ACC))          # r0 = the value again
            end

            keep = @emitter.gensym
            @emitter.emit(ASM.cmp_reg(ACC, TMP))
            @emitter.emit_branch(:bcond, keep, cond: cond)
            @emitter.emit(ASM.mov_reg(ACC, TMP))
            @emitter.place_label(keep)
          end

          # An operation against a number written into the program — the cases the
          # backend can settle at build time instead of leaving to the console. Returns
          # true when it handled the node, false when the general path has to.
          #
          # This is a lowering trick, not an IR one: the tree still holds a divide, and a
          # backend that would rather not do any of this is free to ignore it. Nothing
          # the author writes mentions a shift or a reciprocal, which is the point — the
          # speed comes from the compiler, not from asking a Ruby programmer to think in
          # bits.
          def emit_constant_binop(node)
            value = @primitives.const_int(node.rhs)
            return false unless value

            case node.op
            when :+, :- then emit_small_add_or_subtract(node, value)
            when :/ then emit_constant_divide(node.lhs, value)
            when :* then emit_constant_multiply(node.lhs, value)
            when :% then emit_constant_modulo(node.lhs, value)
            when :&, :|, :^ then emit_constant_bitwise(node.lhs, value, node.op)
            when :<< then emit_constant_shift_left(node.lhs, value)
            when :>> then emit_constant_shift_right(node.lhs, value)
            else false
            end
          end

          # x + n and x - n for a small n, which rides inside the instruction; x + 0 and x - 0 are x,
          # and cost nothing more (a box's bottom with no distance to it, a key with nothing added).
          def emit_small_add_or_subtract(node, value)
            return false unless SMALL_NUMBERS.cover?(value)

            if value.zero?
              @lowering.value(node.lhs)
              return true
            end

            source = emit_operand(node.lhs)
            @lowering.measure_value(node.rhs) do
              @emitter.emit(node.op == :+ ? ASM.add_imm(ACC, source, value) : ASM.sub_imm(ACC, source, value))
            end
            true
          end

          # The register +lhs+ is read from by the one instruction that works on it: the register a
          # variable is held in for the moment (Primitives#held_register, a loop's count), read
          # straight into that instruction, or else ACC with +lhs+ worked out into it. The held
          # register is only read, so the variable's register is never changed. A loop's count
          # times a number it keeps stepped in a register of its own
          # (Primitives#held_product_register) is read from that register the same way.
          def emit_operand(lhs)
            held = lhs.kind == :var_ref ? @primitives.held_register(lhs.name) : @primitives.held_product_register(lhs)
            return held if held

            @lowering.value(lhs)
            ACC
          end

          # `&`, `|` and `^` give the same answer whichever way round they are written,
          # so a number written into the program is moved to the RIGHT, where the
          # constant path below can see it. `0x0F & flags` is a shape people write —
          # Ruby lets a number stand on the left of these three — and this is what makes
          # it cost what `flags & 0x0F` costs instead of putting both sides through the
          # stack. Nothing else here is turned round: dividing and shifting mean
          # different things the other way about.
          COMMUTES = %i[& | ^].freeze

          def constant_on_right(node)
            return node unless COMMUTES.include?(node.op)
            return node if @primitives.const_int(node.lhs).nil? || @primitives.const_int(node.rhs)

            Build.binop(node.op, node.rhs, node.lhs)
          end

          # A mask, an or, or an exclusive-or against a number written into the program
          # — which is nearly every one a game writes, since the shape of packed data is
          # settled long before the game runs.
          #
          # The number rides inside the instruction when it is small enough and is
          # loaded into a register first when it is not: one instruction or two, against
          # the five the general path spends putting both sides through the stack.
          def emit_constant_bitwise(lhs, value, op)
            source = emit_operand(lhs)
            if SMALL_NUMBERS.cover?(value)
              @emitter.emit(case op
                            when :& then ASM.and_imm(ACC, source, value)
                            when :| then ASM.orr_imm(ACC, source, value)
                            else ASM.eor_imm(ACC, source, value)
                            end)
            else
              @emitter.emit_number(TMP, value)
              @emitter.emit(case op
                            when :& then ASM.and_reg(ACC, source, TMP)
                            when :| then ASM.orr_reg(ACC, source, TMP)
                            else ASM.eor_reg(ACC, source, TMP)
                            end)
            end
            true
          end

          # x << n for an n written into the program: one instruction, and none at all
          # for a shift of nothing. A count that empties the number is settled here
          # rather than emitted — going up there is nothing left, so nothing is what
          # gets loaded.
          def emit_constant_shift_left(lhs, count)
            @lowering.value(lhs)
            if Int32.shift_count_in_range?(count)
              @emitter.emit(ASM.lsl_imm(ACC, ACC, count)) if count.positive?
            else
              @emitter.emit_number(ACC, 0)
            end
            true
          end

          # x >> n, likewise one instruction. Going off the end downward leaves the sign
          # filling the whole register, and a shift by 31 is exactly that — 0 for a
          # number that was positive, -1 for one that was negative — so even the count
          # nobody meant to write costs the same single instruction.
          def emit_constant_shift_right(lhs, count)
            @lowering.value(lhs)
            places = Int32.shift_count_in_range?(count) ? count : Int32::BITS - 1
            @emitter.emit(ASM.asr_imm(ACC, ACC, places)) if places.positive?
            true
          end

          # How many bits +value+ is a power of two of, or nil if it isn't one. Only
          # positive powers: 1 has nothing to shift, and a negative number is turned
          # positive before it gets here.
          def power_of_two_bits(value) = ConstantDivisor.power_of_two_bits(value)

          # x / d for a d written into the program. A power of two is a shift; a negative
          # divisor is the same division with the answer flipped (truncation is symmetric
          # about zero, so flipping after is the same as dividing by the negative); and
          # anything else multiplies by a reciprocal worked out at build time. Only 1, -1
          # and 0 are left to the divide routine — the first two have nothing to gain,
          # and the third has no answer to find, so it gets the one every backend gives
          # (see IR::Int32.quotient_by_zero).
          def emit_constant_divide(lhs, divisor)
            return false if divisor.abs <= 1

            if divisor.negative?
              emit_constant_divide(lhs, divisor.abs)
              @emitter.emit(ASM.rsb_imm(ACC, ACC, 0))
              return true
            end

            bits = power_of_two_bits(divisor)
            return emit_divide_by_power_of_two(lhs, bits) if bits

            emit_reciprocal_divide(lhs, divisor)
          end

          # x * d — a power of two is a shift, and anything else is already a single
          # multiply instruction, so there is nothing to improve on.
          # Whether a multiply by +factor+ is one instruction: a shift, or the number shifted and
          # added to or taken from itself (#emit_multiply_by_shifted_sum). Any other factor is
          # loaded into a register and multiplied by, two instructions and a slower one.
          def self.one_instruction_factor?(factor)
            above = ConstantDivisor.power_of_two_bits(factor - 1)
            below = ConstantDivisor.power_of_two_bits(factor + 1)
            !ConstantDivisor.power_of_two_bits(factor).nil? || factor == -1 || above&.positive? || (below && below >= 2) || false
          end

          def emit_constant_multiply(lhs, factor)
            bits = power_of_two_bits(factor)
            return emit_multiply_by_power_of_two(lhs, bits) if bits

            emit_multiply_by_shifted_sum(lhs, factor)
          end

          # x * -1, x * (2**k + 1) and x * (2**k - 1) in one instruction, the barrel shifter adding
          # or taking the number shifted up from itself (GBATEK, "ARM Opcodes: Data Processing"):
          # what `i * 3` and `100 - i` come to where a counted loop works a number out from its count
          # (PlainRuby::Counts::KnownRounds). A MUL by a number in a register is two instructions,
          # the number loaded first, and a cycle or more of its own. Any other factor is not handled.
          def emit_multiply_by_shifted_sum(lhs, factor)
            above = power_of_two_bits(factor - 1)
            below = power_of_two_bits(factor + 1)
            return false unless factor == -1 || above&.positive? || (below && below >= 2)

            source = emit_operand(lhs)
            @emitter.emit(if factor == -1 then ASM.rsb_imm(ACC, source, 0)
                          elsif above&.positive? then ASM.add_reg_lsl(ACC, source, source, above)
                          else ASM.rsb_reg_lsl(ACC, source, source, below)
                          end)
            true
          end

          # x / 2**bits, truncating toward zero — the meaning `/` has everywhere else
          # here, and what the console's BIOS divide would have given.
          #
          # A plain arithmetic shift is not that. It rounds toward minus infinity, so
          # -7 >> 2 is -2 where -7 / 4 is -1. The fix is to nudge a negative numerator up
          # by one less than the divisor before shifting, and the sign of the number is
          # itself available as a shift: shifting right by 31 leaves all ones for a
          # negative and all zeros for anything else. Three instructions, no branch, and
          # no call.
          def emit_divide_by_power_of_two(lhs, bits)
            @lowering.value(lhs)
            @emitter.emit(ASM.asr_imm(TMP, ACC, 31))                  # r1 = -1 when negative, else 0
            @emitter.emit(ASM.add_reg_lsr(ACC, ACC, TMP, 32 - bits))  # + (2**bits - 1) when negative
            @emitter.emit(ASM.asr_imm(ACC, ACC, bits))
            true
          end

          # x / d by multiplying instead of dividing (see IR::ConstantDivisor for how the
          # multiplier is found, and its #quotient for the steps these instructions take).
          #
          # SMULL multiplies two 32-bit numbers and keeps the whole 64-bit product across
          # a register pair. Multiplying by a number close to 2**k/d and keeping only the
          # high word is a division by 2**32 for free — the low word is simply not read —
          # so what is left is to shift the high word down the rest of the way.
          #
          # The last instruction is the truncation. The shift has rounded toward minus
          # infinity, and `/` rounds toward zero, so a negative answer is one too low:
          # adding its own top bit (0 for a positive answer, 1 for a negative one) puts it
          # right. The numerator stays in r2 the whole way, because it is needed again
          # both for the correction some divisors want and by the wrap below.
          def emit_reciprocal_divide(lhs, divisor)
            recipe = ConstantDivisor.recipe_for(divisor)
            @lowering.value(lhs)
            @emitter.emit(ASM.mov_reg(SPARE, ACC))                      # r2 = the numerator, kept
            @emitter.emit_number(TMP, recipe.multiplier)
            @emitter.emit(ASM.smull(ACC, HIGH, TMP, SPARE))             # r3:r0 = multiplier * numerator
            @emitter.emit(ASM.add_reg(HIGH, HIGH, SPARE)) if recipe.add_numerator
            @emitter.emit(ASM.asr_imm(HIGH, HIGH, recipe.shift)) if recipe.shift.positive?
            @emitter.emit(ASM.add_reg_lsr(ACC, HIGH, HIGH, 31))         # toward zero, not toward minus infinity
            true
          end

          # x % d for a d written into the program, with Ruby's meaning (see
          # IR::Int32.mod): the answer takes the sign of the divisor, so it lands in
          # 0...d for a positive d and in -d...0 for a negative one.
          def emit_constant_modulo(lhs, divisor)
            size = divisor.abs
            return false if size <= 1

            bits = power_of_two_bits(size)
            bits ? emit_wrap_to_power_of_two(lhs, bits) : emit_reciprocal_modulo(lhs, size)
            emit_wrap_to_negative_range(size) if divisor.negative?
            true
          end

          # x % 2**bits, with Ruby's meaning. Keeping the low bits of a two's-complement
          # number is that answer for a positive power of two, sign and all: -1 keeps all
          # its low bits and comes out as the range's top value.
          def emit_wrap_to_power_of_two(lhs, bits)
            @lowering.value(lhs)
            emit_and_mask(ACC, (1 << bits) - 1)
            true
          end

          # What is left over after dividing by a size written into the program.
          #
          # There is no leftover to collect here — the reciprocal divide never computes
          # one — so it is worked back out: the quotient times the size, taken off the
          # numerator that r2 still holds. That answer carries the sign of the numerator
          # and Ruby's carries the sign of the divisor, so one size is added back when the
          # numerator was negative. The number's own top bit shows whether it was, which
          # makes the correction three instructions and no branch.
          def emit_reciprocal_modulo(lhs, size)
            emit_reciprocal_divide(lhs, size)
            @emitter.emit_number(TMP, size)
            @emitter.emit(ASM.mul(HIGH, ACC, TMP))         # r3 = quotient * size
            @emitter.emit(ASM.sub_reg(ACC, SPARE, HIGH))   # r0 = numerator - that = the leftover
            @emitter.emit(ASM.asr_imm(SPARE, ACC, 31))     # r2 = -1 when the leftover is negative
            @emitter.emit(ASM.and_reg(SPARE, SPARE, TMP))  # r2 = one size, but only then
            @emitter.emit(ASM.add_reg(ACC, ACC, SPARE))
          end

          # Turn a wrap onto 0...size into a wrap onto -size...0, which is what Ruby's `%`
          # gives for a negative divisor. Every answer but zero moves down by one size;
          # zero stays zero, which is the only reason this needs a branch at all.
          def emit_wrap_to_negative_range(size)
            @emitter.emit_number(TMP, size)
            done = @emitter.gensym
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, done, cond: :eq)
            @emitter.emit(ASM.sub_reg(ACC, ACC, TMP))
            @emitter.place_label(done)
          end

          # x * 2**bits — one instruction, and exact: the low 32 bits of the product are
          # what a multiply would have left anyway.
          def emit_multiply_by_power_of_two(lhs, bits)
            source = emit_operand(lhs)
            @emitter.emit(ASM.lsl_imm(ACC, source, bits))
            true
          end

          # AND a register with a mask, loading the mask first when it is too big to ride
          # along inside the instruction (anything past 8 bits).
          def emit_and_mask(reg, mask)
            if mask <= 0xFF
              @emitter.emit(ASM.and_imm(reg, reg, mask))
            else
              @emitter.emit_number(TMP, mask)
              @emitter.emit(ASM.and_reg(reg, reg, TMP))
            end
          end

          # Multiply two numbers carrying the same fraction bits, forming the product
          # at full width so it can't overflow on the way (see IR::Int32.mul_fix).
          #
          # The chip has the instruction for this: SMULL gives the whole 64-bit answer
          # across a pair of registers, where plain MUL keeps only the low half. What's
          # left is to shift that 64-bit value right by the fraction bits and keep the
          # low 32 — which is two more instructions, because ARM can fold a shift into
          # an ORR for free: take the low word shifted down, then OR in the bits that
          # fall out of the bottom of the high word. No software helper, no loop.
          #
          # r2/r3 take the product (they're scratch inside an expression), leaving the
          # answer in the accumulator like every other value.
          def eval_mul_fix(node)
            @lowering.value(node.lhs)
            @emitter.emit(ASM.push(ACC))
            @lowering.value(node.rhs)
            @emitter.emit(ASM.pop(TMP))                        # r1 = lhs, r0 = rhs
            @emitter.emit(ASM.smull(SPARE, HIGH, ACC, TMP))    # r3:r2 = lhs * rhs, all 64 bits of it

            case node.fraction_bits
            when 0 then @emitter.emit(ASM.mov_reg(ACC, SPARE)) # nothing to shift off — the low word is the answer
            when 32 then @emitter.emit(ASM.mov_reg(ACC, HIGH)) # shifted right by a whole word — the high one is
            else
              bits = node.fraction_bits
              @emitter.emit(ASM.lsr_imm(ACC, SPARE, bits))                  # r0 = the low word, shifted down
              @emitter.emit(ASM.orr_reg_lsl(ACC, ACC, HIGH, 32 - bits))     # + the high word's bits sliding in
            end
          end

          # Divide one number holding a fraction by another (see IR::Int32.div_fix).
          #
          # When the numerator is written into the program it can be widened at build
          # time, and then this is an ordinary division — which is the shape a wall
          # height or a scale factor usually has, and it keeps all of that path's own
          # shortcuts. Otherwise the widening has to happen as the program runs, across
          # two registers, which is what the second routine is for.
          def eval_div_fix(node)
            numerator = @primitives.const_int(node.lhs)
            if @divide.folds_to_plain_divide?(node)
              return eval_binop(Build.binop(:/, Build.int(numerator << node.fraction_bits),
                                            node.rhs))
            end

            emit_divide_fix_operands(node)
            @divide.emit_call_divide_fix_routine(node.fraction_bits)
          end

          # Leave a fraction divide's two sides where its routine takes them.
          def emit_divide_fix_operands(divide)
            @lowering.value(divide.lhs)
            @emitter.emit(ASM.push(ACC))
            @lowering.value(divide.rhs)
            @emitter.emit(ASM.pop(TMP)) # r1 = the numerator, r0 = the divisor
          end

          # Divide by a power of two, rounding down (see IR::Int32.shift_right).
          #
          # This is where that operation earns its own node. The chip has no divide
          # instruction at all — an ordinary `/` traps into a BIOS routine — but
          # dropping the low bits of a register is a shift, and ARM does a shift as part
          # of moving the register. So the whole thing is one instruction, against a
          # call for the division that would otherwise be written here.
          def eval_shift_right(node)
            return if emit_divide_fix_made_whole(node)

            @lowering.value(node.operand)
            bits = node.bits
            @emitter.emit(ASM.asr_imm(ACC, ACC, bits)) if bits.positive? # shifting by none is nothing to do
          end

          # A fraction divide made whole straight away — `(a / b).to_i`, or `(a / b + 0.5).to_i`
          # for the nearest — has its fraction's steps left out (see
          # Divide#emit_call_divide_fix_whole). Only where the routine would run them anyway:
          # a numerator the build widens itself is an ordinary division already. Returns
          # true when it handled the node.
          def emit_divide_fix_made_whole(node)
            divide, rounding = match_divide_fix_made_whole(node)
            return false unless divide
            return false if @divide.folds_to_plain_divide?(divide)

            emit_divide_fix_operands(divide)
            @divide.emit_call_divide_fix_whole(widen: divide.fraction_bits - node.bits, drop: node.bits,
                                               rounding: rounding)
            true
          end

          # The fraction divide under a shift and how it is rounded, as a pair [divide,
          # :down or :nearest], or nil when the shift is over something else. The divide has
          # to keep at least the bits the shift drops, and the half added is exactly half of
          # what the shift drops.
          def match_divide_fix_made_whole(node)
            drop = node.bits
            return nil unless Divide::WHOLE_DROPS.cover?(drop)

            operand = node.operand
            divide, rounding = if operand.kind == :div_fix
                                 [operand, :down]
                               elsif operand.kind == :binop && operand.op == :+
                                 [divide_fix_beside_half(operand, drop), :nearest]
                               end
            return nil unless divide && divide.fraction_bits >= drop

            [divide, rounding]
          end

          # The fraction divide on one side of +sum+, when the other side is the half.
          def divide_fix_beside_half(sum, drop)
            half = 1 << (drop - 1)
            [[sum.lhs, sum.rhs], [sum.rhs, sum.lhs]].each do |divide, other|
              return divide if divide.kind == :div_fix && @primitives.const_int(other) == half
            end
            nil
          end

          # Divide by a value the game works out — the only division left that has to be
          # done as the program runs, since a divisor written into the program has had
          # its reciprocal found at build time.
          #
          # It goes to the shared routine (see Divide), which takes the numerator in r1
          # and the divisor in r0 — exactly where evaluating the two sides has already
          # left them, so there is nothing to shuffle. The quotient comes back in r0, our
          # accumulator, right where an expression's result belongs; the leftover in r1.
          def emit_division
            @divide.emit_call_divide_routine # r0 = lhs / rhs, r1 = what is left over
          end

          # What is left over after dividing by a size the game works out.
          #
          # The routine hands the leftover back in r1 alongside the quotient, so the
          # division itself costs nothing extra here. But it gives that leftover the sign
          # of the numerator, and Ruby's answer takes the sign of the divisor (see
          # IR::Int32.mod). When the two disagree — and only then — one divisor has to be
          # added back. Nothing here knows which sign the divisor has, so the two are
          # compared; where the size is written into the program that is settled at build
          # time instead. The divisor waits on the stack, since the routine is free to
          # use every scratch register.
          def emit_modulo
            @emitter.emit(ASM.push(ACC))                  # the divisor, needed once the answer is back
            @divide.emit_call_divide_routine
            @emitter.emit(ASM.mov_reg(ACC, TMP))          # r0 = the leftover, signed like the numerator
            @emitter.emit(ASM.pop(SPARE))                 # r2 = the divisor again

            done = @emitter.gensym
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, done, cond: :eq) # nothing left over: no signs to disagree
            @emitter.emit(ASM.eor_reg(HIGH, ACC, SPARE))  # do the two signs differ?
            @emitter.emit(ASM.cmp_imm(HIGH, 0))
            @emitter.emit_branch(:bcond, done, cond: :ge)
            @emitter.emit(ASM.add_reg(ACC, ACC, SPARE))
            @emitter.place_label(done)
          end

          # A comparison kept as a number yields 1 or 0: what a game stores or adds up. A test
          # that only decides a branch does not come here (see #emit_branch_when). Compare,
          # default the result to 0, and set it to 1 only when the comparison holds.
          def emit_comparison_as_number(node)
            emit_compare_setting_flags(node)
            done = @emitter.gensym
            @emitter.emit_number(ACC, 0)
            @emitter.emit_branch(:bcond, done, cond: COMPARISONS.fetch(node.op).last)
            @emitter.emit_number(ACC, 1)
            @emitter.place_label(done)
          end

          # `held` reads the key register and tests the button's bit. The register is
          # active-low, so the bit reads 0 while the button is down: TST sets the zero
          # flag exactly then, and we turn that into 1 (held) or 0 (not).
          def eval_held(button)
            return eval_any_held if button == IR::Buttons::ANY

            mask = BUTTON_BIT.fetch(button) do
              raise LoweringError, "unknown button #{button.inspect}"
            end
            @emitter.emit_number(TMP, REG_KEYINPUT)
            @emitter.emit(ASM.load_halfword(ACC, TMP))
            @emitter.emit(ASM.tst_imm(ACC, mask))         # zero flag set => button down
            done = @emitter.gensym
            @emitter.emit_number(ACC, 0)
            @emitter.emit_branch(:bcond, done, cond: :ne) # bit not zero => not held => leave 0
            @emitter.emit_number(ACC, 1)
            @emitter.place_label(done)
          end

          # `pressed` is the down-edge: a button that went down on a frame since the last pass,
          # as the screen's interrupt collected it (see #emit_collect_presses). Test its bit.
          def eval_pressed(button)
            return eval_any_pressed if button == IR::Buttons::ANY

            mask = BUTTON_BIT.fetch(button) do
              raise LoweringError, "unknown button #{button.inspect}"
            end
            @primitives.load_var(ACC, KEYS_PRESSED)
            @emitter.emit(ASM.and_imm(ACC, ACC, mask)) # bit zero => not a fresh press => 0
            emit_one_unless_zero
          end

          # Any button held: one test against all ten, not ten tests. The key register reads 0
          # for a button that is down, so it is turned over first, and the shift then throws
          # away everything but the ten button bits (the register's other bits turn into ones
          # when it is turned over). Whatever is left is a button that is down.
          def eval_any_held
            @emitter.emit_number(TMP, REG_KEYINPUT)
            @emitter.emit(ASM.load_halfword(ACC, TMP))
            @emitter.emit(ASM.mvn_reg(ACC, ACC))
            @emitter.emit(ASM.lsl_imm(ACC, ACC, 32 - KEY_MASK.bit_length))
            emit_one_unless_zero
          end

          # Any button pressed: the collected presses are kept the right way up and hold only
          # button bits, so any bit at all is a button that went down since the last pass.
          def eval_any_pressed
            @primitives.load_var(ACC, KEYS_PRESSED)
            emit_one_unless_zero
          end

          # ACC = 1 if it is not 0, else 0.
          def emit_one_unless_zero
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            done = @emitter.gensym
            @emitter.emit_number(ACC, 0)
            @emitter.emit_branch(:bcond, done, cond: :eq)
            @emitter.emit_number(ACC, 1)
            @emitter.place_label(done)
          end

          # Nothing down and nothing pressed before the game runs. Written rather than assumed,
          # because the console makes no promise about what its memory holds at power-on.
          def emit_input_init
            @emitter.emit_number(ACC, 0)
            @primitives.store_var(ACC, KEYS_SEEN)
            @primitives.store_var(ACC, KEYS_COLLECTED)
            @primitives.store_var(ACC, KEYS_PRESSED)
          end

          # Where the game loop begins: forget whatever was collected while the game set up. The
          # screen was off then, so nothing a player did had anything to answer. What was down
          # is forgotten as well, so a button held since the power came on is still one press,
          # on the first frame of the loop — the same as a game with nothing to set up.
          #
          # The screen's interrupt can arrive between these writes, and the order makes that
          # harmless: what has been seen is forgotten last, so whatever the interrupt does in
          # between, the next frame finds every button that is down as newly down.
          def emit_forget_presses
            @emitter.emit_number(ACC, 0)
            @primitives.store_var(ACC, KEYS_COLLECTED)
            @primitives.store_var(ACC, KEYS_PRESSED)
            @primitives.store_var(ACC, KEYS_SEEN)
          end

          # In the screen's interrupt, on every frame it shows: read the pad and add any button
          # that went down since the last frame to the collection. The interrupt keeps real
          # time whatever the game is doing, so a game that takes two frames a pass still has
          # the pad read sixty times a second, and a press made between two of its passes is
          # kept until a pass takes it. The pad's register is active-low, so it is turned round
          # and cut to the ten button bits.
          #
          # It uses r0 and r1 for the numbers and r12 for where the variables are. The console's
          # own interrupt code saves all three before it gets here and puts them back after, so
          # the game it interrupted finds its registers as it left them.
          #
          # ## The three words it keeps
          #
          #   pad register (active-low) --invert, keep ten bits--> down now
          #   down now & ~(down last frame)  = went down this frame
          #   collected |= went down this frame
          #
          # KEYS_SEEN is what was down at the last frame, KEYS_COLLECTED the presses waiting for
          # the game's next pass (#emit_latch_presses hands them over). A button held for many
          # frames is down in KEYS_SEEN every time, so it is collected once.
          def emit_collect_presses
            @emitter.emit_number(TMP, REG_KEYINPUT)         # r1 = the pad register's address
            @emitter.emit(ASM.load_halfword(ACC, TMP))      # r0 = the pad: a 0 bit is a button down
            @emitter.emit(ASM.mvn_reg(ACC, ACC))            # invert: 1 bit now means "down"
            @emitter.emit(ASM.lsl_imm(ACC, ACC, 22))        # drop everything above the
            @emitter.emit(ASM.lsr_imm(ACC, ACC, 22))        # ten button bits
            @primitives.load_var(TMP, KEYS_SEEN)            # r1 = what was down last frame
            @primitives.store_var(ACC, KEYS_SEEN)           # what is down now, for next frame
            @emitter.emit(ASM.mvn_reg(TMP, TMP))            # r1 = the buttons that were up last frame
            @emitter.emit(ASM.and_reg(ACC, ACC, TMP))       # down now and not last frame
            @primitives.load_var(TMP, KEYS_COLLECTED)       # r1 = presses already waiting
            @emitter.emit(ASM.orr_reg(ACC, ACC, TMP))       # keep those too
            @primitives.store_var(ACC, KEYS_COLLECTED)
          end

          # At the top of each pass: take what was collected as this pass's presses, and start
          # collecting again.
          #
          # This runs straight after the wait for the screen, which is to say straight after the
          # interrupt that collects — the next one is a whole frame away. Nothing else writes the
          # collection (a timer's or a line's interrupt never touches it), so the read and the
          # clear cannot be split by a press arriving between them, and interrupts need not be
          # held off for it.
          def emit_latch_presses
            @primitives.load_var(ACC, KEYS_COLLECTED)
            @primitives.store_var(ACC, KEYS_PRESSED)
            @emitter.emit_number(ACC, 0)
            @primitives.store_var(ACC, KEYS_COLLECTED)
          end
        end
      end
    end
  end
end
