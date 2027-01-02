# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # Whether the backdrop need not be filled, since a background covers the screen.
          #
          # The view is built into ordinary memory, the backdrop first and each background over it,
          # so a background with no see-through pixel anywhere paints over every pixel of that
          # fill. The card has no backgrounds of its own: filling the screen is a write for every
          # pixel, made again by every pass that scrolls.
          #
          # One covers the screen when it is up, neither in a box nor turned, and every cell of
          # its map has a solid tile: its map comes round, so whatever the scroll, each pixel of
          # the screen is one of its cells. Lowering::Scenery.covering leaves out the ones that
          # never can.
          #
          # Whether every cell is solid is kept, a byte a background, since a map is thousands of
          # cells. It is read off the map the first time it is asked for, again after another of
          # the game's maps is shown, and a see-through cell written since says no at once.
          module ViewCover
            SOLID = "rt scenery solid"

            # A background's byte at SOLID.
            NOT_LOOKED = 0
            EVERY_CELL_SOLID = 1
            HOLED = 2

            # A background's number is how many STATEs its own is along (Scenery::STATE_BYTES is
            # two to this).
            STATE_SHIFT = 6

            module_function

            def reserve(memory, backgrounds) = memory.reserve(SOLID, backgrounds)

            def used?(memory) = memory.reserved?(SOLID)

            # The backdrop filled, unless one of +covers+ (their records) covers the screen, when
            # the rows are only marked as changed, as the fill marks them. +showing+ is what
            # Scenery#emit_unless_showing takes.
            def emit_view_backdrop(asm, memory, covers:, showing:)
              asm.push(:gs)
              asm.mov_segment(:ax, :art)
              asm.mov(:gs, :ax)
              covers.each_with_index do |record, nth|
                not_this_one = "rt_scenery_view_cover_#{nth}_not"
                asm.mov(:si, record)
                Scenery.emit_unless_showing(asm, showing, not_this_one)
                asm.mov(:bx, X86.mem(:si, Scenery.field(:state), seg: :gs, size: 16))
                asm.cmp(X86.mem(:bx, Scenery::BOXED, size: 32), 0)
                asm.jne(not_this_one)
                asm.cmp(X86.mem(:bx, Scenery::TURNED, size: 32), 0)
                asm.jne(not_this_one)
                asm.call("rt_scenery_solid")
                asm.je("rt_scenery_view_covered")
                asm.label(not_this_one)
              end
              asm.pop(:gs)
              Scenery.emit_fill_with_backdrop(asm, memory, "rt_scenery_view")
              asm.jmp("rt_scenery_view_backed")
              asm.label("rt_scenery_view_covered")
              asm.pop(:gs)
              Runtime.emit_mark_every_row(asm, memory)
              asm.label("rt_scenery_view_backed")
            end

            # rt_scenery_solid, with SI at a background's record, BX at its STATE and GS at the art:
            # the zero flag set where every cell of its map is solid. Keeps SI; changes EAX, EBX,
            # ECX and EDX.
            def emit_solid(asm, memory, cells_at)
              record = ->(name) { X86.mem(:si, Scenery.field(name), seg: :gs, size: 16) }
              asm.label("rt_scenery_solid")
              emit_number(asm, memory)
              asm.cmp(X86.mem(:bx, memory[SOLID], size: 8), NOT_LOOKED)
              asm.jne("rt_scenery_solid_known")
              asm.push(:bx)
              asm.movzx(:ecx, record.call(:cols))
              asm.movzx(:edx, record.call(:rows))
              asm.imul(:ecx, :edx)
              asm.mov(:dx, record.call(:mixed)) # a cell below this holds a solid tile
              if cells_at
                Scenery.emit_cells_address(asm, :ebx, record.call(:cells), cells_at: cells_at)
              else
                asm.mov(:bx, record.call(:cells))
              end
              asm.label("rt_scenery_solid_cell")
              asm.cmp(X86.mem(cells_at ? :ebx : :bx, 0, seg: :gs, size: 16), :dx)
              asm.jae("rt_scenery_solid_holed")
              cells_at ? asm.add(:ebx, 2) : asm.add(:bx, 2)
              asm.dec(:ecx)
              asm.jne("rt_scenery_solid_cell")
              asm.mov(:al, EVERY_CELL_SOLID)
              asm.jmp("rt_scenery_solid_looked")
              asm.label("rt_scenery_solid_holed")
              asm.mov(:al, HOLED)
              asm.label("rt_scenery_solid_looked")
              asm.pop(:bx)
              asm.mov(X86.mem(:bx, memory[SOLID], size: 8), :al)
              asm.label("rt_scenery_solid_known")
              asm.cmp(X86.mem(:bx, memory[SOLID], size: 8), EVERY_CELL_SOLID)
              asm.ret
            end

            # A cell given the tile at DX, with SI at the background's record and GS at the art:
            # one that is not solid leaves the map holed. +tag+ names the caller, for the label.
            # Changes BX.
            def emit_note_cell(asm, memory, tag)
              solid = "#{tag}_cell_solid"
              asm.cmp(:dx, X86.mem(:si, Scenery.field(:mixed), seg: :gs, size: 16))
              asm.jb(solid)
              emit_note(asm, memory, HOLED)
              asm.label(solid)
            end

            # A background's byte given +value+, with SI at its record and GS at the art. Changes
            # BX.
            def emit_note(asm, memory, value)
              asm.mov(:bx, X86.mem(:si, Scenery.field(:state), seg: :gs, size: 16))
              emit_number(asm, memory)
              asm.mov(X86.mem(:bx, memory[SOLID], size: 8), value)
            end

            # BX, at a background's STATE, made the background's number.
            def emit_number(asm, memory)
              asm.sub(:bx, memory[Scenery::STATES])
              asm.shr(:bx, STATE_SHIFT)
            end
          end
        end
      end
    end
  end
end
