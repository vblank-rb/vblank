# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # THE FLAT BUILD (`variants: { dos: :flat }`): the same game and the same runtime, run by the processor in
          # 32-bit PROTECTED MODE, for a game too big for real mode.
          #
          # ### Why leave real mode
          #
          # Real mode reaches memory 64K at a time. A segment register says where a 64K window starts (in sixteens
          # of bytes), and every address in the program is 16 bits inside that window. So code, numbers and each
          # kind of picture are held to one segment of 64K, and the card and memory past 640K are out of reach. The
          # 486's own 3D games ran in protected mode instead, where a segment register picks a DESCRIPTOR (a base
          # address and a size, kept in a table), and an address is 32 bits inside it: 4 gigabytes, which is all
          # the memory the machine has. This is a small switch into that mode of our own: no DOS extender is
          # shipped (DOS/4GW cannot be), and nothing is needed but the processor.
          #
          # ### How the program starts and enters protected mode
          #
          # DOS loads the program as it always loads one, in real mode, and starts the 16-bit code at the top of
          # the image (the START). That code does what only real mode can: it sets the video mode through the BIOS
          # (INT 10h). Then it builds the table of descriptors (the GDT), whose bases depend on where DOS put the
          # program, so each is worked out from the segment numbers the loader relocated, and gives the processor
          # the table (LGDT) and the table of interrupts (LIDT). It turns on the A20 line (a gate on the address
          # bus; without it address bit 20 reads as nought, and memory past 1 MB wraps round), sets bit 0 of CR0, and
          # jumps (JMP FAR) to rt_protected, in a 32-bit code segment. From there the program is 32-bit code, with
          # the same runtime and the same routines as the plain build, written by the same assembler (X86) with its
          # code set to 32 bits.
          #
          # Every segment of the plain build is a descriptor here (SELECTORS), so a segment register is loaded with
          # a selector where it was loaded with a segment number, and the code that points ES at the picture or GS at
          # the art is the code it was. Each descriptor has a limit of 4 gigabytes: where an address names a
          # register by 32 bits (X86::Mem, a "wide" place) it reaches as far as memory goes, and code is one segment of
          # any length, its jumps 32 bits.
          #
          # ### Addresses of 16 bits stay what they were
          #
          # In 32-bit code the prefix 67h makes an address 16 bits, [bx + si + 4], and cuts it at 64K as real mode does.
          # The assembler puts it on every place not made wide, and puts the prefix 66h the other way about (a
          # 16-bit number, which real mode needs no prefix for, takes one here). So the routines that were written
          # for real mode keep the meaning they had, bit for bit, and only the places that need more than 64K are
          # written wide (a table's entry, a picture past the first 64K): there a register is 32 bits and the
          # address is [ebx + esi * 4 + disp]. Growing the flat build is making more of the build wide, a routine
          # at a time, which the tests of each routine hold to the interpreter.
          #
          # ### Interrupts
          #
          # The timer (IRQ 0), the keyboard (IRQ 1) and the Sound Blaster (IRQ 5) are handled IN PROTECTED MODE, by
          # the routines the plain build already has, through the interrupt table the program carries (IDT, filled
          # by the assembler, since every routine's place is known as the program is built). They are not reflected
          # to real mode: a handler that switched modes twice for each timer tick would cost more than a game's
          # frame has to spare. The processor starts a protected-mode program with the interrupt controller's
          # IRQs at vectors 8 to 15, where it also reports faults (vector 13 is a program's mistake, which is also
          # the Sound Blaster's IRQ 5). So the program moves the controller's IRQs to vectors 20h to 27h and its
          # handlers sit there (VECTOR_OF_IRQ). The BIOS's own timer routine, which the plain build calls a
          # few times a second to keep the PC's time of day, is not called: the time of day stops while a flat
          # program runs.
          #
          # A fault (a vector under 20h) is caught and stopped by rt_exception, which writes EEh at 0040:00F4, a
          # byte of the free area a reader can see, and waits.
          #
          # ### Where everything sits
          #
          # The image DOS loads has, in order: the start (16-bit), the tables (GDT, IDT), the code (32-bit, the
          # runtime behind the game's), the art, the sounds. DOS gives the program every byte of conventional
          # memory, and the numbers, the picture the game draws, and the picture shown follow the image in it, as
          # they do in the plain build, so a reader that finds the numbers by the data segment's number
          # (Diagnostics::DOSMemory) finds them here. Only the stack differs a little: ESP starts at the top of
          # the numbers' first 64K, as SP did.
          #
          # ### What is not made yet
          #
          # Memory past 1 MB (XMS, or the processor's own address space above it), real-mode calls back to DOS from
          # protected mode (saves in a file; INT 21h), and the Sound Blaster. A game that reaches one is refused by
          # name (Lowering::FLAT_PART). Where the Sound Blaster is made, its DMA buffer must stay in the first
          # megabyte and not cross a 64K boundary, because the DMA chip counts 16 bits of address and has 24 in
          # all: that is a place in the numbers' segment, and a hardware address is its base added to its offset.
          module Flat
            # The selectors, each descriptor's number times 8 (bits 0 to 2 of a selector say its table and ring,
            # both nought here). The names are the segments of the plain build, and +video+ and +flat0+ are the card's
            # memory and the first megabyte whole.
            NAMES = %i[code data art sounds back shown save video flat0].freeze
            SELECTORS = Ractor.make_shareable(NAMES.each_with_index.to_h { |name, number| [name, (number + 1) * 8] })

            # What each descriptor is made from while the program starts: the name of a segment of the program, whose
            # number the loader fixes (the base is that number times 16), or a place of its own. +code+ is where
            # the program was loaded, which is where CS points.
            VIDEO_BASE = 0xA_0000
            FIRST_MEGABYTE_BASE = 0

            # The access bytes: present, ring 0, a segment of code that can be read or one of data that can be
            # written; and the flags with the limit's top four bits: counted in 4K, 32 bits, a limit of 4 GB.
            CODE_ACCESS = 0x9A
            DATA_ACCESS = 0x92
            FLAGS_AND_LIMIT = 0xCF

            # The interrupts the program handles and the vectors they sit at, once the controller's IRQs are moved
            # (INTERRUPT_BASE): IRQ 0 is the timer, 1 the keyboard, 5 the Sound Blaster.
            INTERRUPT_BASE = 0x20
            IRQS = Ractor.make_shareable({ timer: 0, keyboard: 1, sound_blaster: 5 })
            VECTORS_KEPT = 0x30

            # Where a fault leaves its mark for a reader: 0040:00F4.
            FAULT_MARK_AT = 0x4F4
            FAULT_MARK = 0xEE

            # The control register's bit 0, that turns protected mode on; and the port that turns A20 on (the
            # "fast gate" every machine since the PS/2 has), its bit 1.
            PROTECTION_ENABLE = 1
            FAST_A20_PORT = 0x92
            A20_BIT = 2

            module_function

            # The tables the start loads, as data right after the start's code: the GDT with each base still nought,
            # its six-byte pointer (a limit and where the table is), the same for the IDT, whose gates are the
            # handlers of the build (+handlers+, name to label), and the faults'. +handlers+ is what the program
            # has: the sound handler only where the build has sound.
            def emit_tables(asm, handlers)
              asm.label("rt_gdt")
              asm.bytes("\0" * 8)
              NAMES.each do |name|
                access = name == :code ? CODE_ACCESS : DATA_ACCESS
                base = { video: VIDEO_BASE, flat0: FIRST_MEGABYTE_BASE }.fetch(name, 0)
                asm.bytes(descriptor(base, access))
              end
              asm.label("rt_gdtr")
              asm.word(((NAMES.size + 1) * 8) - 1)
              asm.dword(0)

              asm.label("rt_idt")
              VECTORS_KEPT.times do |vector|
                handler = handlers.fetch(vector - INTERRUPT_BASE, nil) if vector >= INTERRUPT_BASE
                if vector < INTERRUPT_BASE then asm.interrupt_gate(SELECTORS.fetch(:code), "rt_exception")
                elsif handler then asm.interrupt_gate(SELECTORS.fetch(:code), handler)
                else asm.bytes("\0" * 8)
                end
              end
              asm.label("rt_idtr")
              asm.word((VECTORS_KEPT * 8) - 1)
              asm.dword(0)
            end

            # A descriptor of +base+: its limit's low word, the base's low word and next byte, the access byte,
            # the flags and the limit's top, and the base's top byte.
            def descriptor(base, access)
              [0xFFFF, base & 0xFFFF, (base >> 16) & 0xFF, access, FLAGS_AND_LIMIT, base >> 24].pack("vvCCCC")
            end

            # The handlers by IRQ number, from the build's own (+timer+, +keyboard+, +sound_blaster+: labels or nil).
            def handlers_by_irq(timer:, keyboard:, sound_blaster: nil)
              { IRQS.fetch(:timer) => timer, IRQS.fetch(:keyboard) => keyboard,
                IRQS.fetch(:sound_blaster) => sound_blaster }.compact
            end

            # The start, in 16-bit code: what only real mode can do, then the switch. The loader has put the PSP in
            # ES. The byte of the command tail that asks for the start gate (see Runtime#emit_start) is kept in BL
            # all through, and the segment of the program's numbers in AX as the program tells a reader where they
            # are. Ends at the far jump into rt_protected.
            def emit_real_mode_start(asm, memory)
              ica = Diagnostics::DOSMemory
              asm.bits(16)
              asm.label("start")
              asm.xor(:bl, :bl)
              asm.cmp(X86.mem(nil, PSP_TAIL_LENGTH, seg: :es, size: 8), 2)
              asm.jb("rt_no_tail")
              asm.mov(:bl, X86.mem(nil, PSP_TAIL_LENGTH + 2, seg: :es))
              asm.label("rt_no_tail")
              asm.push(:bx) # the BIOS may change BX
              asm.mov(:ax, Console::DOSHardware::MODE_13H)
              asm.int(0x10)
              asm.pop(:bx)
              asm.cli
              # Each descriptor's base is where the loader put its segment, times 16.
              emit_base_of_code(asm)
              %i[data art sounds back shown save].each { |name| emit_base_from_segment(asm, name) }
              # The program tells a reader where its numbers are, as the plain build does.
              asm.mov_segment(:ax, :data)
              asm.xor(:cx, :cx)
              asm.mov(:es, :cx)
              asm.mov(X86.mem(nil, ica::DATA_SEGMENT_AT, seg: :es), :ax)
              emit_table_pointer(asm, "rt_gdtr", "rt_gdt")
              emit_table_pointer(asm, "rt_idtr", "rt_idt")
              asm.in_byte(FAST_A20_PORT)
              asm.or(:al, A20_BIT)
              asm.and(:al, 0xFE) # bit 0 of this port resets the machine
              asm.out_byte(FAST_A20_PORT)
              asm.mov_offset(:si, "rt_gdtr")
              asm.lgdt(X86.mem(:si, 0, seg: :cs))
              asm.mov_offset(:si, "rt_idtr")
              asm.lidt(X86.mem(:si, 0, seg: :cs))
              asm.mov_from_cr0(:eax)
              asm.or(:eax, PROTECTION_ENABLE)
              asm.mov_to_cr0(:eax)
              asm.jmp_far_to_code32(SELECTORS.fetch(:code), "rt_protected")
              asm.bits(32)
            end

            # The base of the code's descriptor: the segment CS says, times 16.
            def emit_base_of_code(asm)
              asm.mov(:ax, :cs)
              emit_base_into_descriptor(asm, :code)
            end

            # The base of the descriptor +name+: the segment the loader fixed for it, times 16.
            def emit_base_from_segment(asm, name)
              asm.mov_segment(:ax, name)
              emit_base_into_descriptor(asm, name)
            end

            # The segment in AX made a base: times 16 written into the three places a descriptor keeps it.
            def emit_base_into_descriptor(asm, name)
              at = (NAMES.index(name) + 1) * 8
              asm.movzx(:eax, :ax)
              asm.shl(:eax, 4)
              asm.push(:eax)
              asm.mov_offset(:di, "rt_gdt")
              asm.mov(X86.mem(:di, at + 2, seg: :cs, size: 16), :ax)
              asm.shr(:eax, 16)
              asm.mov(X86.mem(:di, at + 4, seg: :cs, size: 8), :al)
              asm.mov(X86.mem(:di, at + 7, seg: :cs, size: 8), :ah)
              asm.pop(:eax)
            end
            private_class_method :emit_base_into_descriptor

            # rt_exception: where every fault of the processor goes (an interrupt under 20h). It marks the free area
            # a reader can see (FAULT_MARK_AT) and waits, so a program that went wrong in protected mode is found
            # stopped and not restarted by the machine.
            def emit_exception_handler(asm)
              asm.label("rt_exception")
              asm.cli
              asm.mov_segment(:ax, :flat0)
              asm.mov(:fs, :ax)
              asm.mov(X86.mem(nil, FAULT_MARK_AT, seg: :fs, size: 8), FAULT_MARK)
              asm.label("rt_exception_wait")
              asm.hlt
              asm.jmp("rt_exception_wait")
            end

            # A table's six-byte pointer given where the table is: the load place of the code times 16 and the table's
            # offset added.
            def emit_table_pointer(asm, pointer, table)
              asm.mov(:ax, :cs)
              asm.movzx(:eax, :ax)
              asm.shl(:eax, 4)
              asm.mov_offset(:di, table)
              asm.movzx(:edi, :di)
              asm.add(:eax, :edi)
              asm.mov_offset(:di, pointer)
              asm.mov(X86.mem(:di, 2, seg: :cs, size: 32), :eax)
            end
          end
        end
      end
    end
  end
end
