# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # A light that leaves full black outside it (`spotlight`, and the iris). The card
          # darkens nothing of its own accord, so the processor does: as a pass ends, after the
          # picture the player is shown is made (rt_picture_shown), it fills the pixels of each
          # row outside the light's two edges with one palette entry. The game's own picture is
          # never touched, so a row that comes back into the light is copied from it again.
          #
          # The edges are numbers of the game's: the lowering's routine works them out for
          # every row as each wait ends (Lowering::Light), and rt_light_row keeps them in
          # WORKED. So the picture shown at the next wait is darkened with them, as the
          # interpreter's is.
          #
          # A row of the picture shown keeps what it was last filled with (DRAWN), and only a
          # row whose edges are not those is made again (rt_light_mark). A light that stands
          # still over a screen that stands still costs one comparison a row. A light that is
          # off, with no row of the picture shown left dark by it (LIT_DRAWN), costs neither
          # routine more than its first few instructions.
          #
          # ### The palette entry
          #
          # A light that darkens keeps one entry of the palette for itself, black, above every
          # colour the game paints. No fade or tint walks it, and no scene's colours change it,
          # so it stays black under a fade to white, as the interpreter has it. A light that
          # shows nothing outside (`outside: :nothing`) fills with the backdrop's own entry,
          # whose colour the fades walk.
          module Light
            # Each row's two edges as the last work-out left them, a word each: the first
            # column lit and the first one past the light. A left past its right is a light
            # that comes round the edges of the screen.
            WORKED = "rt light rows"
            # The edges each row of the picture shown was last filled with.
            DRAWN = "rt light rows drawn"
            ROW = "rt light row" # the row the lowering is working out
            # Whether the last work-out found the light on, 1 or 0.
            ON = "rt light on"
            # Whether the scene that ran before the last wait had the light on
            # (IR::LightScenes).
            SCENE_ON = "rt light scene on"
            FILL = "rt light fill" # four pixels of the colour outside the light
            # Whether WORKED holds rows yet, 1 or 0: none are worked out until the light is on.
            FILLED = "rt light rows filled"
            # Whether a row of the picture shown can have been filled outside the light, 1 or 0.
            LIT_DRAWN = "rt light drawn"
            WORDS = [ROW, ON, SCENE_ON, FILL, FILLED, LIT_DRAWN].freeze

            # The palette entry a light that darkens keeps for itself.
            ENTRY = TRANSPARENT - 1

            # The lowest darkness, in percent, that the interpreter darkens a pixel for: it
            # counts darkness in sixteenths and drops the remainder (Backends::FadeSteps).
            LOWEST_DARKNESS = 7

            module_function

            def reserve(memory)
              WORDS.each { |name| memory.reserve(name, 4) }
              memory.reserve(WORKED, memory.screen.height * 4)
              memory.reserve(DRAWN, memory.screen.height * 4)
            end

            # +outside+ is what the light leaves outside it: :black, or :backdrop.
            def emit(asm, memory, outside:, sprites:)
              emit_start(asm, memory, outside)
              emit_row(asm, memory)
              emit_mark(asm, memory)
              emit_shade(asm, memory, outside: outside, sprites: sprites)
              emit_run(asm, memory)
            end

            # rt_light_start, as the game starts: no row darkened, and the light's palette
            # entry black.
            def emit_start(asm, memory, outside)
              screen = memory.screen
              asm.label("rt_light_start")
              asm.push(:es)
              asm.mov_segment(:ax, :data)
              asm.mov(:es, :ax)
              asm.mov(:di, memory[DRAWN])
              asm.mov(:eax, screen.width << 16) # left 0, right the width: the whole row lit
              asm.mov(:cx, screen.height)
              asm.stos(32, rep: true)
              asm.pop(:es)
              asm.mov(word(memory, SCENE_ON), 1)
              emit_black_entry(asm, memory) if outside == :black
              asm.ret
            end

            # The light's palette entry set to black on the card, and four pixels of it kept to
            # fill with.
            def emit_black_entry(asm, memory)
              asm.mov(X86.mem(nil, memory[FILL], size: 32), ENTRY * 0x0101_0101)
              asm.mov(:dx, Console::DOSHardware::DAC_WRITE_INDEX)
              asm.mov(:al, ENTRY)
              asm.out_to_dx(:al)
              asm.inc(:dx)
              asm.xor(:al, :al)
              3.times { asm.out_to_dx(:al) } # its red, green and blue
            end

            # rt_light_row: the edges of the row in EBX kept, from the left edge in ECX and the
            # right one in EAX, each any number. A column outside the screen is the same as the
            # screen's edge, but a left past its right stays so, or a light that comes round
            # would be turned inside out. Changes EAX, ECX, DI and SI.
            def emit_row(asm, memory)
              width = memory.screen.width
              asm.label("rt_light_row")
              asm.xor(:di, :di) # 1 where the left edge is past the right one
              asm.cmp(:ecx, :eax)
              asm.jle("rt_light_row_ordered")
              asm.inc(:di)
              asm.label("rt_light_row_ordered")
              %i[ecx eax].each { |edge| emit_held_to_width(asm, edge, width) }
              asm.test(:di, :di)
              asm.je("rt_light_row_keep")
              asm.cmp(:eax, :ecx)
              asm.jl("rt_light_row_keep")
              asm.xor(:ecx, :ecx) # round the screen and past its start: the whole row lit
              asm.mov(:eax, width)
              asm.label("rt_light_row_keep")
              asm.mov(:si, :bx)
              asm.shl(:si, 2)
              asm.mov(X86.mem(:si, memory[WORKED], size: 16), :cx)
              asm.mov(X86.mem(:si, memory[WORKED] + 2, size: 16), :ax)
              asm.ret
            end

            # +register+ held to 0 and +width+.
            def emit_held_to_width(asm, register, width)
              asm.cmp(register, 0)
              asm.jge("rt_light_row_#{register}_past_left")
              asm.xor(register, register)
              asm.label("rt_light_row_#{register}_past_left")
              asm.cmp(register, width)
              asm.jle("rt_light_row_#{register}_held")
              asm.mov(register, width)
              asm.label("rt_light_row_#{register}_held")
            end

            # rt_light_mark, before the picture shown is made: each row whose edges are not the
            # ones it was filled with is marked as changed, so it is made from the game's
            # picture again and then filled. Nothing to do for a light that is off and filled no
            # row. Changes EAX, BX, CX, DX and SI.
            def emit_mark(asm, memory)
              asm.label("rt_light_mark")
              asm.mov(:bx, memory.screen.height) # the first row to mark
              asm.xor(:dx, :dx)                  # and the one past the last
              asm.cmp(word(memory, ON), 0)
              asm.je("rt_light_mark_off")
              asm.cmp(word(memory, SCENE_ON), 0)
              asm.je("rt_light_mark_off")
              asm.mov(word(memory, LIT_DRAWN), 1)
              emit_mark_loop(asm, memory, "rt_light_mark_on") do
                asm.mov(:eax, X86.mem(:si, memory[WORKED], size: 32))
              end
              asm.label("rt_light_mark_off")
              asm.cmp(word(memory, LIT_DRAWN), 0)
              asm.je("rt_light_mark_done") # no row is filled, so none goes back to lit
              asm.mov(word(memory, LIT_DRAWN), 0)
              emit_mark_loop(asm, memory, "rt_light_mark_unlit") do
                asm.mov(:eax, memory.screen.width << 16)
              end
              asm.label("rt_light_mark_rows")
              asm.cmp(:bx, :dx)
              asm.jae("rt_light_mark_done")
              Runtime.emit_mark_rows(asm, memory, :bx, :dx, "rt_light_mark")
              asm.label("rt_light_mark_done")
              asm.ret
            end

            # Each row's edges to fill with, loaded into EAX by the block, kept and marked
            # where they are not those the row has. Ends at rt_light_mark_rows.
            def emit_mark_loop(asm, memory, tag)
              asm.xor(:si, :si) # the row's place in the tables, four bytes a row
              asm.xor(:cx, :cx)
              asm.label(tag)
              yield
              asm.cmp(:eax, X86.mem(:si, memory[DRAWN], size: 32))
              asm.je("#{tag}_next")
              asm.mov(X86.mem(:si, memory[DRAWN], size: 32), :eax)
              asm.cmp(:cx, :bx)
              asm.jae("#{tag}_first_kept")
              asm.mov(:bx, :cx)
              asm.label("#{tag}_first_kept")
              asm.mov(:dx, :cx)
              asm.inc(:dx)
              asm.label("#{tag}_next")
              asm.add(:si, 4)
              asm.inc(:cx)
              asm.cmp(:cx, memory.screen.height)
              asm.jb(tag)
              asm.jmp("rt_light_mark_rows")
            end

            # rt_light_shade, once the picture shown is made: the rows made again filled
            # outside their edges. The sprites over the picture are drawn whole whichever rows
            # were made, so the rows they stand in are filled too. Changes every register but
            # the segment ones.
            def emit_shade(asm, memory, outside:, sprites:)
              asm.label("rt_light_shade")
              asm.cmp(word(memory, LIT_DRAWN), 0)
              asm.je("rt_light_shade_done") # every row is lit from end to end
              asm.mov(:bx, word(memory, Frame::CHANGED_TOP))
              asm.mov(:bp, word(memory, Frame::CHANGED_BOTTOM))
              asm.cmp(:bx, :bp)
              asm.jae("rt_light_shade_done")
              emit_sprite_rows_added(asm, memory) if sprites
              emit_backdrop_fill(asm, memory) if outside == :backdrop
              Rows.emit_push_picture_segment(asm, memory)
              Rows.emit_picture_segment(asm, memory, :shown)
              asm.movzx(:ebx, :bx)
              emit_shade_rows(asm, memory)
              Rows.emit_pop_picture_segment(asm, memory)
              asm.label("rt_light_shade_done")
              asm.ret
            end

            # The rows from BX up to BP widened to take in the rows the sprites stand in.
            def emit_sprite_rows_added(asm, memory)
              asm.mov(:ax, word(memory, Sprites::ROWS_TOP))
              asm.cmp(:ax, :bx)
              asm.jae("rt_light_top_kept")
              asm.mov(:bx, :ax)
              asm.label("rt_light_top_kept")
              asm.mov(:ax, word(memory, Sprites::ROWS_BOTTOM))
              asm.cmp(:ax, :bp)
              asm.jbe("rt_light_bottom_kept")
              asm.mov(:bp, :ax)
              asm.label("rt_light_bottom_kept")
            end

            # FILL made four pixels of the backdrop's entry, which a screen of another kind or
            # another backdrop changes.
            def emit_backdrop_fill(asm, memory)
              if memory.reserved?(Scenery::BACKDROP)
                asm.mov(:al, X86.mem(nil, memory[Scenery::BACKDROP], size: 8))
              else
                asm.xor(:al, :al)
              end
              asm.mov(:ah, :al)
              asm.mov(X86.mem(nil, memory[FILL], size: 16), :ax)
              asm.mov(X86.mem(nil, memory[FILL] + 2, size: 16), :ax)
            end

            # Each row from EBX up to BP: what is left of the light and right of it filled, or
            # for a light that comes round the screen, what is between its two edges.
            def emit_shade_rows(asm, memory)
              asm.label("rt_light_shade_row")
              Rows.emit_row_start(asm, memory, :ebx)
              asm.mov(:si, :bx)
              asm.shl(:si, 2)
              asm.mov(:dx, X86.mem(:si, memory[DRAWN] + 2, size: 16)) # the right edge
              asm.mov(:si, X86.mem(:si, memory[DRAWN], size: 16))     # the left one
              asm.cmp(:si, :dx)
              asm.ja("rt_light_shade_round")
              asm.mov(:cx, :si)
              asm.call("rt_light_run") # from the row's start to the left edge
              asm.sub(:dx, :si)
              asm.add(:di, :dx)        # over what is lit
              asm.add(:dx, :si)
              asm.mov(:cx, memory.screen.width)
              asm.sub(:cx, :dx)
              asm.call("rt_light_run") # from the right edge to the row's end
              asm.jmp("rt_light_shade_next")
              asm.label("rt_light_shade_round")
              asm.add(:di, :dx)
              asm.mov(:cx, :si)
              asm.sub(:cx, :dx)
              asm.call("rt_light_run") # from the right edge to the left one
              asm.label("rt_light_shade_next")
              asm.inc(:bx)
              asm.cmp(:bx, :bp)
              asm.jb("rt_light_shade_row")
            end

            # rt_light_run: CX pixels from ES:DI filled, four to a store and the last few one
            # to a store. Changes EAX, CX and DI.
            def emit_run(asm, memory)
              asm.label("rt_light_run")
              asm.mov(:eax, X86.mem(nil, memory[FILL], size: 32))
              asm.push(:cx)
              asm.shr(:cx, 2)
              asm.stos(32, rep: true)
              asm.pop(:cx)
              asm.and(:cx, 3)
              asm.stos(8, rep: true)
              asm.ret
            end

            def word(memory, name) = X86.mem(nil, memory[name], size: 16)
            private_class_method :emit_start, :emit_black_entry, :emit_row,
                                 :emit_held_to_width,
                                 :emit_mark, :emit_mark_loop, :emit_shade, :emit_run, :word,
                                 :emit_sprite_rows_added, :emit_backdrop_fill, :emit_shade_rows
          end
        end
      end
    end
  end
end
