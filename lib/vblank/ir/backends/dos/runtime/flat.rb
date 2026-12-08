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
          # ### One selector for the art, held for the whole run
          #
          # GS names the art and is loaded once, at the start of protected mode. Every routine that loads GS for itself
          # pushes it and pops it, so it always comes back. A table, or a tile's pixels, is then read with one wide
          # address, [gs:index * scale + place], and no segment register is loaded for the read: a load takes several
          # clocks in protected mode, where the processor reads the descriptor, and a read is the hot path.
          #
          # The other design, one selector for the whole image with DS and SS on it, would turn every place the
          # narrow routines name (a variable, a list, a picture) into an offset from the start of the image, a wide
          # address in each of them. GS on the art gets the saving where it is measured and leaves the narrow
          # routines as the plain build has them.
          #
          # ### Art above 1 MB (the design that was chosen for memory past the first megabyte)
          #
          # The image selector was to be moved to when a place beyond the image had no segment of its own. It has
          # one here, and a better one: a selector whose BASE is fixed. DOS loads the image wherever it finds room,
          # so a place in the image is a number only the loader knows, and a selector over the image needs the
          # load address added to every place; memory above 1 MB is at 100000h whatever the loader did. So the art
          # selector's base is a choice made when the game is built: where the game's pictures and tables fit what
          # DOS leaves in the first megabyte (about 600K, MOST_CONVENTIONAL_BYTES) the base is the art's place in
          # the image, as before; where they do not, the whole art lives at EXTENDED_BASE (100000h), and the same
          # selector, held in GS for the whole run, names it. Every place in the art, picture or table or tile, is
          # an offset from the start of the art that the build knows, and no routine is widened or loads a register
          # for it: the routines that read the art already read it through GS or load the art's selector.
          #
          # What DOS loads is then the image without the art: the header of the MZ file counts only the code, and the art
          # follows it in the file as an overlay DOS never reads. The start reads it from the program's own file
          # into extended memory (rt_load_art): it finds the file's name where DOS leaves it (the environment's
          # tail, the word at 2Ch in the PSP), opens it and reads it a bounce buffer at a time through DOS
          # (Flat.emit_real_mode_call), copying each piece up with a 32-bit move. The art is the last bytes of the file, so
          # the program seeks to its size from the end and needs no number that depends on the header.
          #
          # Extended memory is the machine's own memory past 1 MB, which the BIOS reports in kilobytes (INT 15h,
          # AH=88h) from the real-mode start, before the switch. A game that needs more than the machine has
          # says so in words and leaves. The limit a build holds a game to is MOST_EXTENDED_BYTES, the 15 MB that
          # call can report on every machine: past it a game is refused at build time. A memory manager that takes
          # extended memory (HIMEM.SYS reports none through that call) leaves a game none, and the message says so.
          #
          # ### Calling DOS from protected mode (Flat.emit_real_mode_call)
          #
          # DOS runs in real mode, so a call to it is made by going back there and returning. That is a routine of 16-bit
          # code, in the first 64K of the code where a 16-bit offset reaches it (a 16-bit code descriptor, CODE16, has a
          # limit of 64K): it saves the stack pointer, loads every data segment register with a descriptor of 64K
          # limit (REAL_DATA; the processor keeps a segment's limit through the switch, and real mode needs 64K),
          # clears bit 0 of CR0, jumps far to real-mode code, restores the interrupt table of real mode, puts the
          # interrupt controller back to the BIOS's vectors (08h) and its mask as the BIOS had it, and lets
          # interrupts in (the BIOS's disk routines wait on them). It then does `int 21h` with the registers a block of
          # numbers in the data segment holds (REAL_REGISTERS), writes them back, and returns the way it came:
          # interrupts off, the controller moved again, the program's tables, PE, a far jump to rt_protected_again.
          # The one place saves in a file (gba-xstu1.59) and the sound's buffer will call DOS through is this routine,
          # so it is general: any interrupt of DOS or the BIOS, with the registers set by the caller. The bounce buffer
          # for a file's bytes is a place of the data segment, since real mode's DS is the data segment.
          #
          # The picture of the run is the same: the game's pictures and numbers stay in the first megabyte
          # (DMA and the card need that), only the art moves. Variables past 64K are a separate step ("not
          # made yet").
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
            NAMES = %i[code data art sounds back shown shown_scratch save video flat0].freeze
            SELECTORS = Ractor.make_shareable(NAMES.each_with_index.to_h { |name, number| [name, (number + 1) * 8] })

            # +shown_scratch+ is the picture shown moved on by two rows, the second of the two places a scenery routine keeps
            # its scratch rows (Runtime::Scenery#emit_scratch_selector). A selector cannot be moved on by paragraphs as a
            # real-mode segment is, so each place has a descriptor of its own.
            SCRATCH_ROWS = 2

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

            # The last line of the first controller (IRQ 7) raises an interrupt with nothing behind it when a line glitches,
            # and the controller never set its request, so it gets no end-of-interrupt. Every other vector from 20h to 2Fh
            # the program does not handle gets an end-of-interrupt and no more (the interrupt mask keeps them out; this is for
            # a line that fires before the mask is set). Only the first controller is moved, to 20h to 27h. The second stays at
            # the BIOS's base (70h to 77h) with every line masked, so nothing reaches 28h to 2Fh: those entries (IRQ 15 is
            # the second controller's last line, and would be spurious there) are kept so that no gate is missing.
            SPURIOUS_IRQS = [7, 15].freeze
            MASTER_COMMAND_PORT = 0x20
            SLAVE_COMMAND_PORT = 0xA0
            END_OF_INTERRUPT = 0x20

            # Where a fault leaves its mark for a reader: 0040:00F4.
            FAULT_MARK_AT = 0x4F4
            FAULT_MARK = 0xEE
            # The vector of the fault, a byte beside the mark.
            FAULT_VECTOR_AT = FAULT_MARK_AT + 1

            # The control register's bit 0, that turns protected mode on; and the port that turns A20 on (the
            # "fast gate" every machine since the PS/2 has), its bit 1.
            PROTECTION_ENABLE = 1
            FAST_A20_PORT = 0x92
            # The port whose top bit switches the non-maskable interrupt off (and the CMOS clock's register select).
            CMOS_INDEX_PORT = 0x70
            NMI_OFF = 0x80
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
                irq = vector - INTERRUPT_BASE
                if irq.negative? then asm.interrupt_gate(SELECTORS.fetch(:code), "rt_exception_#{vector}")
                else asm.interrupt_gate(SELECTORS.fetch(:code), handlers.fetch(irq) { SPURIOUS_IRQS.include?(irq) ? "rt_irq_spurious" : "rt_irq_unused" })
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
              # A memory manager (EMM386) or Windows has the machine in protected mode already, and the switch below would
              # fault. Say so in words and leave, before anything is changed.
              asm.smsw(:ax)
              asm.test(:al, 1)
              asm.jne("rt_already_protected")
              asm.push(:bx) # the BIOS may change BX
              asm.mov(:ax, Console::DOSHardware::MODE_13H)
              asm.int(0x10)
              asm.pop(:bx)
              asm.cli
              # Each descriptor's base is where the loader put its segment, times 16.
              emit_base_of_code(asm)
              %i[data art sounds back shown save].each { |name| emit_base_from_segment(asm, name) }
              emit_base_from_segment(asm, :shown_scratch, from: :shown, paragraphs_on: SCRATCH_ROWS * memory.screen.width / 16)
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
              emit_a20_check(asm)
              asm.mov(:al, NMI_OFF) # no non-maskable interrupt while the tables are changed: it has no handler yet
              asm.out_byte(CMOS_INDEX_PORT)
              asm.mov_offset(:si, "rt_gdtr")
              asm.lgdt(X86.mem(:si, 0, seg: :cs))
              asm.mov_offset(:si, "rt_idtr")
              asm.lidt(X86.mem(:si, 0, seg: :cs))
              asm.mov_from_cr0(:eax)
              asm.or(:eax, PROTECTION_ENABLE)
              asm.mov_to_cr0(:eax)
              asm.jmp_far_to_code32(SELECTORS.fetch(:code), "rt_protected")
              emit_refusals_in_words(asm)
              asm.bits(32)
            end

            # Address line 20 must be on, or memory past 1 MB wraps to the start of it. Written to be seen from a segment
            # at FFFFh: a word at 0000:0000 changed must not show at FFFF:0010, which it does with the line off.
            def emit_a20_check(asm)
              asm.xor(:ax, :ax)
              asm.mov(:es, :ax)
              asm.mov(:ax, 0xFFFF)
              asm.mov(:ds, :ax)
              asm.mov(:ax, X86.mem(nil, 0, seg: :es))
              asm.mov(:dx, :ax)
              asm.not(:ax)
              asm.mov(X86.mem(nil, 0, seg: :es), :ax)
              asm.cmp(:ax, X86.mem(nil, 0x10, seg: :ds))
              asm.mov(X86.mem(nil, 0, seg: :es), :dx) # the word put back
              asm.je("rt_no_a20")
            end

            # The two ways the switch can be refused, each a line through DOS and then out with an error level.
            def emit_refusals_in_words(asm)
              asm.label("rt_already_protected")
              asm.mov_offset(:dx, "rt_already_protected_text")
              asm.jmp("rt_say_and_leave")
              asm.label("rt_no_a20")
              asm.mov(:ax, 3) # text mode, so the words show
              asm.int(0x10)
              asm.mov_offset(:dx, "rt_no_a20_text")
              asm.label("rt_say_and_leave")
              asm.mov(:ax, :cs)
              asm.mov(:ds, :ax)
              asm.mov(:ah, 9)
              asm.int(0x21)
              asm.mov(:ax, 0x4C01)
              asm.int(0x21)
              asm.label("rt_already_protected_text")
              asm.bytes("This game needs the computer to run DOS by itself. Memory managers such as EMM386, and Windows, stop it.\r\n$")
              asm.label("rt_no_a20_text")
              asm.bytes("This computer would not turn on its memory above 1 MB, which this game needs.\r\n$")
            end

            # The base of the code's descriptor: the segment CS says, times 16.
            def emit_base_of_code(asm)
              asm.mov(:ax, :cs)
              emit_base_into_descriptor(asm, :code)
            end

            # The base of the descriptor +name+: the segment the loader fixed for it, times 16.
            def emit_base_from_segment(asm, name, from: name, paragraphs_on: 0)
              asm.mov_segment(:ax, from)
              asm.add(:ax, paragraphs_on) unless paragraphs_on.zero?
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
              INTERRUPT_BASE.times do |vector|
                asm.label("rt_exception_#{vector}")
                asm.mov(:bl, vector)
                asm.jmp("rt_exception")
              end
              asm.label("rt_irq_unused")
              asm.push(:eax)
              asm.mov(:al, END_OF_INTERRUPT)
              asm.out_byte(SLAVE_COMMAND_PORT) # the second controller too, which only an IRQ of its own reached
              asm.out_byte(MASTER_COMMAND_PORT)
              asm.pop(:eax)
              asm.label("rt_irq_spurious")
              asm.iret
              asm.label("rt_exception")
              asm.cli
              asm.mov_segment(:ax, :flat0)
              asm.mov(:fs, :ax)
              asm.mov(X86.mem(nil, FAULT_VECTOR_AT, seg: :fs, size: 8), :bl)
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
