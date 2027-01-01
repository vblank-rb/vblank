# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # The Super Nintendo's processor, one instruction at a time: an assembler for the 65816
        # (the WDC W65C816, the Ricoh 5A22 inside the console runs it), written so the lowering
        # reads like the assembly a person would write and never spells out an opcode by hand.
        #
        # The 65816 is the 6502 grown to 16 bits. It has three registers a program works with: A,
        # the accumulator every sum goes through, and X and Y, which count and index. Each is 8
        # or 16 bits wide, as two flags set: M for A and X for X and Y. REP clears flags and SEP
        # sets them, so `rep 0x30` makes all three 16 bits wide and `sep 0x20` makes A 8 bits.
        # How wide A is decides how many bytes an instruction's number takes (LDA #5 is two bytes
        # with an 8-bit A and three with a 16-bit one), so the assembler follows REP and SEP as it
        # writes, and `widths` sets what they are at a label code jumps to from elsewhere.
        #
        # Memory is reached with a 24-bit address: a bank (the top byte) and 64K inside it. An
        # instruction can name all 24 bits (long), 16 of them in the data bank (absolute), or 8 of
        # them on the direct page (a 256-byte window the lowering keeps its working numbers in).
        # There is no multiply or divide instruction: the console has small multiply and divide
        # units of its own, and the runtime uses them (Runtime::Int32).
        #
        # An Assembler writes one Section: a run of bytes with names for places in it (labels) and
        # holes still to fill (fixups) where an instruction names a place that may be in another
        # section. The Linker puts the sections in the cartridge and fills the holes. A section is
        # always placed whole inside one bank of the cartridge, so a branch or a JMP inside it
        # never has to leave the bank, which the processor cannot do without a long jump.
        #
        # How operands are written (each is an Operand, made by the helpers below):
        #
        #   5, -1, imm(5)                    a number: #5
        #   imm("table")                     the low 16 bits of where "table" is: #<table
        #   bank_of("table")                 the bank "table" is in: #^table
        #   direct(0x10)  direct_x(0x10)     $10, $10,X  on the direct page
        #   abs(0x0100)  abs_x  abs_y        $0100, $0100,X  in the data bank
        #   long("table")  long_x("table")   the 24-bit address of "table", and that plus X
        #   ind(0x10)  ind_y  ind_x          ($10), ($10),Y, ($10,X)
        #   ind_long(0x10)  ind_long_y       [$10], [$10],Y  (a 24-bit pointer on the direct page)
        #   stack(3)  stack_ind_y(3)         $03,S and ($03,S),Y
        #   :a                               the accumulator itself (ASL a, INC a)
        #
        # A label is a String (+plus+ adds to its address), so it can never be taken for a number.
        #
        #   asm.lda abs(0x0100)              # LDA $0100
        #   asm.adc 4                        # ADC #4
        #   asm.bne "loop"                   # back to "loop" unless the last result was nought
        class W65816
          Operand = Data.define(:mode, :value, :plus)

          # Raised for an instruction the processor does not have — a mistake in the lowering.
          class Error < StandardError; end

          # The eight sums on A, by mnemonic, and the opcode of each with a direct page operand
          # less five: every other way of naming the operand is a fixed step from it (the 65816's
          # opcode table, which keeps these eight in its odd columns).
          ALU = { ora: 0x00, and_a: 0x20, eor: 0x40, adc: 0x60, sta: 0x80, lda: 0xA0, cmp: 0xC0, sbc: 0xE0 }.freeze
          ALU_MODES = { ind_x: 0x01, stack: 0x03, dp: 0x05, ind_long: 0x07, imm: 0x09, abs: 0x0D, long: 0x0F,
                        ind_y: 0x11, ind: 0x12, stack_ind_y: 0x13, dp_x: 0x15, ind_long_y: 0x17, abs_y: 0x19,
                        abs_x: 0x1D, long_x: 0x1F }.freeze

          # The shifts and turns, and the steps from each one's opcode to its other forms.
          SHIFTS = { asl: 0x00, rol: 0x20, lsr: 0x40, ror: 0x60 }.freeze
          SHIFT_MODES = { dp: 0x06, a: 0x0A, abs: 0x0E, dp_x: 0x16, abs_x: 0x1E }.freeze

          # Every other instruction that takes an operand, by mnemonic and way of naming it.
          OPERATED = Ractor.make_shareable({
            inc: { a: 0x1A, dp: 0xE6, abs: 0xEE, dp_x: 0xF6, abs_x: 0xFE },
            dec: { a: 0x3A, dp: 0xC6, abs: 0xCE, dp_x: 0xD6, abs_x: 0xDE },
            ldx: { imm: 0xA2, dp: 0xA6, abs: 0xAE, dp_y: 0xB6, abs_y: 0xBE },
            ldy: { imm: 0xA0, dp: 0xA4, abs: 0xAC, dp_x: 0xB4, abs_x: 0xBC },
            stx: { dp: 0x86, abs: 0x8E, dp_y: 0x96 },
            sty: { dp: 0x84, abs: 0x8C, dp_x: 0x94 },
            stz: { dp: 0x64, dp_x: 0x74, abs: 0x9C, abs_x: 0x9E },
            cpx: { imm: 0xE0, dp: 0xE4, abs: 0xEC },
            cpy: { imm: 0xC0, dp: 0xC4, abs: 0xCC },
            bit: { imm: 0x89, dp: 0x24, abs: 0x2C, dp_x: 0x34, abs_x: 0x3C },
            tsb: { dp: 0x04, abs: 0x0C },
            trb: { dp: 0x14, abs: 0x1C },
            jmp: { abs: 0x4C, ind_abs: 0x6C, ind_abs_x: 0x7C },
            jml: { long: 0x5C, ind_long_abs: 0xDC },
            jsr: { abs: 0x20, ind_abs_x: 0xFC },
            jsl: { long: 0x22 },
            pei: { dp: 0xD4 },
            pea: { abs: 0xF4 }
          })

          # The instructions whose immediate number is as wide as A, and those as wide as X and Y.
          A_WIDE = (ALU.keys + [:bit]).freeze
          X_WIDE = %i[ldx ldy cpx cpy].freeze

          # The branches: one signed byte from the next instruction.
          BRANCHES = { bpl: 0x10, bmi: 0x30, bvc: 0x50, bvs: 0x70, bcc: 0x90, bcs: 0xB0, bne: 0xD0, beq: 0xF0,
                       bra: 0x80 }.freeze

          # Each conditional branch's opposite, for a branch too far for one byte (#branch_long).
          OPPOSITES = { bpl: :bmi, bmi: :bpl, bvc: :bvs, bvs: :bvc, bcc: :bcs, bcs: :bcc, bne: :beq, beq: :bne }.freeze

          # What changes what X or a holds (#x_holds, #accumulator_holds): the instructions that write it, those that write
          # memory, those that call (whatever is called can do either), and those that never go on to
          # the next instruction, past which X is whatever the way in to the next label brings.
          WRITES_X = %i[tax tsx tyx plx inx dex xce plp ldx].freeze
          WRITES_MEMORY = %i[sta stx sty stz inc dec tsb trb asl lsr rol ror].freeze
          CALLS = %i[jsr jsl].freeze
          # The direct page moved: every direct page address, the noted variable's and the stores
          # #store_misses? reads as plain addresses, means another place.
          MOVES_DIRECT_PAGE = %i[tcd pld].freeze
          ENDS = %i[rts rtl rti stp jmp jml].freeze
          # What changes A (#accumulator_holds): a load or a sum into it, and each of these on A itself.
          WRITES_A = %i[lda ora and_a eor adc sbc txa tya tdc tsc pla xba xce plp].freeze
          CHANGES_A_IN_PLACE = %i[inc dec asl lsr rol ror].freeze

          # What changes Y (#y_changes): the instructions that write it, and those that call or leave
          # (an RTL to an address pushed is how a routine is called from a table), whatever runs then
          # being free to. A block copy steps it, and REP or SEP of the index width cuts it.
          WRITES_Y = %i[ldy tay txy ply iny dey xce plp].freeze

          # What leaves the N and Z flags telling of all 16 bits of A (#flags_of_a?): a load or a sum
          # into a 16-bit A, and each of the shifts and steps on A itself, set them from the answer;
          # these others leave the flags and A as they are (fullsnes, "CPU 65XX Microprocessor").
          # TAX and TAY set N and Z from the index register they write, which is A's 16 bits only
          # while X and Y are 16 bits wide; with 8-bit index registers they tell of A's low byte.
          SETS_FLAGS_OF_A = %i[lda ora and_a eor adc sbc txa tya tdc tsc pla].freeze
          KEEPS_FLAGS = %i[sta stx sty stz pha phx phy phb phd phk clc sec].freeze
          KEEPS_FLAGS_WHILE_X_WIDE = %i[tax tay].freeze

          # What X and A are noted to hold (#x_holds, #accumulator_holds), each nil when it is not known.
          Held = Data.define(:x, :a)
          NOTHING_HELD = Held.new(x: nil, a: nil)

          # What X and A hold past an instruction that never goes on to the next one.
          GONE = :gone

          # The ways of naming a place in memory a store's address is written in the instruction,
          # and the first address of the console's registers, which are not memory (a store there
          # can start a copy into memory).
          WRITTEN_PLACES = %i[dp abs].freeze
          REGISTERS_FROM = 0x2100

          # The ways of naming a place by its whole 24-bit address, and where work RAM the low banks
          # do not show starts and ends (#store_misses?).
          FAR_PLACES = %i[long long_x].freeze
          FAR_WORK_RAM_BANK = 0x7E0000
          FAR_WORK_RAM_FROM = 0x2000
          WORK_RAM_END = 0x7FFFFF

          # A long branch is the opposite branch and a BRL; a short one, the branch alone. A jump
          # (#jump) is a BRL alone, and its short form a BRA.
          LONG_BRANCH_BYTES = 5
          JUMP_BYTES = 3
          SHORT_BRANCH_BYTES = 2

          # Where #branch_long or #jump wrote one, its condition (:bra for a jump), and the label it
          # goes to.
          LongBranch = Data.define(:at, :condition, :label) do
            # The bytes it takes while long.
            def long_bytes = condition == :bra ? JUMP_BYTES : LONG_BRANCH_BYTES
          end

          # The one-byte instructions that take no operand.
          SINGLES = {
            clc: 0x18, sec: 0x38, cli: 0x58, sei: 0x78, cld: 0xD8, sed: 0xF8, clv: 0xB8,
            tax: 0xAA, tay: 0xA8, txa: 0x8A, tya: 0x98, tsx: 0xBA, txs: 0x9A, txy: 0x9B, tyx: 0xBB,
            tcd: 0x5B, tdc: 0x7B, tcs: 0x1B, tsc: 0x3B, xba: 0xEB, xce: 0xFB,
            pha: 0x48, pla: 0x68, phx: 0xDA, plx: 0xFA, phy: 0x5A, ply: 0x7A, php: 0x08, plp: 0x28,
            phb: 0x8B, plb: 0xAB, phd: 0x0B, pld: 0x2B, phk: 0x4B,
            inx: 0xE8, iny: 0xC8, dex: 0xCA, dey: 0x88,
            rts: 0x60, rtl: 0x6B, rti: 0x40, nop: 0xEA, wai: 0xCB, stp: 0xDB
          }.freeze

          # A place named in an instruction, filled in once everything is placed (Sections::Fixup).
          # Its +kind+ here is :abs (the low 16 bits of its address), :long (all 24), :bank (the top
          # 8), :relative (a branch's distance from the next instruction, one signed byte) or
          # :relative_long (BRL's and PER's, two).
          Fixup = Sections::Fixup

          # A named run of bytes (Sections::Section). Its +home+ here is :first for the cartridge's
          # first bank, where the processor starts and its interrupts land, or :any.
          Section = Sections::Section
          Holding = Sections::Holding

          attr_reader :bytes

          # How many instructions written so far can change Y (WRITES_Y): a lowering keeping a number
          # in Y over a run of code reads it before and after, and the number is still there when the
          # two agree.
          attr_reader :y_changes

          # How many instructions written so far can change memory other than the stack
          # (WRITES_MEMORY, CALLS), counted as #y_changes is: a number kept in a working number over
          # a run of code that adds none is still there after it.
          attr_reader :memory_changes

          def initialize(name, home: :any, holds: nil)
            @name = name
            @home = home
            @holds = holds
            @bytes = +"".b
            @labels = {}
            @fixups = []
            @long_branches = []
            @wide_a = true
            @wide_x = true
            @held = NOTHING_HELD
            @y_changes = 0
            @memory_changes = 0
            @held_at_branches = Hash.new { |states, label| states[label] = [] }
            @joins = {}
            @flags_of_a = false
            @last_store = nil
          end

          # --- operands ---

          def imm(value, plus = 0) = Operand.new(:imm, value, plus)
          def bank_of(label) = Operand.new(:imm_bank, label, 0)
          def direct(value) = Operand.new(:dp, value, 0)
          def direct_x(value) = Operand.new(:dp_x, value, 0)
          def direct_y(value) = Operand.new(:dp_y, value, 0)
          def abs(value, plus = 0) = Operand.new(:abs, value, plus)
          def abs_x(value, plus = 0) = Operand.new(:abs_x, value, plus)
          def abs_y(value, plus = 0) = Operand.new(:abs_y, value, plus)
          def long(value, plus = 0) = Operand.new(:long, value, plus)
          def long_x(value, plus = 0) = Operand.new(:long_x, value, plus)
          def ind(value) = Operand.new(:ind, value, 0)
          def ind_x(value) = Operand.new(:ind_x, value, 0)
          def ind_y(value) = Operand.new(:ind_y, value, 0)
          def ind_long(value) = Operand.new(:ind_long, value, 0)
          def ind_long_y(value) = Operand.new(:ind_long_y, value, 0)
          def stack(value) = Operand.new(:stack, value, 0)
          def stack_ind_y(value) = Operand.new(:stack_ind_y, value, 0)
          def ind_abs(value, plus = 0) = Operand.new(:ind_abs, value, plus)
          def ind_abs_x(value, plus = 0) = Operand.new(:ind_abs_x, value, plus)
          def ind_long_abs(value, plus = 0) = Operand.new(:ind_long_abs, value, plus)

          # --- the section ---

          # Where the next byte goes, counted from the start of this section.
          def here = @bytes.bytesize

          # Names the next byte. A name is the whole program's: two sections cannot share one.
          #
          # With +join+, the label is only ever reached from above it: by falling through and by
          # branches written before it, never by one written after (the end of a test, the place past
          # its other side). What X and A hold there is then what they held on every way in, when
          # those agree (#x_holds, #accumulator_holds). Any other label can be reached from anywhere, so
          # neither is known there.
          def label(name, join: false)
            name = name.to_s
            raise Error, "label #{name} is placed twice" if @labels.key?(name)

            @labels[name] = here
            @flags_of_a = false
            ways_in = @held_at_branches.delete(name) || []
            ways_in << @held unless @held == GONE
            @held = Held.new(x: agreed(ways_in.map(&:x), join), a: agreed(ways_in.map(&:a), join))
            @joins[name] = true if join
            name
          end

          # What X holds, as the lowering noted it (#note_x_holds), or nil when it is not known. The
          # lowering reads a slot of a list at X, and X is the slot's number times the slot's width,
          # worked out from a variable: two reads of one variable's slot one after the other need only
          # the first to set X. The note is forgotten as soon as anything could make it untrue: an
          # instruction that writes X, a store to the variable it came from (or one whose address is not
          # written in the instruction, or to the console's registers, which can start a copy into
          # memory), a call, and a label anything could jump to.
          def x_holds = (@held.x unless @held == GONE)

          # Notes that X holds +key+ (an Array the lowering makes, starting with the address of the
          # variable it was worked out from) until something changes X or that variable.
          def note_x_holds(key) = (@held = Held.new(x: key, a: accumulator_holds))

          # What a holds, as the lowering noted it (#note_accumulator_holds): the address of a variable whose low
          # half A has, as a load or a store of it leaves it, or nil. A load of that variable again,
          # where nothing reads the flags the load would set, need not be made. Forgotten as the X
          # note is, and on anything that writes A.
          def accumulator_holds = (@held.a unless @held == GONE)

          # Notes that A holds the low half of the variable at +address+ (in the first 64K).
          def note_accumulator_holds(address) = (@held = Held.new(x: x_holds, a: address))

          # Whether the N and Z flags tell of A's 16 bits as it is now: the last instruction to touch
          # them set them from A (SETS_FLAGS_OF_A), and nothing since changed A, the flags or A's
          # width, nor is a label between, where another way in brings flags of its own. A test of
          # A's sign then needs no compare: BPL and BMI read the N flag the sum left.
          def flags_of_a? = @flags_of_a

          # Takes back the store of A to +operand+ when it is the last thing written and no label is
          # at or past it, for a lowering that finds the number need not be stored there after all: a
          # variable set and then set again from itself (`d = a - b`, then `d = d.abs`) is stored
          # once. A then holds what it held; nothing is noted of it, since the place no longer does.
          # Whether it was taken back.
          def take_back_store(operand)
            at, stored = @last_store
            return false unless stored == operand && @last_store_end == here
            return false if @labels.values.any? { |offset| offset >= at } || @fixups.any? { |fixup| fixup.offset >= at }

            @bytes = @bytes.byteslice(0, at)
            @last_store = nil
            @held = Held.new(x: x_holds, a: nil) unless @held == GONE
            true
          end

          # What the code at the next label finds A, X and Y to be: +a16+ and +xy16+ mark whether
          # they are 16 bits wide. Code jumped to from elsewhere sets them, since the assembler
          # follows REP and SEP only as it writes them in order.
          def widths(a16:, xy16:)
            @wide_a = a16
            @wide_x = xy16
          end

          def wide_a? = @wide_a
          def wide_xy? = @wide_x

          def section
            bytes, labels, fixups = shorten_long_branches
            Section.new(name: @name, bytes: bytes.freeze, labels: labels.freeze, fixups: fixups.freeze,
                        home: @home, holds: @holds)
          end

          # --- data ---

          def data_bytes(*values) = values.flatten.each { |value| emit(byte(value)) }

          # 16-bit words, low byte first; a label is the low 16 bits of its address.
          def data_words(*values)
            values.flatten.each do |value|
              if value.is_a?(String)
                fixup(:abs, value)
                emit(0, 0)
              else
                emit(value & 0xFF, (value >> 8) & 0xFF)
              end
            end
          end

          # 24-bit addresses, low byte first: where each label is.
          def data_longs(*labels)
            labels.flatten.each do |label|
              fixup(:long, label)
              emit(0, 0, 0)
            end
          end

          # --- instructions ---
          #
          # Written out as source rather than made from blocks: a method made from a block carries
          # the block with it, and Ruby will not let another Ractor call one, so a game built in a
          # Ractor (as the GBA run's tests build every console's) could not be lowered.

          ALU.each do |name, base|
            class_eval <<~RUBY, __FILE__, __LINE__ + 1
              def #{name}(operand)
                mode = mode_of(:#{name}, operand)
                refuse_mode!(:#{name}, operand) if :#{name} == :sta && mode == :imm # its place is BIT #'s
                emit_operated(:#{name}, operand, #{base} + ALU_MODES.fetch(mode))
              end
            RUBY
          end

          SHIFTS.each do |name, base|
            class_eval <<~RUBY, __FILE__, __LINE__ + 1
              def #{name}(operand = :a)
                emit_operated(:#{name}, operand, #{base} + SHIFT_MODES.fetch(mode_of(:#{name}, operand)))
              end
            RUBY
          end

          OPERATED.each_key do |name|
            class_eval <<~RUBY, __FILE__, __LINE__ + 1
              def #{name}(operand = :a)
                opcode = OPERATED.fetch(:#{name}).fetch(mode_of(:#{name}, operand)) { refuse_mode!(:#{name}, operand) }
                emit_operated(:#{name}, operand, opcode)
              end
            RUBY
          end

          SINGLES.each { |name, opcode| class_eval("def #{name} = emit_single(:#{name}, #{opcode})", __FILE__, __LINE__) }

          BRANCHES.each do |name, opcode|
            class_eval <<~RUBY, __FILE__, __LINE__ + 1
              def #{name}(target)
                note_way_in(target)
                emit(#{opcode})
                fixup(:relative, target)
                emit(0)
                @held = GONE if :#{name} == :bra
              end
            RUBY
          end

          # BRL: anywhere in the bank, two signed bytes from the next instruction.
          def brl(target)
            note_way_in(target)
            emit_brl(target)
            @held = GONE
          end

          # A conditional branch to anywhere in the bank: the opposite branch over a BRL. Where the
          # target turns out to be in this section and in reach of one byte, #section makes it the
          # short branch instead (#shorten_long_branches).
          def branch_long(condition, target)
            note_way_in(target)
            @long_branches << LongBranch.new(at: here, condition: condition, label: target.to_s)
            emit(BRANCHES.fetch(OPPOSITES.fetch(condition)), 3)
            emit_brl(target)
          end

          # Always to +target+, anywhere in the bank: a BRL, made a BRA where the target is in this
          # section and in reach of one byte (#shorten_long_branches), a byte and a cycle less.
          def jump(target)
            note_way_in(target)
            @long_branches << LongBranch.new(at: here, condition: :bra, label: target.to_s)
            emit_brl(target)
            @held = GONE
          end

          # REP and SEP clear and set the processor's flags; the widths of A and of X and Y follow.
          # Making X 8 bits wide empties its high byte, and A's width changes what a load of it reads,
          # so the note of what either holds is forgotten.
          def rep(flags)
            @flags_of_a = false
            emit(0xC2, flags & 0xFF)
            @wide_a = true if flags.anybits?(0x20)
            @wide_x = true if flags.anybits?(0x10)
            forget_widened(flags)
          end

          def sep(flags)
            @flags_of_a = false
            emit(0xE2, flags & 0xFF)
            @wide_a = false if flags.anybits?(0x20)
            @wide_x = false if flags.anybits?(0x10)
            forget_widened(flags)
          end

          # MVN and MVP copy a block: X from, Y to, A+1 bytes, between the two banks named, the one
          # copied from given as its number or as a label in it.
          def mvn(to_bank, from_bank) = emit_block_copy(0x54, to_bank, from_bank)
          def mvp(to_bank, from_bank) = emit_block_copy(0x44, to_bank, from_bank)

          private

          def mode_of(name, operand)
            return :imm if operand.is_a?(Integer)
            return :a if operand == :a
            raise Error, "#{name} takes an Operand, not #{operand.inspect}" unless operand.is_a?(Operand)

            operand.mode == :imm_bank ? :imm : operand.mode
          end

          def refuse_mode!(name, operand)
            raise Error, "the 65816 has no #{name.to_s.upcase} with #{mode_of(name, operand)}"
          end

          def emit_operated(name, operand, opcode)
            forget_held_for(name, operand)
            note_flags(name, operand)
            operand = Operand.new(:imm, operand, 0) if operand.is_a?(Integer)
            return emit(opcode) if operand == :a

            @last_store = name == :sta ? [here, operand] : nil
            emit(opcode)
            case operand.mode
            when :imm then emit_immediate(name, operand)
            when :imm_bank
              fixup(:bank, operand.value)
              emit(0)
              emit(0) if wide_immediate?(name)
            when :dp, :dp_x, :dp_y, :ind, :ind_x, :ind_y, :ind_long, :ind_long_y, :stack, :stack_ind_y
              emit(byte(operand.value))
            when :abs, :abs_x, :abs_y, :ind_abs, :ind_abs_x, :ind_long_abs then emit_address(operand, :abs, 2)
            when :long, :long_x then emit_address(operand, :long, 3)
            else refuse_mode!(name, operand)
            end
            @last_store_end = here if @last_store
          end

          # Whether N and Z tell of A after +name+ with +operand+ (#flags_of_a?).
          def note_flags(name, operand)
            sets = SETS_FLAGS_OF_A.include?(name) || (operand == :a && CHANGES_A_IN_PLACE.include?(name))
            keeps = KEEPS_FLAGS.include?(name) || (@wide_x && KEEPS_FLAGS_WHILE_X_WIDE.include?(name))
            @flags_of_a = sets ? @wide_a : (@flags_of_a && keeps)
          end

          def wide_immediate?(name)
            return @wide_a if A_WIDE.include?(name)
            return @wide_x if X_WIDE.include?(name)

            raise Error, "#{name} has no immediate form"
          end

          def emit_immediate(name, operand)
            if operand.value.is_a?(String)
              raise Error, "#{name} ##{operand.value} needs a 16-bit register" unless wide_immediate?(name)

              fixup(:abs, operand.value, operand.plus)
              return emit(0, 0)
            end
            value = operand.value + operand.plus
            wide_immediate?(name) ? emit(value & 0xFF, (value >> 8) & 0xFF) : emit(byte(value))
          end

          def emit_address(operand, kind, size)
            if operand.value.is_a?(String)
              fixup(kind, operand.value, operand.plus)
              return emit(*Array.new(size, 0))
            end
            value = operand.value + operand.plus
            emit(*Array.new(size) { |i| (value >> (8 * i)) & 0xFF })
          end

          def byte(value)
            raise Error, "#{value} does not fit in a byte" unless value.between?(-128, 255)

            value & 0xFF
          end

          def fixup(kind, label, plus = 0) = @fixups << Fixup.new(offset: here, kind: kind, label: label.to_s, plus: plus)

          def emit(*values) = @bytes << values.pack("C*")

          def emit_single(name, opcode)
            forget_held_for(name, :a)
            note_flags(name, :a)
            emit(opcode)
          end

          def emit_brl(target)
            emit(0x82)
            fixup(:relative_long, target)
            emit(0, 0)
          end

          def emit_block_copy(opcode, to_bank, from_bank)
            @flags_of_a = false
            @held = NOTHING_HELD
            @y_changes += 1
            @memory_changes += 1
            return emit(opcode, to_bank, from_bank) unless from_bank.is_a?(String)

            emit(opcode, to_bank)
            fixup(:bank, from_bank)
            emit(0)
          end

          # The notes of what X and A hold made untrue by +name+ with +operand+, forgotten. Written
          # before the instruction, which does not change what that instruction does.
          def forget_held_for(name, operand)
            @y_changes += 1 if WRITES_Y.include?(name) || CALLS.include?(name) || ENDS.include?(name)
            @memory_changes += 1 if CALLS.include?(name) || (WRITES_MEMORY.include?(name) && operand != :a)
            return @held = GONE if ENDS.include?(name)
            return @held = NOTHING_HELD if CALLS.include?(name) || MOVES_DIRECT_PAGE.include?(name)
            return if @held == GONE

            x = WRITES_X.include?(name) ? nil : @held.x
            a = writes_a?(name, operand) ? nil : @held.a
            if WRITES_MEMORY.include?(name) && operand != :a
              x = nil unless x.nil? || store_misses?(operand, x.first)
              a = nil unless a.nil? || store_misses?(operand, a)
            end
            @held = Held.new(x: x, a: a)
          end

          def writes_a?(name, operand) = WRITES_A.include?(name) || (operand == :a && CHANGES_A_IN_PLACE.include?(name))

          # A note forgotten for each register REP or SEP changes the width of.
          def forget_widened(flags)
            @y_changes += 1 if flags.anybits?(0x10)
            return if @held == GONE

            @held = Held.new(x: (@held.x unless flags.anybits?(0x10)), a: (@held.a unless flags.anybits?(0x20)))
          end

          # The note at the next label: what every way in to it agrees on, at a join; else nothing.
          def agreed(ways_in, join) = (ways_in.first if join && ways_in.uniq.length == 1)

          # Whether a store to +operand+ surely leaves the variable at +noted+ alone: its address is
          # written in the instruction, is memory, and the two bytes stored there do not reach the
          # variable's low half.
          #
          # A store into work RAM past its first 8K misses every variable in that first 8K, even one
          # at X: bank $7E from $2000 on and bank $7F are seen in no other bank, while the first 8K
          # is the one stretch of work RAM the low banks show (fullsnes, "SNES Memory Map"), and X,
          # at most $FFFF, cannot carry a slot's address from bank $7E round into it. A list's slots
          # are there, so `e.y += 256` leaves X at `e`'s slot for the next field of `e`.
          def store_misses?(operand, noted)
            return false unless operand.is_a?(Operand) && operand.value.is_a?(Integer)
            return far_work_ram?(operand) && noted < FAR_WORK_RAM_FROM if FAR_PLACES.include?(operand.mode)
            return false unless WRITTEN_PLACES.include?(operand.mode)

            address = operand.value + operand.plus
            address < REGISTERS_FROM && !(noted - 1..noted + 1).cover?(address)
          end

          # Whether every byte a store to +operand+ (long, or long plus X) can reach is in work RAM
          # past its first 8K.
          def far_work_ram?(operand)
            first = operand.value + operand.plus
            last = first + (operand.mode == :long_x ? 0xFFFF : 0) + 1
            first >= FAR_WORK_RAM_BANK + FAR_WORK_RAM_FROM && last <= WORK_RAM_END
          end

          # A branch to +target+ written, with what X and A hold now as one way in to it. A label
          # marked a join (#label) is never branched to from below it, which would have to be a loop.
          def note_way_in(target)
            target = target.to_s
            raise Error, "#{target} is a join, and a branch from below it would make it a loop" if @joins.key?(target)
            return if @labels.key?(target)

            @held_at_branches[target] << (@held == GONE ? NOTHING_HELD : @held)
          end

          # Long branches made short where they reach. A conditional branch carries one signed byte, so
          # #branch_long writes the opposite branch over a BRL, five bytes, for a target that may be
          # anywhere in the bank: where a label will be is not known while code is written, and most
          # are written after the branch to them. On the path a branch does not take, that is two
          # instructions and six or seven cycles where one short branch is two or three. Once the
          # section is whole every label in it is known, so each long branch whose target is in this
          # section and in reach of one byte becomes the two-byte branch, and everything after it
          # moves three bytes back. Moving back only brings branches nearer, so this is done again
          # until no more reach. A target in another section is left long, since where that section
          # goes is the Linker's. A jump (#jump), a BRL alone, is made a BRA the same way: a loop's
          # jump back to its top, taken every turn, is then three cycles rather than four.
          #
          # The bytes, labels and fixups with the short branches in.
          def shorten_long_branches
            return [@bytes.dup, @labels.dup, @fixups.dup] if @long_branches.empty?

            shortened = shortened_long_branches
            [bytes_with_short_branches(shortened), @labels.transform_values { |offset| shortened.moved_back(offset) },
             fixups_with_short_branches(shortened)]
          end

          # The long branches made short, in order, with the bytes saved by all those before each:
          # a branch saves three, a jump one.
          Shortened = Data.define(:branches, :saved_before) do
            def self.of(branches)
              sorted = branches.sort_by(&:at)
              new(branches: sorted, saved_before: sorted.each_with_object([0]) { |branch, sums| sums << (sums.last + branch.long_bytes - SHORT_BRANCH_BYTES) })
            end

            # Where the byte at +offset+ goes once each branch is made short.
            def moved_back(offset)
              before = branches.bsearch_index { |branch| branch.at + branch.long_bytes > offset } || branches.length
              offset - saved_before[before]
            end

            # Whether +offset+ is inside a long branch made short, past its first two bytes.
            def inside?(offset)
              before = branches.bsearch_index { |branch| branch.at > offset } || branches.length
              before.positive? && offset < branches[before - 1].at + branches[before - 1].long_bytes
            end
          end

          # The long branches that reach their targets as short ones.
          def shortened_long_branches
            shortened = Shortened.of([])
            waiting = @long_branches.select { |branch| @labels.key?(branch.label) }
            loop do
              reach = waiting.select do |branch|
                distance = shortened.moved_back(@labels.fetch(branch.label)) - (shortened.moved_back(branch.at) + SHORT_BRANCH_BYTES)
                distance.between?(-128, 127)
              end
              return shortened if reach.empty?

              shortened = Shortened.of(shortened.branches + reach)
              waiting -= reach
            end
          end

          def bytes_with_short_branches(shortened)
            bytes = +"".b
            from = 0
            shortened.branches.each do |branch|
              bytes << @bytes.byteslice(from, branch.at - from) << [BRANCHES.fetch(branch.condition), 0].pack("C*")
              from = branch.at + branch.long_bytes
            end
            bytes << @bytes.byteslice(from, @bytes.bytesize - from)
          end

          # Every fixup moved back, the BRL's of a shortened branch left out, and a one-byte
          # distance for each short branch.
          def fixups_with_short_branches(shortened)
            kept = @fixups.reject { |fixup| shortened.inside?(fixup.offset) }.map do |fixup|
              fixup.with(offset: shortened.moved_back(fixup.offset))
            end
            kept + shortened.branches.map do |branch|
              Fixup.new(offset: shortened.moved_back(branch.at) + 1, kind: :relative, label: branch.label, plus: 0)
            end
          end
        end
      end
    end
  end
end
