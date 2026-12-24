# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # Tiles put into picture memory in the blank after a pass: the runs the game painted from
          # lists and the groups of `tile_pictures` it showed (Lowering::TileRuns), then the sprite
          # tiles it loaded (SpriteTileLoads), all by the console's own copy.
          #
          # ### Why each copy is looked at once it is made
          #
          # Picture memory takes no write while the display draws from it (Pan Docs, "Accessing VRAM
          # and OAM"), so what of a copy goes in after the blank is lost. The blank is short and a
          # pass can fill almost all of it, and no look before a copy is fine enough: the line is
          # known, and not how much of it has gone. So each copy is started at once, and the
          # display's mode is read as it ends (rt_tiles_sent). The console's copy holds the
          # processor until it is done (Pan Docs, "VRAM DMA Transfers"), so a mode of the blank's,
          # or of line 0's scan of the sprite table, which comes before the display first reads
          # picture memory, means all of it is in, and all before it.
          #
          # Where one missed, nothing more is tried in this blank. The pass waits (LEFT), and in the
          # next blank the copies go on from the one that missed, before anything else is sent
          # (Picture#emit_upload_again). A copy that missed has put some of its tiles in, so until
          # then the picture shows some new and some old.
          #
          # Must add no time before a copy on the first try: a game whose blank is just full enough
          # would lose the frame. The places are written straight into the console's registers as
          # they are read, which saves more than the look takes.
          #
          # ### A copy longer than a blank
          #
          # Made whole again each time, a copy with more tiles than a blank holds would never be in.
          # So one that is made again goes in parts of PART_BLOCKS, each looked at, and how many are
          # in is kept for the blank after (PARTS_IN).
          module TileCopies
            STATE = "rt tile copies"
            LEFT = 0        # MISSED or AGAIN, nought on the first try
            RESUME_AT = 1   # Where the copy that missed is listed, a word; high byte 0 for none
            PARTS_IN = 3    # How many parts of it are in
            RUNS_OWED = 4   # Not nought once a run is owed its copy
            RUNS_STATE_BYTES = 5
            LOADS_STATE_BYTES = 4

            MISSED = 1 # A copy missed this blank
            AGAIN = 2  # The copies going on from the one that missed

            # Blocks of 16 bytes a part holds: 256 bytes, so a part is one more in the high byte of
            # an address.
            PART_BLOCKS = 16

            RUN_ENDS = 0xFF
            STRETCH_BYTES = 6

            module_function

            def reserve(memory, runs:, loads:)
              return unless runs || loads

              memory.reserve(STATE, runs ? RUNS_STATE_BYTES : LOADS_STATE_BYTES)
            end

            def any?(memory) = memory.reserved?(STATE)

            # rt_tile_copies. In a game with nothing to copy it returns at once.
            # +runs+ are the game's painted runs and groups (Lowering::TileRuns#run_uploads).
            def emit(asm, memory, runs)
              loads = SpriteTileLoads.any?(memory)
              asm.label("rt_tile_copies")
              return asm.ret unless any?(memory)

              emit_return_unless_owed(asm, memory, runs, loads)
              asm.load_high(:a, Memory::CURRENT_BANK)
              asm.push(:af)
              emit_runs(asm, memory, runs, loads) unless runs.empty?
              emit_loads(asm, memory, after_runs: !runs.empty?) if loads
              asm.label("rt_tile_copies_out")
              asm.pop(:af)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.xor_a(:a)
              asm.load_high(Console::GBCHardware::VBK, :a)
              asm.ret
              emit_missed(asm, memory)
              emit_resume(asm, memory)
              emit_copy(asm, memory)
              emit_runs_table(asm, runs) unless runs.empty?
            end

            # A game with one kind of copy alone asks for it before it keeps the bank in view. E =
            # how many loads there are, in a game with only those.
            def emit_return_unless_owed(asm, memory, runs, loads)
              return if loads && !runs.empty?

              asm.load(:a, [loads ? memory[SpriteTileLoads::QUEUE] : memory[STATE] + RUNS_OWED])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:e, :a) if loads
            end

            # The runs: numbers, not instructions, so a run of many tiles costs the part of the
            # cartridge always in view six bytes for each stretch of tiles side by side.
            #
            # Each run is the address of its flag, then its stretches, each how many blocks of 16
            # bytes less one, the side of picture memory, where it goes and where it comes from,
            # then RUN_ENDS. An address of nought ends the table.
            #
            # A group of tile pictures is copied straight from the cartridge, so in a game with one
            # (+held+) the flag is the bank to put in view for the copy, and the two bytes after it
            # what the run's places are counted from: the picture shown for a group, and nought for
            # a list's run, whose bank nothing reads.
            #
            # HL is where the table is read, and DE the run's flag, or with +held+ the byte after
            # it.
            def emit_runs(asm, memory, runs, loads)
              held = runs.first.held
              if loads
                asm.load(:a, [memory[STATE] + RUNS_OWED])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_tile_loads")
              end
              asm.load(:hl, "rt_tile_runs_table")
              asm.label("rt_tile_runs_next")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              asm.or_a(:e)
              asm.jump_relative(:z, "rt_tile_runs_all_in")
              asm.load(:a, [:de])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_tile_runs_owed")
              asm.label("rt_tile_runs_pass")
              asm.load(:a, [:hli])
              asm.inc(:a) # RUN_ENDS
              asm.jump_relative(:z, "rt_tile_runs_next")
              asm.load(:bc, STRETCH_BYTES - 1)
              asm.add_hl(:bc)
              asm.jump_relative("rt_tile_runs_pass")
              asm.label("rt_tile_runs_done") # every stretch of the run is in
              asm.dec(:de) if held
              asm.xor_a(:a)
              asm.load([:de], :a)
              asm.jump_relative("rt_tile_runs_next")
              asm.label("rt_tile_runs_owed")
              if held
                asm.load_high(Memory::CURRENT_BANK, :a)
                asm.select_rom_bank
                asm.inc(:de)
              end
              emit_resume_call(asm, memory)
              emit_stretch(asm, held)
              asm.jump_relative("rt_tile_copies_missed")
              asm.label("rt_tile_runs_all_in") # A = 0
              asm.load([memory[STATE] + RUNS_OWED], :a)
              asm.jump_relative("rt_tile_copies_out") unless loads
            end

            # The run's stretches from HL, one after another, and past the end where one missed.
            def emit_stretch(asm, held)
              h = Console::GBCHardware
              asm.label("rt_tile_runs_stretch")
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.inc(:a) # RUN_ENDS
              asm.jump_relative(:z, "rt_tile_runs_done")
              asm.load(:a, [:hli])
              asm.load_high(h::VBK, :a)
              emit_place(asm, h::HDMA4, h::HDMA3)
              if held
                asm.load(:a, [:de])
                asm.add_a([:hl])
                asm.inc(:hl)
                asm.load_high(h::HDMA2, :a)
                asm.inc(:de)
                asm.load(:a, [:de])
                asm.adc_a([:hl])
                asm.inc(:hl)
                asm.dec(:de)
                asm.add_a(:b)
                asm.load_high(h::HDMA1, :a)
              else
                emit_place(asm, h::HDMA2, h::HDMA1)
              end
              asm.call("rt_tiles_copy")
              asm.jump_relative(:z, "rt_tile_runs_stretch")
            end

            # The address at HL, low byte first, into a pair of the copy's registers, past the B
            # parts that are in already.
            def emit_place(asm, low, high)
              asm.load(:a, [:hli])
              asm.load_high(low, :a)
              asm.load(:a, [:hli])
              asm.add_a(:b)
              asm.load_high(high, :a)
            end

            # The loads the pass noted (SpriteTileLoads), in order: HL reads the queue, and E is how
            # many are left. Where one missed, the count left is of it and those after it.
            def emit_loads(asm, memory, after_runs:)
              h = Console::GBCHardware
              queue = memory[SpriteTileLoads::QUEUE]
              if after_runs
                asm.label("rt_tile_loads")
                asm.load(:a, [queue])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_tile_copies_out")
                asm.load(:e, :a)
              end
              asm.load(:hl, queue + 1)
              emit_resume_call(asm, memory)
              asm.label("rt_tile_loads_next")
              asm.load(:a, [:hli])
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.load(:a, [:hli])
              asm.load_high(h::VBK, :a)
              emit_place(asm, h::HDMA2, h::HDMA1)
              emit_place(asm, h::HDMA4, h::HDMA3)
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.call("rt_tiles_copy")
              asm.jump_relative(:nz, "rt_tile_loads_missed")
              asm.dec(:e)
              asm.jump_relative(:nz, "rt_tile_loads_next")
              asm.label("rt_tile_loads_missed")
              asm.load(:a, :e) # nought once all are in, and the flags are left as they were
              asm.load([queue], :a)
              asm.jump_relative(:z, "rt_tile_copies_out")
              asm.dec(:hl) # an entry is a byte longer than a stretch
              asm.jump_relative("rt_tile_copies_missed")
            end

            # The copy whose place in its list ends at HL missed, with B parts of it in.
            def emit_missed(asm, memory)
              asm.label("rt_tile_copies_missed")
              asm.load(:a, :l)
              asm.sub_a(STRETCH_BYTES)
              asm.load(:e, :a)
              asm.load(:a, :h)
              asm.sbc_a(0)
              asm.load(:hl, memory[STATE])
              asm.load([:hl], MISSED)
              asm.inc(:hl)
              asm.load([:hl], :e)
              asm.inc(:hl)
              asm.load([:hli], :a)
              asm.load([:hl], :b)
              asm.jump_relative("rt_tile_copies_out")
            end

            # B = 0 for a list tried from HL, or HL and B where the last blank left off.
            def emit_resume_call(asm, memory)
              asm.load(:a, [memory[STATE] + RESUME_AT + 1])
              asm.load(:b, :a)
              asm.and_a(:a)
              asm.call(:nz, "rt_tile_copies_resume")
            end

            def emit_resume(asm, memory)
              state = memory[STATE]
              asm.label("rt_tile_copies_resume")
              asm.load(:h, :a)
              asm.load(:a, [state + RESUME_AT])
              asm.load(:l, :a)
              asm.load(:a, [state + PARTS_IN])
              asm.load(:b, :a)
              asm.xor_a(:a)
              asm.load([state + RESUME_AT + 1], :a)
              asm.ret
            end

            # rt_tiles_copy: C + 1 blocks, whose places are in the copy's registers past the B parts
            # in already. Z where they are all in, with B = 0. NZ where the display had begun to
            # draw, with B the parts that are in. DE and HL are kept.
            #
            # The registers go on counting as a copy is made, so a part after the first starts where
            # the one before it ended.
            #
            # rt_tiles_sent: A + 1 blocks copied, and the same answer. Interrupts are held off from
            # the start of the copy to the read of the mode, and not an instruction longer: one that
            # comes due while the processor is held is waiting at the end of the copy, and taken
            # first it would have a later mode read. A copy of sixteen blocks takes nearly as long
            # as one sample of a recording, so a sample's interrupt held off any longer is lost to
            # the next one. EI lets them in only after the instruction that follows it (Pan Docs,
            # "Interrupts"), which is the read.
            def emit_copy(asm, memory)
              h = Console::GBCHardware
              asm.label("rt_tiles_copy")
              asm.load(:a, [memory[STATE] + LEFT])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_tiles_copy_again")
              if Frame.dark?(memory) # a long copy would lose the ticks that count these frames (Picture::GDMA_MOST_BLOCKS)
                asm.load_high(:a, h::LCDC)
                asm.add_a(:a)
                asm.jump_relative(:nc, "rt_tiles_copy_again")
              end
              asm.load(:a, :c)
              asm.label("rt_tiles_sent")
              asm.di
              asm.load_high(h::HDMA5, :a)
              asm.ei # from after the next instruction
              emit_return_if_still_in_blank(asm, "rt_tiles_sent")

              asm.label("rt_tiles_copy_again")
              asm.load(:a, :b) # C = the blocks left less one: sixteen a part
              asm.swap(:a)
              asm.cpl
              asm.inc(:a)
              asm.add_a(:c)
              asm.load(:c, :a)
              asm.label("rt_tiles_copy_part")
              asm.load(:a, :c)
              asm.cp_a(PART_BLOCKS)
              asm.jump_relative(:c, "rt_tiles_copy_last")
              asm.load(:a, PART_BLOCKS - 1)
              asm.call("rt_tiles_sent")
              asm.ret(:nz)
              asm.inc(:b)
              asm.load(:a, :c)
              asm.sub_a(PART_BLOCKS)
              asm.load(:c, :a)
              asm.jump_relative("rt_tiles_copy_part")
              asm.label("rt_tiles_copy_last")
              asm.call("rt_tiles_sent")
              asm.ret(:nz)
              asm.load(:b, 0)
              asm.ret
            end

            # A return, Z where every write made to picture memory so far is in: the display is
            # still in the blank's mode, or in line 0's scan of the sprite table, which comes before
            # it first reads picture memory, or off. NZ where it had begun to draw. A and the flags
            # are spent. +name+ starts the two labels it makes.
            def emit_return_if_still_in_blank(asm, name)
              h = Console::GBCHardware
              asm.load_high(:a, h::STAT)
              asm.and_a(Picture::STAT_MODE)
              asm.dec(:a) # the blank's mode, 1
              asm.jump_relative(:z, "#{name}_in")
              asm.dec(:a) # the scan's, 2, which every line has
              asm.jump_relative(:nz, "#{name}_late")
              asm.load_high(:a, h::LY)
              asm.and_a(:a)
              asm.jump_relative(:z, "#{name}_in")
              asm.label("#{name}_late")
              asm.load_high(:a, h::LCDC) # with the screen off every write is in
              asm.bit(7, :a)
              asm.label("#{name}_in")
              asm.ret
            end

            def emit_runs_table(asm, runs)
              asm.label("rt_tile_runs_table")
              runs.each do |run|
                asm.data_words(run.owed)
                tile_stretches(run).each do |bank, address, source, blocks|
                  asm.data_bytes(blocks - 1, bank)
                  asm.data_words(address, source)
                end
                asm.data_bytes(RUN_ENDS)
              end
              asm.data_words(0)
            end

            # A run's tiles, joined where they sit side by side in picture memory, as they usually
            # do: [the side of it, the address, the address of the first tile in staging, the
            # tiles].
            def tile_stretches(run)
              run.tiles.each_with_index.with_object([]) do |((bank, address), k), stretches|
                last = stretches.last
                if last && last[0] == bank && last[1] + (last[3] * 16) == address
                  last[3] += 1
                else
                  stretches << [bank, address, run.staging + (k * 16), 1]
                end
              end
            end
          end
        end
      end
    end
  end
end
