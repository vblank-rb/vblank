# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # A level's maps and tiles read from the file as its scene starts (Lowering::Levels). The
          # levels are in the program's file just ahead of what DOS does not load, the code and art
          # it ends with, so the player has one file. The start leaves that file open, and a level
          # is read as the art was: a seek back from the file's end and reads of 8K, each copied up
          # (Flat.emit_file_read). DOS answers them in real mode, with the timer's and the card's
          # interrupts served as it works (Runtime::ReflectedInterrupts), so a song plays on.
          #
          # A level already in memory is not read again: a scene left for one that reads nothing
          # comes back at once, its cells put back from its maps as a scene's always are.
          module LevelReading
            # Which level's maps and tiles are in memory, counted from 1; nought before the first.
            LOADED = "rt level loaded"
            # The same for the sprite pictures.
            PICTURES_LOADED = "rt level pictures loaded"
            # The same for the code (DOS::CodeLevels).
            CODE_LOADED = "rt level code loaded"

            # The AdLib's registers of how loud each operator is, the most they can take off, and
            # the Sound Blaster's command that stops a transfer of 8-bit samples.
            OPERATOR_LEVELS = (0x40..0x55)
            TOO_QUIET_TO_HEAR = 0x3F
            HALT_DMA = 0xD0

            def self.reserve(memory)
              memory.reserve(LOADED, 4)
              memory.reserve(PICTURES_LOADED, 4)
            end

            # The routine that has +scene+'s sprite pictures in memory when it returns. Changes
            # what #routine_label's does.
            def self.pictures_label(scene) = "rt_pictures #{scene}"

            def self.reserve_code(memory) = memory.reserve(CODE_LOADED, 4)

            # The routine that has the code of the level starting at +entry+ in memory when it
            # returns. Changes what #routine_label's does.
            def self.code_label(entry) = "rt_level_code #{entry}"

            # The reading of the code +levels+ (DOS::CodeLevels), which the file keeps ahead of the
            # +art_level_bytes+ of the levels' maps and tiles, and they ahead of the +tail_bytes+ of
            # code and art. Their room is named level_code_at for the assembler, as an offset from
            # the art's start. +sound+ is whether the program writes the sound chip.
            def self.emit_code(asm, memory, levels, art_level_bytes:, tail_bytes:, sound:)
              loaded = X86.mem(nil, memory[CODE_LOADED], size: 32)
              back = levels.sum(&:bytesize) + art_level_bytes
              levels.each.with_index(1) do |level, number|
                asm.label(code_label(level.entry))
                asm.cmp(loaded, number)
                asm.je("rt_code_here")
                asm.mov(loaded, number)
                asm.mov(:eax, back)
                asm.mov(:ebp, level.bytesize)
                asm.jmp("rt_read_code")
                back -= level.bytesize
              end
              asm.label("rt_code_here")
              asm.ret
              asm.label("rt_read_code")
              asm.push(:es)
              emit_seek(asm, memory, tail_bytes: tail_bytes)
              asm.mov(:edi, X86.later(:level_code_at))
              asm.call("rt_read_level_part")
              asm.pop(:es)
              asm.ret
              emit_read_part(asm, memory) unless asm.label?("rt_read_level_part")
              unless asm.label?("rt_level_here")
                asm.label("rt_level_here")
                asm.ret
              end
              emit_read_failure(asm, memory, sound: sound) unless asm.label?("rt_read_level_failed")
            end

            # The routine that has +scene+'s level in memory when it returns. Changes EAX, EBX,
            # ECX, EDX, ESI, EDI and EBP.
            def self.routine_label(scene) = "rt_level #{scene}"

            # +level_art+ is the levels (Lowering::Levels::LevelArt), +tiles_at+ where in the art a
            # level's tiles are read to, and +tail_bytes+ how long the code and art after the
            # levels are in the file (a number, or one the assembler fills in). +sound+ is whether
            # the program writes the sound chip.
            def self.emit(asm, memory, level_art, tiles_at:, tail_bytes:, sound:)
              loaded = X86.mem(nil, memory[LOADED], size: 32)
              back = level_art.bytesize
              level_art.blocks.each.with_index(1) do |block, level|
                asm.label(routine_label(block.scene))
                asm.cmp(loaded, level)
                asm.je("rt_level_here")
                asm.mov(loaded, level)
                asm.mov(:eax, back) # from the block's first byte to where the code and art start
                asm.mov(:ebp, block.maps.bytesize)
                asm.mov(:edx, block.tiles.bytesize)
                asm.jmp("rt_read_level")
                back -= block.bytesize
              end
              asm.label("rt_level_here")
              asm.ret
              emit_read_level(asm, memory, maps_at: level_art.maps_at, tiles_at: tiles_at, tail_bytes: tail_bytes)
              emit_read_pictures(asm, memory, level_art, back: back, tail_bytes: tail_bytes) unless level_art.pictures.empty?
              emit_read_failure(asm, memory, sound: sound)
            end

            # Each level's sprite pictures, which the file keeps after the levels' maps and tiles,
            # +back+ bytes before the code and art.
            def self.emit_read_pictures(asm, memory, level_art, back:, tail_bytes:)
              loaded = X86.mem(nil, memory[PICTURES_LOADED], size: 32)
              level_art.pictures.each.with_index(1) do |pictures, level|
                asm.label(pictures_label(pictures.scene))
                asm.cmp(loaded, level)
                asm.je("rt_level_here")
                asm.mov(loaded, level)
                asm.push(:es)
                asm.mov(:eax, back)
                asm.call("rt_level_seek")
                pictures.runs.each do |at, run|
                  asm.mov(:edi, level_art.pictures_at + at)
                  asm.mov(:ebp, run.bytesize)
                  asm.call("rt_read_level_part")
                end
                asm.pop(:es)
                asm.ret
                back -= pictures.bytesize
              end
              asm.label("rt_level_seek")
              emit_seek(asm, memory, tail_bytes: tail_bytes)
              asm.ret
            end
            private_class_method :emit_read_pictures

            # rt_read_level: EBP bytes of maps and then EDX bytes of tiles, which start EAX bytes
            # before the file's last +tail_bytes+, read into the art.
            def self.emit_read_level(asm, memory, maps_at:, tiles_at:, tail_bytes:)
              asm.label("rt_read_level")
              asm.push(:es) # the picture's selector, which the copy up points elsewhere
              asm.push(:edx)
              emit_seek(asm, memory, tail_bytes: tail_bytes)
              asm.mov(:edi, maps_at)
              asm.call("rt_read_level_part")
              asm.pop(:ebp)
              asm.mov(:edi, tiles_at)
              asm.call("rt_read_level_part")
              asm.pop(:es)
              asm.ret
              emit_read_part(asm, memory)
            end
            private_class_method :emit_read_level

            # The file moved to EAX bytes before its last +tail_bytes+, and the file's handle left
            # where a read takes it (Flat.emit_file_read).
            def self.emit_seek(asm, memory, tail_bytes:)
              field = ->(name, size = 32) { Flat.real_field(memory, name, size) }
              asm.mov(:ecx, tail_bytes)
              asm.add(:eax, :ecx)
              asm.neg(:eax)
              asm.mov(field.call(:edx), :eax) # the place from the end, as CX:DX take it
              asm.shr(:eax, 16)
              asm.mov(field.call(:ecx), :eax)
              asm.mov(:ebx, field.call(:file_handle))
              asm.mov(field.call(:ebx), :ebx)
              asm.mov(field.call(:eax), 0x4202) # seek from the end
              asm.mov(:al, Flat::DOS_INTERRUPT)
              asm.call("rt_real_interrupt")
              asm.test(field.call(:flags), 1)
              asm.jne("rt_read_level_failed")
            end
            private_class_method :emit_seek

            # rt_read_level_part: the next EBP bytes of the file read to EDI bytes into the art.
            def self.emit_read_part(asm, memory)
              asm.label("rt_read_level_part")
              asm.test(:ebp, :ebp)
              asm.je("rt_level_here")
              Flat.emit_file_read(asm, memory, label: "rt_read_level", failed: "rt_read_level_failed")
              asm.ret
            end
            private_class_method :emit_read_part

            # A level that cannot be read stops the game in words: its sound off, the screen in text
            # mode, the file's name, and what to do. The game has the machine's timer and keys by
            # now, so it stops where it is, as a halted game does.
            def self.emit_read_failure(asm, memory, sound:)
              field = ->(name, size = 32) { Flat.real_field(memory, name, size) }
              call_dos = lambda do
                asm.mov(:al, Flat::DOS_INTERRUPT)
                asm.call("rt_real_interrupt")
              end
              print_at = lambda do |place|
                asm.mov(field.call(:eax), 0x0900)
                asm.mov(field.call(:edx), place)
                call_dos.call
              end
              print_text = lambda do |label|
                asm.mov_offset(:si, label)
                asm.call("rt_art_copy_text")
                print_at.call(memory[Flat::REAL_BOUNCE])
              end
              asm.label("rt_read_level_failed")
              emit_silence(asm, memory, sound: sound)
              asm.mov(field.call(:eax), 3) # text mode, so the words show
              asm.mov(:al, Flat::BIOS_VIDEO_INTERRUPT)
              asm.call("rt_real_interrupt")
              print_text.call("rt_level_text")
              asm.mov(:edi, memory[Flat::REAL_PATH])
              asm.label("rt_level_path_end")
              asm.cmp(X86.mem(:edi, 0, size: 8), 0)
              asm.je("rt_level_path_ends")
              asm.inc(:edi)
              asm.jmp("rt_level_path_end")
              asm.label("rt_level_path_ends")
              asm.mov(X86.mem(:edi, 0, size: 8), "$".ord)
              print_at.call(memory[Flat::REAL_PATH])
              print_text.call("rt_level_text_tail")
              asm.mov(X86.mem(nil, memory[Frame::STATE], size: 32), Frame::HALTED)
              asm.jmp("rt_stopped")
              asm.label("rt_level_text")
              asm.bytes("This game could not read a level from its own file: $")
              asm.label("rt_level_text_tail")
              asm.bytes("\r\nThe file can be damaged. Restart the computer and copy the game to the disk again.\r\n$")
            end
            private_class_method :emit_read_failure

            # Nothing is left sounding. First whatever writes the chip by itself is stopped: the
            # songs the timer plays, and the logs of AdLib writes. Then every operator of the chip
            # is made as quiet as it goes and every key let go, and the card is told to stop its DMA
            # (the DSP's D0h), which ends every recording at once.
            def self.emit_silence(asm, memory, sound:)
              asm.mov(X86.mem(nil, memory[Music::WAKES_LIVE], size: 32), 0) if memory.reserved?(Music::WAKES_LIVE)
              if memory.reserved?(ChipLogs::VOICE_TABLE)
                asm.mov(:eax, -1)
                asm.call("rt_chiplog_stop")
              end
              if sound
                emit_registers_written(asm, "rt_level_levels", registers: OPERATOR_LEVELS, value: TOO_QUIET_TO_HEAR)
                keys = ChipWrites::KEY_REGISTER...(ChipWrites::KEY_REGISTER + ChipWrites::VOICES)
                emit_registers_written(asm, "rt_level_keys", registers: keys, value: 0)
              end
              return unless memory.reserved?(Samples::VOICE_TABLE)

              asm.mov(:al, HALT_DMA)
              asm.call("rt_sb_write")
            end
            private_class_method :emit_silence

            # Each of the chip's +registers+ written with +value+.
            def self.emit_registers_written(asm, label, registers:, value:)
              asm.mov(:al, registers.first)
              asm.mov(:bl, value)
              asm.label(label)
              asm.call("rt_opl_write")
              asm.inc(:al)
              asm.cmp(:al, registers.first + registers.size)
              asm.jb(label)
            end
            private_class_method :emit_registers_written
          end
        end
      end
    end
  end
end
