# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # Loading the level a call goes into, for a game whose levels are read from the disc one
          # at a time (PS1::LevelOverlays). Each routine of a level that the rest of the program
          # calls has a stub in the part that stays in memory, and every call goes to it: it reads
          # the level into the room if another is there, copies the level's textures into video
          # memory, and jumps to the routine, which returns to the caller.
          #
          # The levels run at one address, so after a read the processor's instruction cache may
          # still hold the last level's instructions for it: the read goes to RAM by the DMA, which
          # does not reach the cache. So the cache is emptied before the level runs, as the
          # console's own games did after reading an overlay (psx-spx, "Cache Control").
          #
          # The last picture stays on the screen while a level is read, since the pass that reads it
          # has not ended, and the blank's interrupt goes on, so the music plays on (Runtime::Disc).
          #
          # Code in memory that only reads a level's tables, the placing of a scene's sprites, asks
          # for the level the same way ("need level" of its entry). A level's stubs note which
          # level's code is running, since a read would write over it: asked for another level
          # then, it reads nothing and answers no.
          module Levels
            module_function

            # The words the drive is given for each level, and which level is in the room, as its
            # number and one (nought for none).
            ENTRIES = "level entries"
            LOADED = "level loaded"
            # The level whose code is running, as its number and one (nought for none).
            RUNNING = "level running"
            UPLOADS = "level upload lists"

            # A routine of a level called from outside it: its +stub+, the label of it +inside+
            # the level, and the level's number.
            LevelEntry = Data.define(:stub, :inside, :level)

            # +level_entries+ is each LevelEntry, +entry_words+ what the drive reads each level by
            # (Disc.entry_words), and +uploads+ each level's list of textures to copy into video
            # memory, or nought for one with none, both in the order of the levels' numbers.
            # +needs+ is each "need level" label the program names with the number of its level, or
            # nil for a scene that stays in memory, and +disc+ whether the program has no
            # rt_disc_load yet. +recordings+ is how each level's recordings are sent to sound memory
            # (LevelRecordings::Plan), or nil where none goes with a level.
            def emit(asm, level_entries:, entry_words:, uploads:, needs:, disc:, recordings:)
              level_entries.each { |entry| emit_stub(asm, entry) }
              needs.each { |label, level| emit_need_stub(asm, label, level) }
              emit_need(asm)
              emit_load(asm, uploads, recordings: !recordings.nil?)
              LevelRecordings.emit(asm, recordings) if recordings
              emit_cache_emptied(asm)
              Disc.emit(asm) if disc
              asm.label(ENTRIES)
              asm.data_words(entry_words)
              asm.label(UPLOADS)
              asm.data_words(uploads)
              asm.label(LOADED)
              asm.data_words(0)
              asm.label(RUNNING)
              asm.data_words(0)
            end

            def emit_stub(asm, entry)
              asm.label(entry.stub)
              asm.addiu(:sp, :sp, -8)
              asm.sw(:ra, 0, :sp)
              asm.jal("rt_level_load") { asm.li(:a0, entry.level) }
              asm.la(:t1, RUNNING)
              asm.lw(:t0, 0, :t1)
              asm.li(:t2, entry.level + 1)
              asm.sw(:t0, 4, :sp)
              asm.jal(entry.inside) { asm.sw(:t2, 0, :t1) }
              asm.la(:t1, RUNNING)
              asm.lw(:t0, 4, :sp)
              asm.lw(:ra, 0, :sp)
              asm.sw(:t0, 0, :t1)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 8) }
            end

            def emit_need_stub(asm, label, level)
              asm.label(label)
              return asm.jr(:ra) { asm.li(:v0, 1) } unless level

              asm.j("rt_level_need") { asm.li(:a0, level) }
            end

            # rt_level_need: a0 the level's number, read into the room unless another level's code
            # is running. v0 is 1 with the level in the room, and nought where it is not.
            def emit_need(asm)
              asm.label("rt_level_need")
              asm.la(:t1, RUNNING)
              asm.lw(:t0, 0, :t1)
              asm.addiu(:t2, :a0, 1)
              asm.beq(:t0, :zero, "rt_level_need_load")
              asm.beq(:t0, :t2, "rt_level_need_load")
              asm.jr(:ra) { asm.move(:v0, :zero) }
              asm.label("rt_level_need_load")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.jal("rt_level_load")
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              asm.jr(:ra) { asm.li(:v0, 1) }
            end

            # rt_level_load: a0 the level's number. Reads nothing where that level is in the room
            # already.
            def emit_load(asm, uploads, recordings:)
              count = uploads.length
              asm.label("rt_level_load")
              asm.la(:a3, LOADED)
              asm.lw(:t0, 0, :a3)
              asm.addiu(:t1, :a0, 1)
              asm.beq(:t0, :t1, "rt_level_loaded")
              asm.addiu(:sp, :sp, -8)
              asm.sw(:ra, 0, :sp)
              asm.sw(:a0, 4, :sp)
              asm.la(:a1, ENTRIES)
              asm.li(:a2, count)
              asm.la(:t4, Linker::LEVEL_ROOM)
              asm.jal("rt_disc_load")
              asm.jal("rt_level_cache_empty")
              emit_textures_copied(asm) if uploads.any? { |list| list != 0 }
              emit_recordings_sent(asm) if recordings
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 8)
              asm.label("rt_level_loaded")
              asm.jr(:ra)
            end

            # The level's textures, which came from the disc with it, copied into video memory
            # (Paint's rt_level_upload), for the level whose number is on the stack.
            def emit_textures_copied(asm)
              asm.lw(:t0, 4, :sp)
              asm.la(:t1, UPLOADS)
              asm.sll(:t0, :t0, 2)
              asm.addu(:t1, :t1, :t0)
              asm.lw(:a0, 0, :t1)
              asm.beq(:a0, :zero, "rt_level_textures_copied")
              asm.jal("rt_level_upload")
              asm.label("rt_level_textures_copied")
            end

            # Last, the level's recordings, which came with it, sent to sound memory
            # (LevelRecordings), which can wait for the last level's to end.
            def emit_recordings_sent(asm)
              asm.lw(:a0, 4, :sp)
              asm.jal("rt_level_recordings")
            end

            # rt_level_cache_empty: the instruction cache emptied, as at power-on
            # (Boot.emit_instruction_cache_emptied), with the interrupts held off while the cache is
            # isolated.
            def emit_cache_emptied(asm)
              asm.label("rt_level_cache_empty")
              asm.interrupts_off
              Boot.emit_instruction_cache_emptied(asm, Console::PS1Hardware, labels: "rt_level_cache")
              asm.interrupts_on
              asm.jr(:ra)
            end
          end
        end
      end
    end
  end
end
