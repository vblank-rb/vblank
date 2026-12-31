# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # SAVE MEMORY, KEPT IN A FILE BESIDE THE PROGRAM. A console's cartridge has a chip a
          # battery keeps; a PC has a disk. The game's save memory is the interpreter's
          # (IR::SaveLayout), a byte for a byte, so a save made by one starts the other. The
          # program keeps all of it in memory, in a segment of its own, and the file is the
          # same bytes on the disk.
          #
          # ### How long it is
          #
          # The file is never made shorter. A run's save memory is the longer of what the
          # build's records need (Memory#save_bytes) and what the file on the disk holds, in
          # whole K: a later build of a game can need less than an earlier one wrote, and a
          # record it did not change can lie past that. So the length is a number kept in
          # memory (LENGTH), which the bounds checks and the writes of the file read. The
          # segment is the last thing in the program, which DOS gives all the free memory
          # below 1 MB (the header asks for FFFFh paragraphs), and the PSP's word at 02h says
          # where that memory ends. A 32-bit program's places in the save are 32 bits, so it
          # can be longer than a segment of 64K; a 16-bit program's are words, and it holds
          # 63K at most. A file longer than the program can hold stops it as it starts, in
          # words, with the file left as it is.
          #
          # ### As the program starts
          #
          # rt_save_start works out the file's name, reads the file's length, fills the save
          # memory with FFh (what save memory nobody has written reads as), and reads the file
          # over it if there is one.
          #
          # ### The file's name
          #
          # The name is the program's own with SAV for its last part, GAME.SAV beside
          # GAME.EXE, wherever the program was started from. DOS hands a program its own whole
          # path after the last of its environment's strings: the environment's segment is the
          # word at 2Ch of the PSP, the strings end with an empty one, and a word holding 1
          # and then the path follow. A program started with no environment, or by a DOS too
          # old to give the path, saves in GAME.SAV where it was started from.
          #
          # ### When the disk is written
          #
          # A read or a checksum never touches the disk: it reads the save memory. A write
          # changes the memory and marks the bytes it changed. The disk is written once a
          # pass, as the pass ends and the game has nothing to do but wait (rt_save_flush,
          # also where the game stops): the file opened, every byte from the first changed to
          # the last written in one go, and the file shut, so what is on the disk is the save
          # whenever the PC is switched off between passes. A disk is thousands of times
          # slower than memory, and a game that keeps twenty numbers as it starts, or one
          # every pass, would otherwise open and shut the file for each.
          #
          # ### A file that is not whole
          #
          # A file that is not there is made. One shorter than the save memory is never
          # emptied first (DOS's call to make a file, 3Ch, empties the one there), since it is
          # the only copy of the player's saves: it is opened, the bytes past its end are
          # written first, and it is shut so the directory has its new length, before what it
          # already held is written again. On a full disk the longer part fails, and a write
          # of no bytes, which ends a file where it is, puts the old length back.
          #
          # ### A disk that cannot be written
          #
          # The game plays on with its save in memory. DOS's own answer to such a disk is to
          # stop and ask the player "Abort, Retry, Fail?" through an interrupt (24h), over the
          # game's picture and waiting for a key the game's keyboard routine never passes on.
          # So the runtime answers that interrupt itself, with "fail", and the write comes
          # back as one that could not.
          #
          # ### The calls to DOS
          #
          # DOS's calls are made through interrupt 21h with the call's number in AH: 3Ch makes
          # a file, 3Dh opens one, 3Eh shuts one, 3Fh reads, 40h writes and 42h moves to a
          # place in it (from its end, it gives the length in DX:AX). Each sets the carry flag
          # when it could not, and hands back the file's handle in AX where it opens one; AX
          # is 2 where there is no such file (Ralf Brown's Interrupt List, INT 21h). A read or
          # a write counts its bytes in a word, so a save longer than a word counts goes in
          # pieces (#emit_real_save_transfer). The routines that call DOS are 16-bit real-mode
          # code in both builds: a 32-bit program goes back to real mode to run them (Flat,
          # "Calling DOS from protected mode").
          #
          # A place outside save memory stops the game in the interpreter's words
          # (Faults.save_outside).
          module Saving
            NAME = "rt save name"
            NAME_ROOM = 128
            # The bytes changed since the disk was last written: from the first, up to and not the last's
            # place. Nothing changed is from the save memory's end to nought.
            CHANGED_FROM = "rt save changed from"
            CHANGED_TO = "rt save changed to"
            # 1 when the file on the disk is not the whole save memory, so the next write makes it
            # whole.
            NOT_WHOLE = "rt save not whole"
            LENGTH = "rt save length"             # The save memory of this run, in bytes
            FILE_LENGTH = "rt save file length"   # The length the file was last found to have

            DOS_CALL = 0x21
            MAKE_FILE = 0x3C
            OPEN_FILE = 0x3D
            SHUT_FILE = 0x3E
            READ_FILE = 0x3F
            WRITE_FILE = 0x40
            MOVE_IN_FILE = 0x42
            FIND_PSP = 0x62
            OPENED_TO_WRITE = 1
            NO_SUCH_FILE = 2
            # Where in the PSP the segment past the program's memory is.
            PSP_MEMORY_END = 0x02
            # The longest save a 16-bit program holds: the whole K that stay inside one
            # segment.
            MOST_SEGMENT_BYTES = 63 * 1024
            # No PC holds a file this long below 1 MB, and its length plus 1K must not wrap.
            FIRST_MEGABYTE = 0x10_0000
            # The bytes of a save one read or write call moves: from the paragraph a piece
            # starts in, a piece of 32K stays inside the 64K a real-mode segment reaches.
            PIECE = 0x8000
            # Where in the PSP the segment of the program's environment is.
            PSP_ENVIRONMENT = 0x2C
            # ".SAV" as the four bytes it is, lowest first, and the name of a program whose own is not known.
            DOT_SAV = ".SAV".unpack1("V")
            GAME = "GAME".unpack1("V")
            # The interrupt DOS asks "Abort, Retry, Fail?" through, where its routine is kept, and the
            # answer "fail" a routine gives it in AL.
            CRITICAL_ERROR_VECTOR = 0x24 * 4
            FAIL = 3

            module_function

            # +bytes+ is how long the game's save memory is, which the routines ask of +memory+.
            def reserve(memory, bytes)
              memory.save_bytes = bytes
              memory.reserve(NAME, NAME_ROOM)
              memory.reserve(CHANGED_FROM, 4)
              memory.reserve(CHANGED_TO, 4)
              memory.reserve(NOT_WHOLE, 4)
              memory.reserve(LENGTH, 4)
              memory.reserve(FILE_LENGTH, 4)
            end

            def emit(asm, memory)
              emit_start(asm, memory)
              emit_inside_or_stop(asm, memory)
              emit_read(asm)
              emit_write(asm, memory)
              emit_flush(asm, memory)
              emit_real_routines(asm, memory) unless asm.flat? # a flat build's are in its real-mode code
              emit_sum(asm)
            end

            # rt_save_start, with the PSP's segment in BP. Changes AX, BX, CX, DX, SI and DI.
            def emit_start(asm, memory)
              name = memory[NAME]
              asm.label("rt_save_start")
              asm.push(:es)
              return emit_start_flat(asm, memory) if asm.flat?

              emit_critical_error_answer(asm)
              asm.mov(:es, :bp)
              asm.mov(:ax, X86.mem(nil, PSP_ENVIRONMENT, seg: :es))
              asm.test(:ax, :ax)
              asm.je("rt_save_no_path")
              asm.mov(:es, :ax)
              # Past the environment's strings: to the two noughts that end them, then the word after,
              # which is 1 when the program's path follows.
              asm.xor(:di, :di)
              asm.label("rt_save_environment")
              asm.cmp(X86.mem(:di, 0, seg: :es, size: 16), 0)
              asm.je("rt_save_path")
              asm.inc(:di)
              asm.jmp("rt_save_environment")
              asm.label("rt_save_path")
              asm.cmp(X86.mem(:di, 2, seg: :es, size: 16), 1)
              asm.jne("rt_save_no_path")
              asm.add(:di, 4)
              # The path copied, SI kept at the last dot of its last part (a dot before a backslash is a folder's).
              asm.mov(:bx, name)
              asm.xor(:si, :si)
              asm.label("rt_save_copy")
              asm.mov(:al, X86.mem(:di, 0, seg: :es))
              asm.mov(X86.mem(:bx, 0), :al)
              asm.test(:al, :al)
              asm.je("rt_save_copied")
              asm.cmp(:al, ".".ord)
              asm.jne("rt_save_not_dot")
              asm.mov(:si, :bx)
              asm.label("rt_save_not_dot")
              asm.cmp(:al, "\\".ord)
              asm.jne("rt_save_not_folder")
              asm.xor(:si, :si)
              asm.label("rt_save_not_folder")
              asm.inc(:di)
              asm.inc(:bx)
              asm.cmp(:bx, name + NAME_ROOM - 5)
              asm.jb("rt_save_copy")
              asm.label("rt_save_copied")
              asm.test(:si, :si)
              asm.jne("rt_save_named")
              asm.mov(:si, :bx)
              asm.jmp("rt_save_named")
              asm.label("rt_save_no_path")
              asm.mov(X86.mem(nil, name, size: 32), GAME)
              asm.mov(:si, name + 4)
              asm.label("rt_save_named")
              asm.mov(X86.mem(:si, 0, size: 32), DOT_SAV)
              asm.mov(X86.mem(:si, 4, size: 8), 0)
              asm.call("rt_real_save_load")
              asm.pop(:es)
              asm.ret
            end

            # The same in a flat program: the environment's segment is where the real-mode start kept it (Flat.emit_real_call_start),
            # and DOS's environment is read through the selector of the first megabyte, from its linear address. The name is
            # copied as the plain start copies it, with ESI the place read and EDI where the last dot is.
            def emit_start_flat(asm, memory)
              name = memory[NAME]
              asm.mov(:esi, X86.mem(nil, Flat.environment_place(memory), size: 32))
              asm.test(:esi, :esi)
              asm.je("rt_save_no_path")
              asm.shl(:esi, 4)
              asm.label("rt_save_environment")
              asm.cmp(X86.mem(:esi, 0, seg: :fs, size: 16), 0)
              asm.je("rt_save_path")
              asm.inc(:esi)
              asm.jmp("rt_save_environment")
              asm.label("rt_save_path")
              asm.cmp(X86.mem(:esi, 2, seg: :fs, size: 16), 1)
              asm.jne("rt_save_no_path")
              asm.add(:esi, 4)
              asm.mov(:ebx, name)
              asm.xor(:edi, :edi)
              asm.label("rt_save_copy")
              asm.mov(:al, X86.mem(:esi, 0, seg: :fs, size: 8))
              asm.mov(X86.mem(:ebx, 0, size: 8), :al)
              asm.test(:al, :al)
              asm.je("rt_save_copied")
              asm.cmp(:al, ".".ord)
              asm.jne("rt_save_not_dot")
              asm.mov(:edi, :ebx)
              asm.label("rt_save_not_dot")
              asm.cmp(:al, "\\".ord)
              asm.jne("rt_save_not_folder")
              asm.xor(:edi, :edi)
              asm.label("rt_save_not_folder")
              asm.inc(:esi)
              asm.inc(:ebx)
              asm.cmp(:ebx, name + NAME_ROOM - 5)
              asm.jb("rt_save_copy")
              asm.label("rt_save_copied")
              asm.test(:edi, :edi)
              asm.jne("rt_save_named")
              asm.mov(:edi, :ebx)
              asm.jmp("rt_save_named")
              asm.label("rt_save_no_path")
              asm.mov(X86.mem(nil, name, size: 32), GAME)
              asm.mov(:edi, name + 4)
              asm.label("rt_save_named")
              asm.mov(X86.mem(:edi, 0, size: 32), DOT_SAV)
              asm.mov(X86.mem(:edi, 4, size: 8), 0)
              asm.call("rt_real_save_load_call")
              asm.pop(:es)
              asm.ret
            end

            # DOS's question about a disk it cannot use answered "fail" (see "A disk that cannot be
            # written"). DOS puts its own routine back when the program ends.
            def emit_critical_error_answer(asm)
              asm.xor(:ax, :ax)
              asm.mov(:es, :ax)
              asm.cli
              asm.mov_offset(:ax, "rt_save_critical_error")
              asm.mov(X86.mem(nil, CRITICAL_ERROR_VECTOR, seg: :es), :ax)
              asm.mov(X86.mem(nil, CRITICAL_ERROR_VECTOR + 2, seg: :es), :cs)
              asm.sti
              asm.jmp("rt_save_critical_error_set")
              asm.label("rt_save_critical_error")
              asm.mov(:al, FAIL)
              asm.iret
              asm.label("rt_save_critical_error_set")
            end

            # rt_save_inside_or_stop: returns when the ECX bytes from EAX are inside save memory, and stops
            # the game with the fault in BX when they are not. A count below nought is no bytes, as the
            # interpreter has it. Changes EDX.
            def emit_inside_or_stop(asm, memory)
              fault = memory[Frame::FAULT]
              length = X86.mem(nil, memory[LENGTH], size: 32)
              asm.label("rt_save_inside_or_stop")
              asm.test(:eax, :eax)
              asm.js("rt_save_outside")
              asm.mov(:edx, :eax)
              asm.add(:edx, :ecx)
              asm.jo("rt_save_outside")
              asm.cmp(:edx, length)
              asm.jg("rt_save_outside")
              asm.ret
              asm.label("rt_save_outside")
              asm.movzx(:ebx, :bx)
              asm.mov(X86.mem(nil, fault, size: 32), :ebx)
              asm.mov(X86.mem(nil, fault + Frame::FAULT_FIRST, size: 32), :eax)
              asm.mov(:eax, length)
              asm.mov(X86.mem(nil, fault + Frame::FAULT_SECOND, size: 32), :eax)
              asm.jmp("rt_fault")
            end

            # The register a place in save memory is addressed with: BX, or EBX in a 32-bit program,
            # where save memory can be longer than a word counts.
            def place_register(asm) = asm.flat? ? :ebx : :bx

            # That register given the place in EAX.
            def emit_place_in_save(asm) = asm.mov(place_register(asm), asm.flat? ? :eax : :ax)

            # rt_save_read: EAX = the ECX bytes (1, 2 or 4) at EAX, lowest first: a byte and a half as they
            # are, a word as the signed number it is.
            def emit_read(asm)
              place = place_register(asm)
              asm.label("rt_save_read")
              asm.mov(:bx, Frame::SAVE_READ_OUTSIDE)
              asm.call("rt_save_inside_or_stop")
              asm.push(:es)
              asm.mov_segment(:dx, :save)
              asm.mov(:es, :dx)
              emit_place_in_save(asm)
              asm.cmp(:cl, 1)
              asm.jne("rt_save_read_not_byte")
              asm.movzx(:eax, X86.mem(place, 0, seg: :es, size: 8))
              asm.jmp("rt_save_read_done")
              asm.label("rt_save_read_not_byte")
              asm.cmp(:cl, 2)
              asm.jne("rt_save_read_word")
              asm.movzx(:eax, X86.mem(place, 0, seg: :es, size: 16))
              asm.jmp("rt_save_read_done")
              asm.label("rt_save_read_word")
              asm.mov(:eax, X86.mem(place, 0, seg: :es, size: 32))
              asm.label("rt_save_read_done")
              asm.pop(:es)
              asm.ret
            end

            # rt_save_write: the low EDX bytes (1, 2 or 4) of ECX at EAX, lowest first, in memory, and marked
            # as changed for the disk (rt_save_flush).
            def emit_write(asm, memory)
              mark = asm.flat? ? 32 : 16
              from = X86.mem(nil, memory[CHANGED_FROM], size: mark)
              to = X86.mem(nil, memory[CHANGED_TO], size: mark)
              at = asm.flat? ? :eax : :ax
              place = place_register(asm)
              asm.label("rt_save_write")
              asm.push(:ecx)
              asm.mov(:ecx, :edx)
              asm.mov(:bx, Frame::SAVE_WRITE_OUTSIDE)
              asm.call("rt_save_inside_or_stop")
              asm.pop(:edx)
              asm.push(:es)
              asm.mov_segment(:bx, :save)
              asm.mov(:es, :bx)
              emit_place_in_save(asm)
              asm.cmp(:cl, 1)
              asm.jne("rt_save_write_not_byte")
              asm.mov(X86.mem(place, 0, seg: :es), :dl)
              asm.jmp("rt_save_write_kept")
              asm.label("rt_save_write_not_byte")
              asm.cmp(:cl, 2)
              asm.jne("rt_save_write_word")
              asm.mov(X86.mem(place, 0, seg: :es), :dx)
              asm.jmp("rt_save_write_kept")
              asm.label("rt_save_write_word")
              asm.mov(X86.mem(place, 0, seg: :es), :edx)
              asm.label("rt_save_write_kept")
              asm.pop(:es)
              asm.cmp(at, from)
              asm.jae("rt_save_write_from_kept")
              asm.mov(from, at)
              asm.label("rt_save_write_from_kept")
              asm.add(at, asm.flat? ? :ecx : :cx)
              asm.cmp(at, to)
              asm.jbe("rt_save_write_to_kept")
              asm.mov(to, at)
              asm.label("rt_save_write_to_kept")
              asm.ret
            end

            # rt_save_flush: the bytes changed since the last one written to the file, in one
            # write, or the whole save memory where the file is not there or not whole.
            # Nothing is done where nothing changed. Both builds write with
            # rt_real_save_flush, which a flat one goes back to real mode for in one trip, so
            # the four calls to DOS cost one switch.
            def emit_flush(asm, memory)
              asm.label("rt_save_flush")
              asm.cmp(X86.mem(nil, memory[CHANGED_TO], size: asm.flat? ? 32 : 16), 0)
              asm.je("rt_save_flushed")
              if asm.flat?
                asm.call("rt_real_save_flush_call")
              else
                registers = %i[eax ebx ecx edx esi edi]
                registers.each { |register| asm.push(register) } # the routine counts in 32 bits
                asm.call("rt_real_save_flush")
                registers.reverse_each { |register| asm.pop(register) }
              end
              asm.label("rt_save_flushed")
              asm.ret
            end

            # The routines that call DOS, in 16-bit real-mode code with DS the data segment:
            # rt_real_save_load, rt_real_save_flush and what they call. The block, if one is
            # given, emits what the program must put back before it leaves in words.
            def emit_real_routines(asm, memory, &before_leaving)
              emit_real_save_load(asm, memory)
              emit_real_save_flush(asm, memory)
              emit_real_save_transfer(asm, READ_FILE, "rt_real_save_read")
              emit_real_save_transfer(asm, WRITE_FILE, "rt_real_save_write")
              emit_real_save_too_long(asm, memory, &before_leaving)
            end

            # rt_real_save_load: as the program starts, the file's length found, the save
            # memory given its length (#emit_real_save_length) and filled with FFh, and the
            # file read over it. Nothing is marked as changed, and NOT_WHOLE is cleared where
            # the file held the whole save memory.
            def emit_real_save_load(asm, memory)
              cell = ->(name, size = 32) { X86.mem(nil, memory[name], size: size) }
              asm.label("rt_real_save_load")
              asm.cld
              asm.mov(cell.call(FILE_LENGTH), 0)
              asm.mov(:dx, memory[NAME])
              asm.mov(:ax, OPEN_FILE << 8)
              asm.int(DOS_CALL)
              asm.jb("rt_real_save_measured") # no file yet
              asm.mov(:bx, :ax)
              emit_real_save_file_length(asm, memory, "rt_real_save_measure_failed")
              asm.label("rt_real_save_measure_failed")
              asm.mov(:ah, SHUT_FILE)
              asm.int(DOS_CALL)
              asm.label("rt_real_save_measured")
              emit_real_save_length(asm, memory)
              emit_real_save_fill(asm, memory)
              asm.mov(:eax, cell.call(LENGTH))
              asm.mov(cell.call(CHANGED_FROM), :eax)
              asm.mov(cell.call(CHANGED_TO), 0)
              asm.mov(cell.call(NOT_WHOLE, 16), 1)
              asm.cmp(cell.call(FILE_LENGTH), 0)
              asm.je("rt_real_save_loaded")
              asm.mov(:dx, memory[NAME])
              asm.mov(:ax, OPEN_FILE << 8)
              asm.int(DOS_CALL)
              asm.jb("rt_real_save_loaded")
              asm.mov(:bx, :ax)
              asm.xor(:esi, :esi)
              asm.mov(:edi, cell.call(FILE_LENGTH))
              asm.call("rt_real_save_read")
              asm.jb("rt_real_save_load_shut")
              asm.mov(:eax, cell.call(FILE_LENGTH))
              asm.cmp(:eax, cell.call(LENGTH))
              asm.jne("rt_real_save_load_shut")
              asm.mov(cell.call(NOT_WHOLE, 16), 0)
              asm.label("rt_real_save_load_shut")
              asm.mov(:ah, SHUT_FILE)
              asm.int(DOS_CALL)
              asm.label("rt_real_save_loaded")
              asm.ret
            end

            # FILE_LENGTH given the length of the file whose handle is in BX, by moving to its
            # end (4202h), which leaves its position there. Jumps to +failed+ where DOS
            # cannot.
            def emit_real_save_file_length(asm, memory, failed)
              asm.mov(:ax, (MOVE_IN_FILE << 8) | 2)
              asm.xor(:cx, :cx)
              asm.xor(:dx, :dx)
              asm.int(DOS_CALL)
              asm.jb(failed)
              asm.mov(X86.mem(nil, memory[FILE_LENGTH], size: 16), :ax)
              asm.mov(X86.mem(nil, memory[FILE_LENGTH] + 2, size: 16), :dx)
            end

            # LENGTH: what the build needs, or the file's length in whole K where that is
            # more. It must fit between the save memory's segment and the end of the program's
            # memory, and in a 16-bit program inside one segment: rt_real_save_too_long where
            # it does not.
            def emit_real_save_length(asm, memory)
              asm.mov(:eax, X86.mem(nil, memory[FILE_LENGTH], size: 32))
              asm.cmp(:eax, FIRST_MEGABYTE)
              asm.ja("rt_real_save_too_long")
              asm.add(:eax, 1023)
              asm.and(:eax, -1024)
              asm.cmp(:eax, memory.save_bytes)
              asm.jae("rt_real_save_length_found")
              asm.mov(:eax, memory.save_bytes)
              asm.label("rt_real_save_length_found")
              unless memory.screen.flat?
                asm.cmp(:eax, MOST_SEGMENT_BYTES)
                asm.ja("rt_real_save_too_long")
              end
              asm.mov(X86.mem(nil, memory[LENGTH], size: 32), :eax)
              asm.mov(:ah, FIND_PSP) # BX: the program's PSP
              asm.int(DOS_CALL)
              asm.mov(:es, :bx)
              asm.movzx(:eax, X86.mem(nil, PSP_MEMORY_END, seg: :es, size: 16))
              asm.mov_segment(:dx, :save)
              asm.movzx(:edx, :dx)
              asm.sub(:eax, :edx) # the paragraphs the program has from the save memory on
              asm.mov(:edx, X86.mem(nil, memory[LENGTH], size: 32))
              asm.shr(:edx, 4)
              asm.cmp(:edx, :eax)
              asm.ja("rt_real_save_too_long")
            end

            # The save memory filled with FFh, a segment of 32K at a time: ESI the bytes left,
            # DX the segment of the next.
            def emit_real_save_fill(asm, memory)
              asm.mov_segment(:dx, :save)
              asm.mov(:esi, X86.mem(nil, memory[LENGTH], size: 32))
              asm.label("rt_real_save_fill")
              asm.mov(:ecx, :esi)
              asm.cmp(:ecx, PIECE)
              asm.jbe("rt_real_save_fill_sized")
              asm.mov(:ecx, PIECE)
              asm.label("rt_real_save_fill_sized")
              asm.sub(:esi, :ecx)
              asm.shr(:ecx, 2)
              asm.mov(:es, :dx)
              asm.xor(:di, :di)
              asm.mov(:eax, -1)
              asm.stos(32, rep: true)
              asm.add(:dx, PIECE / 16)
              asm.test(:esi, :esi)
              asm.jne("rt_real_save_fill")
            end

            # rt_real_save_flush: what rt_save_flush does (see "A file that is not whole"). It
            # leaves nothing marked as changed, whether or not the disk took the bytes.
            def emit_real_save_flush(asm, memory)
              cell = ->(name, size = 32) { X86.mem(nil, memory[name], size: size) }
              open_to_write = lambda do
                asm.mov(:dx, memory[NAME])
                asm.mov(:ax, (OPEN_FILE << 8) | OPENED_TO_WRITE)
                asm.int(DOS_CALL)
              end
              move_to = lambda do |place|
                asm.mov(:edx, place) # from the file's start, to the place in CX:DX
                asm.mov(:ecx, :edx)
                asm.shr(:ecx, 16)
                asm.mov(:ax, MOVE_IN_FILE << 8)
                asm.int(DOS_CALL)
              end
              asm.label("rt_real_save_flush")
              asm.cmp(cell.call(NOT_WHOLE, 16), 0)
              asm.jne("rt_real_save_whole")
              open_to_write.call
              asm.jb("rt_real_save_whole")
              asm.mov(:bx, :ax)
              move_to.call(cell.call(CHANGED_FROM))
              asm.mov(:esi, cell.call(CHANGED_FROM))
              asm.mov(:edi, cell.call(CHANGED_TO))
              asm.call("rt_real_save_write")
              asm.jmp("rt_real_save_shut")

              asm.label("rt_real_save_whole")
              asm.mov(cell.call(NOT_WHOLE, 16), 1)
              open_to_write.call
              asm.jae("rt_real_save_there")
              asm.cmp(:ax, NO_SUCH_FILE)
              asm.jne("rt_real_save_clean") # a disk that cannot be written: the save stays in memory
              asm.mov(:ah, MAKE_FILE)
              asm.xor(:cx, :cx) # a plain file: not hidden, not read-only
              asm.mov(:dx, memory[NAME])
              asm.int(DOS_CALL)
              asm.jb("rt_real_save_clean")
              asm.mov(:bx, :ax)
              asm.jmp("rt_real_save_all")

              asm.label("rt_real_save_there")
              asm.mov(:bx, :ax)
              emit_real_save_file_length(asm, memory, "rt_real_save_shut")
              asm.mov(:eax, cell.call(FILE_LENGTH))
              asm.cmp(:eax, cell.call(LENGTH))
              asm.jae("rt_real_save_over")
              asm.mov(:esi, :eax) # the file's position is its end: the longer part goes first
              asm.mov(:edi, cell.call(LENGTH))
              asm.call("rt_real_save_write")
              asm.jb("rt_real_save_cut_back")
              asm.mov(:ah, SHUT_FILE) # the directory has the new length
              asm.int(DOS_CALL)
              open_to_write.call
              asm.jb("rt_real_save_clean")
              asm.mov(:bx, :ax)
              asm.xor(:esi, :esi)
              asm.mov(:edi, cell.call(FILE_LENGTH))
              asm.jmp("rt_real_save_rest")

              asm.label("rt_real_save_over")
              move_to.call(0)
              asm.label("rt_real_save_all")
              asm.xor(:esi, :esi)
              asm.mov(:edi, cell.call(LENGTH))
              asm.label("rt_real_save_rest")
              asm.call("rt_real_save_write")
              asm.jb("rt_real_save_shut")
              asm.mov(cell.call(NOT_WHOLE, 16), 0)
              asm.jmp("rt_real_save_shut")

              asm.label("rt_real_save_cut_back") # a full disk
              move_to.call(cell.call(FILE_LENGTH))
              asm.xor(:cx, :cx)
              asm.mov(:ah, WRITE_FILE) # a write of no bytes ends the file here
              asm.int(DOS_CALL)
              asm.label("rt_real_save_shut")
              asm.mov(:ah, SHUT_FILE)
              asm.int(DOS_CALL)
              asm.label("rt_real_save_clean")
              asm.mov(:eax, cell.call(LENGTH))
              asm.mov(cell.call(CHANGED_FROM), :eax)
              asm.mov(cell.call(CHANGED_TO), 0)
              asm.ret
            end

            # The routine +label+: the bytes of save memory from ESI up to EDI moved between
            # it and the file whose handle is in BX, by DOS's +function+ (read or write), a
            # piece at a time (PIECE), each reached from the paragraph it starts in. The carry
            # flag is on where DOS failed or moved fewer bytes than asked.
            def emit_real_save_transfer(asm, function, label)
              asm.label(label)
              asm.mov(:ecx, :edi)
              asm.sub(:ecx, :esi)
              asm.jbe("#{label}_done")
              asm.cmp(:ecx, PIECE)
              asm.jbe("#{label}_sized")
              asm.mov(:ecx, PIECE)
              asm.label("#{label}_sized")
              asm.mov(:eax, :esi)
              asm.shr(:eax, 4)
              asm.mov(:dx, :ax)
              asm.mov_segment(:ax, :save)
              asm.add(:ax, :dx)
              asm.mov(:edx, :esi)
              asm.and(:edx, 15)
              asm.push(:ds)
              asm.mov(:ds, :ax)
              asm.mov(:ah, function)
              asm.int(DOS_CALL)
              asm.pop(:ds)
              asm.jb("#{label}_short")
              asm.cmp(:ax, :cx)
              asm.jne("#{label}_short")
              asm.add(:esi, :ecx)
              asm.jmp(label)
              asm.label("#{label}_short")
              asm.stc
              asm.ret
              asm.label("#{label}_done")
              asm.clc
              asm.ret
            end

            # Where the save file is longer than the program can hold: the file's name and
            # why, in text mode, and out with an error level. The file is not written. The
            # name is put up a character at a time (AH=02h), since DOS's call for a line (09h)
            # ends at a $, which a name can hold.
            def emit_real_save_too_long(asm, memory)
              asm.label("rt_real_save_too_long")
              yield if block_given?
              asm.mov(:ax, 3) # text mode, so the words show
              asm.int(0x10)
              asm.mov(:si, memory[NAME])
              asm.label("rt_real_save_name")
              asm.mov(:dl, X86.mem(:si, 0))
              asm.test(:dl, :dl)
              asm.je("rt_real_save_named")
              asm.mov(:ah, 2)
              asm.int(DOS_CALL)
              asm.inc(:si)
              asm.jmp("rt_real_save_name")
              asm.label("rt_real_save_named")
              asm.mov(:ax, :cs)
              asm.mov(:ds, :ax)
              asm.mov_offset(:dx, "rt_real_save_too_long_text")
              asm.mov(:ah, 9)
              asm.int(DOS_CALL)
              asm.mov(:ax, 0x4C01)
              asm.int(DOS_CALL)
              asm.label("rt_real_save_too_long_text")
              why = if memory.screen.flat?
                      "To fix this, give the game more memory below 1 MB."
                    else
                      "This 16-bit version of the game holds a save of 63K at most."
                    end
              asm.bytes("\r\nThis save file is too long for the game to hold in memory.\r\n" \
                        "The game did not start, and the file was not changed.\r\n#{why}\r\n$")
            end

            # rt_save_sum: EAX = SaveLayout.checksum of the ECX bytes from EAX: the bytes' total in DX and the
            # totals' total in SI, each kept to sixteen bits, the second in the top half.
            def emit_sum(asm)
              place = place_register(asm)
              asm.label("rt_save_sum")
              asm.mov(:bx, Frame::SAVE_READ_OUTSIDE)
              asm.call("rt_save_inside_or_stop")
              asm.push(:es)
              asm.mov_segment(:dx, :save)
              asm.mov(:es, :dx)
              emit_place_in_save(asm)
              asm.xor(:dx, :dx)
              asm.xor(:si, :si)
              asm.test(:ecx, :ecx)
              asm.jle("rt_save_sum_done")
              asm.label("rt_save_sum_byte")
              asm.xor(:ah, :ah)
              asm.mov(:al, X86.mem(place, 0, seg: :es))
              asm.add(:dx, :ax)
              asm.add(:si, :dx)
              asm.inc(place)
              asm.dec(:ecx)
              asm.jne("rt_save_sum_byte")
              asm.label("rt_save_sum_done")
              asm.movzx(:eax, :si)
              asm.shl(:eax, 16)
              asm.mov(:ax, :dx)
              asm.pop(:es)
              asm.ret
            end
          end
        end
      end
    end
  end
end
