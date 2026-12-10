# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # The routine that draws one letter of a font held in a table (DSL::ListText), written as
        # the Advance's own games wrote a letter to a bitmap: a row of the letter read once, and
        # then one halfword store for each lit pixel and nothing for the unlit ones.
        #
        # ### What the plain body does, and what this does instead
        #
        # The routine's body in the program (a loop over rows and a loop over columns, each lit
        # pixel a rectangle of its own) is what the interpreter and every other lowering run. A
        # rectangle is worked out and clipped on its own, so a letter costs several times what a
        # digit of `draw_number` does. Here the letter's rows are read from the font's table and
        # walked with the processor's shift.
        #
        # A row of bits is moved up until its leftmost pixel is the top bit. Adding it to itself
        # then moves the next pixel off the top into the carry flag, and sets the zero flag when no
        # pixel is left, so one add, one branch on the carry and one branch on zero walk the row,
        # and the unlit pixels after the last lit one are never visited. A pixel is a halfword of
        # video memory (GBATEK, "LCD VRAM Bitmap Modes": mode 3 is one 15-bit colour a halfword, a
        # row after a row).
        #
        # ### Clipping
        #
        # The rows above and below the drawing area are left out once, before the first row, from
        # where the letter's top is. A letter that is wholly between the left and right edges is
        # walked as above. One that crosses an edge is walked a column at a time, each pixel
        # compared with the edges, as the plain body clips each rectangle.
        #
        # ### A code the font has no letter for
        #
        # The rows are read from the table as the interpreter reads it (a table's index is wrapped
        # where its length is a power of two and held to its ends where it is not), so a code past
        # the font draws what the interpreter draws: the table's first or last row, row after row.
        #
        # The plain body leaves the row's bits and its loop counters as it ran; this does not write
        # them. Nothing reads them after the call: each letter's caller sets them again. It reads
        # the pen and the top and writes neither.
        class GlyphRowsStamp
          include Console::Hardware

          BITS = 4       # the row's bits, moved up
          PIXEL = 5      # the video memory halfword being stamped
          ROW_AT = 6     # the first pixel of the row, in video memory
          ROWS_LEFT = 7  # how many rows are still to draw
          COLOR = 8      # the colour, as the screen keeps it
          ROWS_PTR = 9   # the letter's row after this one, in its table
          SHIFT = 10     # 32 less the letter's width: what puts a row's leftmost pixel in the top bit
          PEN = 11       # the left edge of the letter
          STRIDE = 3     # how far the rows pointer moves a row: 2, or 0 for a code held to the table's end

          # The row length in video memory, bytes.
          ROW_BYTES = SCREEN_WIDTH * 2

          def initialize(emitter:, primitives:, framebuffer:)
            @emitter = emitter
            @primitives = primitives
            @framebuffer = framebuffer
          end

          # Writes the body of the routine in place of what the program says. +glyph_rows+ is the
          # operand of the routine's Func, in the order it lists (Nodes::Func).
          def emit_body(glyph_rows)
            code, wide, pen, top, rows, tall, color, rows_count = glyph_rows
            spec = Spec.new(code: code, wide: wide, pen: pen, top: top, rows: rows, tall: tall,
                            color: Graphics::Color.resolve(color), rows_count: rows_count)
            done = @emitter.gensym
            emit_setup(spec, done)
            emit_choose_walk
            emit_whole_letter_rows
            @emitter.emit_branch(:b, done)
            emit_cut_letter_rows
            @emitter.place_label(done)
          end

          Spec = Data.define(:code, :wide, :pen, :top, :rows, :tall, :color, :rows_count)

          private

          # Everything the rows need, from the variables the plain body reads: where the letter's
          # rows are, which rows are inside the area, and where the first of them starts in video
          # memory.
          def emit_setup(spec, done)
            @primitives.load_var(1, spec.code)
            @primitives.load_var(0, spec.top)
            @primitives.load_var(PEN, spec.pen)
            @primitives.load_var(2, spec.wide)
            @emitter.emit(ASM.rsb_imm(SHIFT, 2, 32))

            emit_first_row_pointer(spec)
            emit_rows_inside_area(spec, done)

            @emitter.emit(ASM.mul(PIXEL, 1, STRIDE))               # past the rows above the area
            @emitter.emit(ASM.add_reg(ROWS_PTR, ROWS_PTR, PIXEL))
            @emitter.emit(ASM.add_reg(0, 0, 1))                    # the first row's y
            @emitter.emit_number(2, SCREEN_WIDTH)
            @emitter.emit(ASM.mul(PIXEL, 0, 2))
            @emitter.emit(ASM.add_reg(PIXEL, PIXEL, PEN))
            @emitter.emit(ASM.lsl_imm(PIXEL, PIXEL, 1))
            @emitter.emit_number(2, VRAM_START)
            @emitter.emit(ASM.add_reg(ROW_AT, PIXEL, 2))
            @emitter.emit_number(COLOR, spec.color)
          end

          # ROWS_PTR = where the letter's first row is in the table, STRIDE = how far it moves a
          # row. The table is read as the interpreter reads one (Reference#safe_table_index): an
          # index is wrapped where the table's length is a power of two, which keeps a letter's rows
          # together as a letter's first row is a multiple of its height; and held to the table's
          # ends where it is not, which gives every row of a code past the font the one row at the
          # end.
          def emit_first_row_pointer(spec)
            count = spec.rows_count
            @emitter.emit_number(2, spec.tall)
            @emitter.emit(ASM.mul(ROWS_PTR, 1, 2))             # the letter's first row's place in the table
            @emitter.emit_number(STRIDE, 2)
            @emitter.emit_number(2, count - 1)
            if (count & (count - 1)).zero?
              @emitter.emit(ASM.and_reg(ROWS_PTR, ROWS_PTR, 2))
            else
              @emitter.emit(ASM.cmp_imm(ROWS_PTR, 0))
              @emitter.emit(ASM.mov_imm_cond(:lt, ROWS_PTR, 0))
              @emitter.emit(ASM.mov_imm_cond(:lt, STRIDE, 0))
              @emitter.emit(ASM.cmp_reg(ROWS_PTR, 2))
              @emitter.emit(ASM.mov_reg_cond(:gt, ROWS_PTR, 2))
              @emitter.emit(ASM.mov_imm_cond(:gt, STRIDE, 0))
            end
            @emitter.emit(ASM.lsl_imm(ROWS_PTR, ROWS_PTR, 1))
            @emitter.emit_load_data_address(2, spec.rows)
            @emitter.emit(ASM.add_reg(ROWS_PTR, ROWS_PTR, 2))
          end

          # r1 = the first row inside the area, ROWS_LEFT = how many rows are inside it; nothing to
          # draw at all leaves the routine. r0 holds the letter's top.
          def emit_rows_inside_area(spec, done)
            @emitter.emit_number(1, @framebuffer.clip_top)
            @emitter.emit(ASM.sub_reg(1, 1, 0))
            @emitter.emit(ASM.cmp_imm(1, 0))
            @emitter.emit(ASM.mov_imm_cond(:lt, 1, 0))

            @emitter.emit_number(2, @framebuffer.clip_bottom)
            @emitter.emit(ASM.sub_reg(2, 2, 0))
            @emitter.emit_number(ROWS_LEFT, spec.tall)
            @emitter.emit(ASM.cmp_reg(2, ROWS_LEFT))
            @emitter.emit(ASM.mov_reg_cond(:gt, 2, ROWS_LEFT))

            @emitter.emit(ASM.sub_reg(ROWS_LEFT, 2, 1))
            @emitter.emit(ASM.cmp_imm(ROWS_LEFT, 0))
            @emitter.emit_branch(:bcond, done, cond: :le)
          end

          # Falls through for a letter wholly between the edges, or jumps to +@cut+ for one that is
          # not. The right edge is compared with the pen against the edge less the width, which
          # cannot wrap, where the pen plus the width can.
          def emit_choose_walk
            @cut = @emitter.gensym
            @emitter.emit(ASM.cmp_imm(PEN, @framebuffer.clip_left))
            @emitter.emit_branch(:bcond, @cut, cond: :lt)
            @emitter.emit(ASM.rsb_imm(0, SHIFT, 32))
            @emitter.emit(ASM.rsb_imm(0, 0, @framebuffer.clip_right))
            @emitter.emit(ASM.cmp_reg(PEN, 0))
            @emitter.emit_branch(:bcond, @cut, cond: :gt)
          end

          # One halfword read for a row, then a store for each lit pixel.
          def emit_whole_letter_rows
            row = @emitter.gensym
            next_row = @emitter.gensym
            column = @emitter.gensym
            unlit = @emitter.gensym
            @emitter.place_label(row)
            emit_read_row
            @emitter.emit(ASM.cmp_imm(BITS, 0))
            @emitter.emit_branch(:bcond, next_row, cond: :eq)
            @emitter.emit(ASM.mov_reg(PIXEL, ROW_AT))
            @emitter.place_label(column)
            @emitter.emit(ASM.adds_reg(BITS, BITS, BITS)) # the leftmost pixel into the carry; zero when none is left
            @emitter.emit_branch(:bcond, unlit, cond: :lo)
            @emitter.emit(ASM.store_halfword(COLOR, PIXEL))
            @emitter.place_label(unlit)
            @emitter.emit(ASM.add_imm(PIXEL, PIXEL, 2)) # an add that sets no flags, so the zero from above stands
            @emitter.emit_branch(:bcond, column, cond: :ne)
            @emitter.place_label(next_row)
            emit_next_row(row)
          end

          # A letter across an edge of the area: every column of every row is compared with the
          # edges.
          def emit_cut_letter_rows
            row = @emitter.gensym
            next_row = @emitter.gensym
            column = @emitter.gensym
            unlit = @emitter.gensym
            @emitter.place_label(@cut)
            @emitter.place_label(row)
            emit_read_row
            @emitter.emit(ASM.cmp_imm(BITS, 0))
            @emitter.emit_branch(:bcond, next_row, cond: :eq)
            @emitter.emit(ASM.mov_reg(PIXEL, ROW_AT))
            @emitter.emit(ASM.mov_reg(0, PEN))             # r0 = the column's x
            @emitter.emit(ASM.rsb_imm(1, SHIFT, 32))       # r1 = columns left
            @emitter.place_label(column)
            @emitter.emit(ASM.adds_reg(BITS, BITS, BITS))
            @emitter.emit_branch(:bcond, unlit, cond: :lo)
            @emitter.emit(ASM.cmp_imm(0, @framebuffer.clip_left))
            @emitter.emit_branch(:bcond, unlit, cond: :lt)
            @emitter.emit(ASM.cmp_imm(0, @framebuffer.clip_right))
            @emitter.emit_branch(:bcond, unlit, cond: :ge)
            @emitter.emit(ASM.store_halfword(COLOR, PIXEL))
            @emitter.place_label(unlit)
            @emitter.emit(ASM.add_imm(PIXEL, PIXEL, 2))
            @emitter.emit(ASM.add_imm(0, 0, 1))
            @emitter.emit(ASM.subs_imm(1, 1, 1))
            @emitter.emit_branch(:bcond, column, cond: :ne)
            @emitter.place_label(next_row)
            emit_next_row(row)
          end

          # BITS = the next row of the letter, its leftmost pixel in the top bit.
          def emit_read_row
            @emitter.emit(ASM.load_halfword_offset(BITS, ROWS_PTR, 0))
            @emitter.emit(ASM.add_reg(ROWS_PTR, ROWS_PTR, STRIDE))
            @emitter.emit(ASM.mov_reg_lsl_reg(BITS, BITS, SHIFT))
          end

          # On to the next row down, and round again while there are rows left.
          def emit_next_row(row)
            @emitter.emit(ASM.add_imm(ROW_AT, ROW_AT, ROW_BYTES))
            @emitter.emit(ASM.subs_imm(ROWS_LEFT, ROWS_LEFT, 1))
            @emitter.emit_branch(:bcond, row, cond: :ne)
          end
        end
      end
    end
  end
end
