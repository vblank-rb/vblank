# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # The Sega Genesis's sound processor, one instruction at a time: an assembler for the Zilog
        # Z80,
        # which runs the console's sound program (the recordings driver, Runtime::Recordings) beside
        # the
        # 68000. It takes only the instructions that program uses, plus the jumps, and is written so
        # the
        # driver reads like the assembly a person would write, never spelling out an opcode by hand.
        #
        # The Z80 has seven 8-bit registers, A (the accumulator every sum goes through), B, C, D, E,
        # H and
        # L, which pair up as BC, DE and HL to hold a 16-bit number or an address; a stack pointer,
        # SP; and
        # a second set of the registers (written with a prime, as in AF') that EXX and EX AF,AF'
        # swap in. It
        # keeps a number of 16 bits low byte first. Opcodes and timings are in Zilog's Z80 CPU User
        # Manual.
        #
        # How operands are written:
        #
        #   :a :b :c :d :e :h :l          8-bit registers
        #   :bc :de :hl :sp :af           register pairs
        #   0x12                          a number (a byte or a 16-bit word, as the instruction wants)
        #   :loop, "loop"                 a label: any Symbol that is not a register, or a String
        #   [:hl] [:bc] [:de]             the byte at that address
        #   [0x4000] [:counter]           the byte at that address (a label stands for its address)
        #
        #   z.load :a, [:de]              # LD A,(DE)
        #   z.add_a 4                     # ADD A,4
        #   z.jump :nz, :loop             # JP NZ,loop
        #
        # Each method is one instruction, named for what it does where the mnemonic is two letters
        # (`load`
        # for LD, `jump` for JP) and by the mnemonic elsewhere.
        #
        # +at:+, on an instruction that has a number or an address in it, names the place that
        # number
        # begins at. The Z80 program's own code is data to the 68000, which writes over an
        # instruction of it
        # while it runs (an instruction made a call, a step written into an add), and it finds that
        # place by
        # the name.
        class Z80
          # Raised for an instruction the processor does not have, or one this assembler does not
          # take: a
          # mistake in the program.
          class Error < StandardError; end

          # The 8-bit registers as instructions number them: (HL), the byte at HL, sits where a
          # register
          # would.
          REG8 = { b: 0, c: 1, d: 2, e: 3, h: 4, l: 5, a: 7 }.freeze
          AT_HL = 6

          # Register pairs as LD rr,nn / INC rr / ADD HL,rr number them, and as PUSH / POP do (AF in
          # SP's place).
          PAIRS = { bc: 0, de: 1, hl: 2, sp: 3 }.freeze
          STACKED = { bc: 0, de: 1, hl: 2, af: 3 }.freeze

          # The conditions a jump, a call or a return can wait on: a flag set or clear. P and M are
          # the sign
          # flag (plus and minus), PO and PE the parity flag, which a block copy (LDI) leaves clear
          # when its
          # count has run out.
          CONDITIONS = { nz: 0, z: 1, nc: 2, c: 3, po: 4, pe: 5, p: 6, m: 7 }.freeze

          # The eight sums on A, in the order their opcodes go.
          ALU = { add_a: 0, adc_a: 1, sub_a: 2, sbc_a: 3, and_a: 4, xor_a: 5, or_a: 6, cp_a: 7 }.freeze

          # The one-byte instructions that take no operand.
          SINGLES = { nop: 0x00, rrca: 0x0F, cpl: 0x2F, scf: 0x37, ccf: 0x3F, halt: 0x76, di: 0xF3, ei: 0xFB, exx: 0xD9,
                      ex_af: 0x08, ex_de_hl: 0xEB, ex_sp_hl: 0xE3 }.freeze

          # The two-byte block copies, behind the 0xED prefix: a byte from (HL) to (DE), both moved
          # on and
          # BC counted down (LDI), and that done until BC is nought (LDIR).
          BLOCKS = { ldi: 0xA0, ldir: 0xB0 }.freeze

          attr_reader :code

          def initialize
            @code = []
            @labels = {}
            @fixups = []
          end

          def length = @code.length
          def address_of(name) = @labels.fetch(name.to_sym)

          # Names the next byte. A name is the whole program's.
          def label(name)
            name = name.to_sym
            raise Error, "label #{name} is placed twice" if @labels.key?(name)
            raise Error, "#{name} is a register, not a label" if register?(name)

            @labels[name] = length
            name
          end

          # Bytes that are data, not an instruction.
          def data_bytes(*values) = @code.concat(values.flatten.map { |value| byte(value) })

          # --- loads ---

          # LD: +src+ into +dst+ (see the operands above).
          def load(dst, src, at: nil)
            return load_register(dst, src, at) if register8?(dst) || dst == [:hl]
            return load_pair(dst, src, at) if PAIRS.key?(dst)
            return load_to_memory(dst, src, at) if dst.is_a?(Array)

            raise Error, "LD cannot load #{dst.inspect}"
          end

          def push(pair) = emit(0xC5 | (STACKED.fetch(pair) << 4))
          def pop(pair) = emit(0xC1 | (STACKED.fetch(pair) << 4))

          # --- sums ---

          ALU.each do |name, number|
            define_method(name) { |operand, at: nil| alu(number, operand, at) }
          end

          def inc(operand) = step(operand, 0x04, 0x03)
          def dec(operand) = step(operand, 0x05, 0x0B)

          def add_hl(pair) = emit(0x09 | (PAIRS.fetch(pair) << 4))
          def adc_hl(pair) = emit(0xED, 0x4A | (PAIRS.fetch(pair) << 4))
          def sbc_hl(pair) = emit(0xED, 0x42 | (PAIRS.fetch(pair) << 4))

          SINGLES.each do |name, opcode|
            define_method(name) { emit(opcode) }
          end

          BLOCKS.each do |name, opcode|
            define_method(name) { emit(0xED, opcode) }
          end

          # --- jumps ---

          # JP: +target+, a label or an address, or JP cc when a condition is named first.
          def jump(*args, at: nil)
            condition, target = split_condition(args)
            emit(condition ? 0xC2 | (CONDITIONS.fetch(condition) << 3) : 0xC3)
            emit_address(target, at)
          end

          # JR, a jump of a signed byte's distance from the next instruction (a label, or an
          # offset), and with
          # a condition (NZ, Z, NC or C only) JR cc.
          def jump_relative(*args)
            condition, target = split_condition(args)
            raise Error, "JR cannot wait on #{condition}" if condition && CONDITIONS.fetch(condition) > 3

            emit(condition ? 0x20 | (CONDITIONS.fetch(condition) << 3) : 0x18)
            emit_relative(target)
          end

          # DJNZ: B counted down, and a jump of a signed byte's distance when it is not nought.
          def decrement_jump_not_zero(target)
            emit(0x10)
            emit_relative(target)
          end

          def call(*args, at: nil)
            condition, target = split_condition(args)
            emit(condition ? 0xC4 | (CONDITIONS.fetch(condition) << 3) : 0xCD)
            emit_address(target, at)
          end

          def ret(condition = nil) = emit(condition ? 0xC0 | (CONDITIONS.fetch(condition) << 3) : 0xC9)

          # The program's bytes, each jump and address filled in. The assembler is finished: it
          # takes no more.
          def assembled
            @fixups.each do |fixup|
              place = @labels.fetch(fixup.label) { raise Error, "label #{fixup.label} is never placed" }
              case fixup.kind
              when :word
                @code[fixup.at] = place & 0xFF
                @code[fixup.at + 1] = place >> 8
              when :relative
                distance = place - (fixup.at + 1)
                raise Error, "label #{fixup.label} is #{distance} bytes away, past what JR reaches" unless distance.between?(-128, 127)

                @code[fixup.at] = distance & 0xFF
              end
            end
            @code.freeze
            @labels.freeze
            freeze
          end

          private

          # A number or an address still to be filled in, and where in the code it goes.
          Fixup = Data.define(:kind, :at, :label)

          def register?(operand) = REG8.key?(operand) || PAIRS.key?(operand) || STACKED.key?(operand)
          def register8?(operand) = REG8.key?(operand)
          def label?(operand) = (operand.is_a?(Symbol) && !register?(operand)) || operand.is_a?(String)

          def emit(*values) = @code.push(*values.map { |value| byte(value) })

          def byte(value)
            raise Error, "#{value.inspect} is not a byte" unless value.is_a?(Integer) && value.between?(-128, 255)

            value & 0xFF
          end

          def word(value)
            raise Error, "#{value.inspect} is not a 16-bit number" unless value.is_a?(Integer) && value.between?(-32_768, 65_535)

            value & 0xFFFF
          end

          # A 16-bit number or label's address, low byte first, named +at+ if it is.
          def emit_address(target, at)
            label(at) if at
            if label?(target)
              @fixups << Fixup.new(:word, length, target.to_sym)
              @code.push(0, 0)
            else
              number = word(target)
              @code.push(number & 0xFF, number >> 8)
            end
          end

          def emit_relative(target)
            raise Error, "JR needs a label to jump to" unless label?(target)

            @fixups << Fixup.new(:relative, length, target.to_sym)
            @code.push(0)
          end

          def emit_byte_operand(value, at)
            label(at) if at
            emit(value)
          end

          # [condition, target] from the arguments of a jump: a condition may come first.
          def split_condition(args)
            return [nil, args.first] if args.length == 1
            return args if args.length == 2 && CONDITIONS.key?(args.first)

            raise Error, "expected a target, or a condition and a target, given #{args.inspect}"
          end

          def reg_or_hl(operand)
            return REG8.fetch(operand) if register8?(operand)
            return AT_HL if operand == [:hl]

            raise Error, "#{operand.inspect} is not a register or (HL)"
          end

          def load_register(dst, src, at)
            if src.is_a?(Integer)
              emit(0x06 | (reg_or_hl(dst) << 3))
              emit_byte_operand(src, at)
            elsif dst == :a && src.is_a?(Array) && src != [:hl]
              load_accumulator_from_memory(src, at)
            elsif register8?(src) || src == [:hl]
              raise Error, "LD (HL),(HL) is HALT, which is not an LD" if dst == [:hl] && src == [:hl]

              emit(0x40 | (reg_or_hl(dst) << 3) | reg_or_hl(src))
            else
              raise Error, "LD #{dst.inspect},#{src.inspect} is not an instruction"
            end
          end

          def load_accumulator_from_memory((place), at)
            case place
            when :bc then emit(0x0A)
            when :de then emit(0x1A)
            else
              emit(0x3A)
              emit_address(place, at)
            end
          end

          def load_to_memory((place), src, at)
            if src == :a
              case place
              when :bc then return emit(0x02)
              when :de then return emit(0x12)
              else
                emit(0x32)
                return emit_address(place, at)
              end
            end
            if src == :hl
              emit(0x22)
              return emit_address(place, at)
            end
            raise Error, "LD (nn),#{src.inspect} is not an instruction here" unless PAIRS.key?(src)

            emit(0xED, 0x43 | (PAIRS.fetch(src) << 4))
            emit_address(place, at)
          end

          def load_pair(dst, src, at)
            if src.is_a?(Array)
              raise Error, "LD #{dst},(#{src.first}) is not an instruction" if register?(src.first)

              if dst == :hl
                emit(0x2A)
              else
                emit(0xED, 0x4B | (PAIRS.fetch(dst) << 4))
              end
              emit_address(src.first, at)
            else
              emit(0x01 | (PAIRS.fetch(dst) << 4))
              emit_address(src, at)
            end
          end

          def alu(number, operand, at)
            if operand.is_a?(Integer)
              emit(0xC6 | (number << 3))
              emit_byte_operand(operand, at)
            else
              emit(0x80 | (number << 3) | reg_or_hl(operand))
            end
          end

          def step(operand, eight_bit, pair)
            if PAIRS.key?(operand)
              emit(pair | (PAIRS.fetch(operand) << 4))
            else
              emit(eight_bit | (reg_or_hl(operand) << 3))
            end
          end
        end
      end
    end
  end
end
