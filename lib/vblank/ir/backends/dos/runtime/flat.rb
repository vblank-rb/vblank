# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # THE FLAT BUILD, the plain DOS build: the same game and the same runtime as the 16-bit
          # one (`variants: { dos: :sixteen_bit }`), run by the processor in 32-bit PROTECTED MODE,
          # where a game too big for real mode fits.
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
          # the same runtime and the same routines as the 16-bit build, written by the same
          # assembler (X86) with its code set to 32 bits.
          #
          # Every segment of the 16-bit build is a descriptor here (SELECTORS), so a segment
          # register is loaded with a selector where it was loaded with a segment number, and the
          # code that points ES at the picture or GS at the art is the code it was. Each descriptor
          # has a limit of 4 gigabytes: where an address names a register by 32 bits (X86::Mem, a
          # "wide" place) it reaches as far as memory goes, and code is one segment of any length,
          # its jumps 32 bits.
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
          # the routines the 16-bit build already has, through the interrupt table the program
          # carries (IDT, filled by the assembler, since every routine's place is known as the
          # program is built). They are not reflected to real mode: a handler that switched modes
          # twice for each timer tick would cost more than a game's frame has to spare. The
          # processor starts a protected-mode program with the interrupt controller's IRQs at
          # vectors 8 to 15, where it also reports faults (vector 13 is a program's mistake, which
          # is also the Sound Blaster's IRQ 5). So the program moves the controller's IRQs, once, as
          # it starts, to vectors 50h to 57h (INTERRUPT_BASE) and its handlers sit there (IRQS). The
          # BIOS's own timer routine, which the 16-bit build calls a few times a second to keep the
          # PC's time of day, is not called while the game plays in protected mode: the time of day,
          # the floppy motor's timeout and a disk cache's delayed writes wait. They run at the
          # BIOS's rate during a call to DOS (see "The timer during a call"), so a disk write made
          # by the game is not left waiting; the BIOS's timer does not run in between, so a disk
          # cache that delays its writes is written out only at the next call.
          #
          # A fault (a vector under 20h) is caught and stopped by rt_exception, which writes EEh at 0040:00F4, a
          # byte of the free area a reader can see, and waits.
          #
          # ### Where everything sits
          #
          # The image DOS loads has, in order: the start (16-bit), the tables (GDT, IDT), the code (32-bit, the
          # runtime behind the game's), the art, the sounds. DOS gives the program every byte of conventional
          # memory, and the numbers, the picture the game draws, and the picture shown follow the image in it, as
          # they do in the 16-bit build, so a reader that finds the numbers by the data segment's
          # number (Diagnostics::DOSMemory) finds them here. Only the stack differs a little: ESP
          # starts at the top of the numbers' first 64K, as SP did.
          #
          # A game too big for that keeps its art, and then its code too, above 1 MB (the two
          # sections below). The image DOS loads is then without the art, and where the code
          # moves, with only the low part of the code.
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
          # routines as the 16-bit build has them.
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
          # (Flat.emit_real_interrupt), copying each piece up with a 32-bit move. The art is the last bytes of the file, so
          # the program seeks to its size from the end and needs no number that depends on the header.
          #
          # Extended memory is the machine's own memory past 1 MB, and the start finds it before the switch, in real mode,
          # in one of two ways. Where a memory manager owns it (XMS: HIMEM.SYS, and DOSBox by default), the BIOS's count
          # (INT 15h, AH=88h) reports none, so the start asks the manager (INT 2Fh, AX=4300h and 4310h give its entry),
          # takes a block of the size the art needs (function 09h), locks it (0Ch) and uses the address the lock gives as the
          # art selector's base, written into the descriptor at run time. Where there is no manager, the BIOS's count
          # says what is there and the art goes at EXTENDED_BASE. The block is given back (0Dh, 0Ah) on every exit the
          # program has before it runs. A game that needs more than the machine has says so in words and leaves; the
          # limit a build holds a game to is MOST_EXTENDED_BYTES, the 15 MB the BIOS call can report on every machine.
          #
          # A file that cannot be read (it cannot be opened, the seek or a read fails, or it is shorter than the art needs)
          # ends the program with words that name the file, say what failed and say to copy the game again; the file is
          # closed on every way out.
          #
          # ### Calling DOS from protected mode (Flat.emit_real_call, Flat.emit_real_interrupt)
          #
          # DOS runs in real mode, so a call to it is made by going back there and returning. That is a routine of 16-bit
          # code, in the first 64K of the code where a 16-bit offset reaches it (a 16-bit code descriptor, CODE16, has a
          # limit of 64K): it saves the stack pointer, loads every data segment register with a descriptor of 64K
          # limit (REAL_DATA; the processor keeps a segment's limit through the switch, and real mode needs 64K),
          # clears bit 0 of CR0, jumps far to real-mode code, restores the interrupt table of real mode, sets the
          # interrupt controller's mask as the BIOS had it, and lets interrupts in (the BIOS's disk routines wait on them).
          # It then does `int 21h` with the registers a block of numbers in the data segment holds (REAL_REGISTERS), writes
          # them back, and returns the way it came: interrupts off, the game's mask, the program's tables, PE, a far jump
          # to rt_real_returned. The controller is never set up again: that loses a request in flight, so it stays at the
          # vectors the program moved it to, and the real interrupt table has routines there (emit_real_vectors).
          # The one place saves in a file and the art's loading call DOS through is this routine, so it is general: any
          # interrupt of DOS or the BIOS, with the registers set by the caller. The bounce buffer for the art's bytes is a place
          # of the data segment, since real mode's DS is the data segment (or the save memory's, for a save file's bytes).
          #
          # The caller's interrupt flag and the game's interrupt masks are put back on the way out. While the processor is in
          # real mode the Sound Blaster's line is masked for the call (nothing there answers the card, and its buffer
          # plays on over the last half until the call ends). The other lines the BIOS had open (the floppy's) go to the
          # BIOS's own routine for them, which the real interrupt table has at the BIOS's own vectors.
          #
          # ### The timer during a call
          #
          # The program's timer runs at its own rate, which is not the BIOS's, so the BIOS's timer routine, run as the timer's
          # interrupt, would count time wrongly if it ran under a call made while the game plays (the save file's). Instead the
          # timer's line goes, for the call, to a routine of the program's in real mode (rt_real_timer_ticks). It counts the
          # tick for the game (added to Frame::TIMER_TICKS after the call, and given to a song kept as AdLib writes by
          # rt_chiplog_catch_up, so its time does not stop for a save), and keeps the BIOS's own sum of the chip's counts
          # (Frame::BIOS_TIME) as the 16-bit build does: at each carry it calls the BIOS's timer
          # routine, so the floppy motor's timeout, the BIOS's disk timeouts and a disk cache's
          # delayed writes run at the BIOS's rate during the call. What does not run is the BIOS's
          # timer outside calls: nothing counts the time of day while the game plays. A save is on
          # the disk, or in the disk cache's hands, when its file is shut; a cache that delays its
          # writes finishes them during a later call, not at once. The other choice was to give the
          # tick to the program's own handler in real mode, which is 32-bit code that real mode
          # cannot run.
          #
          # A build that wants its sound to play on through a call (DOS#reflects_interrupts?) has
          # neither: its timer and its card are served in protected mode while DOS works
          # (Runtime::ReflectedInterrupts). There the BIOS's sum is kept by the routine each tick
          # reaches in real mode, so a tick that lands while a half of the card's buffer is mixed,
          # which is taken in protected mode, is counted for the game and does not reach the BIOS's
          # clock: that clock runs about 2% slow during calls.
          #
          # A key pressed or let go during a call is read from the keyboard's port by rt_real_keyboard, kept, and given to the
          # game's own keyboard routine after the call, so the game's buttons see it and the BIOS's buffer stays empty. DOS's
          # question about Control-C (INT 23h) is answered as its question about a disk error is (INT 24h): by the program.
          #
          # The game's pictures and numbers stay in the first megabyte (DMA and the card need
          # that); the art moves first, and the code after it. A build that fits below the
          # first megabyte keeps its art in the image as it always did, and one that does not
          # is built again with the art above it (DOS#build), so no game pays for what it does
          # not use.
          #
          # ### Code above 1 MB
          #
          # A game whose code does not fit below the first megabyte even with its art above it
          # is built a third way (DOS#build). The whole code goes in the file's tail with the
          # art, and is read into the same block, the code first and the art after it, each
          # from a whole paragraph. DOS loads only a low part, the start of the very same code:
          # the start, the tables, the real-mode routines, the faults' handlers, the call back
          # to DOS, rt_load_art and rt_load_code, written right after the tables and before the
          # game's code. Every place in the low copy and in the copy above 1 MB has the same
          # offset in the code, so no routine, call or jump changes. Every word DOS relocates
          # is in the low part, so what is read from the file is right wherever it is put (the
          # build checks this).
          #
          # The start jumps to rt_load_code, which does what rt_protected does up to the
          # loading, reads the code and the art, and then writes the two descriptors' bases,
          # through FS since a code segment cannot be written through. A far jump to the same
          # selector makes the processor read the descriptor again, so from there the program
          # runs above 1 MB, at rt_protected. A call to DOS goes down to the low copy by CODE16
          # and comes back up by the code's selector. While the code is loading, a call to DOS
          # runs none of the routines that are not read yet (CODE_IS_UP); the interrupt
          # controller has not been moved yet, so the keys pressed then go to the BIOS as they
          # would in real mode.
          #
          # Code above 1 MB is reached only with the A20 line on. The XMS 3.0 specification
          # requires the line to be left as it was by the memory manager's own move function
          # (0Bh) and by the BIOS's block move (INT 15h, AH=87h), so any other call to DOS or
          # to the BIOS can come back with it off. So after each call a build whose code moved
          # looks at it again, in real mode, and turns it on with port 92h if it is off. It
          # looks several times, since the specification calls the switch slow. A line that
          # stays off ends the program: the interrupt controller, its masks and the timer are
          # put back as DOS had them, the memory manager's block is given back, and the start's
          # words for the line are shown (emit_real_a20_lost).
          #
          # What the start says when there is not enough memory above 1 MB names the amount
          # this game needs. A file cut short would give as many bytes from its end as the code
          # and art, but not theirs, so the loader also checks where its seek came to. A reader
          # outside the program that has to find an instruction asks one place where the code
          # is, Diagnostics::DOSMemory.code_at, which reads the base of the code's descriptor.
          #
          # ### What is not made yet
          #
          # Variables past 64K, and the background records, sound effects and songs' tables of
          # the art past its first 64K, are held to the limits of the 16-bit build. Pictures,
          # tile pixels and tables are reached by 32-bit places, and so are the maps' cells and
          # the songs' notes of a game whose maps and music pass 64K (Memory#far_art). The Sound
          # Blaster's DMA buffer must stay in
          # the first megabyte and not cross a 64K boundary, because the DMA chip counts 16
          # bits of address and has 24 in all: that is a place in the numbers' segment, and a
          # hardware address is its base added to its offset
          # (Samples.emit_buffer_address_flat). Recordings stay in the first megabyte. A build
          # with only its art above 1 MB does not look at the A20 line again after a call to
          # DOS.
          module Flat
            # The selectors, each descriptor's number times 8 (bits 0 to 2 of a selector say its table and ring,
            # both nought here). The names are the segments of the 16-bit build, and +video+ and
            # +flat0+ are the card's memory and the first megabyte whole.
            NAMES = %i[code data art sounds back shown shown_scratch save video flat0 code16 real_data].freeze
            SELECTORS = Ractor.make_shareable(NAMES.each_with_index.to_h { |name, number| [name, (number + 1) * 8] })
            # The last two descriptors are only in a build that calls back to real mode (emit_real_call), which is the only
            # one that has a use for them.
            REAL_CALL_NAMES = %i[code16 real_data].freeze

            # +shown_scratch+ is the picture shown moved on by two rows, the second of the two places a scenery routine keeps
            # its scratch rows (Runtime::Scenery#emit_scratch_selector). A selector cannot be moved on by paragraphs as a
            # real-mode segment is, so each place has a descriptor of its own.
            SCRATCH_ROWS = 2

            # The pictures that have a descriptor for each row as well, where a picture is too big
            # for a segment (Runtime::Rows): after the others, a picture's rows one after the other.
            ROW_PICTURES = %i[back shown].freeze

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
            # The two descriptors a call back to real mode needs (emit_real_call): 16-bit code of 64K, and data of 64K from
            # address nought, counted in bytes and 16 bits. Real mode keeps the limit of the last descriptor a register held.
            LIMIT_64K_FLAGS = 0x00

            # The interrupts the program handles and the vectors they sit at, once the controller's IRQs are moved
            # (INTERRUPT_BASE): IRQ 0 is the timer, 1 the keyboard, 5 the Sound Blaster. The base is 50h because DOS
            # uses the vectors from 20h to 2Fh itself (INT 21h is a call to DOS), and an IRQ taken while the processor is
            # in real mode, during a call to DOS, goes through the real interrupt table at that vector. Nothing in a PC
            # or in DOS uses 50h to 57h, so the controller is moved once, as the program starts, and stays there.
            INTERRUPT_BASE = 0x50
            EXCEPTION_VECTORS = 0x20 # the processor's own faults, vectors 0 to 1Fh
            IRQS = Ractor.make_shareable({ timer: 0, keyboard: 1, sound_blaster: 5 })
            VECTORS_KEPT = INTERRUPT_BASE + 8

            # The last line of the first controller (IRQ 7) raises an interrupt with nothing behind it when a line glitches,
            # and the controller never set its request, so it gets no end-of-interrupt. Every other vector from 20h to 2Fh
            # the program does not handle gets an end-of-interrupt and no more (the interrupt mask keeps them out; this is for
            # a line that fires before the mask is set). Only the first controller is moved, to 50h to 57h. The second stays at
            # the BIOS's base (70h to 77h) with every line masked, so nothing reaches 58h and up. The vectors between the
            # faults and the first controller's (20h to 4Fh) have a gate that returns, so that no gate is missing.
            SPURIOUS_IRQS = [7, 15].freeze
            MASTER_COMMAND_PORT = 0x20
            SLAVE_COMMAND_PORT = 0xA0
            END_OF_INTERRUPT = 0x20

            # Where a fault leaves its mark for a reader: 0040:00F4.
            FAULT_MARK_AT = 0x4F4
            FAULT_MARK = 0xEE
            # The vector of the fault, a byte beside the mark.
            FAULT_VECTOR_AT = FAULT_MARK_AT + 1
            # The top of the stack as the fault left it, four bytes (only in a build that calls back to real mode, where
            # a fault in that code is likely to need it): where the program was, or an error code, for a reader that looks.
            FAULT_ADDRESS_AT = FAULT_MARK_AT + 4

            # The control register's bit 0, that turns protected mode on; and the port that turns A20 on (the
            # "fast gate" every machine since the PS/2 has), its bit 1.
            PROTECTION_ENABLE = 1
            FAST_A20_PORT = 0x92
            # The port whose top bit switches the non-maskable interrupt off (and the CMOS clock's register select).
            CMOS_INDEX_PORT = 0x70
            NMI_OFF = 0x80
            A20_BIT = 2
            # How many times the line is looked at after the port turns it on again, before
            # it is taken to stay off.
            A20_LOOKS = 0x1000
            # What a reader finds beside the fault mark where the line stayed off. The
            # processor's own faults are numbered below 20h.
            A20_LOST_FAULT = 0xA2

            # Where the art of a game that does not fit below the first megabyte is kept: the first byte above it. The most a
            # build holds a game to is what the BIOS call that reports extended memory (INT 15h, AH=88h) can say on
            # every machine, 15 MB (the 16 MB of a 24-bit address, less the first). The BIOS counts in kilobytes.
            EXTENDED_BASE = 0x10_0000
            MOST_EXTENDED_BYTES = 15 * 1024 * 1024
            # The word of the PSP that holds the segment of the program's environment, where DOS keeps its own file name.
            ENVIRONMENT_SEGMENT_AT = 0x2C

            # The art kept above 1 MB: how many bytes of it there are, which the start asks the BIOS for room for and reads
            # from the end of the program's file.
            ExtendedArt = Data.define(:bytes) do
              def kilobytes = (bytes + 1023) / 1024
              def seek_high = ((-bytes) & 0xFFFF_FFFF) >> 16
              def seek_low = (-bytes) & 0xFFFF
              def seek_end_high = X86.later(:tail_at_high)
              def seek_end_low = X86.later(:tail_at_low)
              def code_moved? = false

              # The number known only once the program is written: where in the file what DOS
              # does not load starts, +tail_at+ bytes in.
              def numbers(tail_at:, **) = { tail_at_high: tail_at >> 16, tail_at_low: tail_at & 0xFFFF }
            end

            # The code and the art both kept above 1 MB, in one block, the code first. How big
            # the code is, and where in the file the two start, are known only once the program
            # is written, so each number the start and the loader use is a name the assembler
            # fills in (X86::Later) from #numbers. +art_bytes+ is the art's size.
            ExtendedCodeAndArt = Data.define(:art_bytes) do
              def bytes = X86.later(:tail_bytes)
              def kilobytes = X86.later(:tail_kilobytes)
              def code_bytes = X86.later(:code_bytes)
              def seek_high = X86.later(:tail_seek_high)
              def seek_low = X86.later(:tail_seek_low)
              def seek_end_high = X86.later(:tail_at_high)
              def seek_end_low = X86.later(:tail_at_low)
              def code_moved? = true

              # Every number by its name, for +code_bytes+ of code, which with the art are the
              # last bytes of a file where they start +tail_at+ bytes in.
              def numbers(code_bytes:, tail_at:)
                total = code_bytes + art_bytes
                back = (-total) & 0xFFFF_FFFF
                kilobytes = (total + 1023) / 1024
                { tail_bytes: total, tail_kilobytes: kilobytes, code_bytes: code_bytes,
                  tail_seek_high: back >> 16, tail_seek_low: back & 0xFFFF,
                  tail_at_high: tail_at >> 16, tail_at_low: tail_at & 0xFFFF,
                  no_extended_text: "This game needs more memory above 1 MB than " \
                                    "this computer has free. It needs #{kilobytes}K. " \
                                    "Close other programs, or add memory.\r\n$" }
              end
            end

            # The bytes kept for the words that say how much memory a computer lacks.
            NO_EXTENDED_TEXT_BYTES = 160
            # A number in the data segment that is 1 once the code is above 1 MB, in a build
            # whose code moves.
            CODE_IS_UP = "rt code is up"
            # The label after the last byte the loader needs low, in a build whose code moves.
            LOW_END = "rt_low_end"

            # The numbers a call back to DOS keeps in the data segment (emit_real_call): the registers handed over and
            # taken back, the flags that came back, where the routine called is, whether it is called as an interrupt
            # (nought) or as a far call (one), the stack pointer to return to, the interrupt controllers' masks as DOS had
            # them (kept by the real-mode start) and as the program had them when it made the call, the environment's
            # segment, the handle of the file the loader has open (nought for none) and whether the call is for the save memory
            # (see emit_real_interrupt), the keys kept during the call (a count and their bytes), and the BIOS's timer
            # routine. In a build that reads its art (rt_load_art) there follow the file name and a buffer for bytes a read brings
            # in, which real mode reaches from the data segment.
            #
            # The buffer is not given back once the art is read: the data segment's places are made as the program is
            # built, and what the program keeps in one are numbers a place is told the address of, so a place cannot be
            # taken out afterwards without moving every other. An extended build pays 8K of its 64K for it.
            REAL_REGISTERS = "rt real registers"
            REAL_FIELDS = Ractor.make_shareable(%i[eax ebx ecx edx esi edi flags target far_call saved_esp pic_master pic_slave
                                                   game_master game_slave environment file_handle missed_ticks saved_vector key_count
                                                   key_queue0 key_queue1 key_queue2 key_queue3]
                                                  .each_with_index.to_h { |field, number| [field, number * 4] })
            # The bytes the keyboard's routine in real mode can keep (key_queue0 to key_queue3).
            KEY_QUEUE_BYTES = 16
            REAL_PATH = "rt real path"
            REAL_PATH_BYTES = 144
            REAL_BOUNCE = "rt real bounce"
            REAL_BOUNCE_BYTES = 8192
            DOS_INTERRUPT = 0x21
            BIOS_VIDEO_INTERRUPT = 0x10
            # Where the BIOS has the first interrupt controller's vectors, which a call to DOS needs it back at.
            BIOS_INTERRUPT_BASE = 0x08
            CONTROL_BREAK_VECTOR_AT = 0x23 * 4 # INT 23h's entry in the real interrupt table: DOS asks it about a Control-C
            TIMER_VECTOR_AT = BIOS_INTERRUPT_BASE * 4 # the real interrupt table's entry for the BIOS's timer routine
            # What a call to real mode is (the field far_call): an interrupt of DOS's or the BIOS's, a far call to a routine of
            # theirs (the memory manager's), or the program's own 16-bit routine that writes the save file.
            CALL_INTERRUPT = 0
            CALL_FAR = 1
            CALL_SAVE_FLUSH = 2
            CALL_SAVE_LOAD = 3

            # The memory manager (XMS, INT 2Fh function 4300h) and its calls: the functions that report the biggest free
            # block, allocate, lock (give the address) and free; and the cells the real-mode start keeps about it in the
            # code (rt_xms_cells): its far address, the block's handle (nought for none) and the block's address.
            XMS_PRESENT_CALL = 0x4300
            XMS_ENTRY_CALL = 0x4310
            XMS_PRESENT = 0x80
            XMS_LARGEST_FREE = 0x08
            XMS_ALLOCATE = 0x09
            XMS_FREE = 0x0A
            XMS_LOCK = 0x0C
            XMS_UNLOCK = 0x0D
            XMS_CELLS = "rt_xms_cells"
            XMS_HANDLE_AT = 4
            XMS_BASE_AT = 6

            module_function

            # The names that have a descriptor, in the table's order: those of a call back to real
            # mode are last, and only where there is one.
            def descriptor_names(real_call) = real_call ? NAMES : NAMES - REAL_CALL_NAMES

            # The selectors +screen+'s program loads by name. Where its pictures are in rows, a
            # picture's name is its first row's selector, which reaches the whole of it too (no
            # limit), and the picture moved on by the scratch rows is the selector of that many rows
            # on.
            def selectors(screen, real_call:)
              return SELECTORS unless Rows.apart?(screen)

              rows = ROW_PICTURES.each_with_index.to_h { |name, number| [name, row_selector(number, screen, real_call: real_call)] }
              SELECTORS.merge(rows).merge(shown_scratch: rows.fetch(:shown) + (SCRATCH_ROWS * Rows::SELECTOR_STEP))
            end

            # A picture's descriptors: a row each, and the spare one after them (Runtime::Rows).
            def rows_of_descriptors(screen) = screen.height + 1

            # The selector of the first row of the +number+th of ROW_PICTURES.
            def row_selector(number, screen, real_call:)
              (descriptor_names(real_call).size + 1 + (number * rows_of_descriptors(screen))) * Rows::SELECTOR_STEP
            end

            # The tables the start loads, as data right after the start's code: the GDT with each base still nought,
            # its six-byte pointer (a limit and where the table is), the same for the IDT, whose gates are the
            # handlers of the build (+handlers+, name to label), and the faults'. +handlers+ is what the program
            # has: the sound handler only where the build has sound.
            def emit_tables(asm, handlers, screen:, real_call: false)
              names = descriptor_names(real_call)
              row_count = Rows.apart?(screen) ? ROW_PICTURES.size * rows_of_descriptors(screen) : 0
              asm.label("rt_gdt")
              asm.bytes("\0" * 8)
              names.each do |name|
                access = %i[code code16].include?(name) ? CODE_ACCESS : DATA_ACCESS
                base = { video: VIDEO_BASE, flat0: FIRST_MEGABYTE_BASE }.fetch(name, 0)
                asm.bytes(descriptor(base, access, REAL_CALL_NAMES.include?(name) ? LIMIT_64K_FLAGS : FLAGS_AND_LIMIT))
              end
              asm.bytes(descriptor(0, DATA_ACCESS) * row_count)
              asm.label("rt_gdtr")
              asm.word(((names.size + 1 + row_count) * Rows::SELECTOR_STEP) - 1)
              asm.dword(0)

              asm.label("rt_idt")
              VECTORS_KEPT.times do |vector|
                irq = vector - INTERRUPT_BASE
                if vector < EXCEPTION_VECTORS then asm.interrupt_gate(SELECTORS.fetch(:code), "rt_exception_#{vector}")
                elsif irq.negative? then asm.interrupt_gate(SELECTORS.fetch(:code), "rt_irq_spurious")
                else asm.interrupt_gate(SELECTORS.fetch(:code), handlers.fetch(irq) { SPURIOUS_IRQS.include?(irq) ? "rt_irq_spurious" : "rt_irq_unused" })
                end
              end
              asm.label("rt_idtr")
              asm.word((VECTORS_KEPT * 8) - 1)
              asm.dword(0)
            end

            # A descriptor of +base+: its limit's low word, the base's low word and next byte, the access byte,
            # the flags and the limit's top, and the base's top byte.
            def descriptor(base, access, flags_and_limit = FLAGS_AND_LIMIT)
              [0xFFFF, base & 0xFFFF, (base >> 16) & 0xFF, access, flags_and_limit, base >> 24].pack("vvCCCC")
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
            def emit_real_mode_start(asm, memory, extended_art: nil, real_call: !extended_art.nil?, reflected: nil)
              ica = Diagnostics::DOSMemory
              asm.bits(16)
              asm.label("start")
              # The environment's segment, where DOS keeps the program's own file name (rt_load_art), kept in BP.
              asm.mov(:bp, X86.mem(nil, ENVIRONMENT_SEGMENT_AT, seg: :es, size: 16)) if real_call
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
              emit_extended_memory_start(asm, extended_art) if extended_art
              asm.push(:bx) # the BIOS may change BX and BP
              asm.push(:bp) if real_call
              asm.mov(:ax, Console::DOSHardware::MODE_13H)
              asm.int(0x10)
              asm.pop(:bp) if real_call
              asm.pop(:bx)
              ModeX.emit_mode_registers(asm) if memory.screen.mode == :mode_x
              asm.cli
              # Each descriptor's base is where the loader put its segment, times 16. The art of a game that keeps it above
              # 1 MB is where the memory manager's block is, or at the first megabyte's end (EXTENDED_BASE).
              emit_base_of_code(asm, real_call: real_call)
              %i[data art sounds back shown save].each do |name|
                emit_base_from_segment(asm, name) unless extended_art && name == :art
              end
              emit_art_base_from_cells(asm) if extended_art
              emit_base_from_segment(asm, :shown_scratch, from: :shown, paragraphs_on: SCRATCH_ROWS * memory.screen.width / 16)
              emit_row_bases(asm, memory.screen, real_call: real_call) if Rows.apart?(memory.screen)
              # The program tells a reader where its numbers are, as the 16-bit build does.
              asm.mov_segment(:ax, :data)
              asm.xor(:cx, :cx)
              asm.mov(:es, :cx)
              asm.mov(X86.mem(nil, ica::DATA_SEGMENT_AT, seg: :es), :ax)
              emit_table_pointer(asm, "rt_gdtr", "rt_gdt")
              emit_table_pointer(asm, "rt_idtr", "rt_idt")
              emit_a20_gate_opened(asm)
              emit_a20_check(asm)
              emit_interrupt_masks_kept(asm) if real_call
              asm.mov(:al, NMI_OFF) # no non-maskable interrupt while the tables are changed: it has no handler yet
              asm.out_byte(CMOS_INDEX_PORT)
              asm.mov_offset(:si, "rt_gdtr")
              asm.lgdt(X86.mem(:si, 0, seg: :cs))
              asm.mov_offset(:si, "rt_idtr")
              asm.lidt(X86.mem(:si, 0, seg: :cs))
              asm.mov_from_cr0(:eax)
              asm.or(:eax, PROTECTION_ENABLE)
              asm.mov_to_cr0(:eax)
              code_moved = !extended_art.nil? && extended_art.code_moved?
              entry = code_moved ? "rt_load_code" : "rt_protected"
              asm.jmp_far_to_code32(SELECTORS.fetch(:code), entry)
              emit_refusals_in_words(asm, extended_art)
              extended = !extended_art.nil?
              if real_call
                emit_real_call(asm, memory, extended: extended, code_moved: code_moved, reflected: reflected)
              end
              asm.bits(32)
            end

            # What the real-mode start does for a game that keeps its art above 1 MB (+art+, a Data of the bytes): finds
            # room for it, before anything is changed, and leaves in words when there is none. A memory manager (XMS, which
            # HIMEM.SYS and the memory the program's host gives) owns extended memory where there is one: the start asks
            # it for the biggest block free, takes one, and locks it, which gives the address. With none, the memory is the
            # BIOS's (INT 15h, AH=88h, which counts in kilobytes) and starts at EXTENDED_BASE. The far address of the
            # manager's routines, the block's handle and its address are kept in XMS_CELLS, in the code.
            def emit_extended_memory_start(asm, art)
              cell = ->(at, size = 16) { X86.mem(:si, at, seg: :cs, size: size) }
              reload_cells = -> { asm.mov_offset(:si, XMS_CELLS) }
              call_manager = -> { reload_cells.call; asm.call_far(cell.call(0)) }
              asm.push(:bx)
              asm.mov(:ax, XMS_PRESENT_CALL)
              asm.int(0x2F)
              asm.cmp(:al, XMS_PRESENT)
              asm.jne("rt_no_xms")
              asm.mov(:ax, XMS_ENTRY_CALL)
              asm.int(0x2F)
              reload_cells.call
              asm.mov(cell.call(0), :bx)
              asm.mov(cell.call(2), :es)
              asm.mov(:ah, XMS_LARGEST_FREE)
              call_manager.call
              asm.cmp(:ax, art.kilobytes)
              asm.jb("rt_no_extended")
              asm.mov(:ah, XMS_ALLOCATE)
              asm.mov(:dx, art.kilobytes)
              call_manager.call
              asm.cmp(:ax, 1)
              asm.jne("rt_no_extended")
              reload_cells.call
              asm.mov(cell.call(XMS_HANDLE_AT), :dx)
              asm.mov(:ah, XMS_LOCK)
              call_manager.call
              asm.cmp(:ax, 1)
              asm.jne("rt_no_extended")
              reload_cells.call
              asm.mov(cell.call(XMS_BASE_AT), :bx)
              asm.mov(cell.call(XMS_BASE_AT + 2), :dx)
              asm.jmp("rt_extended_ready")
              asm.label("rt_no_xms")
              asm.mov(:ah, 0x88)
              asm.int(0x15)
              asm.cmp(:ax, art.kilobytes)
              asm.jb("rt_no_extended")
              asm.label("rt_extended_ready")
              asm.pop(:bx)
            end
            private_class_method :emit_extended_memory_start

            # The art's descriptor given the base that was found (XMS_CELLS).
            def emit_art_base_from_cells(asm)
              asm.mov_offset(:si, XMS_CELLS)
              asm.mov(:eax, X86.mem(:si, XMS_BASE_AT, seg: :cs, size: 32))
              emit_base_of_eax_into_descriptor(asm, :art)
            end
            private_class_method :emit_art_base_from_cells

            # The interrupt controllers' masks as DOS had them, kept (the first in BH, the second in DH) until the start is in
            # protected mode, since a call to DOS puts them back (emit_real_call).
            def emit_interrupt_masks_kept(asm)
              asm.in_byte(0x21)
              asm.mov(:bh, :al)
              asm.in_byte(0xA1)
              asm.mov(:dh, :al)
            end
            private_class_method :emit_interrupt_masks_kept

            # The A20 line turned on by the port that does it on every machine since the PS/2.
            def emit_a20_gate_opened(asm)
              asm.in_byte(FAST_A20_PORT)
              asm.or(:al, A20_BIT)
              asm.and(:al, 0xFE) # bit 0 of this port resets the machine
              asm.out_byte(FAST_A20_PORT)
            end
            private_class_method :emit_a20_gate_opened

            # After a call to DOS in a build whose code is above 1 MB, before the code up there
            # is run again. A call to DOS or to the BIOS can come back with A20 off: the XMS
            # 3.0 specification requires it to be kept only by the memory manager's move
            # function and the BIOS's block move. It is looked at and turned on again, and
            # looked at up to A20_LOOKS times, since the switch can act late. A machine on
            # which it stays off ends the program (emit_real_a20_lost), which must not run
            # code at addresses that have wrapped.
            def emit_a20_kept_on(asm, memory)
              emit_a20_check(asm, off: "rt_real_a20_off")
              asm.jmp("rt_real_a20_on")
              asm.label("rt_real_a20_off")
              emit_a20_gate_opened(asm)
              asm.mov(:cx, A20_LOOKS)
              asm.label("rt_real_a20_look")
              # A second word, so a byte above 1 MB that happened to match the first is not
              # taken for a line that is off.
              emit_a20_check(asm, off: "rt_real_a20_still_off", flip: 0x5555)
              asm.jmp("rt_real_a20_on")
              asm.label("rt_real_a20_still_off")
              asm.dec(:cx)
              asm.jne("rt_real_a20_look")
              emit_real_a20_lost(asm, memory)
              asm.label("rt_real_a20_on")
            end
            private_class_method :emit_a20_kept_on

            # A20 stayed off, so the program ends. The processor is in real mode with
            # interrupts off and the program's stack. What the program moved is put back so
            # that DOS and the BIOS work as they did: the first interrupt controller to the
            # BIOS's vectors (it can have been moved, or not yet), both controllers' masks, and
            # the timer to the BIOS's rate. A reader is told (FAULT_MARK_AT), the memory
            # manager's block is given back, and the start's words for the line are shown.
            def emit_real_a20_lost(asm, memory)
              field = ->(name, size = 32) { real_field(memory, name, size) }
              h = Console::DOSHardware
              asm.mov_segment(:ax, :data)
              asm.mov(:ds, :ax)
              asm.xor(:ax, :ax)
              asm.mov(:es, :ax)
              mark = FAULT_MARK | (A20_LOST_FAULT << 8) # the vector's byte follows the mark
              asm.mov(X86.mem(nil, FAULT_MARK_AT, seg: :es, size: 16), mark)
              # ICW1 to ICW4: set up again, the second controller on IRQ 2, 8086 mode.
              asm.mov(:al, 0x11)
              asm.out_byte(MASTER_COMMAND_PORT)
              [BIOS_INTERRUPT_BASE, 4, 1].each do |word|
                asm.mov(:al, word)
                asm.out_byte(0x21)
              end
              emit_interrupt_masks(asm, field.call(:pic_master, 8), field.call(:pic_slave, 8))
              asm.mov(:al, h::PIT_SET_COUNTER_0)
              asm.out_byte(h::PIT_COMMAND)
              asm.xor(:al, :al) # a count of 65536, the rate the BIOS sets
              2.times { asm.out_byte(h::PIT_COUNTER_0) }
              # A byte the keyboard was waiting to hand over is read: the controller lost its
              # request when it was set up, and the keyboard sends no more until it is read.
              asm.in_byte(0x60)
              asm.sti
              emit_xms_free_in_real_mode(asm, "rt_real_a20_nothing_to_free")
              asm.jmp("rt_no_a20")
            end
            private_class_method :emit_real_a20_lost

            # Address line 20 must be on, or memory past 1 MB wraps to the start of it. Written
            # to be seen from a segment at FFFFh: a word at 0000:0000 changed must not show at
            # FFFF:0010, which it does with the line off, and then it jumps to +off+. The
            # change is the word's bits inverted, or those of +flip+. Changes AX, DX, DS and
            # ES.
            def emit_a20_check(asm, off: "rt_no_a20", flip: nil)
              asm.xor(:ax, :ax)
              asm.mov(:es, :ax)
              asm.mov(:ax, 0xFFFF)
              asm.mov(:ds, :ax)
              asm.mov(:ax, X86.mem(nil, 0, seg: :es))
              asm.mov(:dx, :ax)
              flip ? asm.xor(:ax, flip) : asm.not(:ax)
              asm.mov(X86.mem(nil, 0, seg: :es), :ax)
              asm.cmp(:ax, X86.mem(nil, 0x10, seg: :ds))
              asm.mov(X86.mem(nil, 0, seg: :es), :dx) # the word put back
              asm.je(off)
            end

            # In real mode: the memory manager's block, if the start took one, unlocked and freed (a refusal after taking it).
            def emit_xms_free_in_real_mode(asm, nothing_to_free = "rt_no_extended_nothing_to_free")
              asm.mov_offset(:si, XMS_CELLS)
              asm.cmp(X86.mem(:si, XMS_HANDLE_AT, seg: :cs, size: 16), 0)
              asm.je(nothing_to_free)
              [XMS_UNLOCK, XMS_FREE].each do |function|
                asm.mov_offset(:si, XMS_CELLS)
                asm.mov(:dx, X86.mem(:si, XMS_HANDLE_AT, seg: :cs, size: 16))
                asm.mov(:ah, function)
                asm.call_far(X86.mem(:si, 0, seg: :cs, size: 16))
              end
              asm.label(nothing_to_free)
            end
            private_class_method :emit_xms_free_in_real_mode

            # The ways the start can refuse, each a line through DOS and then out with an error level.
            def emit_refusals_in_words(asm, extended_art = nil)
              asm.label("rt_already_protected")
              asm.mov_offset(:dx, "rt_already_protected_text")
              asm.jmp("rt_say_and_leave")
              asm.label("rt_no_a20")
              asm.mov(:ax, 3) # text mode, so the words show
              asm.int(0x10)
              asm.mov_offset(:dx, "rt_no_a20_text")
              asm.jmp("rt_say_and_leave")
              if extended_art
                asm.label("rt_no_extended")
                emit_xms_free_in_real_mode(asm)
                asm.mov(:ax, 3)
                asm.int(0x10)
                asm.mov_offset(:dx, "rt_no_extended_text")
                asm.jmp("rt_say_and_leave")
              end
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
              return unless extended_art

              asm.label("rt_no_extended_text")
              if extended_art.code_moved?
                # With the amount this game needs.
                asm.bytes_later(:no_extended_text, NO_EXTENDED_TEXT_BYTES)
              else
                asm.bytes("This game needs more memory above 1 MB than this computer " \
                          "has free. Close other programs, or add memory.\r\n$")
              end
              asm.label(XMS_CELLS)
              asm.dword(0) # the manager's routines, as a segment and an offset
              asm.word(0) # the block's handle
              asm.dword(EXTENDED_BASE) # the block's address
            end

            # The base of the code's descriptor: the segment CS says, times 16.
            def emit_base_of_code(asm, real_call: false)
              asm.mov(:ax, :cs)
              emit_base_into_descriptor(asm, :code)
              return unless real_call

              asm.mov(:ax, :cs) # the first left the base in EAX
              emit_base_into_descriptor(asm, :code16)
            end

            # The base of the descriptor +name+: the segment the loader fixed for it, times 16.
            def emit_base_from_segment(asm, name, from: name, paragraphs_on: 0)
              asm.mov_segment(:ax, from)
              asm.add(:ax, paragraphs_on) unless paragraphs_on.zero?
              emit_base_into_descriptor(asm, name)
            end

            # The bases of the rows' descriptors: the picture's first byte, and a row further on for
            # each. Changes EAX, ECX, EDX and DI.
            def emit_row_bases(asm, screen, real_call:)
              ROW_PICTURES.each_with_index do |name, number|
                asm.mov_segment(:ax, name)
                asm.movzx(:eax, :ax)
                asm.shl(:eax, 4)
                asm.mov_offset(:di, "rt_gdt")
                asm.add(:di, row_selector(number, screen, real_call: real_call))
                asm.mov(:cx, rows_of_descriptors(screen))
                asm.label("rt_row_bases_#{name}")
                asm.mov(:edx, :eax)
                asm.mov(X86.mem(:di, 2, seg: :cs, size: 16), :dx)
                asm.shr(:edx, 16)
                asm.mov(X86.mem(:di, 4, seg: :cs, size: 8), :dl)
                asm.mov(X86.mem(:di, 7, seg: :cs, size: 8), :dh)
                asm.add(:eax, screen.width)
                asm.add(:di, Rows::SELECTOR_STEP)
                asm.dec(:cx)
                asm.jne("rt_row_bases_#{name}")
              end
            end
            private_class_method :emit_row_bases

            # The segment in AX made a base: times 16 written into the three places a descriptor keeps it.
            def emit_base_into_descriptor(asm, name)
              asm.movzx(:eax, :ax)
              asm.shl(:eax, 4)
              emit_base_of_eax_into_descriptor(asm, name)
            end
            private_class_method :emit_base_into_descriptor

            # The base in EAX written into the three places the descriptor +name+ keeps it, EAX kept.
            def emit_base_of_eax_into_descriptor(asm, name)
              at = (NAMES.index(name) + 1) * 8
              asm.push(:eax)
              asm.mov_offset(:di, "rt_gdt")
              asm.mov(X86.mem(:di, at + 2, seg: :cs, size: 16), :ax)
              asm.shr(:eax, 16)
              asm.mov(X86.mem(:di, at + 4, seg: :cs, size: 8), :al)
              asm.mov(X86.mem(:di, at + 7, seg: :cs, size: 8), :ah)
              asm.pop(:eax)
            end
            private_class_method :emit_base_of_eax_into_descriptor

            # rt_exception: where every fault of the processor goes (an interrupt under 20h). It marks the free area
            # a reader can see (FAULT_MARK_AT) and waits, so a program that went wrong in protected mode is found
            # stopped and not restarted by the machine.
            def emit_exception_handler(asm, fault_address: false)
              EXCEPTION_VECTORS.times do |vector|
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
              if fault_address
                # The top of the stack: the address the program stopped at, or the error code for the vectors that push one.
                asm.mov(:eax, X86.mem(:esp, 0, size: 32))
                asm.mov(X86.mem(nil, FAULT_ADDRESS_AT, seg: :fs, size: 32), :eax)
              end
              asm.mov(X86.mem(nil, FAULT_VECTOR_AT, seg: :fs, size: 8), :bl)
              asm.mov(X86.mem(nil, FAULT_MARK_AT, seg: :fs, size: 8), FAULT_MARK)
              asm.label("rt_exception_wait")
              asm.hlt
              asm.jmp("rt_exception_wait")
            end

            # The data segment's room for a call back to DOS (emit_real_call). +extended_art+
            # is whether the art is read by rt_load_art, which is what the file's name and the
            # bounce buffer are for, and +code_moved+ whether the code is read with it (see
            # "Code above 1 MB").
            def reserve(memory, extended_art: false, code_moved: false)
              memory.reserve(REAL_REGISTERS, REAL_FIELDS.size * 4)
              return unless extended_art

              memory.reserve(REAL_PATH, REAL_PATH_BYTES)
              memory.reserve(REAL_BOUNCE, REAL_BOUNCE_BYTES)
              memory.reserve(CODE_IS_UP, 4) if code_moved
            end

            # Where the program kept the environment's segment (emit_real_call_start), for the save file's name.
            def environment_place(memory) = memory[REAL_REGISTERS] + REAL_FIELDS.fetch(:environment)

            # A register of a call to DOS as a place, which the level reading asks too
            # (Runtime::LevelReading).
            def real_field(memory, field, size = 32) = X86.mem(nil, memory[REAL_REGISTERS] + REAL_FIELDS.fetch(field), size: size)

            # THE CALL BACK TO REAL MODE, the 16-bit half: the code that runs while the processor is out of protected mode,
            # in the first 64K of the image where a 16-bit offset reaches it. See the comment atop this file, "Calling DOS
            # from protected mode". It is entered from rt_real_interrupt, with the stack pointer saved and interrupts off, in
            # 16-bit protected mode (CODE16, whose limit is 64K); it ends at rt_real_returned in the 32-bit code.
            def emit_real_call(asm, memory, extended: false, code_moved: false, reflected: nil)
              field = ->(name, size = 32) { real_field(memory, name, size) }
              asm.label("rt_real_idtr")
              asm.word(0x3FF) # the interrupt table real mode has: 256 vectors of four bytes at address nought
              asm.dword(0)
              emit_real_irq_routines(asm, memory)
              emit_reflected_routines(asm, memory, reflected) if reflected
              # DOS asks what to do about a disk error (INT 24h) through the program's own routine,
              # as the 16-bit build has it: fail the call, so the save stays in memory.
              asm.label("rt_real_critical_error")
              asm.mov(:al, Saving::FAIL)
              asm.iret
              # And what to do about a Control-C or Control-Break (INT 23h): nothing, as the game has no use for them.
              asm.label("rt_real_control_break")
              asm.iret
              if memory.reserved?(Saving::NAME)
                Saving.emit_real_routines(asm, memory) do
                  # Before a save file too long stops the program: DOS's masks without the
                  # line kept shut while in real mode, and the memory manager's block given
                  # back.
                  emit_interrupt_masks(asm, field.call(:pic_master, 8), field.call(:pic_slave, 8))
                  emit_xms_free_in_real_mode(asm, "rt_save_nothing_to_free") if extended
                end
              end
              asm.label("rt_real_enter")
              asm.mov(:ax, SELECTORS.fetch(:real_data))
              %i[ds es fs gs ss].each { |register| asm.mov(register, :ax) } # each keeps this limit of 64K in real mode
              asm.mov_from_cr0(:eax)
              asm.and(:eax, 0xFFFF_FFFE)
              asm.mov_to_cr0(:eax)
              asm.jmp_far_to_real("rt_real_mode")
              asm.label("rt_real_mode")
              asm.mov_segment(:ax, :data)
              asm.mov(:ds, :ax)
              asm.mov(:ss, :ax)
              asm.mov(:sp, field.call(:saved_esp, 16))
              asm.xor(:ax, :ax)
              asm.mov(:es, :ax)
              asm.mov_offset(:si, "rt_real_idtr")
              asm.lidt(X86.mem(:si, 0, seg: :cs))
              # The controller stays where the program put it (INTERRUPT_BASE): only which lines are let through changes, to the
              # ones DOS had, less the Sound Blaster's, whose interrupt nothing in real mode answers.
              if reflected&.samples
                reflected.emit_master_mask(asm, field.call(:pic_master, 8), field.call(:game_master, 8))
                asm.mov(:al, field.call(:pic_slave, 8))
                asm.out_byte(0xA1)
              else
                emit_interrupt_masks(asm, field.call(:pic_master, 8), field.call(:pic_slave, 8), always_masked: SOUND_BLASTER_LINE)
              end
              emit_real_vectors(asm, memory)
              reflected&.emit_vectors(asm)
              %i[eax ebx ecx edx esi edi].each { |register| asm.mov(register, field.call(register)) }
              asm.sti # the BIOS's routines for a disk wait on interrupts
              if memory.reserved?(Saving::NAME)
                asm.cmp(field.call(:far_call), CALL_SAVE_FLUSH)
                asm.je("rt_real_flush")
                asm.cmp(field.call(:far_call), CALL_SAVE_LOAD)
                asm.je("rt_real_load")
              end
              asm.cmp(field.call(:far_call), CALL_INTERRUPT)
              asm.jne("rt_real_far")
              asm.pushf # an interrupt's routine ends with IRET, which takes the flags a far call does not push
              asm.label("rt_real_far")
              asm.call_far(field.call(:target, 16))
              asm.jmp("rt_real_called")
              if memory.reserved?(Saving::NAME)
                asm.label("rt_real_flush")
                asm.call("rt_real_save_flush")
                asm.jmp("rt_real_called")
                asm.label("rt_real_load")
                asm.call("rt_real_save_load")
              end
              asm.label("rt_real_called")
              asm.push(:ax)
              asm.mov_segment(:ax, :data)
              asm.mov(:ds, :ax)
              asm.pop(:ax)
              %i[eax ebx ecx edx esi edi].each { |register| asm.mov(field.call(register), register) }
              asm.pushf
              asm.pop(:ax)
              asm.movzx(:eax, :ax)
              asm.mov(field.call(:flags), :eax)
              asm.cli
              emit_interrupt_masks(asm, field.call(:game_master, 8), field.call(:game_slave, 8))
              emit_a20_kept_on(asm, memory) if code_moved
              asm.mov_offset(:si, "rt_gdtr")
              asm.lgdt(X86.mem(:si, 0, seg: :cs))
              asm.mov_offset(:si, "rt_idtr")
              asm.lidt(X86.mem(:si, 0, seg: :cs))
              asm.mov_from_cr0(:eax)
              asm.or(:eax, PROTECTION_ENABLE)
              asm.mov_to_cr0(:eax)
              asm.jmp_far_to_code32(SELECTORS.fetch(:code), "rt_real_returned")
            end

            # The interrupts the controller raises while a call runs in real mode, at the vectors the program moved them to
            # (INTERRUPT_BASE). The timer's and the keyboard's are routines of the program's; every other line is the BIOS's
            # own, whose routine the real vectors are made to name (emit_real_vectors).
            #
            # rt_real_timer_ticks counts the tick (missed_ticks, which rt_real_returned adds to the program's count), adds the
            # chip's count to the BIOS's own sum, and at each carry calls the BIOS's timer routine as the BIOS's own interrupt
            # would, so the time of day, the floppy motor's timeout and a disk cache's delayed writes go on at the BIOS's rate
            # while DOS works. That routine tells the controller it was served; when it is not called, this does.
            #
            # rt_real_keyboard keeps the key's byte (key_queue) and tells the controller; rt_real_returned hands each to the
            # program's own keyboard routine, so a key pressed or let go in the call reaches the game's buttons and does not
            # fill the BIOS's buffer.
            def emit_real_irq_routines(asm, memory)
              field = ->(name, size = 32) { real_field(memory, name, size) }
              asm.label("rt_real_timer_ticks")
              asm.push(:ax)
              asm.push(:ds)
              asm.mov_segment(:ax, :data)
              asm.mov(:ds, :ax)
              asm.inc(field.call(:missed_ticks))
              emit_real_bios_tick(asm, memory, "rt_real_timer")
              asm.pop(:ds)
              asm.pop(:ax)
              asm.iret
              asm.label("rt_real_keyboard")
              asm.push(:ax)
              asm.push(:bx)
              asm.push(:ds)
              asm.mov_segment(:ax, :data)
              asm.mov(:ds, :ax)
              asm.in_byte(0x60)
              asm.mov(:bx, field.call(:key_count, 16))
              asm.cmp(:bx, KEY_QUEUE_BYTES)
              asm.jae("rt_real_keyboard_full")
              asm.mov(X86.mem(:bx, memory[REAL_REGISTERS] + REAL_FIELDS.fetch(:key_queue0), size: 8), :al)
              asm.inc(field.call(:key_count))
              asm.label("rt_real_keyboard_full")
              asm.mov(:al, END_OF_INTERRUPT)
              asm.out_byte(MASTER_COMMAND_PORT)
              asm.pop(:ds)
              asm.pop(:bx)
              asm.pop(:ax)
              asm.iret
            end
            private_class_method :emit_real_irq_routines

            # One tick of the timer's added to the BIOS's own sum of the chip's counts: at a carry
            # the BIOS's timer routine is called, and it answers the controller; else this does. DS
            # is the data segment.
            def emit_real_bios_tick(asm, memory, name)
              asm.add(X86.mem(nil, memory[Frame::BIOS_TIME], size: 16), Runtime.timer_count(memory.screen))
              asm.jb("#{name}_bios")
              asm.mov(:al, END_OF_INTERRUPT)
              asm.out_byte(MASTER_COMMAND_PORT)
              asm.jmp("#{name}_done")
              asm.label("#{name}_bios")
              asm.pushf
              asm.call_far(real_field(memory, :saved_vector))
              asm.label("#{name}_done")
            end
            private_class_method :emit_real_bios_tick

            # The routines that serve the timer and the card while DOS works (ReflectedInterrupts).
            def emit_reflected_routines(asm, memory, reflected)
              reflected.emit_real_routines(asm, memory,
                                           bios_tick: -> { emit_real_bios_tick(asm, memory, "rt_reflect_timer") },
                                           tick_missed: -> { asm.inc(real_field(memory, :missed_ticks)) })
            end
            private_class_method :emit_reflected_routines

            # The real interrupt table's entries a call needs, with ES nought: the timer's and the keyboard's lines at the
            # program's routines; the other lines of the first controller (the floppy's among them) at the BIOS's own routine
            # for the line, which the table has at the BIOS's base; the BIOS's timer routine kept for rt_real_timer_ticks;
            # and DOS's two questions, about a disk error and about a Control-C, at the program's answers.
            def emit_real_vectors(asm, memory)
              field = ->(name, size = 32) { real_field(memory, name, size) }
              { IRQS.fetch(:timer) => "rt_real_timer_ticks", IRQS.fetch(:keyboard) => "rt_real_keyboard" }.each do |irq, routine|
                asm.mov_offset(:ax, routine)
                asm.mov(X86.mem(nil, (INTERRUPT_BASE + irq) * 4, seg: :es, size: 16), :ax)
                asm.mov(X86.mem(nil, ((INTERRUPT_BASE + irq) * 4) + 2, seg: :es, size: 16), :cs)
              end
              (2..7).each do |irq|
                asm.mov(:eax, X86.mem(nil, (BIOS_INTERRUPT_BASE + irq) * 4, seg: :es, size: 32))
                asm.mov(X86.mem(nil, (INTERRUPT_BASE + irq) * 4, seg: :es, size: 32), :eax)
              end
              asm.mov(:eax, X86.mem(nil, TIMER_VECTOR_AT, seg: :es, size: 32))
              asm.mov(field.call(:saved_vector), :eax)
              { CONTROL_BREAK_VECTOR_AT => "rt_real_control_break", Saving::CRITICAL_ERROR_VECTOR => "rt_real_critical_error" }.each do |at, routine|
                asm.mov_offset(:ax, routine)
                asm.mov(X86.mem(nil, at, seg: :es, size: 16), :ax)
                asm.mov(X86.mem(nil, at + 2, seg: :es, size: 16), :cs)
              end
            end
            private_class_method :emit_real_vectors

            # The line of the first controller the Sound Blaster is on: masked while the processor is in real mode, where its
            # vector is the BIOS's and nothing there answers the card.
            SOUND_BLASTER_LINE = 1 << Console::DOSHardware::SOUND_BLASTER_IRQ

            # Both controllers' masks set (a number, or a place to read the mask from), with +always_masked+ lines of the first
            # added. The controller itself is not set up again: that loses a request that was on its way.
            def emit_interrupt_masks(asm, master_mask, slave_mask, always_masked: 0)
              asm.mov(:al, master_mask)
              asm.or(:al, always_masked) unless always_masked.zero?
              asm.out_byte(0x21)
              asm.mov(:al, slave_mask)
              asm.out_byte(0xA1)
            end
            private_class_method :emit_interrupt_masks

            # rt_real_interrupt and rt_real_far_call, the 32-bit half: the registers the routine is called with are the
            # fields of REAL_REGISTERS, which hold what it gave back when this returns, with the flags (bit 0 is the carry
            # flag, which DOS sets for an error). rt_real_interrupt takes the interrupt's number in AL and calls it as
            # an interrupt; rt_real_far_call calls the far address the caller has put in the field +target+, as the
            # memory manager's routines are called. EBX, EBP, ESI and EDI are kept, and so are the interrupt flag and
            # the interrupt controllers' masks and ES as they were; DS and SS come back as the
            # data segment, FS as the first megabyte and GS as the art, the way the program holds
            # them.
            #
            # See "The timer during a call" atop this file for what the call does with the
            # timer's ticks. Where the code moves above 1 MB (+code_moved+), the calls made
            # while it is being loaded run none of the routines that are not loaded yet
            # (CODE_IS_UP): no key is kept then, as the interrupt controller has not been
            # moved.
            def emit_real_interrupt(asm, memory, code_moved: false)
              field = ->(name, size = 32) { real_field(memory, name, size) }
              asm.label("rt_real_interrupt")
              asm.movzx(:eax, :al)
              asm.mov(:eax, X86.mem(nil, 0, index: :eax, scale: 4, seg: :fs, size: 32)) # the routine's far address, in the table at 0
              asm.mov(field.call(:target), :eax)
              asm.mov(field.call(:far_call), CALL_INTERRUPT)
              asm.jmp("rt_real_call_made")
              asm.label("rt_real_far_call")
              asm.mov(field.call(:far_call), CALL_FAR)
              asm.jmp("rt_real_call_made")
              if memory.reserved?(Saving::NAME)
                asm.label("rt_real_save_flush_call") # the save file written in one trip (emit_real_save_flush)
                asm.mov(field.call(:far_call), CALL_SAVE_FLUSH)
                asm.jmp("rt_real_call_made")
                asm.label("rt_real_save_load_call") # and read in one (emit_real_save_load)
                asm.mov(field.call(:far_call), CALL_SAVE_LOAD)
              end
              asm.label("rt_real_call_made")
              asm.pushf
              # ES is the picture's selector wherever a drawing routine draws, and a save is made
              # between two of them.
              asm.push(:es)
              %i[ebx ebp esi edi].each { |register| asm.push(register) }
              asm.in_byte(0x21)
              asm.mov(field.call(:game_master, 8), :al)
              asm.in_byte(0xA1)
              asm.mov(field.call(:game_slave, 8), :al)
              asm.mov(field.call(:saved_esp), :esp)
              asm.cli
              asm.jmp_far_to_code16(SELECTORS.fetch(:code16), "rt_real_enter")
              asm.label("rt_real_returned")
              asm.mov_segment(:ax, :data)
              asm.mov(:ds, :ax)
              asm.mov(:ss, :ax)
              asm.mov(:es, :ax)
              asm.mov(:esp, field.call(:saved_esp))
              asm.mov_segment(:ax, :flat0)
              asm.mov(:fs, :ax)
              asm.mov_segment(:ax, :art)
              asm.mov(:gs, :ax)
              # The timer's ticks that came while the processor was in real mode were counted by rt_real_timer_ticks; they are
              # added to the program's count now, and a song kept as AdLib writes (ChipLogs) is moved on by as many.
              asm.mov(:ecx, field.call(:missed_ticks))
              asm.mov(field.call(:missed_ticks), 0)
              asm.add(X86.mem(nil, memory[Frame::TIMER_TICKS], size: 32), :ecx)
              if code_moved
                asm.cmp(X86.mem(nil, memory[CODE_IS_UP], size: 32), 0)
                asm.je("rt_real_returned_loading")
              end
              if memory.reserved?(ChipLogs::VOICE_TABLE)
                asm.mov(:ebp, :ecx)
                asm.call("rt_chiplog_catch_up")
              end
              emit_real_keys_replayed(asm, memory)
              asm.label("rt_real_returned_loading") if code_moved
              %i[edi esi ebp ebx].each { |register| asm.pop(register) }
              asm.pop(:es)
              asm.popf # the interrupt flag as the caller had it
              asm.ret
            end

            # The keys that came while the processor was in real mode (rt_real_keyboard kept them), each given to the program's own
            # keyboard routine (rt_keyboard_byte) as if it had just been read from the port, so the game's buttons see it.
            def emit_real_keys_replayed(asm, memory)
              field = ->(name, size = 32) { real_field(memory, name, size) }
              asm.mov(:ecx, field.call(:key_count))
              asm.mov(field.call(:key_count), 0)
              asm.xor(:esi, :esi)
              asm.label("rt_real_keys_next")
              asm.cmp(:esi, :ecx)
              asm.jae("rt_real_keys_replayed")
              asm.mov(:al, X86.mem(:esi, memory[REAL_REGISTERS] + REAL_FIELDS.fetch(:key_queue0), size: 8))
              asm.call("rt_keyboard_byte")
              asm.inc(:esi)
              asm.jmp("rt_real_keys_next")
              asm.label("rt_real_keys_replayed")
            end
            private_class_method :emit_real_keys_replayed

            # The start's step before the data is used: the masks and the environment the real-mode start kept in BH, DH
            # and BP, put where a call back to DOS finds them.
            def emit_real_call_start(asm, memory)
              asm.mov(real_field(memory, :pic_master, 8), :bh)
              asm.mov(real_field(memory, :pic_slave, 8), :dh)
              asm.movzx(:ebp, :bp)
              asm.mov(real_field(memory, :environment), :ebp)
            end

            # rt_load_art: reads the art, the last +art.bytes+ bytes of the program's file, into extended memory from
            # offset nought of the art's selector. DOS keeps the file's name after the environment, which ends with two
            # noughts and a count of one word. A file that cannot be opened or read to its end stops the start in words
            # (rt_load_art_failed).
            def emit_load_art(asm, memory, art)
              field = ->(name, size = 32) { real_field(memory, name, size) }
              path = memory[REAL_PATH]
              bounce = memory[REAL_BOUNCE]
              call_dos = -> { asm.mov(:al, DOS_INTERRUPT); asm.call("rt_real_interrupt") }
              fail_unless_clear = lambda do |label|
                asm.test(field.call(:flags), 1)
                asm.jne(label)
              end
              asm.label("rt_load_art")
              asm.push(:ebx) # BL is the start's gate byte
              asm.mov(:esi, field.call(:environment))
              asm.shl(:esi, 4)
              asm.label("rt_load_art_scan")
              asm.cmp(X86.mem(:esi, 0, seg: :fs, size: 16), 0)
              asm.je("rt_load_art_found")
              asm.inc(:esi)
              asm.jmp("rt_load_art_scan")
              asm.label("rt_load_art_found")
              asm.add(:esi, 4)
              asm.mov(:edi, path)
              asm.label("rt_load_art_name")
              asm.mov(:al, X86.mem(:esi, 0, seg: :fs, size: 8))
              asm.mov(X86.mem(:edi, 0, size: 8), :al)
              asm.inc(:esi)
              asm.inc(:edi)
              asm.test(:al, :al)
              asm.jne("rt_load_art_name")
              asm.mov(field.call(:eax), 0x3D00) # open for reading
              asm.mov(field.call(:edx), path)
              call_dos.call
              fail_unless_clear.call("rt_load_art_failed_open")
              asm.mov(:ebx, field.call(:eax))
              asm.and(:ebx, 0xFFFF)
              asm.mov(field.call(:file_handle), :ebx)
              # What is read is at the end: its start is this far from it.
              asm.mov(field.call(:eax), 0x4202)
              asm.mov(field.call(:ebx), :ebx)
              asm.mov(field.call(:ecx), art.seek_high)
              asm.mov(field.call(:edx), art.seek_low)
              call_dos.call
              fail_unless_clear.call("rt_load_art_failed_read")
              # A file cut short, or one made longer, would still give as many bytes from its
              # end, and the wrong ones. So the place the seek came to must be where the build
              # put what follows the image.
              asm.cmp(field.call(:eax, 16), art.seek_end_low)
              asm.jne("rt_load_art_failed_read")
              asm.cmp(field.call(:edx, 16), art.seek_end_high)
              asm.jne("rt_load_art_failed_read")
              asm.mov(:ebp, art.bytes)
              asm.xor(:edi, :edi)
              emit_file_read(asm, memory, label: "rt_load_art", failed: "rt_load_art_failed_read")
              unless memory.reads_levels # which reads the file again as each level starts
                asm.mov(field.call(:eax), 0x3E00) # close
                asm.mov(field.call(:ebx), :ebx)
                call_dos.call
                asm.mov(field.call(:file_handle), 0)
              end
              asm.pop(:ebx)
              asm.ret
              emit_load_art_failure(asm, memory)
            end

            # +EBP+ bytes of the file whose handle is kept, from where it stands, into the art from
            # offset EDI, at least one: reads of the buffer's 8K, each copied up. +label+ begins the
            # names of the loop's places, and +failed+ is where a read that fails or ends short
            # goes. EBX is the handle, as the calls keep it. Changes EAX, ECX, EDX, ESI, EDI and
            # EBP.
            def emit_file_read(asm, memory, label:, failed:)
              field = ->(name, size = 32) { real_field(memory, name, size) }
              bounce = memory[REAL_BOUNCE]
              asm.label("#{label}_next")
              asm.mov(:ecx, REAL_BOUNCE_BYTES)
              asm.cmp(:ebp, :ecx)
              asm.jae("#{label}_whole")
              asm.mov(:ecx, :ebp)
              asm.label("#{label}_whole")
              asm.mov(field.call(:ecx), :ecx)
              asm.mov(field.call(:ebx), :ebx)
              asm.mov(field.call(:eax), 0x3F00) # read
              asm.mov(field.call(:edx), bounce)
              asm.mov(:al, DOS_INTERRUPT)
              asm.call("rt_real_interrupt")
              asm.test(field.call(:flags), 1)
              asm.jne(failed)
              asm.mov(:eax, field.call(:eax))
              asm.and(:eax, 0xFFFF)
              asm.je(failed) # the file ended first
              asm.sub(:ebp, :eax)
              asm.lea(:ecx, X86.mem(:eax, 3))
              asm.shr(:ecx, 2)
              asm.mov(:esi, bounce)
              asm.push(:edi)
              asm.mov_segment(:dx, :art)
              asm.mov(:es, :dx)
              asm.cld
              asm.movs(32, rep: true, wide: true)
              asm.mov_segment(:dx, :data)
              asm.mov(:es, :dx)
              asm.pop(:edi)
              asm.add(:edi, :eax)
              asm.test(:ebp, :ebp)
              asm.jne("#{label}_next")
            end

            # What a build whose code moves above 1 MB keeps low, written after the tables and
            # before the game's code (see "Code above 1 MB"): the faults' handlers, the call
            # back to DOS, the loader and rt_load_code, which is where the start jumps to.
            # +art+ is an ExtendedCodeAndArt. Ends at the label LOW_END.
            def emit_low_code(asm, memory, art)
              emit_exception_handler(asm, fault_address: true)
              emit_real_interrupt(asm, memory, code_moved: true)
              emit_load_art(asm, memory, art)
              emit_load_code(asm, memory, art)
              asm.label(LOW_END)
            end

            # rt_load_code: protected mode entered in the low copy of the code. It clears the
            # numbers and keeps what the start found as rt_protected does, reads the code and
            # the art into the block, moves the two descriptors there, and jumps up to
            # rt_protected in the copy just read.
            def emit_load_code(asm, memory, art)
              asm.label("rt_load_code")
              Runtime.emit_protected_segments(asm)
              Runtime.emit_numbers_cleared(asm, memory)
              emit_real_call_start(asm, memory)
              asm.call("rt_load_art")
              # EAX is the block's address and EDX the GDT's, which the real-mode start kept.
              asm.mov_offset(:di, XMS_CELLS)
              asm.mov(:eax, X86.mem(:edi, XMS_BASE_AT, seg: :cs, size: 32))
              asm.mov_offset(:di, "rt_gdtr")
              asm.mov(:edx, X86.mem(:edi, 2, seg: :cs, size: 32))
              emit_base_through_flat0(asm, :code)
              asm.add(:eax, art.code_bytes) # the art follows the code in the block
              emit_base_through_flat0(asm, :art)
              asm.jmp_far_reloading_code(SELECTORS.fetch(:code), "rt_protected")
            end
            private_class_method :emit_load_code

            # The base in EAX written into the descriptor +name+ of the GDT at the address in
            # EDX, through FS, the first megabyte's selector (a code segment cannot be written
            # through). EAX is kept.
            def emit_base_through_flat0(asm, name)
              at = (NAMES.index(name) + 1) * 8
              asm.mov(X86.mem(:edx, at + 2, seg: :fs, size: 16), :ax)
              asm.ror(:eax, 16)
              asm.mov(X86.mem(:edx, at + 4, seg: :fs, size: 8), :al)
              asm.mov(X86.mem(:edx, at + 7, seg: :fs, size: 8), :ah)
              asm.ror(:eax, 16)
            end
            private_class_method :emit_base_through_flat0

            # What the start says when the art cannot be read, and how it leaves: the file closed, the memory manager's
            # block given back, the screen in text mode, the file's name and what went wrong in words, and out to DOS
            # with an error level. Every step is a call back to DOS (rt_real_interrupt), made before the timer starts.
            def emit_load_art_failure(asm, memory)
              field = ->(name, size = 32) { real_field(memory, name, size) }
              path = memory[REAL_PATH]
              bounce = memory[REAL_BOUNCE]
              call_dos = -> { asm.mov(:al, DOS_INTERRUPT); asm.call("rt_real_interrupt") }
              print_at = lambda do |place|
                asm.mov(field.call(:eax), 0x0900)
                asm.mov(field.call(:edx), place)
                call_dos.call
              end
              copy_text = lambda do |label|
                asm.mov_offset(:si, label)
                asm.call("rt_art_copy_text")
                print_at.call(bounce)
              end
              asm.label("rt_load_art_failed_open")
              asm.mov_offset(:si, "rt_art_text_open")
              asm.jmp("rt_load_art_failed")
              asm.label("rt_load_art_failed_read")
              asm.mov_offset(:si, "rt_art_text_read")
              asm.label("rt_load_art_failed")
              asm.push(:esi)
              asm.cmp(field.call(:file_handle), 0)
              asm.je("rt_art_failed_closed")
              asm.mov(field.call(:eax), 0x3E00)
              asm.mov(:ebx, field.call(:file_handle))
              asm.mov(field.call(:ebx), :ebx)
              call_dos.call
              asm.label("rt_art_failed_closed")
              emit_xms_block_given_back(asm, memory)
              asm.mov(field.call(:eax), 3) # text mode, so the words show
              asm.mov(:al, BIOS_VIDEO_INTERRUPT)
              asm.call("rt_real_interrupt")
              asm.pop(:esi)
              asm.mov(:edi, bounce)
              asm.call("rt_art_copy_text_to_di")
              print_at.call(bounce)
              asm.mov(:edi, path)
              asm.label("rt_art_path_end")
              asm.cmp(X86.mem(:edi, 0, size: 8), 0)
              asm.je("rt_art_path_ends")
              asm.inc(:edi)
              asm.jmp("rt_art_path_end")
              asm.label("rt_art_path_ends")
              asm.mov(X86.mem(:edi, 0, size: 8), "$".ord)
              print_at.call(path)
              copy_text.call("rt_art_text_tail")
              asm.mov(field.call(:eax), 0x4C01)
              call_dos.call
              asm.label("rt_art_copy_text")
              asm.mov(:edi, bounce)
              asm.label("rt_art_copy_text_to_di")
              asm.label("rt_art_copy_text_next")
              asm.mov(:al, X86.mem(:esi, 0, seg: :cs, size: 8))
              asm.mov(X86.mem(:edi, 0, size: 8), :al)
              asm.inc(:esi)
              asm.inc(:edi)
              asm.cmp(:al, "$".ord)
              asm.jne("rt_art_copy_text_next")
              asm.ret
              asm.label("rt_art_text_open")
              asm.bytes("This game could not open its own file: $")
              asm.label("rt_art_text_read")
              asm.bytes("This game could not read all of its own file: $")
              asm.label("rt_art_text_tail")
              asm.bytes("\r\nThe file may be cut short or damaged. Copy the game to the disk again.\r\n$")
            end
            private_class_method :emit_load_art_failure

            # The memory manager's block, unlocked and freed, if the real-mode start took one (its handle is in the
            # cells it kept, XMS_CELLS). The far address of its routines is in the first four bytes of the cells.
            def emit_xms_block_given_back(asm, memory)
              field = ->(name, size = 32) { real_field(memory, name, size) }
              asm.mov_offset(:di, XMS_CELLS)
              asm.cmp(X86.mem(:edi, XMS_HANDLE_AT, seg: :cs, size: 16), 0)
              asm.je("rt_art_failed_no_xms")
              [XMS_UNLOCK, XMS_FREE].each do |function|
                asm.mov(:eax, X86.mem(:edi, 0, seg: :cs, size: 32))
                asm.mov(field.call(:target), :eax)
                asm.movzx(:eax, X86.mem(:edi, XMS_HANDLE_AT, seg: :cs, size: 16))
                asm.mov(field.call(:edx), :eax)
                asm.mov(field.call(:eax), function << 8)
                asm.call("rt_real_far_call")
              end
              asm.label("rt_art_failed_no_xms")
            end
            private_class_method :emit_xms_block_given_back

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
