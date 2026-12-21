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
          SINGLES = { nop: 0x00, rlca: 0x07, rrca: 0x0F, rla: 0x17, rra: 0x1F, cpl: 0x2F, scf: 0x37, ccf: 0x3F, halt: 0x76, di: 0xF3, ei: 0xFB, exx: 0xD9,
                      ex_af: 0x08, ex_de_hl: 0xEB, ex_sp_hl: 0xE3 }.freeze

          # The two-byte block copies, behind the 0xED prefix: a byte from (HL) to (DE), both moved
          # on and
          # BC counted down (LDI), and that done until BC is nought (LDIR).
          BLOCKS = { ldi: 0xA0, ldir: 0xB0, ldd: 0xA8, lddr: 0xB8, neg: 0x44 }.freeze

          # The two index registers, each a 16-bit address that an instruction adds a signed byte to
          # (IX+d): the same instructions as HL's behind a prefix byte, DD for IX and FD for IY. A
          # byte at one is written [:ix, d]. They are the way to keep a record of fields in memory
          # and reach each by its offset, as a part's wait and place are kept.
          INDEX_PREFIX = { ix: 0xDD, iy: 0xFD }.freeze

          # The shifts and rotates of a register or of (HL) or (IX+d), behind the 0xCB prefix, by
          # the number in the opcode's high bits: left and right through the carry, round by the
          # carry, and the arithmetic and logical shifts.
          ROTATES = { rlc: 0x00, rrc: 0x08, rl: 0x10, rr: 0x18, sla: 0x20, sra: 0x28, srl: 0x38 }.freeze

          attr_reader :code

          def initialize
            @code = []
            @labels = {}
            @fixups = []
            @relaxable = []
            @relaxing = false
          end

          def length = @code.length
          def address_of(name) = @labels.fetch(name.to_sym)

          # Every label and the byte it names, for tools/z80_routine_sizes.rb, which reports where
          # the program's bytes go.
          def label_addresses = @labels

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
            return load_indexed(dst, src, at) if indexed?(dst) || indexed?(src) || index?(dst) || index?(src)
            return load_register(dst, src, at) if register8?(dst) || dst == [:hl]
            return load_pair(dst, src, at) if PAIRS.key?(dst)
            return load_to_memory(dst, src, at) if dst.is_a?(Array)

            raise Error, "LD cannot load #{dst.inspect}"
          end

          def push(pair) = index?(pair) ? emit(INDEX_PREFIX.fetch(pair), 0xE5) : emit(0xC5 | (STACKED.fetch(pair) << 4))
          def pop(pair) = index?(pair) ? emit(INDEX_PREFIX.fetch(pair), 0xE1) : emit(0xC1 | (STACKED.fetch(pair) << 4))

          # ADD IX,rr or ADD IY,rr: +pair+ is BC, DE, SP, or the index register itself.
          def add_index(index, pair)
            pairs = { bc: 0, de: 1, index => 2, sp: 3 }
            emit(INDEX_PREFIX.fetch(index), 0x09 | (pairs.fetch(pair) << 4))
          end

          # JP (IX) or JP (IY).
          def jump_index(index) = emit(INDEX_PREFIX.fetch(index), 0xE9)

          # --- bits, shifts and rotates ---

          # BIT, SET and RES: bit +number+ (0 to 7) of a register, (HL) or (IX+d) tested (the Z flag
          # is set where it is clear), set or cleared.
          { bit: 0x40, res: 0x80, set: 0xC0 }.each do |name, base|
            class_eval(<<~RUBY, __FILE__, __LINE__ + 1)
              def #{name}(number, operand)
                raise Error, "a bit is 0 to 7, not \#{number.inspect}" unless number.is_a?(Integer) && number.between?(0, 7)

                prefixed(#{base} | (number << 3), operand)
              end
            RUBY
          end

          # RLC, RRC, RL, RR, SLA, SRA and SRL of a register, (HL) or (IX+d).
          ROTATES.each do |name, opcode|
            class_eval("def #{name}(operand) = prefixed(#{opcode}, operand)", __FILE__, __LINE__)
          end

          # --- sums ---

          ALU.each do |name, number|
            class_eval("def #{name}(operand, at: nil) = alu(#{number}, operand, at)", __FILE__, __LINE__)
          end

          def inc(operand) = index?(operand) ? emit(INDEX_PREFIX.fetch(operand), 0x23) : step(operand, 0x04, 0x03)
          def dec(operand) = index?(operand) ? emit(INDEX_PREFIX.fetch(operand), 0x2B) : step(operand, 0x05, 0x0B)

          def add_hl(pair) = emit(0x09 | (PAIRS.fetch(pair) << 4))
          def adc_hl(pair) = emit(0xED, 0x4A | (PAIRS.fetch(pair) << 4))
          def sbc_hl(pair) = emit(0xED, 0x42 | (PAIRS.fetch(pair) << 4))

          SINGLES.each do |name, opcode|
            class_eval("def #{name} = emit(#{opcode})", __FILE__, __LINE__)
          end

          BLOCKS.each do |name, opcode|
            class_eval("def #{name} = emit(0xED, #{opcode})", __FILE__, __LINE__)
          end

          # --- jumps ---

          # Runs the block with its conditional JP jumps to a label (NZ, Z, NC or C) open to being
          # made JR where the label is within a signed byte's reach (#assembled): one byte shorter
          # each, and slower by two T-states where taken and faster by three where not. An
          # unconditional JP is always slower as a JR, so it stays. Code outside the block stays as
          # written, which is where an instruction's length is counted on (the clock's timing).
          def relaxing
            before = @relaxing
            @relaxing = true
            yield
          ensure
            @relaxing = before
          end

          # JP: +target+, a label or an address, or JP cc when a condition is named first.
          def jump(*args, at: nil)
            condition, target = split_condition(args)
            @relaxable << Relaxable.new(length, condition, target.to_sym) if @relaxing && at.nil? && label?(target) && condition && CONDITIONS.fetch(condition) <= 3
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
            relax_jumps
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

          # A JP that #relaxing let be made a JR: where its opcode is, its condition and its label.
          Relaxable = Data.define(:at, :condition, :label)

          # Makes each relaxable JP a JR where the label, once every jump chosen is a JR, is within
          # reach, and repeats while a jump that was chosen is found out of reach (a shorter
          # program only brings labels nearer, but a jump made long moves the others away).
          # Labels, fixups and the code behind each shortened jump move down by a byte for it.
          def relax_jumps
            return if @relaxable.empty?

            short = @relaxable.dup
            loop do
              moved = short.map(&:at).sort
              shift = ->(place) { moved.bsearch_index { |at| at >= place } || moved.size }
              reaching = short.select do |jump|
                target = @labels.fetch(jump.label) { raise Error, "label #{jump.label} is never placed" }
                from = jump.at - shift.call(jump.at)
                distance = (target - shift.call(target)) - (from + 2)
                distance.between?(-128, 127)
              end
              break if reaching.size == short.size

              short = reaching
            end
            shorten_jumps(short)
          end

          def shorten_jumps(short)
            return if short.empty?

            starts = short.map(&:at).sort
            shift = ->(place) { starts.bsearch_index { |at| at >= place } || starts.size }
            by_start = short.to_h { |jump| [jump.at, jump] }
            code = []
            @code.each_with_index do |value, place|
              jump = by_start[place]
              if jump
                code << (jump.condition ? 0x20 | (CONDITIONS.fetch(jump.condition) << 3) : 0x18)
              elsif (opcode_at = place - 1) && by_start.key?(opcode_at)
                code << 0 # the distance, filled in below
              elsif (opcode_at = place - 2) && by_start.key?(opcode_at)
                next # the second byte of the address goes
              else
                code << value
              end
            end
            fixups = @fixups.filter_map do |fixup|
              opcode = fixup.at - 1
              next Fixup.new(:relative, opcode - shift.call(opcode) + 1, fixup.label) if fixup.kind == :word && by_start.key?(opcode)

              Fixup.new(fixup.kind, fixup.at - shift.call(fixup.at), fixup.label)
            end
            @labels.transform_values! { |place| place - shift.call(place) }
            @fixups = fixups
            @code = code
          end

          def index?(operand) = INDEX_PREFIX.key?(operand)
          def indexed?(operand) = operand.is_a?(Array) && operand.size == 2 && INDEX_PREFIX.key?(operand.first)

          # The signed byte of (IX+d).
          def displacement(operand)
            offset = operand.last
            raise Error, "an offset from IX or IY is -128 to 127, not #{offset.inspect}" unless offset.is_a?(Integer) && offset.between?(-128, 127)

            offset & 0xFF
          end

          # A 0xCB-prefixed instruction on a register, (HL) or (IX+d). The indexed form has the
          # displacement before the opcode.
          def prefixed(opcode, operand)
            if indexed?(operand)
              emit(INDEX_PREFIX.fetch(operand.first), 0xCB, displacement(operand), opcode | AT_HL)
            else
              emit(0xCB, opcode | reg_or_hl(operand))
            end
          end

          # LD with an index register or a byte at one.
          def load_indexed(dst, src, at)
            if indexed?(dst)
              prefix = INDEX_PREFIX.fetch(dst.first)
              if src.is_a?(Integer)
                emit(prefix, 0x36, displacement(dst))
                return emit_byte_operand(src, at)
              end
              raise Error, "LD (#{dst.first}+d),#{src.inspect} is not an instruction" unless register8?(src)

              emit(prefix, 0x70 | REG8.fetch(src), displacement(dst))
            elsif indexed?(src)
              raise Error, "LD #{dst.inspect},(#{src.first}+d) is not an instruction" unless register8?(dst)

              emit(INDEX_PREFIX.fetch(src.first), 0x46 | (REG8.fetch(dst) << 3), displacement(src))
            elsif index?(dst)
              prefix = INDEX_PREFIX.fetch(dst)
              if src.is_a?(Array)
                emit(prefix, 0x2A)
                emit_address(src.first, at)
              else
                emit(prefix, 0x21)
                emit_address(src, at)
              end
            else
              raise Error, "LD #{dst.inspect},#{src.inspect} is not an instruction" unless dst.is_a?(Array) && index?(src)

              emit(INDEX_PREFIX.fetch(src), 0x22)
              emit_address(dst.first, at)
            end
          end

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
            if indexed?(operand)
              emit(INDEX_PREFIX.fetch(operand.first), 0x86 | (number << 3), displacement(operand))
            elsif operand.is_a?(Integer)
              emit(0xC6 | (number << 3))
              emit_byte_operand(operand, at)
            else
              emit(0x80 | (number << 3) | reg_or_hl(operand))
            end
          end

          def step(operand, eight_bit, pair)
            if indexed?(operand)
              emit(INDEX_PREFIX.fetch(operand.first), eight_bit | (AT_HL << 3), displacement(operand))
            elsif PAIRS.key?(operand)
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
