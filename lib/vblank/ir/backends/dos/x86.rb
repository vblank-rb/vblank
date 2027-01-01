# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # THE PC'S PROCESSOR, ONE INSTRUCTION AT A TIME: an assembler for the 80386 and later,
        # written so the lowering reads like the assembly a person would write and never spells out
        # an opcode by hand. It writes 16-bit code for real mode and 32-bit code for protected mode
        # (+flat+); the text here tells the real-mode forms, which the 32-bit build changes by two
        # prefixes (Runtime::Flat).
        #
        # REAL MODE is the 8086's way of working, kept so old programs still run: registers are 16 bits, an
        # address is a 16-bit offset into a 64K segment named by a segment register, and the processor
        # reaches 1 megabyte. The 386 added 32-bit registers (EAX, EBX... whose low halves are AX, BX...)
        # and they work in real mode too, through the OPERAND-SIZE PREFIX 66h: put it before an
        # instruction and the instruction works on 32 bits instead of 16. So `add ax, bx` is 01 D8, and
        # `add eax, ebx` is 66 01 D8. That is how a game's 32-bit numbers (IR::Int32) are one instruction
        # each. An address is still 16 bits, so a number is read from `[bx + 4]` and never `[ebx + 4]`.
        #
        # An instruction is an OPCODE and, when it names a register or memory, a MODRM byte: two bits for the
        # mode, three for a register and three for the other register or the way memory is reached.
        #
        #   mod 11   the other operand is a register
        #   mod 00   memory at [base + index], no distance (rm 110 alone is a plain address, [disp16])
        #   mod 01   memory at [base + index + a signed 8-bit distance]
        #   mod 10   memory at [base + index + a 16-bit distance]
        #
        # and in 16-bit addressing rm is 000 [bx+si], 001 [bx+di], 010 [bp+si], 011 [bp+di], 100 [si],
        # 101 [di], 110 [bp] and 111 [bx]. Every number is written low byte first.
        #
        # A JUMP IS ALWAYS THE NEAR FORM with a 16-bit distance (E9, and 0F 8x for a condition): the distance
        # is from the end of the instruction. Short jumps would save a byte and cost a second pass to know
        # which fit, and a game's code is nowhere near the 64K that makes the long form necessary.
        #
        # An X86 writes one run of code (or data) with names for places in it (labels) and holes still to
        # fill (fixups): a jump's distance, and a word that must hold a SEGMENT. DOS loads a program wherever
        # there is room, so a segment number is known only then, and the header lists each such word for DOS
        # to add the load place to (Cartridge::DOSEXE's relocations). #assemble hands back where they are.
        #
        #   asm.mov(:ax, 0x13)                   # mov ax, 13h
        #   asm.add(:eax, mem(:bx, 4))           # add eax, [bx+4]
        #   asm.jne("loop")                      # jne loop
        class X86
          # Raised for an instruction the processor does not have, or an operand that does not fit one: a
          # mistake in the lowering.
          class Error < StandardError; end

          # A place in memory: +base+ and +index+ are register names or nil, +disp+ a number added, +seg+ a
          # segment register to use instead of the usual one (DS, or SS when the base is BP), and +size+ how
          # many bits the place holds (8, 16 or 32), or nil.
          #
          # MEMORY HAS NO SIZE OF ITS OWN: `mov [bx], 1` could store a byte, a word or a doubleword, and the
          # processor is told which by the opcode and the 66h prefix. Where a register is the other operand its
          # size says; where a number is, or nothing (`inc [bx]`), the place must say it, and an instruction
          # with a place of no size and no register is refused rather than guessed.
          #
          # A place is NARROW (16-bit addressing, [bx + si + disp], what real mode has) or WIDE (32-bit
          # addressing, [ebx + esi * 4 + disp], which only 32-bit protected mode can use to reach past 64K):
          # +wide+ says which, +scale+ is a wide place's multiplier of its index.
          Mem = Data.define(:base, :index, :disp, :seg, :size, :scale, :wide)

          REGISTERS_32 = %i[eax ecx edx ebx esp ebp esi edi].freeze
          REGISTERS_16 = %i[ax cx dx bx sp bp si di].freeze
          REGISTERS_8 = %i[al cl dl bl ah ch dh bh].freeze
          SEGMENTS = %i[es cs ss ds fs gs].freeze
          SEGMENT_PREFIX = { es: 0x26, cs: 0x2E, ss: 0x36, ds: 0x3E, fs: 0x64, gs: 0x65 }.freeze

          # The arithmetic every one of these shares: the opcode of `op r/m, reg` (the `op reg, r/m` form is
          # one more) and the digit that picks it in the group of instructions that take a number (81h, 83h).
          ARITHMETIC = Ractor.make_shareable({ add: [0x01, 0], or: [0x09, 1], adc: [0x11, 2], sbb: [0x19, 3],
                                               and: [0x21, 4], sub: [0x29, 5], xor: [0x31, 6], cmp: [0x39, 7] })

          # The conditions, as the low four bits of a conditional jump's opcode (Intel's manual, Jcc).
          CONDITIONS = { o: 0, no: 1, b: 2, ae: 3, e: 4, ne: 5, be: 6, a: 7, s: 8, ns: 9, p: 10, np: 11,
                         l: 12, ge: 13, le: 14, g: 15 }.freeze

          # The shifts, by the digit that picks them in the group of shift instructions (C1h, D3h).
          SHIFTS = { shl: 4, shr: 5, sar: 7, rol: 0, ror: 1 }.freeze

          # What an assembled run holds: its bytes, and where its words that name a segment are.
          Assembled = Data.define(:bytes, :segment_words)

          # A number known only once the whole program is written, such as how many bytes it
          # comes to. An instruction that names one is written at its full size with nought
          # there, and the assembling fills it in from the numbers given by +name+.
          Later = Data.define(:name)

          def self.later(name) = Later.new(name: name)

          def self.mem(base = nil, disp = 0, index: nil, seg: nil, size: nil, scale: 1, wide: false)
            wide ||= [base, index].compact.any? { |register| REGISTERS_32.include?(register) }
            raise Error, "#{size} bits is not a size memory can be read in" unless [nil, 8, 16, 32].include?(size)
            return wide_mem(base, disp, index, seg, size, scale) if wide

            raise Error, "[#{index}] is not an address: an index needs a base (bx or bp)" if base.nil? && index
            unless base.nil? || ADDRESSING.key?([base, index])
              raise Error, "[#{[base, index].compact.join('+')}] is not an address 16-bit code can name"
            end
            raise Error, "a scale needs a wide place (32-bit registers, or wide: true)" unless scale == 1

            Mem.new(base: base, index: index, disp: disp, seg: seg, size: size, scale: 1, wide: false)
          end

          # A wide place: [base + index * scale + disp] named by 32-bit registers, or a plain 32-bit address.
          def self.wide_mem(base, disp, index, seg, size, scale)
            [base, index].compact.each do |register|
              raise Error, "#{register} is not a 32-bit register, so it cannot make a wide address" unless REGISTERS_32.include?(register)
            end
            raise Error, "esp cannot be an index" if index == :esp
            raise Error, "a scale is 1, 2, 4 or 8, not #{scale}" unless [1, 2, 4, 8].include?(scale)
            raise Error, "a scale needs an index" if index.nil? && scale != 1

            Mem.new(base: base, index: index, disp: disp, seg: seg, size: size, scale: scale, wide: true)
          end

          # +flat+ is a build for 32-bit protected mode (see Flat): its code starts as 16-bit real mode (the
          # start, which switches) and is 32-bit from #bits on.
          def initialize(flat: false)
            @bytes = "".b
            @labels = {}
            @fixups = [] # [at, kind, name]
            @flat = flat
            @bits = 16
            @selectors = {}
          end

          # The selectors 32-bit code loads into a segment register for each named segment (#mov_segment).
          attr_accessor :selectors

          def flat? = @flat

          # The kind of code the next instructions are: 16 (real mode) or, for a flat build, 32 (protected
          # mode). The same names mean different bytes in each: in 32-bit code the prefix 66h makes an
          # instruction 16-bit and 67h makes its address 16-bit, where in 16-bit code they make it 32-bit.
          def bits(count)
            raise Error, "only a flat build has 32-bit code" if count == 32 && !@flat
            raise Error, "code is 16 or 32 bits, not #{count}" unless [16, 32].include?(count)

            @bits = count
          end

          def code32? = @bits == 32

          def mem(...) = self.class.mem(...)

          # The number of bytes so far: where the next instruction goes.
          def here = @bytes.bytesize

          # Names the next place +name+.
          def label(name)
            raise Error, "the label #{name.inspect} is named twice" if @labels.key?(name)

            @labels[name] = here
          end

          def label?(name) = @labels.key?(name)

          # Every label placed so far, by name, with the offset it names: for a profile to name the routine
          # an address is in.
          def labels = @labels.dup.freeze

          # Where label +name+ is, once placed.
          def offset_of(name) = @labels.fetch(name) { raise Error, "the label #{name.inspect} is not placed" }

          # How many words name a segment so far, which DOS adds the load place to: the count
          # of the relocations the file's header lists.
          def segment_word_count = @fixups.count { |_, kind, _| kind == :segment }

          # +size+ bytes for a string +name+ that #assemble is given, filled out with noughts.
          def bytes_later(name, size)
            fixup(:later_bytes, [name, size])
            emit("\0".b * size)
          end

          # Plain bytes, for data.
          def bytes(data) = emit(data.b)
          def byte(value) = emit([value].pack("C"))
          def word(value) = emit([value].pack("v"))
          def dword(value) = emit([value].pack("V"))

          # --- moves ---

          # mov destination, source: a register or memory from a register, a number or memory, and a segment
          # register from a 16-bit register or the other way about. Memory from a number takes the place's
          # size (Mem).
          def mov(destination, source)
            # A segment register takes the low 16 bits of a register, so 32-bit code names the
            # 32-bit one and needs no prefix.
            if segment?(destination)
              # Read from memory it is 16 bits whatever the code is, and so has no prefix either.
              wide = REGISTERS_32.include?(source) || (code32? && source.is_a?(Mem))
              return emit_modrm(0x8E, destination, nil, source, size: wide ? 32 : 16)
            end
            return emit_modrm(0x8C, source, nil, destination, size: 16) if segment?(source)

            return move_accumulator(destination, source) if accumulator_with_address?(destination, source)

            case source
            when Integer, Later then move_number(destination, source)
            when Symbol then emit_modrm(opcode_for(source, 0x88, 0x89), source, nil, destination)
            else emit_modrm(opcode_for(destination, 0x8A, 0x8B), destination, nil, source)
            end
          end

          # mov register, SEGMENT name: a 16-bit register loaded with a segment number that is not known until
          # DOS loads the program (the header relocates the word).
          def mov_segment(register, name)
            return mov_selector(register, name) if code32?

            emit([0xB8 + REGISTERS_16.index(register)].pack("C"))
            fixup(:segment, name)
            word(0)
          end

          # In 32-bit code a segment register holds a SELECTOR, which picks a descriptor of the GDT, and not a
          # number of paragraphs: the register named is loaded with the selector of the segment +name+ (#selectors).
          # A 32-bit register takes the selector with nought above it, in an instruction with no
          # prefix.
          def mov_selector(register, name)
            selector = @selectors.fetch(name) { raise Error, "no selector is named #{name.inspect}" }
            wide = REGISTERS_32.include?(register)
            operand_size_prefix(wide ? 32 : 16)
            emit([0xB8 + (wide ? REGISTERS_32 : REGISTERS_16).index(register)].pack("C"))
            wide ? dword(selector) : word(selector)
          end
          private :mov_selector

          # mov register, OFFSET label: a 16-bit register loaded with where +label+ is in the code segment,
          # for a routine handed over by its address (an interrupt's).
          def mov_offset(register, label)
            if code32?
              # The whole 32-bit register, so a place past 64K is whole in it and nothing stale is above it.
              emit([0xB8 + REGISTERS_16.index(register)].pack("C"))
              fixup(:offset32, label)
              return dword(0)
            end

            emit([0xB8 + REGISTERS_16.index(register)].pack("C"))
            fixup(:offset, label)
            word(0)
          end

          def lea(register, memory) = emit_modrm(0x8D, register, nil, memory)

          def movzx(destination, source)
            emit_modrm([0x0F, byte_size?(source) ? 0xB6 : 0xB7], destination, nil, source, size: size_of(destination))
          end

          def movsx(destination, source)
            emit_modrm([0x0F, byte_size?(source) ? 0xBE : 0xBF], destination, nil, source, size: size_of(destination))
          end

          # xchg: with AX or EAX one byte names the other register (90h + its number).
          def xchg(first, second)
            first, second = second, first if second == :ax || second == :eax
            if (first == :ax && REGISTERS_16.include?(second)) || (first == :eax && REGISTERS_32.include?(second))
              operand_size_prefix(size_of(first))
              return emit([0x90 + field_of(second)].pack("C"))
            end

            emit_modrm(opcode_for(first, 0x86, 0x87), first, nil, second)
          end

          def push(register)
            if REGISTERS_16.include?(register) || REGISTERS_32.include?(register)
              operand_size_prefix(size_of(register))
              return emit([0x50 + field_of(register)].pack("C"))
            end

            return emit([0x0F, 0xA0].pack("C*")) if register == :fs # the 386's own, two bytes
            return emit([0x0F, 0xA8].pack("C*")) if register == :gs

            emit([{ es: 0x06, cs: 0x0E, ss: 0x16, ds: 0x1E }.fetch(register)].pack("C"))
          end

          # pushad and popad: the eight 32-bit registers together.
          def pushad = emit_with_operand_size(32, [0x60])
          def popad = emit_with_operand_size(32, [0x61])

          def pop(register)
            if REGISTERS_16.include?(register) || REGISTERS_32.include?(register)
              operand_size_prefix(size_of(register))
              return emit([0x58 + field_of(register)].pack("C"))
            end

            return emit([0x0F, 0xA1].pack("C*")) if register == :fs
            return emit([0x0F, 0xA9].pack("C*")) if register == :gs

            emit([{ es: 0x07, ss: 0x17, ds: 0x1F }.fetch(register)].pack("C"))
          end

          # --- arithmetic ---

          # Must stay shareable: a method made from a plain block cannot be called from a Ractor other
          # than the one that made it, and tests build games in Ractors. So each block below is made
          # shareable before it becomes a method (it captures only the frozen name and numbers).
          def self.instruction(name, &body)
            define_method(name, &Ractor.make_shareable(body))
          end
          private_class_method :instruction

          ARITHMETIC.each_key do |name|
            instruction(name) { |destination, source| arithmetic(name, destination, source) }
          end

          def test(destination, source)
            return emit_modrm(opcode_for(source, 0x84, 0x85), source, nil, destination) if source.is_a?(Symbol)

            emit_modrm(opcode_for(destination, 0xF6, 0xF7), nil, 0, destination)
            emit_number(source, size_of(destination))
          end

          # inc and dec of a 16-bit or 32-bit register are one byte (40h + its number, 48h + for dec).
          def inc(operand) = count_by_one(operand, 0x40, 0)
          def dec(operand) = count_by_one(operand, 0x48, 1)
          def not(operand) = emit_modrm(opcode_for(operand, 0xF6, 0xF7), nil, 2, operand)
          def neg(operand) = emit_modrm(opcode_for(operand, 0xF6, 0xF7), nil, 3, operand)
          def mul(operand) = emit_modrm(opcode_for(operand, 0xF6, 0xF7), nil, 4, operand)
          def div(operand) = emit_modrm(opcode_for(operand, 0xF6, 0xF7), nil, 6, operand)
          def idiv(operand) = emit_modrm(opcode_for(operand, 0xF6, 0xF7), nil, 7, operand)

          # imul destination, source: the low half of the signed product, which is the 32-bit wrapping product.
          def imul(destination, source) = emit_modrm([0x0F, 0xAF], destination, nil, source)

          # imul with one operand: the whole signed product of it and EAX, its high half in EDX and its low in
          # EAX (or DX and AX), where the two-operand form keeps only the low half.
          def imul_wide(operand) = emit_modrm(opcode_for(operand, 0xF6, 0xF7), nil, 5, operand)

          # shld destination, source, count and shrd: +destination+ shifted left (or right) by a count in CL or
          # a number, the bits that come in taken from +source+'s top (or bottom), which is how a number kept
          # in two registers is shifted as one.
          { shld: 0xA4, shrd: 0xAC }.each do |name, opcode|
            instruction(name) do |destination, source, count|
              emit_modrm([0x0F, opcode + (count == :cl ? 1 : 0)], source, nil, destination)
              byte(count) unless count == :cl
            end
          end

          # Sign-extends: CDQ fills EDX with EAX's sign (66 99), CWD does the same from AX into DX.
          def cdq = emit_with_operand_size(32, [0x99])
          def cwd = emit_with_operand_size(16, [0x99])

          # shl, shr, sar, rol, ror by a count in CL, or a number.
          SHIFTS.each do |name, digit|
            instruction(name) do |operand, count|
              if count == :cl
                emit_modrm(opcode_for(operand, 0xD2, 0xD3), nil, digit, operand)
              else
                emit_modrm(opcode_for(operand, 0xC0, 0xC1), nil, digit, operand)
                byte(count)
              end
            end
          end

          # setcc register: 1 in the byte register when the condition holds, else 0.
          CONDITIONS.each do |name, code|
            instruction(:"set#{name}") { |register| emit_modrm([0x0F, 0x90 + code], nil, 0, register, size: 8) }
            instruction(:"j#{name}") { |label| jump_near([0x0F, 0x80 + code], label) }
          end

          # --- flow ---

          def jmp(label) = jump_near([0xE9], label)
          def call(label) = jump_near([0xE8], label)
          # call far [memory]: the routine whose offset and segment are the two words at +memory+.
          def call_far(memory)
            raise Error, "a flat build has no far calls: its code is one segment" if code32?

            emit_modrm(0xFF, nil, 3, memory, size: 16)
          end
          def ret = emit([0xC3].pack("C"))
          def iret = emit([0xCF].pack("C"))
          def int(number)
            raise Error, "32-bit code cannot call int #{number}: DOS and the BIOS are reached by a call back in real mode" if code32?

            emit([0xCD, number].pack("C*"))
          end
          def hlt = emit([0xF4].pack("C"))

          # --- protected mode ---

          # lgdt and lidt: the table of segments, and the table of interrupts, from the six bytes at +memory+ (a
          # limit, then where the table is). Neither takes an operand-size prefix, so the size says 8.
          def lgdt(memory) = emit_modrm([0x0F, 0x01], nil, 2, memory, size: 8)
          def lidt(memory) = emit_modrm([0x0F, 0x01], nil, 3, memory, size: 8)

          # smsw register: the machine status word, whose bit 0 says protected mode is already on (a memory manager's, or
          # Windows', which a program that switches itself cannot share). Unlike mov from cr0 it works in any ring.
          def smsw(register) = emit([0x0F, 0x01, 0xE0 | field_of(register)].pack("C*"))

          # mov eax, cr0 and mov cr0, eax: the control register whose bit 0 is protected mode.
          def mov_from_cr0(register) = emit([0x0F, 0x20, 0xC0 | field_of(register)].pack("C*"))
          def mov_to_cr0(register) = emit([0x0F, 0x22, 0xC0 | field_of(register)].pack("C*"))

          # A far jump from 16-bit code to +label+ in the 32-bit code segment +selector+: how the processor
          # starts running protected-mode code (66h EAh, a 32-bit offset, a 16-bit selector).
          def jmp_far_to_code32(selector, label)
            raise Error, "the jump into 32-bit code is made from 16-bit code" if code32?

            emit([0x66, 0xEA].pack("C*"))
            fixup(:offset32, label)
            dword(0)
            word(selector)
          end

          # A far jump from 32-bit code to +label+ in the 16-bit code segment +selector+ (EAh, a 32-bit offset, a
          # 16-bit selector): how protected-mode code goes back to real mode, by way of 16-bit protected mode.
          def jmp_far_to_code16(selector, label)
            raise Error, "the jump into 16-bit code is made from 32-bit code" unless code32?

            jmp_far_with_offset32(selector, label)
          end

          # A far jump from 32-bit code to +label+ in the 32-bit code segment +selector+. A far
          # jump makes the processor read the selector's descriptor again, which is how code
          # goes on at the new base of a descriptor that was just changed.
          def jmp_far_reloading_code(selector, label)
            raise Error, "only 32-bit code reloads its code segment this way" unless code32?

            jmp_far_with_offset32(selector, label)
          end

          def jmp_far_with_offset32(selector, label)
            emit([0xEA].pack("C"))
            fixup(:offset32, label)
            dword(0)
            word(selector)
          end
          private :jmp_far_with_offset32

          # A far jump from 16-bit code to +label+ with the processor in real mode, whose segment is the program's code:
          # EAh, a 16-bit offset, and a word that holds the segment the loader fixed (relocated, as every word that
          # names a segment).
          def jmp_far_to_real(label)
            raise Error, "the jump into real-mode code is made from 16-bit code" if code32?

            emit([0xEA].pack("C"))
            fixup(:offset, label)
            word(0)
            fixup(:segment, :code)
            word(0)
          end

          # A gate of the interrupt table for the routine +label+: its offset's low word, +selector+, an
          # interrupt gate of a 32-bit routine that is present, and the offset's high word. Eight bytes of data.
          def interrupt_gate(selector, label)
            fixup(:gate, label)
            emit([0, selector, 0, 0x8E, 0].pack("vvCCv"))
          end
          def nop = emit([0x90].pack("C"))
          def cli = emit([0xFA].pack("C"))
          def sti = emit([0xFB].pack("C"))
          def cld = emit([0xFC].pack("C"))
          def clc = emit([0xF8].pack("C")) # the carry flag off
          def stc = emit([0xF9].pack("C")) # and on, which is how DOS answers an error
          def pushf = emit([0x9C].pack("C"))
          def popf = emit([0x9D].pack("C"))

          # --- ports and strings ---

          # in al, dx / in ax, dx and out dx, al / out dx, ax: the port number is always in DX.
          def in_from_dx(register) = port_instruction(0xEC, register)
          def out_to_dx(register) = port_instruction(0xEE, register)

          # in and out through the port in DX: the opcode for a byte, and the one after it for a
          # word or a double word, which the size prefix tells apart. Without it a word written from
          # 32-bit code goes to four ports.
          def port_instruction(opcode, register)
            size = size_of(register)
            operand_size_prefix(size)
            emit([size == 8 ? opcode : opcode + 1].pack("C"))
          end
          private :port_instruction

          # rep outsb: CX bytes from DS:SI sent to the port in DX, one after another.
          def outs_bytes
            address_size_prefix(false)
            emit([0xF3, 0x6E].pack("C*"))
          end
          def in_byte(port) = emit([0xE4, port].pack("C*"))
          def out_byte(port) = emit([0xE6, port].pack("C*"))

          # The string instructions, each repeated by CX with +rep+: stos stores AL, AX or EAX at ES:DI, movs
          # copies from DS:SI to ES:DI, lods loads from DS:SI. +size+ is 8, 16 or 32.
          def stos(size, rep: false, wide: false) = string_instruction(0xAA, size, rep, wide)
          def movs(size, rep: false, wide: false) = string_instruction(0xA4, size, rep, wide)
          def lods(size, rep: false, wide: false) = string_instruction(0xAC, size, rep, wide)
          # cmps compares DS:SI with ES:DI, and repeated goes on while they are the same (the flags say whether
          # it reached the end).
          def cmps(size, rep: false, wide: false) = string_instruction(0xA6, size, rep, wide)

          # The bytes from +from+ up to +to+ as a section of their own (Sections) named +name+,
          # with the labels in them and the places they name. The last section takes the labels
          # at the very end too.
          def section(name, from:, to:)
            inside = to == here ? (from..to) : (from...to)
            Sections::Section.new(name: name, bytes: @bytes.byteslice(from...to),
                                  labels: @labels.select { |_, at| inside.cover?(at) }.transform_values { |at| at - from },
                                  fixups: @fixups.filter_map do |at, kind, label|
                                    Sections::Fixup.new(offset: at - from, kind: kind, label: label, plus: 0) if (from...to).cover?(at)
                                  end,
                                  home: :any, holds: nil)
          end

          # +section+ laid here, its labels and the places it names with it.
          def append(section)
            start = here
            section.labels.each do |name, at|
              raise Error, "the label #{name.inspect} is named twice" if @labels.key?(name)

              @labels[name] = start + at
            end
            section.fixups.each { |fixup| @fixups << [start + fixup.offset, fixup.kind, fixup.label] }
            emit(section.bytes)
          end

          # Each jump and call made so far to a label of +instead+ goes to the label it gives. A
          # label named any other way is refused, since that would go round the one given.
          def redirect(instead)
            @fixups.each do |fixup|
              _at, kind, name = fixup
              next unless instead.key?(name)
              raise Error, "#{name.inspect} is named by more than a call, so it cannot be led elsewhere" unless kind == :near32

              fixup[2] = instead[name]
            end
          end

          # The finished run: every jump's distance filled, and where each word that names a segment is.
          # +segments+ is the segment numbers to put in those words (the header adds the load place to each),
          # by name, and +numbers+ the numbers and strings known only now (Later), by name.
          def assemble(segments = {}, numbers = {}) = assemble_placed(segments, numbers, origin: 0, outside: {})

          # #assemble for a run that is part of a program: +origin+ is where its first byte runs,
          # for code that is not at the start of the code segment, and +outside+ the place of each
          # label it names that is not in it.
          def assemble_placed(segments, numbers, origin:, outside:)
            place = ->(name) { @labels.key?(name) ? origin + @labels[name] : outside.fetch(name) { offset_of(name) } }
            bytes = @bytes.dup
            words = []
            @fixups.each do |at, kind, name|
              case kind
              when :near
                bytes[at, 2] = [place.(name) - (origin + at + 2)].pack("s<")
              when :near32
                bytes[at, 4] = [place.(name) - (origin + at + 4)].pack("l<")
              when :offset32
                bytes[at, 4] = [place.(name)].pack("V")
              when :gate
                # An interrupt gate's two halves of its routine's offset: the low word at +at+, the high at +at+ + 6.
                bytes[at, 2] = [place.(name) & 0xFFFF].pack("v")
                bytes[at + 6, 2] = [place.(name) >> 16].pack("v")
              when :offset
                bytes[at, 2] = [place.(name)].pack("v")
              when :segment
                bytes[at, 2] = [segments.fetch(name) { raise Error, "no segment is named #{name.inspect}" }].pack("v")
                words << at
              when :later_number
                number_name, size = name
                bytes[at, size / 8] = packed_number(number_named(numbers, number_name), size)
              when :later_bytes
                text_name, size = name
                text = number_named(numbers, text_name).b
                if text.bytesize > size
                  length = text.bytesize
                  raise Error, "#{text_name.inspect} is #{length} bytes and #{size} are kept"
                end

                bytes[at, size] = text.ljust(size, "\0".b)
              end
            end
            Assembled.new(bytes: bytes, segment_words: words)
          end

          private

          def emit(data)
            data = data.pack("C*") if data.is_a?(Array)
            @bytes << data
            self
          end

          def fixup(kind, name) = @fixups << [here, kind, name]

          def jump_near(opcode, label)
            emit(opcode.pack("C*"))
            fixup(code32? ? :near32 : :near, label)
            code32? ? dword(0) : word(0)
          end

          def segment?(operand) = SEGMENTS.include?(operand)
          def byte_size?(operand) = size_of(operand) == 8

          # A register's size, or a place's (Mem): one that says none is refused, since the instruction would
          # be a guess.
          def size_of(operand)
            return memory_size(operand) if operand.is_a?(Mem)
            return 32 if REGISTERS_32.include?(operand)
            return 8 if REGISTERS_8.include?(operand)

            16
          end

          # A register and a place of another size: `mov [a 32-bit word], ax` writes half of it. A place of no
          # size takes the register's.
          def refuse_size_mismatch!(register, operand)
            return unless register.is_a?(Symbol) && operand.is_a?(Mem) && operand.size
            return if size_of(register) == operand.size

            raise Error, "#{register} is #{size_of(register)} bits and #{operand.inspect} is #{operand.size}"
          end

          def memory_size(memory)
            memory.size || raise(Error, "#{memory.inspect} has no size, and nothing else here says one: give it size:")
          end

          # +byte_opcode+ for an 8-bit operand, +word_opcode+ for the others.
          def opcode_for(operand, byte_opcode, word_opcode) = byte_size?(operand) ? byte_opcode : word_opcode

          # mov register, number is one opcode with the register in it; mov [memory], number is C6h or C7h and
          # a modrm byte, in the place's size.
          def move_number(destination, number)
            size = size_of(destination)
            if destination.is_a?(Mem)
              emit_modrm(size == 8 ? 0xC6 : 0xC7, nil, 0, destination, size: size)
            else
              operand_size_prefix(size)
              emit([size == 8 ? 0xB0 + REGISTERS_8.index(destination) : 0xB8 + field_of(destination)].pack("C"))
            end
            emit_number(number, size)
          end

          # The displacement of a place with 16-bit addressing. The processor adds it modulo 64K, so
          # a negative one means what it says; one that 16 bits cannot hold would be cut to another
          # place.
          def displacement_16(memory)
            return memory.disp if memory.disp.between?(-0x8000, 0xFFFF)

            raise Error, "#{memory.disp} does not fit a 16-bit address"
          end

          # A number as +size+ bits, low byte first: a signed or an unsigned one that fits. A
          # number not known yet (Later) is nought until #assemble.
          def emit_number(number, size)
            return emit(packed_number(number, size)) unless number.is_a?(Later)

            fixup(:later_number, [number.name, size])
            emit("\0".b * (size / 8))
          end

          def packed_number(number, size)
            fits = number.between?(-(1 << (size - 1)), (1 << size) - 1)
            raise Error, "#{number} does not fit #{size} bits" unless fits

            [number & ((1 << size) - 1)].pack({ 8 => "C", 16 => "v", 32 => "V" }.fetch(size))
          end

          def number_named(numbers, name)
            numbers.fetch(name) { raise Error, "no number is named #{name.inspect}" }
          end

          # arithmetic with a register, memory or number on the right. A number must fit the destination's size
          # (signed or unsigned); one that fits a signed byte takes the short form (83h), sign-extended.
          def arithmetic(name, destination, source)
            opcode, digit = ARITHMETIC.fetch(name)
            if source.is_a?(Integer) || source.is_a?(Later)
              size = size_of(destination)
              short = size != 8 && source.is_a?(Integer) && source.between?(-128, 127)
              return arithmetic_with_accumulator(digit, destination, source, size) if ACCUMULATORS.include?(destination) && !short

              emit_modrm(size == 8 ? 0x80 : (short ? 0x83 : 0x81), nil, digit, destination, size: size)
              emit_number(source, short ? 8 : size)
            elsif source.is_a?(Symbol)
              emit_modrm(opcode_for(source, opcode - 1, opcode), source, nil, destination)
            else
              emit_modrm(opcode_for(destination, opcode + 1, opcode + 2), destination, nil, source)
            end
          end

          # add, sub and the rest on AL, AX or EAX with a number the short form can't hold: one opcode (digit * 8
          # + 4 for a byte, + 5 for the others) then the number.
          def arithmetic_with_accumulator(digit, register, number, size)
            operand_size_prefix(size)
            emit([(digit * 8) + (size == 8 ? 4 : 5)].pack("C"))
            emit_number(number, size)
          end

          def count_by_one(operand, short_base, digit)
            if operand.is_a?(Symbol) && !byte_size?(operand)
              operand_size_prefix(size_of(operand))
              return emit([short_base + field_of(operand)].pack("C"))
            end

            emit_modrm(opcode_for(operand, 0xFE, 0xFF), nil, digit, operand)
          end

          ACCUMULATORS = %i[al ax eax].freeze

          def accumulator_with_address?(destination, source)
            (ACCUMULATORS.include?(destination) && direct?(source)) || (ACCUMULATORS.include?(source) && direct?(destination))
          end

          def direct?(operand) = operand.is_a?(Mem) && operand.base.nil? && operand.index.nil? && operand.seg.nil?

          # mov al/ax/eax from or to a plain address: the opcode carries the register, and the address follows.
          def move_accumulator(destination, source)
            into = ACCUMULATORS.include?(destination)
            register = into ? destination : source
            memory = into ? source : destination
            refuse_size_mismatch!(register, memory)
            address_size_prefix(memory.wide)
            operand_size_prefix(size_of(register))
            emit([(into ? 0xA0 : 0xA2) + (register == :al ? 0 : 1)].pack("C"))
            memory.wide ? dword(memory.disp) : word(displacement_16(memory))
          end

          def string_instruction(base, size, rep, wide)
            address_size_prefix(wide)
            operand_size_prefix(size)
            emit([0xF3].pack("C")) if rep
            emit([size == 8 ? base : base + 1].pack("C"))
          end

          # The prefixes that make an instruction the other size than its code is: 66h for the size of what it
          # works on, 67h for the size of the address it reaches. In 16-bit code the other size is 32 bits, in
          # 32-bit code it is 16.
          def operand_size_prefix(size)
            emit([0x66].pack("C")) if size != 8 && (size == 32) == !code32?
          end

          def address_size_prefix(wide)
            emit([0x67].pack("C")) if wide != code32?
          end

          # An instruction that is only an opcode but has a size, written in the size 32 or 16 whichever the code.
          def emit_with_operand_size(size, bytes)
            operand_size_prefix(size)
            emit(bytes.pack("C*"))
          end

          # One instruction with a modrm byte. +opcode+ is a byte or bytes; +register+ the register field (a
          # register name), or +digit+ (a number) when the opcode needs one; +operand+ the register or memory
          # the other field names. The operand-size prefix and any segment override come first.
          def emit_modrm(opcode, register, digit, operand, size: nil)
            refuse_size_mismatch!(register, operand) unless size
            size ||= size_of(register || operand)
            emit([SEGMENT_PREFIX.fetch(operand.seg)].pack("C")) if operand.is_a?(Mem) && operand.seg
            address_size_prefix(operand.wide) if operand.is_a?(Mem)
            operand_size_prefix(size)
            emit(Array(opcode).pack("C*"))
            field = digit || field_of(register)
            if operand.is_a?(Mem)
              operand.wide ? emit_wide_memory(field, operand) : emit_memory(field, operand)
            else
              emit([0xC0 | (field << 3) | field_of(operand)].pack("C"))
            end
          end

          def field_of(register)
            return REGISTERS_32.index(register) if REGISTERS_32.include?(register)
            return REGISTERS_16.index(register) if REGISTERS_16.include?(register)
            return REGISTERS_8.index(register) if REGISTERS_8.include?(register)
            return SEGMENTS.index(register) if SEGMENTS.include?(register)

            raise Error, "#{register.inspect} is not a register"
          end

          # The rm values of 16-bit addressing, by [base, index].
          ADDRESSING = Ractor.make_shareable({ %i[bx si] => 0, %i[bx di] => 1, %i[bp si] => 2, %i[bp di] => 3,
                                               [:si, nil] => 4, [:di, nil] => 5, [:bp, nil] => 6, [:bx, nil] => 7 })

          # A wide place: mod and rm, then a SIB byte (scale, index, base) where it has an index or esp is the base,
          # then its distance (8 bits where that holds it, else 32).
          def emit_wide_memory(field, memory)
            base, index, disp = memory.base, memory.index, memory.disp
            return emit([(field << 3) | 5].pack("C")) && dword(disp) if base.nil? && index.nil?

            scale = { 1 => 0, 2 => 1, 4 => 2, 8 => 3 }.fetch(memory.scale)
            if base.nil?
              emit([(field << 3) | 4, (scale << 6) | (field_of(index) << 3) | 5].pack("C*"))
              return dword(disp)
            end

            mod = if disp.zero? && base != :ebp then 0 elsif disp.between?(-128, 127) then 1 else 2 end
            if index || base == :esp
              emit([(mod << 6) | (field << 3) | 4, (scale << 6) | ((index ? field_of(index) : 4) << 3) | field_of(base)].pack("C*"))
            else
              emit([(mod << 6) | (field << 3) | field_of(base)].pack("C"))
            end
            return if mod.zero?

            mod == 1 ? emit([disp & 0xFF].pack("C")) : dword(disp)
          end

          def emit_memory(field, memory)
            return emit([(field << 3) | 6].pack("C")) && word(displacement_16(memory)) if memory.base.nil?

            rm = ADDRESSING.fetch([memory.base, memory.index]) { raise Error, "[#{memory.base}+#{memory.index}] is not an address" }
            disp = displacement_16(memory)
            if disp.zero? && rm != 6
              emit([(field << 3) | rm].pack("C"))
            elsif disp.between?(-128, 127)
              emit([0x40 | (field << 3) | rm, disp & 0xFF].pack("C*"))
            else
              emit([0x80 | (field << 3) | rm].pack("C"))
              emit([disp].pack("s<"))
            end
          end
        end
      end
    end
  end
end
