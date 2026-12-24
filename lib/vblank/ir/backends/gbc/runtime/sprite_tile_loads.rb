# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # Loads of sprite tiles the game asked for in a pass (Lowering::SpriteTiles), put into sprite
          # memory in the blank after it.
          #
          # The Color's picture memory cannot be written while the display reads it, so a load is
          # only noted where the game asks for it: the bank its tiles are in, where they are there,
          # where they go in sprite memory and how many. That is a few stores, whatever the tiles.
          # In the blank, each noted load's bank is put in view and the console's own copy moves its
          # tiles, sixteen bytes a tile, straight from the cartridge (Runtime::TileCopies): nothing
          # is copied through work memory, and nothing is repacked, since the cartridge keeps the
          # tiles in the Color's own form (Lowering::SpriteTiles).
          #
          # A pass can note MOST_LOADS loads. A blank is short, and a pass noting more than that
          # stops the game and says so (CartridgeFaults::TILE_LOADS_FULL), as a pass changing too
          # many cells of a background does on the consoles that queue those.
          module SpriteTileLoads
            QUEUE = "rt sprite tile loads"

            # Loads one pass can note: what every build allows (Nodes::LoadSpriteTiles::MOST_IN_A_PASS).
            MOST_LOADS = Nodes::LoadSpriteTiles::MOST_IN_A_PASS

            # A noted load: the cartridge's bank, the side of picture memory, where the tiles are (two
            # bytes), where they go (two bytes), and how many blocks of 16 bytes less one.
            ENTRY_BYTES = 7

            module_function

            def reserve(memory) = memory.reserve(QUEUE, 1 + (MOST_LOADS * ENTRY_BYTES))

            def any?(memory) = memory.reserved?(QUEUE)

            def emit(asm)
              # rt_sprite_tile_loads_full: a pass noted more loads than the queue holds.
              asm.label("rt_sprite_tile_loads_full")
              asm.load(:a, Frame::TILE_LOADS_FULL)
              asm.jump("rt_fault")
            end
          end
        end
      end
    end
  end
end
