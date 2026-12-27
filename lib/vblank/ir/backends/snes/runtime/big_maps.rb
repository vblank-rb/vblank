# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # A background whose map is bigger than the console's grid, or whose maps differ in size.
          #
          # The picture chip holds a map of at most 64×64 cells, and it goes round: past its right
          # edge it shows its left again. So the map stays in the cartridge (or, for one the game
          # changes, in work RAM) and only the cells round the view are copied into video memory,
          # the habit of the console's own games: a layer has a map of 64×32 cells used as a ring,
          # and as the view crosses a cell, the one column or row that comes into view is written
          # into it in the blank (fullsnes, "SNES PPU Video Memory", VMAIN's address increment step,
          # and "SNES PPU BG Map"). A row is 33 cells side by side, sent from the map's own bytes. A
          # column is 29 cells one under another, sent with the video memory address moving on 32
          # words after each cell, which is a whole row of the map. The pass puts a column in a
          # short strip for the blank: a map the game changes no cell of is kept in the cartridge a
          # second time, column after column, so the copying engine does it; a changed map's column
          # the processor gathers from work RAM, a row at a time.
          #
          # ### Where it goes
          #
          # A layer's 4K words of video memory hold two such maps, at its start and 2K words on. A
          # view that moved a few cells is brought in by strips into the one shown, into cells the
          # picture does not show yet. A view that jumped, a new map and a background just put up
          # are drawn whole: the pass builds the two screens of cells in work RAM, the blank sends
          # them to the other map in one 4K copy, and the layer is pointed at it in the same blank
          # as its scroll, so no frame shows half of the new view.
          #
          # ### What the pass does, and what the blank does
          #
          # At the end of a pass (rt_stream_prepare) the runtime works out the cell the view's left
          # top corner is in, compares it with the one last drawn, and plans the blank's work: it
          # puts the columns coming into view in their strips, or builds the whole view. In the
          # blank (rt_stream_upload) rows go straight from the map's bytes to video memory, columns
          # from their strips and a whole view from work RAM.
          #
          # A cell outside the map is nought, the empty cell, so past the map's edges the layers
          # behind show.
          #
          #   rt_stream_up(layer, record, flags)   put the map of +record+ on +layer+: flags bit 0
          #                                        moves the view to the corner, bit 1 draws it again
          #   rt_stream_set_cell(layer, column, row, word, record)
          #                                        a cell changed in the kept copy, and on screen
          #                                        where the view holds it
          #
          # The records are in the table "stream maps", sixteen bytes a record: columns, rows, where
          # the map's table of rows is (its address, three bytes), the size of its cells as a power
          # of two, and where its table of columns is (nought for a map the game changes). A table
          # of rows holds, for each row, where the row's cells are (three bytes) and how many rows
          # from it follow on in the same bank (one). A table of columns holds where each column's
          # cells are (three bytes, and one unused).
          module BigMaps
            # The layers a big map can be on: BG1 and BG2. The third layer's map is one screen of
            # 32×32 cells, with no room for the columns a scrolled view shows.
            LAYERS = 2

            # A layer's state, STATE_BYTES of it, layer 0's and then layer 1's.
            ON = 0            # the record's number and one, or nought for no big map
            SHIFT = 2         # a cell is 1 << SHIFT pixels
            WIDTH = 4         # the cells across the screen, the one partly off it included
            HEIGHT = 6        # ...and down it
            COLUMNS = 8       # the map's size in cells
            ROWS = 10
            TABLE = 12        # its table of rows: three bytes, and one unused
            COLUMN = 16       # the cell at the view's left top, this pass
            ROW = 18
            DRAWN_COLUMN = 20 # ...and the one video memory holds the view from
            DRAWN_ROW = 22
            VALID = 24        # whether video memory holds the view
            SECOND = 26       # the map in use: 0, or SECOND_MAP
            PLAN = 28         # what the blank has to do: PLAN_NONE, PLAN_STRIPS or PLAN_WHOLE
            FIRST_COLUMN = 30 # the columns a strip plan brings in, and how many
            MORE_COLUMNS = 32
            FIRST_ROW = 34
            MORE_ROWS = 36
            COLUMN_TABLE = 38 # its table of columns, three bytes: nought for a map with none
            VIEW_AT = 42      # where the layer's view is along the views
            STATE_BYTES = 44

            PLAN_NONE = 0
            PLAN_STRIPS = 1
            PLAN_WHOLE = 2

            # The second map of a layer's two, in words from the first.
            SECOND_MAP = 0x800

            # The most columns and rows brought in as strips in one pass; a view that moved further
            # is drawn whole. A ring of 32 rows has three rows off a 29-row screen, so no more rows
            # fit beside those shown.
            MOST_STRIP_COLUMNS = 8
            MOST_STRIP_ROWS = 3

            # A strip of the screen's height fits 64 bytes, and each layer has MOST_STRIP_COLUMNS.
            COLUMN_BYTES = 64
            LAYER_COLUMN_BYTES = MOST_STRIP_COLUMNS * COLUMN_BYTES

            # How far off the map's first cell a view is followed. Further, it is held here, and
            # shows nothing either way: a map is MOST_CELLS_EACH_WAY at most.
            CELL_LEAST = -512
            CELL_MOST = 20_000
            MOST_CELLS_EACH_WAY = BigMapRules::MOST_CELLS_EACH_WAY

            # The flags of rt_stream_up.
            TO_CORNER = 1
            REDRAW = 2

            # VMAIN moving the address on 32 words after each word's high byte: one cell down.
            VMAIN_DOWN = 0x81

            STATES = "the big maps"
            SCROLL_HIGH = "the big maps' scroll high halves" # each layer's x and y, 4 bytes
            STRIPS = "the big maps' columns"
            VIEWS = "the big maps' views" # each layer's two screens of cells, as video memory holds them
            SCREEN_BYTES = 0x800
            VIEW_BYTES = SCREEN_BYTES * 2

            TABLE_LABEL = "stream maps"
            RECORD_BYTES = 16
            START_LABEL = "stream copies" # copies the maps the game changes, at power-on

            SCRATCH_BYTES = 36

            module_function

            def reserve(memory, third_layer:)
              memory.reserve(STATES, LAYERS * STATE_BYTES)
              memory.reserve(SCROLL_HIGH, (third_layer ? 3 : LAYERS) * 4)
              memory.reserve_far(STRIPS, LAYERS * LAYER_COLUMN_BYTES)
              memory.reserve_far(VIEWS, LAYERS * VIEW_BYTES)
            end

            def scratch(memory) = memory.scratch(SCRATCH_BYTES)

            # The copy of +bytes+ of the cartridge at +label+ into work RAM from +dest+ (24 bits),
            # by the copying engine's channel 0 to the work RAM port, a byte in one slow cycle.
            def emit_copy(asm, label, bytes, dest)
              h = Console::SNESHardware
              offset = dest - Picture::WORK_RAM
              asm.lda(offset & 0xFFFF)
              asm.sta(asm.abs(h::WMADDL))
              asm.sep(0x20)
              asm.lda(offset >> 16)
              asm.sta(asm.abs(h::WMADDL + 2))
              asm.rep(0x20)
              Picture.emit_dma(asm, h::DMA_TO_ONE_PORT, h::WMDATA, asm.imm(label), asm.bank_of(label), bytes)
            end

            # The routines. +s+ is their scratch on the direct page and +work+ the picture's.
            def emit(asm, memory, s, work, map_placing)
              emit_prepare(asm, memory, s)
              emit_cell(asm, s)
              emit_gather(asm, memory, s)
              emit_upload(asm, memory, s, map_placing)
              emit_send_column(asm, memory, s)
              emit_send_row(asm, memory, s)
              emit_build_view(asm, memory, s)
              emit_put_up(asm, memory, s, map_placing)
              emit_set_cell(asm, memory, s, work, map_placing)
            end

            # rt_stream_prepare, JSR at the end of a pass: each layer's plan for the blank.
            def emit_prepare(asm, memory, s)
              asm.label("rt_stream_prepare")
              LAYERS.times { |layer| emit_prepare_layer(asm, memory, s, layer) }
              asm.rts
            end

            # Direct page: s and s + 2 a scroll's low and high halves, s + 4 its shift, s + 6 and
            # s + 8 how many cells the view moved across and down.
            def emit_prepare_layer(asm, memory, s, layer)
              state = ->(field) { asm.abs(memory[STATES] + (layer * STATE_BYTES) + field) }
              layers = memory[Picture::LAYERS] + (layer * Picture::LAYER_STATE_BYTES)
              high = memory[SCROLL_HIGH] + (layer * 4)
              at = ->(name) { "rt_stream_prepare_#{layer}_#{name}" }
              asm.lda(state.call(ON))
              asm.branch_long(:beq, at.call("done"))
              # A plan the blank never took: what it was to draw is not there.
              asm.lda(state.call(PLAN))
              asm.beq(at.call("planned"))
              asm.stz(state.call(VALID))
              asm.stz(state.call(PLAN))
              asm.label(at.call("planned"))
              [[Picture::LAYER_SCROLL_X, 0, COLUMN], [Picture::LAYER_SCROLL_Y, 2, ROW]].each do |scroll, half, field|
                asm.lda(asm.abs(layers + scroll))
                asm.sta(asm.direct(s))
                asm.lda(asm.abs(high + half))
                asm.sta(asm.direct(s + 2))
                asm.lda(state.call(SHIFT))
                asm.sta(asm.direct(s + 4))
                asm.jsr(asm.abs("rt_stream_cell"))
                asm.sta(state.call(field))
                emit_scroll_held(asm, s, state, field, asm.abs(layers + scroll), asm.abs(high + half), at.call("kept_#{half}"))
              end
              asm.lda(state.call(VALID))
              asm.branch_long(:beq, at.call("whole"))
              asm.lda(state.call(COLUMN))
              asm.sec
              asm.sbc(state.call(DRAWN_COLUMN))
              asm.sta(asm.direct(s + 6))
              asm.lda(state.call(ROW))
              asm.sec
              asm.sbc(state.call(DRAWN_ROW))
              asm.sta(asm.direct(s + 8))
              asm.ora(asm.direct(s + 6))
              asm.branch_long(:beq, at.call("done"))
              [[s + 6, MOST_STRIP_COLUMNS], [s + 8, MOST_STRIP_ROWS]].each do |moved, most|
                asm.lda(asm.direct(moved))
                asm.clc
                asm.adc(most)
                asm.cmp((most * 2) + 1)
                asm.branch_long(:bcs, at.call("whole"))
              end
              emit_strips_planned(asm, s, state, at)
              asm.lda(PLAN_STRIPS)
              asm.sta(state.call(PLAN))
              emit_drawn_noted(asm, state)
              asm.lda(state.call(MORE_COLUMNS))
              asm.branch_long(:beq, at.call("done"))
              asm.ldx(layer * STATE_BYTES)
              asm.jsr(asm.abs("rt_stream_gather_all"))
              asm.jump(at.call("done"))

              asm.label(at.call("whole"))
              emit_whole_planned(asm, state, layers)
              asm.ldx(layer * STATE_BYTES)
              asm.jsr(asm.abs("rt_stream_build_view"))
              asm.label(at.call("done"))
            end

            # A view held short of where the game has it (A = its cell, CELL_LEAST or CELL_MOST) has
            # the layer scrolled there too. The layer's two maps come round every 64 cells, so
            # scrolled where the game has it, the screen would show cells the view never drew. All
            # of them are off the map either way, so the held place shows the same nothing.
            def emit_scroll_held(asm, s, state, field, scroll, high, kept)
              asm.cmp(CELL_LEAST & 0xFFFF)
              asm.beq("#{kept}_held")
              asm.cmp(CELL_MOST)
              asm.bne(kept)
              asm.label("#{kept}_held")
              asm.ldy(state.call(SHIFT))
              asm.jsr(asm.abs("rt_stream_cell_pixels"))
              asm.lda(asm.direct(s))
              asm.sta(scroll)
              asm.lda(asm.direct(s + 2))
              asm.sta(high)
              asm.label(kept)
            end

            # The columns past the edge the view moved toward, and the rows.
            def emit_strips_planned(asm, s, state, at)
              [[s + 6, COLUMN, DRAWN_COLUMN, WIDTH, FIRST_COLUMN, MORE_COLUMNS, "columns"],
               [s + 8, ROW, DRAWN_ROW, HEIGHT, FIRST_ROW, MORE_ROWS, "rows"]].each do |moved, now, drawn, span, first, count, name|
                asm.stz(state.call(count))
                asm.lda(asm.direct(moved))
                asm.beq(at.call("#{name}_done"))
                asm.bmi(at.call("#{name}_back"))
                asm.sta(state.call(count))
                asm.lda(state.call(drawn))
                asm.clc
                asm.adc(state.call(span))
                asm.sta(state.call(first))
                asm.bra(at.call("#{name}_done"))
                asm.label(at.call("#{name}_back"))
                asm.eor(0xFFFF)
                asm.inc
                asm.sta(state.call(count))
                asm.lda(state.call(now))
                asm.sta(state.call(first))
                asm.label(at.call("#{name}_done"))
              end
            end

            # The whole view, drawn into the layer's other map, which the layer is pointed at in the
            # blank that sends its scroll (Picture's "Together").
            def emit_whole_planned(asm, state, layers)
              asm.lda(PLAN_WHOLE)
              asm.sta(state.call(PLAN))
              asm.sta(state.call(VALID)) # anything but nought
              emit_drawn_noted(asm, state)
              asm.lda(state.call(SECOND))
              asm.eor(SECOND_MAP)
              asm.sta(state.call(SECOND))
              asm.xba
              asm.and_a(0xFF) # SECOND_MAP's address bits, where BGnSC has them
              asm.ora(1) # a map 64 cells across and 32 down
              asm.sta(asm.abs(layers + Picture::LAYER_SC))
              asm.stz(asm.abs(layers + Picture::LAYER_BYTES)) # no map to copy whole
              asm.lda(1)
              asm.sta(asm.abs(layers + Picture::LAYER_PENDING))
            end

            # The view just planned is what video memory holds once the blank has done it.
            def emit_drawn_noted(asm, state)
              asm.lda(state.call(COLUMN))
              asm.sta(state.call(DRAWN_COLUMN))
              asm.lda(state.call(ROW))
              asm.sta(state.call(DRAWN_ROW))
            end

            # rt_stream_cell: A = the cell that the scroll at s, s + 2 (its low and high halves) is
            # in, cells being 1 << s + 4 pixels, held to CELL_LEAST and CELL_MOST.
            def emit_cell(asm, s)
              # A scroll of less than 65,536 pixels past the map's left or top, which is nearly
              # every one: its low half moved down the cell's size, and no more than 8,191, short of
              # CELL_MOST.
              asm.label("rt_stream_cell")
              asm.lda(asm.direct(s + 2))
              asm.bne("rt_stream_cell_far")
              asm.lda(asm.direct(s))
              asm.lsr
              asm.lsr
              asm.lsr
              asm.ldy(asm.direct(s + 4))
              asm.cpy(3)
              asm.beq("rt_stream_cell_found")
              asm.lsr # a cell of 16 pixels
              asm.label("rt_stream_cell_found")
              asm.rts
              asm.label("rt_stream_cell_far")
              asm.lda(asm.direct(s + 2))
              asm.cmp(0x8000) # the carry is the sign, which ROR brings in at the top
              asm.ror(asm.direct(s + 2))
              asm.ror(asm.direct(s))
              asm.dec(asm.direct(s + 4))
              asm.bne("rt_stream_cell_far")
              asm.lda(asm.direct(s + 2))
              asm.beq("rt_stream_cell_past_nought")
              asm.cmp(0xFFFF)
              asm.beq("rt_stream_cell_before_nought")
              asm.lda(asm.direct(s + 2))
              asm.bmi("rt_stream_cell_least")
              asm.label("rt_stream_cell_most")
              asm.lda(CELL_MOST)
              asm.rts
              asm.label("rt_stream_cell_past_nought")
              asm.lda(asm.direct(s))
              asm.cmp(CELL_MOST)
              asm.bcs("rt_stream_cell_most")
              asm.rts
              asm.label("rt_stream_cell_before_nought")
              asm.lda(asm.direct(s))
              asm.cmp(CELL_LEAST & 0xFFFF)
              asm.bcc("rt_stream_cell_least")
              asm.rts
              asm.label("rt_stream_cell_least")
              asm.lda(CELL_LEAST & 0xFFFF)
              asm.rts

              # rt_stream_cell_pixels: the pixel the cell A starts at, cells being 1 << Y pixels,
              # its low half at s and its high half at s + 2.
              asm.label("rt_stream_cell_pixels")
              asm.sta(asm.direct(s))
              asm.stz(asm.direct(s + 2))
              asm.cmp(0x8000)
              asm.bcc("rt_stream_cell_pixels_doubled")
              asm.dec(asm.direct(s + 2))
              asm.label("rt_stream_cell_pixels_doubled")
              asm.asl(asm.direct(s))
              asm.rol(asm.direct(s + 2))
              asm.dey
              asm.bne("rt_stream_cell_pixels_doubled")
              asm.rts
            end

            # rt_stream_gather_all (X = the layer's state along): each column of the plan gathered
            # into its strip. rt_stream_gather_column (X kept): the column of the map at s + 14,
            # from the view's row down, into the strip s + 16 bytes along the strips, a run of rows
            # in one bank at a time.
            #
            # Direct page: s the table of rows (3 bytes and one), s + 4 where a row's cells are (3
            # bytes) and how many rows follow on there, s + 8 the bytes from a row to the next,
            # s + 10 where the strip ends, s + 12 where this run of rows began in it, s + 14 the
            # column, s + 16 the strip, s + 18 the row of the map, s + 20 the map's rows, s + 22 the
            # columns left, s + 24 where this run ends.
            def emit_gather(asm, memory, s)
              state = ->(field) { asm.abs_x(memory[STATES] + field) }
              strips = memory[STRIPS]
              asm.label("rt_stream_gather_all")
              asm.lda(state.call(FIRST_COLUMN))
              asm.sta(asm.direct(s + 14))
              asm.lda(state.call(MORE_COLUMNS))
              asm.sta(asm.direct(s + 22))
              asm.txa
              asm.beq("rt_stream_gather_strip") # layer 0's strips first, then layer 1's
              asm.lda(LAYER_COLUMN_BYTES)
              asm.label("rt_stream_gather_strip")
              asm.sta(asm.direct(s + 16))
              asm.label("rt_stream_gather_next")
              asm.jsr(asm.abs("rt_stream_gather_column"))
              asm.inc(asm.direct(s + 14))
              asm.lda(asm.direct(s + 16))
              asm.clc
              asm.adc(COLUMN_BYTES)
              asm.sta(asm.direct(s + 16))
              asm.dec(asm.direct(s + 22))
              asm.bne("rt_stream_gather_next")
              asm.rts

              asm.label("rt_stream_gather_column")
              asm.phx
              asm.lda(state.call(COLUMNS))
              asm.asl
              asm.sta(asm.direct(s + 8))
              asm.lda(state.call(TABLE))
              asm.sta(asm.direct(s))
              asm.lda(state.call(TABLE + 2))
              asm.sta(asm.direct(s + 2))
              asm.lda(state.call(ROW))
              asm.sta(asm.direct(s + 18))
              asm.lda(state.call(ROWS))
              asm.sta(asm.direct(s + 20))
              asm.lda(state.call(HEIGHT))
              asm.asl
              asm.clc
              asm.adc(asm.direct(s + 16))
              asm.sta(asm.direct(s + 10))
              asm.lda(asm.direct(s + 14))
              asm.cmp(state.call(COLUMNS)) # a column left of the map is large read with no sign
              asm.branch_long(:bcs, "rt_stream_gather_clear")
              asm.lda(state.call(COLUMN_TABLE + 2))
              asm.and_a(0xFF)
              asm.branch_long(:bne, "rt_stream_gather_cartridge")
              asm.ldx(asm.direct(s + 16))

              asm.label("rt_stream_gather_row")
              asm.cpx(asm.direct(s + 10))
              asm.branch_long(:bcs, "rt_stream_gather_done")
              asm.lda(asm.direct(s + 18))
              asm.cmp(asm.direct(s + 20))
              asm.bcc("rt_stream_gather_run")
              asm.lda(0) # a row outside the map
              asm.sta(asm.long_x(strips))
              asm.inx
              asm.inx
              asm.inc(asm.direct(s + 18))
              asm.jump("rt_stream_gather_row")

              asm.label("rt_stream_gather_run")
              asm.asl
              asm.asl
              asm.tay
              asm.lda(asm.ind_long_y(s))
              asm.sta(asm.direct(s + 4))
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(s))
              asm.sta(asm.direct(s + 6)) # the bank, and above it the rows that follow on
              asm.xba
              asm.and_a(0xFF)
              asm.asl
              asm.sta(asm.direct(s + 24))
              asm.txa
              asm.clc
              asm.adc(asm.direct(s + 24))
              asm.cmp(asm.direct(s + 10))
              asm.bcc("rt_stream_gather_end")
              asm.lda(asm.direct(s + 10))
              asm.label("rt_stream_gather_end")
              asm.sta(asm.direct(s + 24))
              asm.stx(asm.direct(s + 12))
              asm.lda(asm.direct(s + 14))
              asm.asl
              asm.tay
              asm.clc
              asm.label("rt_stream_gather_cell")
              asm.lda(asm.ind_long_y(s + 4))
              asm.sta(asm.long_x(strips))
              asm.inx
              asm.inx
              asm.tya
              asm.adc(asm.direct(s + 8))
              asm.tay
              asm.cpx(asm.direct(s + 24))
              asm.bcc("rt_stream_gather_cell") # the carry is clear for the next sum
              asm.txa
              asm.sec
              asm.sbc(asm.direct(s + 12))
              asm.lsr
              asm.clc
              asm.adc(asm.direct(s + 18))
              asm.sta(asm.direct(s + 18))
              asm.jump("rt_stream_gather_row")

              asm.label("rt_stream_gather_done")
              asm.plx
              asm.rts

              asm.label("rt_stream_gather_clear")
              asm.ldx(asm.direct(s + 16))
              asm.label("rt_stream_gather_clear_cell")
              asm.lda(0)
              asm.sta(asm.long_x(strips))
              asm.inx
              asm.inx
              asm.cpx(asm.direct(s + 10))
              asm.bcc("rt_stream_gather_clear_cell")
              asm.plx
              asm.rts
              emit_gather_cartridge(asm, memory, s)
            end

            # A column of a map the game does not change, copied from the cartridge, where its cells
            # are one after another, to its strip: the copying engine's channel 0 sends it to the
            # work RAM port, a byte in one slow cycle, where the loop above takes some thirty a
            # cell. The strip's cells above and below the map are nought.
            #
            # Direct page besides #emit_gather's: s + 4 where the column is (3 bytes and one),
            # s + 12 the map's first row in view, s + 18 the row past its last, s + 24 the strip's
            # cells above the map, as bytes.
            def emit_gather_cartridge(asm, memory, s)
              h = Console::SNESHardware
              state = ->(field) { asm.abs_x(memory[STATES] + field) }
              strips = memory[STRIPS]
              offset = strips - Picture::WORK_RAM
              asm.label("rt_stream_gather_cartridge")
              # The rows of the map the view covers, from s + 12 to s + 18: none where it is off the
              # map above or below.
              asm.lda(state.call(ROW))
              asm.bpl("rt_stream_gather_from")
              asm.lda(0)
              asm.label("rt_stream_gather_from")
              asm.sta(asm.direct(s + 12))
              asm.lda(state.call(ROW))
              asm.clc
              asm.adc(state.call(HEIGHT))
              asm.branch_long(:bmi, "rt_stream_gather_clear")
              asm.cmp(state.call(ROWS))
              asm.bcc("rt_stream_gather_to")
              asm.lda(state.call(ROWS))
              asm.label("rt_stream_gather_to")
              asm.sta(asm.direct(s + 18))
              asm.cmp(asm.direct(s + 12))
              asm.branch_long(:bcc, "rt_stream_gather_clear")
              asm.branch_long(:beq, "rt_stream_gather_clear")

              asm.lda(asm.direct(s + 12))
              asm.sec
              asm.sbc(state.call(ROW))
              asm.asl
              asm.sta(asm.direct(s + 24))
              asm.ldx(asm.direct(s + 16)) # the strip's cells above the map
              asm.clc
              asm.adc(asm.direct(s + 16))
              asm.sta(asm.direct(s + 4)) # where the map's cells go
              asm.label("rt_stream_gather_above")
              asm.cpx(asm.direct(s + 4))
              asm.beq("rt_stream_gather_copy")
              asm.lda(0)
              asm.sta(asm.long_x(strips))
              asm.inx
              asm.inx
              asm.bra("rt_stream_gather_above")

              asm.label("rt_stream_gather_copy")
              asm.lda(asm.direct(s + 4))
              asm.clc
              asm.adc(offset & 0xFFFF)
              asm.sta(asm.abs(h::WMADDL))
              asm.sep(0x20)
              asm.lda(offset >> 16)
              asm.sta(asm.abs(h::WMADDL + 2))
              asm.rep(0x20)
              asm.plx
              asm.phx # the state along, for the table of columns
              asm.lda(state.call(COLUMN_TABLE))
              asm.sta(asm.direct(s))
              asm.lda(state.call(COLUMN_TABLE + 2))
              asm.sta(asm.direct(s + 2))
              asm.lda(asm.direct(s + 14))
              asm.asl
              asm.asl
              asm.tay
              asm.lda(asm.ind_long_y(s))
              asm.sta(asm.direct(s + 4))
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(s))
              asm.sta(asm.direct(s + 6)) # the bank
              asm.lda(asm.direct(s + 18))
              asm.sec
              asm.sbc(asm.direct(s + 12))
              asm.asl
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.lda(asm.direct(s + 12))
              asm.asl
              asm.clc
              asm.adc(asm.direct(s + 4))
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.sep(0x20)
              asm.lda(asm.direct(s + 6))
              asm.sta(asm.abs(h::DMA_BASE + h::A1B))
              asm.lda(h::DMA_TO_ONE_PORT)
              asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
              asm.lda(h::WMDATA & 0xFF)
              asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)

              # The cells below the map, from the end of what was copied.
              asm.lda(asm.direct(s + 18))
              asm.sec
              asm.sbc(state.call(ROW))
              asm.asl
              asm.clc
              asm.adc(asm.direct(s + 16))
              asm.tax
              asm.label("rt_stream_gather_below")
              asm.cpx(asm.direct(s + 10))
              asm.bcs("rt_stream_gather_cartridge_done")
              asm.lda(0)
              asm.sta(asm.long_x(strips))
              asm.inx
              asm.inx
              asm.bra("rt_stream_gather_below")
              asm.label("rt_stream_gather_cartridge_done")
              asm.plx
              asm.rts
            end

            # rt_stream_upload, JSR in the blank: each layer's plan done.
            #
            # Direct page: s the table of rows (3 bytes and one), s + 8 the video memory address of
            # the layer's map in use, s + 10 the column or row of the map being sent, s + 12 how
            # many are left, s + 16 a column's strip.
            def emit_upload(asm, memory, s, map_placing)
              h = Console::SNESHardware
              state = ->(field) { asm.abs_x(memory[STATES] + field) }
              asm.label("rt_stream_upload")
              LAYERS.times do |layer|
                asm.ldx(layer * STATE_BYTES)
                placed = map_placing.seconds.key?(layer)
                asm.lda(placed ? asm.abs(Picture.next_map_place(memory, layer)) : Picture::LAYER_MAPS[layer])
                asm.sta(asm.direct(s + 8))
                asm.jsr(asm.abs("rt_stream_upload_layer"))
              end
              asm.rts

              asm.label("rt_stream_upload_layer")
              asm.lda(state.call(PLAN))
              asm.bne("rt_stream_upload_planned")
              asm.rts
              asm.label("rt_stream_upload_planned")
              asm.lda(state.call(SECOND))
              asm.clc
              asm.adc(asm.direct(s + 8))
              asm.sta(asm.direct(s + 8))
              asm.lda(state.call(TABLE))
              asm.sta(asm.direct(s))
              asm.lda(state.call(TABLE + 2))
              asm.sta(asm.direct(s + 2))
              asm.stz(asm.direct(s + 32))
              asm.lda(state.call(PLAN))
              asm.cmp(PLAN_WHOLE)
              asm.branch_long(:beq, "rt_stream_upload_whole_view")

              asm.lda(state.call(MORE_COLUMNS))
              asm.beq("rt_stream_upload_rows")
              asm.sta(asm.direct(s + 12))
              asm.lda(state.call(FIRST_COLUMN))
              asm.sta(asm.direct(s + 10))
              asm.txa
              asm.beq("rt_stream_upload_strip")
              asm.lda(LAYER_COLUMN_BYTES)
              asm.label("rt_stream_upload_strip")
              asm.sta(asm.direct(s + 16))
              asm.sep(0x20)
              asm.lda(VMAIN_DOWN)
              asm.sta(asm.abs(h::VMAIN))
              asm.rep(0x20)
              asm.label("rt_stream_upload_column")
              asm.jsr(asm.abs("rt_stream_send_column"))
              asm.inc(asm.direct(s + 10))
              asm.lda(asm.direct(s + 16))
              asm.clc
              asm.adc(COLUMN_BYTES)
              asm.sta(asm.direct(s + 16))
              asm.dec(asm.direct(s + 12))
              asm.bne("rt_stream_upload_column")
              asm.sep(0x20)
              asm.lda(h::VMAIN_WORD)
              asm.sta(asm.abs(h::VMAIN))
              asm.rep(0x20)

              asm.label("rt_stream_upload_rows")
              asm.lda(state.call(MORE_ROWS))
              asm.beq("rt_stream_upload_done")
              asm.sta(asm.direct(s + 12))
              asm.lda(state.call(FIRST_ROW))
              asm.sta(asm.direct(s + 10))
              asm.bra("rt_stream_upload_row")

              asm.label("rt_stream_upload_row")
              asm.jsr(asm.abs("rt_stream_send_row"))
              asm.inc(asm.direct(s + 10))
              asm.dec(asm.direct(s + 12))
              asm.bne("rt_stream_upload_row")
              asm.label("rt_stream_upload_done")
              asm.stz(state.call(PLAN))
              asm.rts

              emit_upload_view(asm, memory, s)
            end

            # The view built in work RAM sent to the layer's map in use: the rows the screen shows
            # of it, a screen of 32 cells across at a time, the two screens one after the other in
            # video memory. The map's other rows are never on screen before a strip writes them, and
            # leaving them out is what lets a whole view go in one blank with the sprite table and
            # the scroll. The rows are the ring's from the view's row on, so they go in two copies
            # where they come round from the ring's last row to its first.
            #
            # Direct page besides #emit_upload's: s + 10 the ring row the view starts at, s + 12 the
            # rows from it to the ring's end or the view's, s + 14 the rows left, from the ring's
            # top.
            def emit_upload_view(asm, memory, s)
              h = Console::SNESHardware
              state = ->(field) { asm.abs_x(memory[STATES] + field) }
              views = memory[VIEWS]
              asm.label("rt_stream_upload_whole_view")
              asm.lda(state.call(VIEW_AT))
              asm.sta(asm.direct(s + 30))
              asm.lda(state.call(ROW))
              asm.and_a(31)
              asm.sta(asm.direct(s + 10))
              asm.lda(32)
              asm.sec
              asm.sbc(asm.direct(s + 10))
              asm.cmp(state.call(HEIGHT))
              asm.bcc("rt_stream_upload_view_first")
              asm.lda(state.call(HEIGHT))
              asm.label("rt_stream_upload_view_first")
              asm.sta(asm.direct(s + 12))
              asm.lda(state.call(HEIGHT))
              asm.sec
              asm.sbc(asm.direct(s + 12))
              asm.sta(asm.direct(s + 14))
              2.times do |screen|
                asm.lda(state.call(HEIGHT))
                6.times { asm.asl } # 64 bytes a row
                asm.clc
                asm.adc(Blank::BYTES_A_LINE)
                asm.jsr(asm.abs("rt_blank_room"))
                asm.sep(0x20)
                asm.lda(views >> 16)
                asm.sta(asm.abs(h::DMA_BASE + h::A1B))
                asm.lda(h::DMA_TO_TWO_PORTS)
                asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
                asm.lda(h::VMDATAL & 0xFF)
                asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
                asm.rep(0x20)
                # The run from the view's row, then the one from the ring's top.
                emit_view_rows_sent(asm, s, views + (screen * SCREEN_BYTES), screen * (SCREEN_BYTES / 2), s + 12,
                                    from_row: s + 10)
                asm.lda(asm.direct(s + 14))
                asm.beq("rt_stream_upload_view_sent#{screen}")
                emit_view_rows_sent(asm, s, views + (screen * SCREEN_BYTES), screen * (SCREEN_BYTES / 2), s + 14)
                asm.label("rt_stream_upload_view_sent#{screen}")
              end
              asm.jump("rt_stream_upload_done")
            end

            # The rows at the direct page's +count+ of the screen of the view at +view+, copied to
            # the same rows of the screen +words+ past the map's start, from the ring row at
            # +from_row+, or from the ring's top.
            def emit_view_rows_sent(asm, s, view, words, count, from_row: nil)
              h = Console::SNESHardware
              # A row is 32 words of video memory and 64 bytes of the view.
              if from_row
                asm.lda(asm.direct(from_row))
                5.times { asm.asl }
                asm.clc
                asm.adc(asm.direct(s + 8))
              else
                asm.lda(asm.direct(s + 8))
              end
              asm.clc
              asm.adc(words)
              asm.sta(asm.abs(h::VMADDL))
              if from_row
                asm.lda(asm.direct(from_row))
                6.times { asm.asl }
                asm.clc
                asm.adc(asm.direct(s + 30))
              else
                asm.lda(asm.direct(s + 30))
              end
              asm.clc
              asm.adc(view & 0xFFFF)
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.lda(asm.direct(count))
              6.times { asm.asl }
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.sep(0x20)
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
            end

            # rt_stream_build_view (X = the layer's state along): every row of the view written into
            # its place in the layer's view in work RAM, as rt_stream_send_row writes it to video
            # memory.
            def emit_build_view(asm, memory, s)
              state = ->(field) { asm.abs_x(memory[STATES] + field) }
              asm.label("rt_stream_build_view")
              asm.lda(state.call(VIEW_AT))
              asm.sta(asm.direct(s + 30))
              asm.lda(state.call(TABLE))
              asm.sta(asm.direct(s))
              asm.lda(state.call(TABLE + 2))
              asm.sta(asm.direct(s + 2))
              asm.stz(asm.direct(s + 8))
              asm.lda(state.call(ROW))
              asm.sta(asm.direct(s + 10))
              asm.lda(state.call(HEIGHT))
              asm.sta(asm.direct(s + 12))
              asm.lda(1)
              asm.sta(asm.direct(s + 32))
              asm.label("rt_stream_build_row")
              asm.jsr(asm.abs("rt_stream_send_row"))
              asm.inc(asm.direct(s + 10))
              asm.dec(asm.direct(s + 12))
              asm.bne("rt_stream_build_row")
              asm.stz(asm.direct(s + 32))
              asm.rts
            end

            # rt_stream_send_column (X = the state along, kept): the strip at s + 16 written down
            # the map's column s + 10, from the ring row the view starts at, round to the top of the
            # ring. VMAIN moves the address a row down after each word.
            #
            # Direct page besides #emit_upload's: s + 18 the address of the column's top cell,
            # s + 20 the cells sent before the ring comes round, s + 22 the ring row they start at.
            def emit_send_column(asm, memory, s)
              h = Console::SNESHardware
              state = ->(field) { asm.abs_x(memory[STATES] + field) }
              strips = memory[STRIPS]
              asm.label("rt_stream_send_column")
              asm.lda(COLUMN_BYTES + Blank::BYTES_A_LINE)
              asm.jsr(asm.abs("rt_blank_room"))
              asm.lda(asm.direct(s + 10))
              asm.and_a(31)
              asm.clc
              asm.adc(asm.direct(s + 8))
              asm.sta(asm.direct(s + 18))
              asm.lda(asm.direct(s + 10))
              asm.and_a(32)
              asm.beq("rt_stream_send_column_first")
              asm.lda(asm.direct(s + 18))
              asm.clc
              asm.adc(1024) # the second screen across
              asm.sta(asm.direct(s + 18))
              asm.label("rt_stream_send_column_first")
              asm.lda(state.call(ROW))
              asm.and_a(31)
              asm.sta(asm.direct(s + 22))
              asm.lda(32)
              asm.sec
              asm.sbc(asm.direct(s + 22))
              asm.cmp(state.call(HEIGHT))
              asm.bcc("rt_stream_send_column_short")
              asm.lda(state.call(HEIGHT))
              asm.label("rt_stream_send_column_short")
              asm.sta(asm.direct(s + 20))
              asm.asl
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.lda(asm.direct(s + 22))
              5.times { asm.asl }
              asm.clc
              asm.adc(asm.direct(s + 18))
              asm.sta(asm.abs(h::VMADDL))
              asm.lda(asm.direct(s + 16))
              asm.clc
              asm.adc(strips & 0xFFFF)
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.sep(0x20)
              asm.lda(strips >> 16)
              asm.sta(asm.abs(h::DMA_BASE + h::A1B))
              asm.lda(h::DMA_TO_TWO_PORTS)
              asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
              asm.lda(h::VMDATAL & 0xFF)
              asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
              # The rest, from the top of the ring: the copying engine's source has moved on by what
              # it sent.
              asm.lda(state.call(HEIGHT))
              asm.sec
              asm.sbc(asm.direct(s + 20))
              asm.beq("rt_stream_send_column_done")
              asm.asl
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.lda(asm.direct(s + 18))
              asm.sta(asm.abs(h::VMADDL))
              asm.sep(0x20)
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
              asm.label("rt_stream_send_column_done")
              asm.rts
            end

            # rt_stream_send_row (X = the state along, kept): the cells of the map's row s + 10 that
            # the view's columns cover, written along the ring row they go on: blanks left of the
            # map, the map's own bytes, and blanks past its right edge.
            #
            # Direct page besides #emit_upload's: s + 4 where the cells sent are (3 bytes), s + 14
            # the ring column written next, s + 16 the cells of a run, s + 18 the address of the
            # ring row's first cell, s + 20 the copy's mode, s + 22 the first column of the map in
            # view, s + 24 the column past the view, s + 26 the column past the map's cells in view,
            # s + 28 the cells of a copy.
            def emit_send_row(asm, memory, s)
              emit_row_segments(asm, memory, s)
              emit_row_run(asm, memory, s)
            end

            def emit_row_segments(asm, memory, s)
              h = Console::SNESHardware
              state = ->(field) { asm.abs_x(memory[STATES] + field) }
              asm.label("rt_stream_send_row")
              asm.lda(asm.direct(s + 32))
              asm.bne("rt_stream_send_row_room") # into the view in work RAM, which waits for no blank
              asm.lda(state.call(WIDTH))
              asm.asl
              asm.clc
              asm.adc(2 * Blank::BYTES_A_LINE) # the few copies of a row take longer to set up than to send
              asm.jsr(asm.abs("rt_blank_room"))
              asm.label("rt_stream_send_row_room")
              asm.lda(asm.direct(s + 10))
              asm.and_a(31)
              5.times { asm.asl }
              asm.clc
              asm.adc(asm.direct(s + 8))
              asm.sta(asm.direct(s + 18))
              asm.lda(state.call(COLUMN))
              asm.and_a(63)
              asm.sta(asm.direct(s + 14))
              asm.lda(state.call(COLUMN))
              asm.clc
              asm.adc(state.call(WIDTH))
              asm.sta(asm.direct(s + 24))
              asm.lda(asm.direct(s + 10))
              asm.cmp(state.call(ROWS)) # a row above the map is large read with no sign
              asm.bcc("rt_stream_send_row_on_map")
              asm.lda(state.call(WIDTH))
              asm.sta(asm.direct(s + 16))
              asm.jsr(asm.abs("rt_stream_run_blank"))
              asm.rts

              asm.label("rt_stream_send_row_on_map")
              # The first column of the map in view: the view's, or the map's first, and no further
              # than the view's end.
              asm.lda(state.call(COLUMN))
              asm.bpl("rt_stream_send_row_from")
              asm.lda(0)
              asm.label("rt_stream_send_row_from")
              asm.sta(asm.direct(s + 22))
              asm.lda(asm.direct(s + 24))
              asm.sec
              asm.sbc(asm.direct(s + 22))
              asm.bpl("rt_stream_send_row_to")
              asm.lda(asm.direct(s + 24))
              asm.sta(asm.direct(s + 22))
              asm.label("rt_stream_send_row_to")
              # The column past the map's cells: the view's end, or the map's, and no less than the
              # first.
              asm.lda(asm.direct(s + 24))
              asm.bmi("rt_stream_send_row_end")
              asm.cmp(state.call(COLUMNS))
              asm.bcc("rt_stream_send_row_end")
              asm.lda(state.call(COLUMNS))
              asm.label("rt_stream_send_row_end")
              asm.sta(asm.direct(s + 26))
              asm.sec
              asm.sbc(asm.direct(s + 22))
              asm.bpl("rt_stream_send_row_left")
              asm.lda(asm.direct(s + 22))
              asm.sta(asm.direct(s + 26))
              asm.label("rt_stream_send_row_left")
              asm.lda(asm.direct(s + 22))
              asm.sec
              asm.sbc(state.call(COLUMN))
              asm.sta(asm.direct(s + 16))
              asm.jsr(asm.abs("rt_stream_run_blank"))
              asm.lda(asm.direct(s + 26))
              asm.sec
              asm.sbc(asm.direct(s + 22))
              asm.sta(asm.direct(s + 16))
              asm.beq("rt_stream_send_row_right")
              asm.lda(asm.direct(s + 10))
              asm.asl
              asm.asl
              asm.tay
              asm.lda(asm.ind_long_y(s))
              asm.sta(asm.direct(s + 4))
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(s))
              asm.sta(asm.direct(s + 6))
              asm.lda(asm.direct(s + 22))
              asm.asl
              asm.clc
              asm.adc(asm.direct(s + 4))
              asm.sta(asm.direct(s + 4))
              asm.lda(h::DMA_TO_TWO_PORTS)
              asm.sta(asm.direct(s + 20))
              asm.jsr(asm.abs("rt_stream_run"))
              asm.label("rt_stream_send_row_right")
              asm.lda(asm.direct(s + 24))
              asm.sec
              asm.sbc(asm.direct(s + 26))
              asm.sta(asm.direct(s + 16))
              asm.jsr(asm.abs("rt_stream_run_blank"))
              asm.rts
            end

            # rt_stream_run: s + 16 cells from s + 4 (in the mode s + 20) written from the ring
            # column s + 14 on, in two copies where they cross from one screen of 32 cells to the
            # other. rt_stream_run_blank: the same number of empty cells.
            def emit_row_run(asm, memory, s)
              h = Console::SNESHardware
              asm.label("rt_stream_run_blank")
              asm.lda(asm.imm("rt_zero"))
              asm.sta(asm.direct(s + 4))
              asm.sep(0x20)
              asm.lda(asm.bank_of("rt_zero"))
              asm.sta(asm.direct(s + 6))
              asm.rep(0x20)
              asm.lda(h::DMA_TO_TWO_PORTS | h::DMA_FIXED_SOURCE)
              asm.sta(asm.direct(s + 20))
              asm.label("rt_stream_run")
              asm.lda(asm.direct(s + 16))
              asm.beq("rt_stream_run_done")
              asm.label("rt_stream_run_copy")
              asm.lda(asm.direct(s + 14))
              asm.and_a(31)
              asm.eor(31)
              asm.inc # 32 less the column in its screen: the cells to the screen's end
              asm.cmp(asm.direct(s + 16))
              asm.bcc("rt_stream_run_cells")
              asm.lda(asm.direct(s + 16))
              asm.label("rt_stream_run_cells")
              asm.sta(asm.direct(s + 28))
              asm.lda(asm.direct(s + 14))
              asm.and_a(31)
              asm.clc
              asm.adc(asm.direct(s + 18))
              asm.tay
              asm.lda(asm.direct(s + 14))
              asm.and_a(32)
              asm.beq("rt_stream_run_screen")
              asm.tya
              asm.clc
              asm.adc(1024)
              asm.tay
              asm.label("rt_stream_run_screen")
              asm.lda(asm.direct(s + 32))
              asm.branch_long(:bne, "rt_stream_run_view")
              asm.sty(asm.abs(h::VMADDL))
              asm.lda(asm.direct(s + 28))
              asm.asl
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.lda(asm.direct(s + 4))
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.sep(0x20)
              asm.lda(asm.direct(s + 6))
              asm.sta(asm.abs(h::DMA_BASE + h::A1B))
              asm.lda(asm.direct(s + 20))
              asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
              asm.lda(h::VMDATAL & 0xFF)
              asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
              asm.label("rt_stream_run_copied")
              asm.lda(asm.direct(s + 20))
              asm.and_a(h::DMA_FIXED_SOURCE)
              asm.bne("rt_stream_run_on")
              asm.lda(asm.direct(s + 28))
              asm.asl
              asm.clc
              asm.adc(asm.direct(s + 4))
              asm.sta(asm.direct(s + 4))
              asm.label("rt_stream_run_on")
              asm.lda(asm.direct(s + 14))
              asm.clc
              asm.adc(asm.direct(s + 28))
              asm.and_a(63)
              asm.sta(asm.direct(s + 14))
              asm.lda(asm.direct(s + 16))
              asm.sec
              asm.sbc(asm.direct(s + 28))
              asm.sta(asm.direct(s + 16))
              asm.bne("rt_stream_run_copy")
              asm.label("rt_stream_run_done")
              asm.rts
              emit_row_run_into_view(asm, memory, s)
            end

            # The same copy into the layer's view in work RAM, Y the word of the view it starts at.
            # From the cartridge the copying engine sends it to the work RAM port; from a map kept
            # in work RAM it cannot (the engine does not copy work RAM to itself, fullsnes "SNES
            # DMA"), so the processor copies it.
            def emit_row_run_into_view(asm, memory, s)
              h = Console::SNESHardware
              views = memory[VIEWS]
              offset = views - Picture::WORK_RAM
              asm.label("rt_stream_run_view")
              asm.phx
              asm.tya
              asm.asl
              asm.clc
              asm.adc(asm.direct(s + 30))
              asm.tax
              asm.lda(asm.direct(s + 6))
              asm.and_a(0xFF)
              asm.cmp(0x7E)
              asm.beq("rt_stream_run_view_kept")
              asm.cmp(0x7F)
              asm.beq("rt_stream_run_view_kept")
              asm.txa
              asm.clc
              asm.adc(offset & 0xFFFF)
              asm.sta(asm.abs(h::WMADDL))
              asm.sep(0x20)
              asm.lda(offset >> 16)
              asm.sta(asm.abs(h::WMADDL + 2))
              asm.rep(0x20)
              asm.lda(asm.direct(s + 28))
              asm.asl
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.lda(asm.direct(s + 4))
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.sep(0x20)
              asm.lda(asm.direct(s + 6))
              asm.sta(asm.abs(h::DMA_BASE + h::A1B))
              asm.lda(asm.direct(s + 20))
              asm.and_a(h::DMA_FIXED_SOURCE) # one port: DMA_TO_ONE_PORT is nought
              asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
              asm.lda(h::WMDATA & 0xFF)
              asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
              asm.plx
              asm.jump("rt_stream_run_copied")

              asm.label("rt_stream_run_view_kept")
              asm.lda(asm.direct(s + 28))
              asm.asl
              asm.sta(asm.direct(s + 34))
              asm.ldy(0)
              asm.label("rt_stream_run_view_cell")
              asm.lda(asm.ind_long_y(s + 4))
              asm.sta(asm.long_x(views))
              asm.iny
              asm.iny
              asm.inx
              asm.inx
              asm.cpy(asm.direct(s + 34))
              asm.bcc("rt_stream_run_view_cell")
              asm.plx
              asm.jump("rt_stream_run_copied")
            end

            # rt_stream_up(R0 layer, R1 record, R2 flags). A new record draws the whole view at the
            # end of the pass; the one the layer has already, only with REDRAW. A layer that had no
            # big map starts on its first map, so the whole view goes into the second, clear of the
            # ordinary map at the layer's start that the screen is showing.
            def emit_put_up(asm, memory, s, map_placing)
              r = ->(n) { asm.direct(Memory.register(n)) }
              state = ->(field) { asm.abs_x(memory[STATES] + field) }
              layers = memory[Picture::LAYERS]
              high = memory[SCROLL_HIGH]
              asm.label("rt_stream_up")
              asm.ldx(0)
              asm.lda(r.call(0))
              asm.beq("rt_stream_up_layer")
              asm.ldx(STATE_BYTES)
              asm.label("rt_stream_up_layer")
              asm.lda(r.call(0))
              asm.beq("rt_stream_up_first_view")
              asm.lda(VIEW_BYTES)
              asm.label("rt_stream_up_first_view")
              asm.sta(state.call(VIEW_AT))
              asm.lda(r.call(2))
              asm.and_a(TO_CORNER)
              asm.beq("rt_stream_up_scrolled")
              asm.lda(r.call(0))
              4.times { asm.asl }
              asm.tay
              asm.lda(0)
              asm.sta(asm.abs_y(layers + Picture::LAYER_SCROLL_X))
              asm.sta(asm.abs_y(layers + Picture::LAYER_SCROLL_Y))
              asm.lda(r.call(0))
              asm.asl
              asm.asl
              asm.tay
              asm.lda(0)
              asm.sta(asm.abs_y(high))
              asm.sta(asm.abs_y(high + 2))
              asm.label("rt_stream_up_scrolled")
              asm.lda(r.call(1))
              asm.inc
              asm.cmp(state.call(ON))
              asm.branch_long(:beq, "rt_stream_up_same")
              asm.lda(state.call(ON))
              asm.bne("rt_stream_up_was_on")
              asm.stz(state.call(SECOND))
              Picture.emit_call_next_map_place(asm, map_placing)
              asm.label("rt_stream_up_was_on")
              asm.lda(r.call(1))
              asm.inc
              asm.sta(state.call(ON))
              asm.stz(state.call(VALID))
              asm.stz(state.call(PLAN))
              asm.phx
              asm.lda(r.call(1))
              4.times { asm.asl }
              asm.tax
              4.times do |half|
                asm.lda(asm.long_x(TABLE_LABEL, half * 2))
                asm.sta(asm.direct(s + (half * 2)))
              end
              asm.lda(asm.long_x(TABLE_LABEL, 8)) # the table of columns
              asm.sta(asm.direct(s + 8))
              asm.lda(asm.long_x(TABLE_LABEL, 10))
              asm.sta(asm.direct(s + 10))
              asm.plx
              asm.lda(asm.direct(s))
              asm.sta(state.call(COLUMNS))
              asm.lda(asm.direct(s + 2))
              asm.sta(state.call(ROWS))
              asm.lda(asm.direct(s + 8))
              asm.sta(state.call(COLUMN_TABLE))
              asm.lda(asm.direct(s + 10))
              asm.sta(state.call(COLUMN_TABLE + 2))
              asm.lda(asm.direct(s + 4))
              asm.sta(state.call(TABLE))
              asm.lda(asm.direct(s + 6))
              asm.and_a(0xFF)
              asm.sta(state.call(TABLE + 2))
              asm.lda(asm.direct(s + 6))
              asm.xba
              asm.and_a(0xFF)
              asm.sta(state.call(SHIFT))
              asm.cmp(3)
              asm.bne("rt_stream_up_big_cells")
              asm.lda(span_of(Picture::SCREEN_WIDTH, 8))
              asm.sta(state.call(WIDTH))
              asm.lda(span_of(Picture::SCREEN_HEIGHT, 8))
              asm.sta(state.call(HEIGHT))
              asm.rtl
              asm.label("rt_stream_up_big_cells")
              asm.lda(span_of(Picture::SCREEN_WIDTH, 16))
              asm.sta(state.call(WIDTH))
              asm.lda(span_of(Picture::SCREEN_HEIGHT, 16))
              asm.sta(state.call(HEIGHT))
              asm.rtl
              asm.label("rt_stream_up_same")
              asm.lda(r.call(2))
              asm.and_a(REDRAW)
              asm.beq("rt_stream_up_done")
              asm.stz(state.call(VALID))
              asm.label("rt_stream_up_done")
              asm.rtl
            end

            # The cells of +cell+ pixels a screen +pixels+ long can touch: a view part of a cell off
            # the grid shows one more than fit.
            def span_of(pixels, cell) = ((pixels - 1 + cell - 1) / cell) + 1

            # rt_stream_set_cell(R0 layer, R1 column, R2 row, R3 word, R4 record): the cell written
            # in the map's kept copy, and, where the layer shows that map and the view it holds has
            # the cell, queued for the blank as rt_set_cell's are (rt_cell_queue).
            def emit_set_cell(asm, memory, s, work, map_placing)
              r = ->(n) { asm.direct(Memory.register(n)) }
              state = ->(field) { asm.abs_x(memory[STATES] + field) }
              asm.label("rt_stream_set_cell")
              asm.lda(r.call(4))
              4.times { asm.asl }
              asm.tax
              asm.lda(r.call(1))
              asm.cmp(asm.long_x(TABLE_LABEL, 0))
              asm.branch_long(:bcs, "rt_stream_set_cell_done")
              asm.lda(r.call(2))
              asm.cmp(asm.long_x(TABLE_LABEL, 2))
              asm.branch_long(:bcs, "rt_stream_set_cell_done")
              asm.lda(asm.long_x(TABLE_LABEL, 4))
              asm.sta(asm.direct(s))
              asm.lda(asm.long_x(TABLE_LABEL, 6))
              asm.sta(asm.direct(s + 2))
              asm.lda(r.call(2))
              asm.asl
              asm.asl
              asm.tay
              asm.lda(asm.ind_long_y(s))
              asm.sta(asm.direct(s + 4))
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(s))
              asm.sta(asm.direct(s + 6))
              asm.lda(r.call(1))
              asm.asl
              asm.tay
              asm.lda(r.call(3))
              asm.sta(asm.ind_long_y(s + 4))
              asm.ldx(0)
              asm.lda(r.call(0))
              asm.beq("rt_stream_set_cell_layer")
              asm.ldx(STATE_BYTES)
              asm.label("rt_stream_set_cell_layer")
              asm.lda(state.call(ON))
              asm.dec
              asm.cmp(r.call(4))
              asm.branch_long(:bne, "rt_stream_set_cell_done")
              asm.lda(state.call(VALID))
              asm.branch_long(:beq, "rt_stream_set_cell_done")
              asm.lda(r.call(1))
              asm.sec
              asm.sbc(state.call(DRAWN_COLUMN))
              asm.cmp(state.call(WIDTH))
              asm.branch_long(:bcs, "rt_stream_set_cell_done")
              asm.lda(r.call(2))
              asm.sec
              asm.sbc(state.call(DRAWN_ROW))
              asm.cmp(state.call(HEIGHT))
              asm.branch_long(:bcs, "rt_stream_set_cell_done")
              asm.lda(r.call(2))
              asm.and_a(31)
              5.times { asm.asl }
              asm.sta(asm.direct(work))
              asm.lda(r.call(1))
              asm.and_a(31)
              asm.ora(asm.direct(work))
              asm.sta(asm.direct(work))
              asm.lda(r.call(1))
              asm.and_a(32)
              asm.beq("rt_stream_set_cell_screen")
              asm.lda(asm.direct(work))
              asm.clc
              asm.adc(1024)
              asm.sta(asm.direct(work))
              asm.label("rt_stream_set_cell_screen")
              emit_stream_cell_map_start(asm, memory, placed: map_placing.read?)
              asm.adc(state.call(SECOND))
              asm.adc(asm.direct(work))
              asm.sta(asm.direct(work))
              asm.jml(asm.long("rt_cell_queue"))
              asm.label("rt_stream_set_cell_done")
              asm.rtl
            end

            # A, and the carry clear: the word the map of the layer in R0 starts at, for
            # rt_stream_set_cell. X is the big map's state here, so a place read from MAP_PLACES is
            # named by the layer.
            def emit_stream_cell_map_start(asm, memory, placed:)
              asm.lda(asm.direct(Memory.register(0)))
              if placed
                asm.beq("rt_stream_set_cell_first_layer")
                asm.lda(asm.abs(Picture.next_map_place(memory, 1)))
                asm.bra("rt_stream_set_cell_map")
                asm.label("rt_stream_set_cell_first_layer")
                asm.lda(asm.abs(Picture.next_map_place(memory, 0)))
                asm.label("rt_stream_set_cell_map")
                asm.clc
              else
                asm.beq("rt_stream_set_cell_map")
                asm.lda(Picture::LAYER_MAPS[1] - Picture::LAYER_MAPS[0])
                asm.label("rt_stream_set_cell_map")
                asm.clc
                asm.adc(Picture::LAYER_MAPS[0])
              end
            end
          end
        end
      end
    end
  end
end
