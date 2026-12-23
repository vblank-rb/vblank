# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # A stretched column of a picture (`draw_column_at`), drawn by the graphics chip as the
          # shapes PS1::ColumnShapes describes: this is that module's sums in the R3000's own
          # instructions, and the two are held to each other pixel for pixel by the checked run.
          #
          # ### What a shape is sent as
          #
          # A textured quad (GP0 2Dh, raw: each texel's colour as it is). A column on the rows of
          # the screen, or of `inside`, is that alone, nine words. One that passes their edge is
          # drawn between two settings of the drawing area (GP0 E3h, E4h), since a shape may reach
          # past them where the column does not: the first holds the chip to those rows, and the
          # second gives it the whole of video RAM back, which the painted screen's other drawing
          # counts on. All five go in one node of the list of drawing commands, so nothing comes
          # between them. The sides need no holding: every screen column of a shape shows the same
          # picture, so the processor cuts them where it pleases.
          #
          # ### The plain column
          #
          # A column no taller than the chip draws, of a picture kept in one band, is one shape from
          # its top to its bottom, so it takes no division and no stack (#emit_plain). That is every
          # column of a wall the game's viewer is not right against. The rest are cut (#emit_cut).
          module Columns
            # What the routine keeps on the stack while it cuts a column, past ra and the eight
            # saved registers.
            QUAD_RETURN = 36
            AREA_TOP_WORD = 40
            AREA_BOTTOM_WORD = 44
            BAND_FIRST_ROW = 48
            BAND_END_ROW = 52
            SHOWN_FIRST_OF_BAND = 56
            SHOWN_END_OF_BAND = 60
            PICTURE_ROW = 64
            PICTURE_END_ROW = 68
            BAND_END_V = 72
            WINDOW_FIRST_ROW = 76
            FRAME_BYTES = 80
            SAVED = %i[s0 s1 s2 s3 s4 s5 s6 s7].freeze

            # A column's table: the picture's width and height, the rows of a band and the pieces
            # across a band, a half each; then, for each piece of each band, its texture page (in a
            # word's top half, as a shape names it) and where in the page it starts, with its colour
            # table (in the top half, as a shape names that).
            WIDTH = 0
            HEIGHT = 2
            BAND_ROWS = 4
            PIECES = 6
            ENTRIES = 8
            ENTRY_BYTES = 8
            ENTRY_PAGE = 0
            ENTRY_CORNER = 4

            # The words of the node: the drawing area, the quad's nine, the drawing area again; or
            # the quad alone, its corners at the same distances once the node's start is taken back
            # over the two words that are not there.
            QUAD_WORDS = DrawList::COLUMN_WORDS
            BARE_QUAD_WORDS = DrawList::BARE_COLUMN_WORDS
            AREA_WORDS_BEFORE = 2

            module_function

            # rt_column: a0 = the column's height, a1 = the picture column, a2 = x, a3 = the top
            # row, t4 = the picture's table, t5 = the width. Changes t0 to t9, v0, v1, a0 to a3, hi
            # and lo.
            #
            # While it runs: s0 = the height, s1 = the screen's row of the column's row 0, moved on
            # to the page drawn into, s2 = the table's entry for the band, s3 and s4 = the first row
            # of the column shown and the row past the last, s5 = the step down the picture a row,
            # s6 and s7 = the left edge and the right; a1 = the band's first picture row, a2 = its
            # rows, a3 = the rows of a band, v1 = the picture's rows, t8 = the column in its
            # texture, t9 = how far apart the entries of two bands are.
            #
            # +faces+ is whether the game fills faces, which leave the chip's drawing area and texture
            # window set for the next face.
            def emit(asm, memory, faces:)
              at = ->(name) { Runtime.at(memory, name) }
              asm.label("rt_column_nothing")
              asm.jr(:ra)

              asm.label("rt_column")
              asm.blez(:a0, "rt_column_nothing")
              Faces.emit_chip_put_back_call(asm) if faces
              emit_plain(asm, at)
              emit_cut(asm, at)
              emit_quad(asm)
              emit_first_row_showing(asm)
            end

            # A column cut into its shapes (ColumnShapes::Column).
            def emit_cut(asm, at)
              asm.label("rt_column_cut")
              asm.addiu(:sp, :sp, -FRAME_BYTES)
              asm.sw(:ra, 0, :sp)
              SAVED.each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              emit_picture(asm)
              emit_sides(asm, at)
              emit_rows(asm, at)
              emit_area_words(asm, at)
              emit_bands(asm)
              asm.label("rt_column_done")
              asm.lw(:ra, 0, :sp)
              SAVED.each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.b("rt_draw_list_kick") { asm.addiu(:sp, :sp, FRAME_BYTES) }
            end

            # The plain column (ColumnShapes: one band, at most CHIP_ROWS tall): the node worked out
            # in the registers a call changes anyway, or jumps to rt_column_cut with the arguments
            # as they came. Keeps the return address in t9 over the node's routine, which changes
            # only t1 to t3.
            def emit_plain(asm, at)
              h = Console::PS1Hardware
              word = ->(index) { DrawList.word_offset_bytes(index) }
              area = at.call(Paint::AREA)
              asm.lhu(:v0, HEIGHT, :t4)
              asm.lhu(:v1, BAND_ROWS, :t4)
              asm.sltiu(:t0, :a0, ColumnShapes::CHIP_ROWS + 1)
              asm.beq(:t0, :zero, "rt_column_cut")
              asm.sltu(:t0, :v1, :v0)
              asm.bne(:t0, :zero, "rt_column_cut")
              # Nothing of it on the rows drawing is held to: none drawn. A top above the area's end
              # plus a height this small does not wrap.
              asm.lw(:t7, area + Paint::AREA_BOTTOM_OFFSET_BYTES, :gp)
              asm.lw(:t8, area + Paint::AREA_TOP_OFFSET_BYTES, :gp)
              asm.slt(:t0, :a3, :t7)
              asm.beq(:t0, :zero, "rt_column_nothing")
              asm.addu(:t6, :a3, :a0)
              asm.slt(:t0, :t8, :t6)
              asm.beq(:t0, :zero, "rt_column_nothing")
              # a2, t6 = the left edge and the right, held to the area's (#emit_sides).
              asm.lw(:t0, area + Paint::AREA_RIGHT_OFFSET_BYTES, :gp)
              asm.lw(:v1, area + Paint::AREA_LEFT_OFFSET_BYTES, :gp)
              asm.slt(:t1, :a2, :t0)
              asm.beq(:t1, :zero, "rt_column_nothing")
              asm.addu(:t6, :a2, :t5)
              asm.slt(:t1, :v1, :t6)
              asm.beq(:t1, :zero, "rt_column_nothing")
              asm.slt(:t1, :a2, :v1)
              asm.beq(:t1, :zero, "rt_column_plain_left")
              asm.move(:a2, :v1)
              asm.label("rt_column_plain_left")
              asm.slt(:t1, :t0, :t6)
              asm.beq(:t1, :zero, "rt_column_plain_right")
              asm.move(:t6, :t0)
              asm.label("rt_column_plain_right")
              asm.slt(:t1, :a2, :t6)
              asm.beq(:t1, :zero, "rt_column_nothing")
              # t8, t7 = the drawing area's words for those rows on the page drawn into, or t7
              # nought for a column on those rows, which needs none; a3, a0 = the shape's top and
              # bottom, the y halves of its corners.
              asm.lw(:t0, at.call(Paint::PAGE_Y), :gp)
              asm.addu(:t1, :a3, :a0)
              asm.slt(:t1, :t7, :t1)
              asm.slt(:t2, :a3, :t8)
              asm.or(:t1, :t1, :t2)
              asm.bne(:t1, :zero, "rt_column_plain_area")
              asm.b("rt_column_plain_placed") { asm.move(:t7, :zero) }
              asm.label("rt_column_plain_area")
              asm.addu(:t7, :t7, :t0)
              asm.addiu(:t7, :t7, -1)
              asm.sll(:t7, :t7, 10)
              asm.lui(:t1, h::GP0_DRAWING_AREA_BOTTOM_RIGHT >> 16)
              asm.or(:t7, :t7, :t1)
              asm.ori(:t7, :t7, h::VRAM_WIDTH - 1)
              asm.addu(:t8, :t8, :t0)
              asm.sll(:t8, :t8, 10)
              asm.lui(:t1, h::GP0_DRAWING_AREA_TOP_LEFT >> 16)
              asm.or(:t8, :t8, :t1)
              asm.label("rt_column_plain_placed")
              asm.addu(:a3, :a3, :t0)
              asm.addu(:a0, :a3, :a0)
              asm.sll(:a3, :a3, 16)
              asm.sll(:a0, :a0, 16)
              # The picture column held to the picture, and its piece's entry: v1 = where it starts
              # in the texture, with its colour table, at the bottom row of the band; t5 = its page.
              asm.lhu(:t0, WIDTH, :t4)
              asm.bgez(:a1, "rt_column_plain_from_nought")
              asm.move(:a1, :zero)
              asm.label("rt_column_plain_from_nought")
              asm.slt(:t1, :a1, :t0)
              asm.bne(:t1, :zero, "rt_column_plain_slice")
              asm.addiu(:a1, :t0, -1)
              asm.label("rt_column_plain_slice")
              asm.srl(:t0, :a1, ColumnShapes::PIECE_SHIFT)
              asm.sll(:t0, :t0, 3) # ENTRY_BYTES a piece
              asm.addu(:t4, :t4, :t0)
              asm.lw(:v1, ENTRIES + ENTRY_CORNER, :t4)
              asm.lw(:t5, ENTRIES + ENTRY_PAGE, :t4)
              asm.andi(:a1, :a1, ColumnShapes::PIECE_TEXELS - 1)
              asm.addu(:v1, :v1, :a1)
              asm.sll(:v0, :v0, 8)
              asm.addu(:v0, :v0, :v1) # the top corners' place: the texture's row of the band's first
              asm.move(:t9, :ra)
              asm.move(:a1, :a0)
              asm.beq(:t7, :zero, "rt_column_plain_bare")
              DrawList.emit_command(asm, QUAD_WORDS) { asm.move(:a0, :t8) }
              asm.sw(:t7, word.call(1), :t1)
              asm.lui(:t0, h::GP0_TEXTURED_QUAD_RAW >> 16)
              asm.sw(:t0, word.call(2), :t1)
              emit_area_back(asm, :t1)
              asm.b("rt_column_plain_corners")
              asm.label("rt_column_plain_bare")
              DrawList.emit_command(asm, BARE_QUAD_WORDS) { asm.lui(:a0, h::GP0_TEXTURED_QUAD_RAW >> 16) }
              asm.addiu(:t1, :t1, -DrawList.word_offset_bytes(AREA_WORDS_BEFORE))
              asm.label("rt_column_plain_corners")
              asm.or(:t0, :a3, :t6)
              asm.sw(:t0, word.call(3), :t1)
              asm.sw(:v0, word.call(4), :t1)
              asm.or(:t0, :a3, :a2)
              asm.sw(:t0, word.call(5), :t1)
              asm.andi(:t0, :v0, 0xFFFF)
              asm.or(:t0, :t0, :t5)
              asm.sw(:t0, word.call(6), :t1)
              asm.or(:t0, :a1, :t6)
              asm.sw(:t0, word.call(7), :t1)
              asm.sw(:v1, word.call(8), :t1)
              asm.or(:t0, :a1, :a2)
              asm.sw(:t0, word.call(9), :t1)
              asm.sw(:v1, word.call(10), :t1)
              # The list goes to the chip now if it is free, and is left to fill if not.
              asm.b("rt_draw_list_kick") { asm.move(:ra, :t9) }
            end

            # The node's last two words: the drawing area back to the whole of video RAM.
            def emit_area_back(asm, node)
              h = Console::PS1Hardware
              asm.lui(:t0, h::GP0_DRAWING_AREA_TOP_LEFT >> 16)
              asm.sw(:t0, DrawList.word_offset_bytes(11), node)
              asm.li(:t0, h::GP0_DRAWING_AREA_BOTTOM_RIGHT | (h::VRAM_WIDTH - 1) | ((h::VRAM_HEIGHT - 1) << 10))
              asm.sw(:t0, DrawList.word_offset_bytes(12), node)
            end

            # The height and the top kept, the table read, and the picture column held to the
            # picture: the piece of each band it is in, and where across that piece.
            def emit_picture(asm)
              asm.move(:s0, :a0)
              asm.move(:s1, :a3)
              asm.lhu(:t6, WIDTH, :t4)
              asm.lhu(:v1, HEIGHT, :t4)
              asm.lhu(:a3, BAND_ROWS, :t4)
              asm.lhu(:t7, PIECES, :t4)
              asm.bgez(:a1, "rt_column_slice_from_nought")
              asm.move(:a1, :zero)
              asm.label("rt_column_slice_from_nought")
              asm.slt(:t0, :a1, :t6)
              asm.bne(:t0, :zero, "rt_column_slice_held")
              asm.addiu(:a1, :t6, -1)
              asm.label("rt_column_slice_held")
              asm.andi(:t8, :a1, ColumnShapes::PIECE_TEXELS - 1)
              asm.srl(:t0, :a1, ColumnShapes::PIECE_SHIFT)
              asm.sll(:t0, :t0, 3) # ENTRY_BYTES a piece
              asm.addu(:s2, :t4, :t0)
              asm.addiu(:s2, :s2, ENTRIES)
              asm.sll(:t9, :t7, 3)
            end

            # s6, s7: the column's left edge and the column past its right, held to the area drawing
            # is held to. The width is added only to an x left of the area's right, and is at most
            # 2^30 (Lowering::Paint#emit_draw_column_at), so the sum does not wrap.
            def emit_sides(asm, at)
              area = at.call(Paint::AREA)
              asm.lw(:t0, area + Paint::AREA_RIGHT_OFFSET_BYTES, :gp)
              asm.lw(:t3, area + Paint::AREA_LEFT_OFFSET_BYTES, :gp)
              asm.slt(:t1, :a2, :t0)
              asm.beq(:t1, :zero, "rt_column_done")
              asm.addu(:s7, :a2, :t5)
              asm.slt(:t1, :t3, :s7)
              asm.beq(:t1, :zero, "rt_column_done")
              asm.move(:s6, :a2)
              asm.slt(:t1, :s6, :t3)
              asm.beq(:t1, :zero, "rt_column_left_held")
              asm.move(:s6, :t3)
              asm.label("rt_column_left_held")
              asm.slt(:t1, :t0, :s7)
              asm.beq(:t1, :zero, "rt_column_right_held")
              asm.move(:s7, :t0)
              asm.label("rt_column_right_held")
              asm.slt(:t1, :s6, :s7)
              asm.beq(:t1, :zero, "rt_column_done")
            end

            # s3, s4: the rows of the column, counted from its top, that the area shows. A top above
            # the screen and a height are of different signs, so their sum cannot wrap, and from a
            # top on the screen nothing is added to the height at all.
            def emit_rows(asm, at)
              area = at.call(Paint::AREA)
              asm.lw(:t0, area + Paint::AREA_BOTTOM_OFFSET_BYTES, :gp)
              asm.lw(:t3, area + Paint::AREA_TOP_OFFSET_BYTES, :gp)
              asm.slt(:t1, :s1, :t0)
              asm.beq(:t1, :zero, "rt_column_done")
              asm.bltz(:s1, "rt_column_from_above")
              # From a top on the screen: the last row is the column's, or the area's.
              asm.subu(:s4, :t0, :s1)
              asm.slt(:t1, :s0, :s4)
              asm.beq(:t1, :zero, "rt_column_end_held")
              asm.move(:s4, :s0)
              asm.label("rt_column_end_held")
              asm.subu(:s3, :t3, :s1)
              asm.bgez(:s3, "rt_column_rows")
              asm.move(:s3, :zero)
              asm.b("rt_column_rows")
              asm.label("rt_column_from_above")
              asm.addu(:t2, :s1, :s0)
              asm.slt(:t1, :t3, :t2)
              asm.beq(:t1, :zero, "rt_column_done")
              asm.move(:s4, :s0)
              asm.slt(:t1, :t2, :t0)
              asm.bne(:t1, :zero, "rt_column_above_end_held")
              asm.subu(:s4, :t0, :s1)
              asm.label("rt_column_above_end_held")
              asm.subu(:s3, :t3, :s1)
              asm.label("rt_column_rows")
              asm.slt(:t1, :s3, :s4)
              asm.beq(:t1, :zero, "rt_column_done")
            end

            # The drawing area's two words for the rows of the area on the page drawn into, the
            # whole of video RAM across; s1 moved on to that page; and s5, how far down the picture
            # a row of the column steps (ColumnShapes::Column#step).
            def emit_area_words(asm, at)
              h = Console::PS1Hardware
              area = at.call(Paint::AREA)
              asm.lw(:t2, at.call(Paint::PAGE_Y), :gp)
              asm.lw(:t3, area + Paint::AREA_TOP_OFFSET_BYTES, :gp)
              asm.lw(:t4, area + Paint::AREA_BOTTOM_OFFSET_BYTES, :gp)
              asm.addu(:s1, :s1, :t2)
              asm.bne(:s3, :zero, "rt_column_area_needed")
              asm.bne(:s4, :s0, "rt_column_area_needed")
              asm.sw(:zero, AREA_TOP_WORD, :sp)
              asm.b("rt_column_area_placed")
              asm.label("rt_column_area_needed")
              asm.addu(:t3, :t3, :t2)
              asm.sll(:t3, :t3, 10)
              asm.lui(:t1, h::GP0_DRAWING_AREA_TOP_LEFT >> 16)
              asm.or(:t3, :t3, :t1)
              asm.sw(:t3, AREA_TOP_WORD, :sp)
              asm.addu(:t4, :t4, :t2)
              asm.addiu(:t4, :t4, -1)
              asm.sll(:t4, :t4, 10)
              asm.lui(:t1, h::GP0_DRAWING_AREA_BOTTOM_RIGHT >> 16)
              asm.or(:t4, :t4, :t1)
              asm.ori(:t4, :t4, h::VRAM_WIDTH - 1)
              asm.sw(:t4, AREA_BOTTOM_WORD, :sp)
              asm.label("rt_column_area_placed")
              asm.sll(:t0, :v1, ColumnShapes::STEP_BITS)
              asm.divu(:t0, :s0)
              asm.mflo(:s5)
            end

            # ColumnShapes::Column#band_quads, for each band from the picture's first row.
            def emit_bands(asm)
              asm.move(:a1, :zero)
              asm.label("rt_column_band")
              # a2 = the band's rows: a band's, or what is left of the picture.
              asm.subu(:a2, :v1, :a1)
              asm.slt(:t1, :a3, :a2)
              asm.beq(:t1, :zero, "rt_column_band_rows")
              asm.move(:a2, :a3)
              asm.label("rt_column_band_rows")
              # The column's first row in the band, and the row past its last.
              asm.jal("rt_column_first_row") { asm.move(:a0, :a1) }
              asm.sw(:v0, BAND_FIRST_ROW, :sp)
              asm.addu(:a0, :a1, :a2)
              asm.beq(:a0, :v1, "rt_column_last_band") { asm.move(:v0, :s0) }
              asm.jal("rt_column_first_row")
              asm.label("rt_column_last_band")
              asm.sw(:v0, BAND_END_ROW, :sp)
              # t0, t1: the band's rows that show.
              asm.lw(:t2, BAND_FIRST_ROW, :sp)
              asm.move(:t0, :s3)
              asm.slt(:t3, :t0, :t2)
              asm.beq(:t3, :zero, "rt_column_from_held")
              asm.move(:t0, :t2)
              asm.label("rt_column_from_held")
              asm.move(:t1, :s4)
              asm.slt(:t3, :v0, :t1)
              asm.beq(:t3, :zero, "rt_column_to_held")
              asm.move(:t1, :v0)
              asm.label("rt_column_to_held")
              asm.slt(:t3, :t0, :t1)
              asm.beq(:t3, :zero, "rt_column_band_next")
              # A band short enough for the chip is one shape from its first row to its last.
              asm.subu(:t3, :v0, :t2)
              asm.sltiu(:t3, :t3, ColumnShapes::CHIP_ROWS + 1)
              asm.beq(:t3, :zero, "rt_column_tall")
              emit_whole_band(asm)
              emit_tall(asm)
              asm.label("rt_column_band_next")
              asm.addu(:a1, :a1, :a3)
              asm.slt(:t1, :a1, :v1)
              asm.bne(:t1, :zero, "rt_column_band") { asm.addu(:s2, :s2, :t9) }
            end

            # ColumnShapes::Column#whole_band: t2 = the band's first row of the column, v0 = the row
            # past it; t6, t7 = the texture rows its top and bottom corners name, t0 = the picture
            # row past the band, which its texture's rows are counted back from.
            def emit_whole_band(asm)
              asm.move(:t4, :t2)
              asm.move(:t5, :v0)
              asm.addu(:t0, :a1, :a2)
              emit_picture_row(asm, :t4, :t6, "rt_column_band_top")
              asm.subu(:t6, :t0, :t6)
              # The last band ends where the picture does; any other where the column has got to.
              asm.beq(:t0, :v1, "rt_column_band_quad") { asm.move(:t7, :zero) }
              emit_picture_row(asm, :t5, :t7, "rt_column_band_past")
              asm.subu(:t7, :t0, :t7)
              asm.bltz(:t7, "rt_column_band_split")
              asm.label("rt_column_band_quad")
              asm.jal("rt_column_quad")
              asm.b("rt_column_band_next")

              # Past the rows the texture holds: the last screen row is a shape of its own.
              asm.label("rt_column_band_split")
              asm.addiu(:t5, :t5, -1)
              emit_picture_row(asm, :t5, :t7, "rt_column_band_last")
              asm.subu(:t7, :t0, :t7)
              asm.slt(:t3, :t4, :t5)
              asm.beq(:t3, :zero, "rt_column_band_last_shape")
              asm.jal("rt_column_quad")
              asm.label("rt_column_band_last_shape")
              asm.move(:t4, :t5)
              asm.addiu(:t5, :t5, 1)
              asm.jal("rt_column_quad") { asm.move(:t6, :t7) }
              asm.b("rt_column_band_next")
            end

            # A band too tall for one shape: t0, t1 = its rows that show. From the first picture row
            # among them to the last is one shape where that fits the chip, and each picture row a
            # shape of its own where it does not, which is only where a picture row is many rows
            # tall.
            def emit_tall(asm)
              asm.label("rt_column_tall")
              asm.sw(:t0, SHOWN_FIRST_OF_BAND, :sp)
              asm.sw(:t1, SHOWN_END_OF_BAND, :sp)
              asm.addu(:t4, :a1, :a2)
              asm.sw(:t4, BAND_END_V, :sp)
              # The picture row of the first row shown, and the one past that of the last.
              emit_picture_row(asm, :t0, :t4, "rt_column_first_picture_row")
              asm.sw(:t4, PICTURE_ROW, :sp)
              asm.addiu(:t1, :t1, -1)
              emit_picture_row(asm, :t1, :t4, "rt_column_end_picture_row")
              asm.addiu(:t4, :t4, 1)
              asm.sw(:t4, PICTURE_END_ROW, :sp)
              asm.lw(:a0, PICTURE_ROW, :sp)
              asm.jal("rt_column_first_row")
              asm.sw(:v0, WINDOW_FIRST_ROW, :sp)
              asm.lw(:a0, PICTURE_END_ROW, :sp)
              asm.jal("rt_column_first_row")
              asm.lw(:t2, BAND_END_ROW, :sp)
              asm.lw(:t4, WINDOW_FIRST_ROW, :sp)
              asm.slt(:t3, :t2, :v0)
              asm.beq(:t3, :zero, "rt_column_window_end")
              asm.move(:v0, :t2)
              asm.label("rt_column_window_end")
              asm.move(:t5, :v0)
              asm.subu(:t3, :t5, :t4)
              asm.sltiu(:t3, :t3, ColumnShapes::CHIP_ROWS + 1)
              asm.beq(:t3, :zero, "rt_column_rows_apart")
              asm.lw(:t0, BAND_END_V, :sp)
              asm.lw(:t6, PICTURE_ROW, :sp)
              asm.lw(:t7, PICTURE_END_ROW, :sp)
              asm.subu(:t6, :t0, :t6)
              asm.subu(:t7, :t0, :t7)
              asm.jal("rt_column_quad")
              asm.b("rt_column_band_next")
              emit_rows_apart(asm)
            end

            # ColumnShapes::Column#rows_apart: each picture row on the screen as a shape of one row
            # of the texture, from the first row rounding to it to the next one's first.
            def emit_rows_apart(asm)
              asm.label("rt_column_rows_apart")
              asm.lw(:t0, SHOWN_FIRST_OF_BAND, :sp)
              asm.lw(:t1, SHOWN_END_OF_BAND, :sp)
              emit_picture_row(asm, :t0, :t4, "rt_column_first_rounded_row", rounding: ColumnShapes::ROUNDING)
              asm.sw(:t4, PICTURE_ROW, :sp)
              asm.addiu(:t1, :t1, -1)
              emit_picture_row(asm, :t1, :t4, "rt_column_end_rounded_row", rounding: ColumnShapes::ROUNDING)
              asm.addiu(:t4, :t4, 1)
              asm.sw(:t4, PICTURE_END_ROW, :sp)

              asm.label("rt_column_next_row")
              asm.lw(:a0, PICTURE_ROW, :sp)
              asm.jal("rt_column_rounding_row")
              asm.lw(:t4, SHOWN_FIRST_OF_BAND, :sp)
              asm.slt(:t3, :t4, :v0)
              asm.beq(:t3, :zero, "rt_column_row_top")
              asm.move(:t4, :v0)
              asm.label("rt_column_row_top")
              # The last picture row runs to the last row shown; any other to the next one's first.
              asm.lw(:a0, PICTURE_ROW, :sp)
              asm.lw(:t0, PICTURE_END_ROW, :sp)
              asm.addiu(:a0, :a0, 1)
              asm.lw(:t5, SHOWN_END_OF_BAND, :sp)
              asm.beq(:a0, :t0, "rt_column_row_bottom")
              asm.sw(:t4, WINDOW_FIRST_ROW, :sp)
              asm.jal("rt_column_rounding_row")
              asm.lw(:t4, WINDOW_FIRST_ROW, :sp)
              asm.lw(:t5, SHOWN_END_OF_BAND, :sp)
              asm.slt(:t3, :v0, :t5)
              asm.beq(:t3, :zero, "rt_column_row_bottom")
              asm.move(:t5, :v0)
              asm.label("rt_column_row_bottom")
              asm.slt(:t3, :t4, :t5)
              asm.beq(:t3, :zero, "rt_column_row_next")
              asm.lw(:t6, BAND_END_V, :sp)
              asm.lw(:t0, PICTURE_ROW, :sp)
              asm.subu(:t6, :t6, :t0)
              asm.jal("rt_column_quad") { asm.move(:t7, :t6) }
              asm.label("rt_column_row_next")
              asm.lw(:t0, PICTURE_ROW, :sp)
              asm.lw(:t1, PICTURE_END_ROW, :sp)
              asm.addiu(:t0, :t0, 1)
              asm.bne(:t0, :t1, "rt_column_next_row") { asm.sw(:t0, PICTURE_ROW, :sp) }
              asm.b("rt_column_band_next")
            end

            # +into+ = the picture row row +row+ of the column shows, the picture's last at most
            # (ColumnShapes::Column#source, and #rounded_source when given +rounding+). Changes t3,
            # hi and lo.
            def emit_picture_row(asm, row, into, tag, rounding: 0)
              asm.multu(row, :s5)
              asm.mflo(into)
              asm.addiu(into, into, rounding) unless rounding.zero?
              asm.srl(into, into, ColumnShapes::STEP_BITS)
              asm.slt(:t3, into, :v1)
              asm.bne(:t3, :zero, tag)
              asm.addiu(into, :v1, -1)
              asm.label(tag)
            end

            # rt_column_first_row: a0 = a picture row; v0 = the first row of the column showing it
            # or one below (ColumnShapes::Column#first_row_showing). rt_column_rounding_row: the
            # same for the rounded picture row (#first_row_rounding_to). Change t0, hi and lo.
            def emit_first_row_showing(asm)
              asm.label("rt_column_first_row")
              asm.beq(:a0, :zero, "rt_column_first_row_done") { asm.move(:v0, :zero) }
              asm.beq(:s5, :zero, "rt_column_first_row_done") { asm.move(:v0, :s0) }
              asm.sll(:v0, :a0, ColumnShapes::STEP_BITS)
              asm.addu(:v0, :v0, :s5)
              asm.addiu(:v0, :v0, -1)
              asm.label("rt_column_divide_by_step")
              asm.divu(:v0, :s5)
              asm.mflo(:v0)
              asm.sltu(:t0, :s0, :v0)
              asm.beq(:t0, :zero, "rt_column_first_row_done")
              asm.move(:v0, :s0)
              asm.label("rt_column_first_row_done")
              asm.jr(:ra)

              asm.label("rt_column_rounding_row")
              asm.beq(:a0, :zero, "rt_column_first_row_done") { asm.move(:v0, :zero) }
              asm.beq(:s5, :zero, "rt_column_first_row_done") { asm.move(:v0, :s0) }
              asm.sll(:v0, :a0, ColumnShapes::STEP_BITS)
              asm.addu(:v0, :v0, :s5)
              asm.b("rt_column_divide_by_step") { asm.addiu(:v0, :v0, -(ColumnShapes::ROUNDING + 1)) }
            end

            # rt_column_quad: the node for one shape (ColumnShapes::Quad#corners): t4, t5 = its
            # first row of the column and the row past its last, t6, t7 = the texture rows its top
            # and bottom corners name. Changes t0 to t3 and a0.
            def emit_quad(asm)
              h = Console::PS1Hardware
              word = ->(index) { DrawList.word_offset_bytes(index) }
              asm.label("rt_column_quad")
              asm.sw(:ra, QUAD_RETURN, :sp)
              asm.lw(:a0, AREA_TOP_WORD, :sp)
              asm.beq(:a0, :zero, "rt_column_quad_bare")
              DrawList.emit_command(asm, QUAD_WORDS)
              asm.lw(:t0, AREA_BOTTOM_WORD, :sp)
              asm.sw(:t0, word.call(1), :t1)
              asm.lui(:t0, h::GP0_TEXTURED_QUAD_RAW >> 16)
              asm.sw(:t0, word.call(2), :t1)
              emit_area_back(asm, :t1)
              asm.b("rt_column_quad_corners")
              asm.label("rt_column_quad_bare")
              DrawList.emit_command(asm, BARE_QUAD_WORDS) { asm.lui(:a0, h::GP0_TEXTURED_QUAD_RAW >> 16) }
              asm.addiu(:t1, :t1, -DrawList.word_offset_bytes(AREA_WORDS_BEFORE))
              asm.label("rt_column_quad_corners")
              # The corners: top right, top left, bottom right, bottom left.
              asm.addu(:t0, :s1, :t4)
              asm.sll(:t0, :t0, 16)
              asm.or(:t2, :t0, :s7)
              asm.sw(:t2, word.call(3), :t1)
              asm.or(:t2, :t0, :s6)
              asm.sw(:t2, word.call(5), :t1)
              asm.addu(:t0, :s1, :t5)
              asm.sll(:t0, :t0, 16)
              asm.or(:t2, :t0, :s7)
              asm.sw(:t2, word.call(7), :t1)
              asm.or(:t2, :t0, :s6)
              asm.sw(:t2, word.call(9), :t1)
              # Their places in the texture: the column in the piece, and the row. The first names
              # the colour table besides, the second the texture page; the chip reads no more of the
              # rest.
              asm.lw(:t0, ENTRY_CORNER, :s2)
              asm.lw(:t3, ENTRY_PAGE, :s2)
              asm.addu(:t0, :t0, :t8)
              asm.sll(:t2, :t6, 8)
              asm.addu(:t2, :t0, :t2)
              asm.sw(:t2, word.call(4), :t1)
              asm.andi(:a0, :t2, 0xFFFF)
              asm.or(:a0, :a0, :t3)
              asm.sw(:a0, word.call(6), :t1)
              asm.sll(:t2, :t7, 8)
              asm.addu(:t2, :t0, :t2)
              asm.sw(:t2, word.call(8), :t1)
              asm.sw(:t2, word.call(10), :t1)
              asm.lw(:ra, QUAD_RETURN, :sp)
              asm.jr(:ra)
            end
          end
        end
      end
    end
  end
end
