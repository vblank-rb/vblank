# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # Loading the level a call goes into, for a game whose levels are read from the disc one
          # at a time (PS1::LevelOverlays). Each level has a stub in the part of the program that
          # stays in memory, and every call into the level goes to it: it reads the level into the
          # room if another is there, and jumps to the level's routine, which returns to the caller.
          #
          # The levels run at one address, so after a read the processor's instruction cache may
          # still hold the last level's instructions for it: the read goes to RAM by the DMA, which
          # does not reach the cache. So the cache is emptied before the level runs, as the
          # console's own games did after reading an overlay (psx-spx, "Cache Control").
          #
          # The last picture stays on the screen while a level is read, since the pass that reads it
          # has not ended, and the blank's interrupt goes on, so the music plays on (Runtime::Disc).
          module Levels
            module_function

            # The words the drive is given for each level, and which level is in the room, as its
            # number and one (nought for none).
            ENTRIES = "level entries"
            LOADED = "level loaded"

            # +doors+ is each level's stub and the label of its routine in the level, in the order
            # of the levels' numbers, and +entry_words+ what the drive reads each by
            # (Disc.entry_words). +disc+ is whether the program has no rt_disc_load yet.
            def emit(asm, doors:, entry_words:, disc:)
              doors.each_with_index { |(stub, inside), number| emit_stub(asm, stub, number: number, inside: inside) }
              emit_load(asm, doors.length)
              emit_cache_emptied(asm)
              Disc.emit(asm) if disc
              asm.label(ENTRIES)
              asm.data_words(entry_words)
              asm.label(LOADED)
              asm.data_words(0)
            end

            def emit_stub(asm, stub, number:, inside:)
              asm.label(stub)
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.jal("rt_level_load") { asm.li(:a0, number) }
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              asm.j(inside)
            end

            # rt_level_load: a0 the level's number, of +count+. Reads nothing where that level is in
            # the room already.
            def emit_load(asm, count)
              asm.label("rt_level_load")
              asm.la(:a3, LOADED)
              asm.lw(:t0, 0, :a3)
              asm.addiu(:t1, :a0, 1)
              asm.beq(:t0, :t1, "rt_level_loaded")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.la(:a1, ENTRIES)
              asm.li(:a2, count)
              asm.la(:t4, Linker::LEVEL_ROOM)
              asm.jal("rt_disc_load")
              asm.jal("rt_level_cache_empty")
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              asm.label("rt_level_loaded")
              asm.jr(:ra)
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
