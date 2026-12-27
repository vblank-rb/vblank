# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # A map bigger than a plane, or one of several of different sizes on a background: kept in
          # the cartridge, and its cells brought onto the plane as the view moves.
          #
          # A plane comes round at its edges, so a plane 64 cells across is a ring: map cell
          # (column, row) always goes to plane cell (column mod 64, row mod the plane's rows), and
          # the scroll registers, which the game's own distances already go to, show the right ones.
          # The screen is 40 by 28 cells, 41 by 29 with the cells a view part way across a cell
          # shows, so the view always fits in the ring. As the view crosses into a new cell, only
          # the column or row coming in is new, which is how a console's own games scroll a level
          # bigger than a plane (plutiedev, "Scrolling").
          #
          # Work RAM holds a copy of the plane's map for each big background. As the pass ends
          # (rt_big_prepare) the columns and rows the view has moved onto are worked out into the
          # copy, or the whole view where it moved further than a few cells, or the map was just put
          # up. The blank after sends just those (rt_big_upload): a column written down the plane
          # with the chip's address moving on a plane row after each word (its auto-increment,
          # register 15), a row written as one run, and a whole view copied by the chip itself
          # (DMA), or by the processor in a game that plays recordings, whose sound processor a copy
          # by the chip would stop (docs/genesis/dma-and-the-sound-processor.md).
          #
          # A whole view is worked out with its row setup done once for all its rows (rt_big_view),
          # and only the cells the screen can show are copied. The processor sends it a row of one
          # layer then the same row of the other, top row first, so both stay ahead of the line the
          # screen is drawing.
          #
          # A cell the game changes (`set_tile`) is kept as a few bits saying which of the words the
          # game can write it now holds, nought for the map's own, so a map of 300 by 64 cells costs
          # a few thousand bytes rather than a copy of its own. A flag for each row says which rows
          # hold any, so a map never changed, or a row of one, costs the gather a byte's test.
          module BigMaps
            STATE = "what the big maps keep" # a layer's state, STATE_BYTES each (plane A's, then plane B's)
            COPY = "the copy of a big map's plane" # a layer's copy of its plane's map (COPY + " A" or " B")

            # A layer's state: the record showing (0 for none), the view's distances across and down
            # in pixels, the cell of the map at the view's corner as the copy holds it, whether the
            # copy holds it at all, and what the blank is to send (0 nothing, 1 the columns and rows
            # that came in, 2 the whole view), with where on the plane those are.
            RECORD = 0
            LEFT = 4
            TOP = 8
            COLUMN = 12
            ROW = 16
            VALID = 20
            PLAN = 22
            PLAN_WHOLE = 2 # PLAN, for a blank that writes the whole view
            FIRST_COLUMN = 24
            COLUMN_COUNT = 26
            FIRST_ROW = 28
            ROW_COUNT = 30
            STATE_BYTES = 32

            # A map's record in the cartridge (Lowering::BigMaps writes them): where its cells are,
            # its columns and rows, then, for a map the game changes: where in work RAM its rows'
            # flags and its codes are, the words a code stands for, the bytes of codes a row takes,
            # the shift that turns a column into its byte, the column's bits within the byte, a
            # code's bits, the rows the codes hold, and how many bits a code is.
            CELLS = 0
            COLUMNS = 4
            ROWS = 6
            FLAGS = 8
            CODES = 12
            WORDS = 16
            STRIDE = 20
            BYTE_SHIFT = 22
            CELL_MASK = 24
            CODE_MASK = 26
            STORE_ROWS = 28
            BITS = 30
            RECORD_BYTES = 32

            # The cells the screen shows, across and down, with the ones the view is part way into.
            VIEW_COLUMNS = (Console::GENESIS.screen_width / 8) + 1
            VIEW_ROWS = (Console::GENESIS.screen_height / 8) + 1
            # The cells across a plane holding a big map.
            PLANE_COLUMNS = 64
            # The most columns, and rows, a view moving in one pass has brought in one at a time.
            # Further and the whole view is worked out, which costs less than a cell or two more.
            MOST_STRIP_COLUMNS = 8
            MOST_STRIP_ROWS = 4
            ZEROS = "art big zeros" # a plane row of empty cells, in the cartridge

            ROW_BYTES = PLANE_COLUMNS * 2
            # The cells a row of a whole view writes: the ones the screen can show, and one more to
            # make them whole long words.
            WHOLE_CELLS = VIEW_COLUMNS + 1

            # Where rt_big_view keeps what is the same for every row of a view: the pieces of a row
            # that are empty cells and the pieces that are the map's, each a list ended by a long
            # nought, then the map's first column in the view and how many of its cells the view
            # shows. A piece is where in the copying code to start (a long), then how many bytes
            # along the copy's row it goes, and along its cells it comes from.
            VIEW = "the row pieces of a big map's view"
            VIEW_EMPTY = 0
            VIEW_MAPPED = 32
            VIEW_FIRST = 56
            VIEW_SHOWN = 60
            VIEW_BYTES = 64

            # For each layer whose whole view the processor writes in the blank, where in the
            # copying code a row's two parts start, or nought: the cells up to the end of the
            # plane's row, and the rest from its start.
            SEND = "the rows of a big map to write"
            SEND_FIRST = 0
            SEND_REST = 4
            SEND_BYTES = 8 # a layer

            # Which layers hold a big map, how many rows the planes are, and whether a game plays
            # recordings (+samples+).
            Settings = Data.define(:layers, :rows, :samples)

            module_function

            def copy_name(layer) = "#{COPY} #{layer.zero? ? 'A' : 'B'}"

            def reserve(memory, layers:, rows:)
              memory.reserve(STATE, STATE_BYTES * 2)
              memory.reserve(VIEW, VIEW_BYTES)
              memory.reserve(SEND, SEND_BYTES * 2)
              layers.each { |layer| memory.reserve(copy_name(layer), PLANE_COLUMNS * rows * 2) }
            end

            def emit(asm, memory, settings)
              emit_put_up(asm, memory)
              emit_forget(asm)
              emit_set_cell(asm, memory, settings)
              emit_prepare(asm, memory, settings)
              emit_view(asm, memory, settings)
              emit_cells_copied(asm)
              emit_row(asm, settings)
              emit_run(asm)
              emit_column(asm, settings)
              emit_upload(asm, memory, settings)
            end

            # A3 or A0: where the state of the layer in D register +layer+ (long) is, D register
            # +scratch+ used.
            def emit_state_of(asm, memory, layer:, into:, scratch:)
              asm.move(:l, asm.d(layer), asm.d(scratch))
              asm.lsl(:l, 5, asm.d(scratch)) # STATE_BYTES a layer
              asm.lea(asm.abs_l(memory[STATE]), asm.a(into))
              asm.add(:l, asm.d(scratch), asm.a(into))
            end

            # rt_big_put_up: the layer D0 shows the map of record D1 from now on, its view worked
            # out as the pass ends; D2 not nought puts the view back in the corner. The grid a plain
            # put-up would copy is let go, and so are the cells changed on the plane before it
            # (Tiles' rt_background_put_up, which this goes through).
            def emit_put_up(asm, memory)
              asm.label("rt_big_put_up")
              asm.move(:l, asm.d(1), asm.pre(M68000::SP))
              asm.moveq(0, asm.d(1))
              asm.jsr(asm.abs_l("rt_background_put_up"))
              asm.lea(asm.abs_l(memory[Tiles::PENDING]), asm.a(1))
              asm.move(:l, asm.d(0), asm.d(3))
              asm.lsl(:l, 2, asm.d(3))
              asm.clr(:l, asm.idx(1, 0, 3))
              emit_state_of(asm, memory, layer: 0, into: 1, scratch: 3)
              asm.move(:l, asm.post(M68000::SP), asm.disp(1, RECORD))
              asm.clr(:l, asm.disp(1, VALID)) # and the plan
              asm.rts
            end

            # rt_big_forget: the changes to the map of record A2 (and every map of its background,
            # which share them) put aside, so it is as declared. A row with none is left alone.
            def emit_forget(asm)
              asm.label("rt_big_forget")
              asm.move(:l, asm.disp(2, FLAGS), asm.d(0))
              asm.branch(:eq, "rt_big_forget_done")
              asm.movea(:l, asm.d(0), asm.a(0))
              asm.movea(:l, asm.disp(2, CODES), asm.a(1))
              asm.moveq(0, asm.d(3))
              asm.move(:w, asm.disp(2, STRIDE), asm.d(3))
              asm.move(:w, asm.disp(2, STORE_ROWS), asm.d(1))
              asm.subq(:w, 1, asm.d(1))
              asm.label("rt_big_forget_row")
              asm.tst(:b, asm.ind(0))
              asm.branch(:eq, "rt_big_forget_next")
              asm.clr(:b, asm.ind(0))
              asm.movea(:l, asm.a(1), asm.a(3))
              asm.move(:w, asm.d(3), asm.d(2))
              asm.subq(:w, 1, asm.d(2))
              asm.label("rt_big_forget_byte")
              asm.clr(:b, asm.post(3))
              asm.dbra(asm.d(2), "rt_big_forget_byte")
              asm.label("rt_big_forget_next")
              asm.addq(:l, 1, asm.a(0))
              asm.add(:l, asm.d(3), asm.a(1))
              asm.dbra(asm.d(1), "rt_big_forget_row")
              asm.label("rt_big_forget_done")
              asm.rts
            end

            # rt_big_set_cell: the cell at column D0 and row D1 (longs) of the map of record A2 made
            # what code D2 stands for (nought, the map's own), on the layer D3. A cell past the
            # map's edge changes nothing. Where the layer holds this map's view and the cell is in
            # it, the copy takes its word and the blank writes it (rt_note_cell).
            def emit_set_cell(asm, memory, settings)
              asm.label("rt_big_set_cell")
              [[0, COLUMNS], [1, ROWS]].each do |place, limit|
                asm.moveq(0, asm.d(4))
                asm.move(:w, asm.disp(2, limit), asm.d(4))
                asm.cmp(:l, asm.d(4), asm.d(place))
                asm.branch(:cc, "rt_big_set_cell_done") # read with no sign, so below nought too
              end
              asm.movea(:l, asm.disp(2, FLAGS), asm.a(0))
              asm.move(:b, asm.imm(1), asm.idx(0, 0, 1, :w))
              emit_code_written(asm)
              emit_word_of_code(asm)
              asm.label("rt_big_set_cell_word")
              emit_state_of(asm, memory, layer: 3, into: 4, scratch: 4)
              asm.cmp(:l, asm.disp(4, RECORD), asm.a(2))
              asm.branch(:ne, "rt_big_set_cell_done")
              asm.tst(:w, asm.disp(4, VALID))
              asm.branch(:eq, "rt_big_set_cell_done")
              [[0, COLUMN, VIEW_COLUMNS], [1, ROW, VIEW_ROWS]].each do |place, corner, size|
                asm.move(:l, asm.d(place), asm.d(4))
                asm.sub(:l, asm.disp(4, corner), asm.d(4))
                asm.cmp(:l, asm.imm(size), asm.d(4))
                asm.branch(:cc, "rt_big_set_cell_done")
              end
              emit_ring_offset(asm, settings, column: 0, row: 1, into: 4, scratch: 6)
              emit_copy_cell_written(asm, memory, settings)
              asm.label("rt_big_set_cell_done")
              asm.rts
            end

            # The code D2 put in the cell's bits of the map's codes, D0 the column and D1 the row.
            # D4 to D7 and A0 are used.
            def emit_code_written(asm)
              asm.move(:w, asm.d(1), asm.d(4))
              asm.mulu(asm.disp(2, STRIDE), asm.d(4))
              asm.moveq(0, asm.d(5))
              asm.move(:w, asm.d(0), asm.d(5))
              asm.move(:w, asm.disp(2, BYTE_SHIFT), asm.d(6))
              asm.lsr(:w, asm.d(6), asm.d(5))
              asm.add(:l, asm.d(5), asm.d(4))
              asm.movea(:l, asm.disp(2, CODES), asm.a(0))
              asm.add(:l, asm.d(4), asm.a(0))
              asm.move(:w, asm.d(0), asm.d(5))
              asm.and(:w, asm.disp(2, CELL_MASK), asm.d(5))
              asm.mulu(asm.disp(2, BITS), asm.d(5)) # how far up the byte the cell's bits are
              asm.move(:w, asm.disp(2, CODE_MASK), asm.d(6))
              asm.lsl(:w, asm.d(5), asm.d(6))
              asm.not(:w, asm.d(6))
              asm.and(:b, asm.ind(0), asm.d(6))
              asm.move(:w, asm.d(2), asm.d(7))
              asm.lsl(:w, asm.d(5), asm.d(7))
              asm.or(:b, asm.d(7), asm.d(6))
              asm.move(:b, asm.d(6), asm.ind(0))
            end

            # D5: the word the cell holds now, what code D2 stands for or the map's own.
            def emit_word_of_code(asm)
              asm.tst(:w, asm.d(2))
              asm.branch(:ne, "rt_big_set_cell_coded")
              asm.move(:w, asm.d(1), asm.d(4))
              asm.mulu(asm.disp(2, COLUMNS), asm.d(4))
              asm.add(:l, asm.d(0), asm.d(4))
              asm.add(:l, asm.d(4), asm.d(4))
              asm.movea(:l, asm.disp(2, CELLS), asm.a(0))
              asm.move(:w, asm.idx(0, 0, 4), asm.d(5))
              asm.bra("rt_big_set_cell_word")
              asm.label("rt_big_set_cell_coded")
              asm.movea(:l, asm.disp(2, WORDS), asm.a(0))
              asm.add(:w, asm.d(2), asm.d(2))
              asm.move(:w, asm.idx(0, 0, 2, :w), asm.d(5))
            end

            # D register +into+: how far into a layer's copy, and into its plane's map, the cell at
            # +column+ and +row+ (D registers) goes: its row round the plane's rows, its column
            # round the plane's 64.
            def emit_ring_offset(asm, settings, column:, row:, into:, scratch:)
              asm.move(:w, asm.d(row), asm.d(into))
              asm.and(:w, asm.imm(settings.rows - 1), asm.d(into))
              asm.lsl(:w, 7, asm.d(into)) # ROW_BYTES a row
              asm.move(:w, asm.d(column), asm.d(scratch))
              asm.and(:w, asm.imm(PLANE_COLUMNS - 1), asm.d(scratch))
              asm.add(:w, asm.d(scratch), asm.d(scratch))
              asm.add(:w, asm.d(scratch), asm.d(into))
            end

            # The word D5 into the copy of layer D3 at D4 bytes, and noted for the blank at the same
            # place of the layer's plane.
            def emit_copy_cell_written(asm, memory, settings)
              copies = settings.layers
              other = "rt_big_set_cell_other"
              if copies.length > 1
                asm.tst(:w, asm.d(3))
                asm.branch(:ne, other)
              end
              copies.each_with_index do |layer, at|
                asm.label(other) if at.positive?
                asm.lea(asm.abs_l(memory[copy_name(layer)]), asm.a(0))
                asm.move(:w, asm.d(5), asm.idx(0, 0, 4, :w))
                asm.move(:w, asm.imm((Tiles.cell_command >> 16) + (layer * (Tiles::PLANE_B_AT - Tiles::PLANE_A_AT))), asm.d(1))
                asm.add(:w, asm.d(4), asm.d(1))
                asm.move(:w, asm.d(5), asm.d(3))
                asm.jmp(asm.abs_l("rt_note_cell"))
              end
            end

            # rt_big_prepare: what each big layer's blank is to send, as the pass ends.
            def emit_prepare(asm, memory, settings)
              asm.label("rt_big_prepare")
              settings.layers.each do |layer|
                asm.lea(asm.abs_l(memory[STATE] + (layer * STATE_BYTES)), asm.a(4))
                asm.lea(asm.abs_l(memory[copy_name(layer)]), asm.a(3))
                asm.bsr("rt_big_prepare_layer")
              end
              asm.rts
              emit_prepare_layer(asm, settings)
            end

            # A4 is the layer's state and A3 its copy. D6 and D7 become the view's corner cell, and
            # D4 and D5 how far it has moved since the copy was worked out.
            def emit_prepare_layer(asm, settings)
              asm.label("rt_big_prepare_layer")
              asm.move(:l, asm.disp(4, RECORD), asm.d(0))
              asm.branch(:eq, "rt_big_prepared")
              asm.movea(:l, asm.d(0), asm.a(2))
              asm.move(:l, asm.disp(4, LEFT), asm.d(6))
              asm.asr(:l, 3, asm.d(6))
              asm.move(:l, asm.disp(4, TOP), asm.d(7))
              asm.asr(:l, 3, asm.d(7))
              asm.tst(:w, asm.disp(4, VALID))
              asm.branch(:eq, "rt_big_prepare_whole")
              asm.move(:l, asm.d(6), asm.d(4))
              asm.sub(:l, asm.disp(4, COLUMN), asm.d(4))
              asm.move(:l, asm.d(7), asm.d(5))
              asm.sub(:l, asm.disp(4, ROW), asm.d(5))
              [[4, MOST_STRIP_COLUMNS], [5, MOST_STRIP_ROWS]].each do |moved, most|
                asm.cmp(:l, asm.imm(most), asm.d(moved))
                asm.branch(:gt, "rt_big_prepare_whole")
                asm.cmp(:l, asm.imm(-most), asm.d(moved))
                asm.branch(:lt, "rt_big_prepare_whole")
              end
              asm.move(:l, asm.d(4), asm.d(0))
              asm.or(:l, asm.d(5), asm.d(0))
              asm.branch(:eq, "rt_big_prepared")
              asm.move(:l, asm.d(6), asm.disp(4, COLUMN))
              asm.move(:l, asm.d(7), asm.disp(4, ROW))
              emit_strips(asm, "rt_big_prepare_columns", moved: 4, corner: 6, view: VIEW_COLUMNS,
                                                         wrap: PLANE_COLUMNS - 1, first: FIRST_COLUMN, count: COLUMN_COUNT,
                                                         gather: "rt_big_column")
              emit_strips(asm, "rt_big_prepare_rows", moved: 5, corner: 7, view: VIEW_ROWS,
                                                      wrap: settings.rows - 1, first: FIRST_ROW, count: ROW_COUNT,
                                                      gather: "rt_big_row")
              asm.move(:w, asm.imm(1), asm.disp(4, PLAN))
              asm.label("rt_big_prepared")
              asm.rts

              asm.label("rt_big_prepare_whole")
              asm.move(:l, asm.d(6), asm.disp(4, COLUMN))
              asm.move(:l, asm.d(7), asm.disp(4, ROW))
              asm.move(:w, asm.imm(1), asm.disp(4, VALID))
              asm.bsr("rt_big_view")
              asm.move(:w, asm.d(7), asm.d(0))
              asm.and(:w, asm.imm(settings.rows - 1), asm.d(0))
              asm.move(:w, asm.d(0), asm.disp(4, FIRST_ROW))
              asm.move(:w, asm.imm(PLAN_WHOLE), asm.disp(4, PLAN))
              asm.rts
            end

            # rt_big_view: the whole view from the map's column D6 and row D7 (longs) worked out
            # into the copy (A3), its row setup done once. A2 is the record. D0 to D6, A0 to A2 and
            # A6 are used; D7, A3 and A4 kept.
            def emit_view(asm, memory, settings)
              asm.label("rt_big_view")
              asm.movem_push(:l, :d7, :a4)
              emit_view_measured(asm, memory)
              emit_view_pieces(asm, memory)
              emit_view_rows(asm, memory, settings)
              emit_view_changes(asm, memory, settings)
              asm.movem_pop(:l, :d7, :a4)
              asm.rts
              emit_view_piece(asm)
            end

            # D5: the empty cells left of the map in a row of the view. D3: the map's cells after
            # them, from its column D4. D1: the plane's column the view's first cell goes to.
            def emit_view_measured(asm, memory)
              asm.move(:l, asm.d(6), asm.d(5))
              asm.neg(:l, asm.d(5))
              asm.branch(:gt, "rt_big_view_left")
              asm.moveq(0, asm.d(5))
              asm.label("rt_big_view_left")
              asm.cmp(:l, asm.imm(WHOLE_CELLS), asm.d(5))
              asm.branch(:le, "rt_big_view_left_counted")
              asm.moveq(WHOLE_CELLS, asm.d(5))
              asm.label("rt_big_view_left_counted")
              asm.move(:l, asm.d(6), asm.d(4))
              asm.add(:l, asm.d(5), asm.d(4))
              asm.moveq(0, asm.d(3))
              asm.move(:w, asm.disp(2, COLUMNS), asm.d(3))
              asm.sub(:l, asm.d(4), asm.d(3))
              asm.branch(:gt, "rt_big_view_mapped")
              asm.moveq(0, asm.d(3))
              asm.label("rt_big_view_mapped")
              asm.moveq(WHOLE_CELLS, asm.d(2))
              asm.sub(:w, asm.d(5), asm.d(2))
              asm.cmp(:l, asm.d(2), asm.d(3))
              asm.branch(:le, "rt_big_view_shown")
              asm.move(:l, asm.d(2), asm.d(3))
              asm.label("rt_big_view_shown")
              asm.move(:l, asm.d(4), asm.abs_l(memory[VIEW], VIEW_FIRST))
              asm.move(:w, asm.d(3), asm.abs_l(memory[VIEW], VIEW_SHOWN))
              asm.move(:w, asm.d(6), asm.d(1))
              asm.and(:w, asm.imm(PLANE_COLUMNS - 1), asm.d(1))
            end

            # The pieces of a row, in order along it: empty, the map's, empty.
            def emit_view_pieces(asm, memory)
              asm.lea(asm.abs_l(memory[VIEW] + VIEW_EMPTY), asm.a(6))
              asm.move(:w, asm.d(5), asm.d(0))
              asm.bsr("rt_big_view_piece")
              asm.movea(:l, asm.a(6), asm.a(1)) # where the empty pieces go on
              asm.lea(asm.abs_l(memory[VIEW] + VIEW_MAPPED), asm.a(6))
              asm.move(:w, asm.d(3), asm.d(0))
              asm.bsr("rt_big_view_piece")
              asm.clr(:l, asm.ind(6))
              asm.movea(:l, asm.a(1), asm.a(6))
              asm.moveq(WHOLE_CELLS, asm.d(0))
              asm.sub(:w, asm.d(5), asm.d(0))
              asm.sub(:w, asm.d(3), asm.d(0))
              asm.bsr("rt_big_view_piece")
              asm.clr(:l, asm.ind(6))
            end

            # rt_big_view_piece: D0 cells (none or more) from the plane's column D1, added to the
            # list at A6 as one piece, or two where they come round the plane. D1 and A6 are left
            # past them. D0, D2, D4, D6 and A0 are used.
            def emit_view_piece(asm)
              asm.label("rt_big_view_piece")
              asm.moveq(0, asm.d(4)) # bytes along the piece's cells
              asm.label("rt_big_view_piece_more")
              asm.tst(:w, asm.d(0))
              asm.branch(:eq, "rt_big_view_piece_done")
              asm.moveq(PLANE_COLUMNS, asm.d(2))
              asm.sub(:w, asm.d(1), asm.d(2))
              asm.cmp(:w, asm.d(0), asm.d(2))
              asm.branch(:ls, "rt_big_view_piece_counted")
              asm.move(:w, asm.d(0), asm.d(2))
              asm.label("rt_big_view_piece_counted")
              asm.move(:w, asm.d(2), asm.d(6))
              asm.lsr(:w, 1, asm.d(6)) # long words, the carry set for an odd cell
              asm.branch(:cs, "rt_big_view_piece_odd")
              asm.lea(asm.abs_l("rt_big_gather_even_end"), asm.a(0))
              asm.bra("rt_big_view_piece_entry")
              asm.label("rt_big_view_piece_odd")
              asm.lea(asm.abs_l("rt_big_gather_odd_end"), asm.a(0))
              asm.label("rt_big_view_piece_entry")
              asm.add(:w, asm.d(6), asm.d(6)) # an instruction a long word, two bytes each
              asm.sub(:w, asm.d(6), asm.a(0))
              asm.move(:l, asm.a(0), asm.post(6))
              asm.move(:w, asm.d(1), asm.d(6))
              asm.add(:w, asm.d(6), asm.d(6))
              asm.move(:w, asm.d(6), asm.post(6))
              asm.move(:w, asm.d(4), asm.post(6))
              asm.add(:w, asm.d(2), asm.d(4))
              asm.add(:w, asm.d(2), asm.d(4))
              asm.add(:w, asm.d(2), asm.d(1))
              asm.and(:w, asm.imm(PLANE_COLUMNS - 1), asm.d(1))
              asm.sub(:w, asm.d(2), asm.d(0))
              asm.bra("rt_big_view_piece_more")
              asm.label("rt_big_view_piece_done")
              asm.rts
            end

            # rt_big_gather_even and rt_big_gather_odd: cells copied from A0 to A1, entered as far
            # before the end as there are long words to copy, so no count is kept.
            def emit_cells_copied(asm)
              asm.label("rt_big_gather_cells")
              (WHOLE_CELLS / 2).times { asm.move(:l, asm.post(0), asm.post(1)) }
              asm.label("rt_big_gather_even_end")
              asm.rts
              (WHOLE_CELLS / 2).times { asm.move(:l, asm.post(0), asm.post(1)) }
              asm.label("rt_big_gather_odd_end")
              asm.move(:w, asm.post(0), asm.post(1))
              asm.rts
            end

            # The view's rows copied: D0 the map's row, D1 how far into the copy its ring row is,
            # D2 the bytes of a row of the map, D3 its rows, D4 where the row's cells are from the
            # view's first map column.
            def emit_view_rows(asm, memory, settings)
              asm.move(:l, asm.d(7), asm.d(0))
              asm.move(:w, asm.d(0), asm.d(1))
              asm.and(:w, asm.imm(settings.rows - 1), asm.d(1))
              asm.lsl(:w, 7, asm.d(1))
              asm.moveq(0, asm.d(3))
              asm.move(:w, asm.disp(2, ROWS), asm.d(3))
              asm.moveq(0, asm.d(2))
              asm.move(:w, asm.disp(2, COLUMNS), asm.d(2))
              asm.move(:w, asm.d(0), asm.d(4))
              asm.muls(asm.d(2), asm.d(4)) # a row far off the map gives nothing that is read
              asm.add(:l, asm.abs_l(memory[VIEW], VIEW_FIRST), asm.d(4))
              asm.add(:l, asm.d(4), asm.d(4))
              asm.add(:l, asm.disp(2, CELLS), asm.d(4))
              asm.add(:l, asm.d(2), asm.d(2))
              asm.move(:l, asm.a(2), asm.pre(M68000::SP))
              asm.moveq(VIEW_ROWS - 1, asm.d(7))
              asm.label("rt_big_view_row")
              asm.movea(:l, asm.d(4), asm.a(4))
              asm.cmp(:l, asm.d(3), asm.d(0))
              asm.branch(:cs, "rt_big_view_row_inside")
              asm.lea(asm.abs_l(ZEROS), asm.a(4)) # above or below the map
              asm.label("rt_big_view_row_inside")
              asm.lea(asm.abs_l(memory[VIEW] + VIEW_EMPTY), asm.a(6))
              asm.label("rt_big_view_empty")
              asm.move(:l, asm.post(6), asm.d(5))
              asm.branch(:eq, "rt_big_view_empty_done")
              asm.movea(:l, asm.d(5), asm.a(2))
              asm.lea(asm.abs_l(ZEROS), asm.a(0))
              asm.lea(asm.idx(3, 0, 1, :w), asm.a(1))
              asm.add(:w, asm.post(6), asm.a(1))
              asm.addq(:l, 2, asm.a(6))
              asm.jsr(asm.ind(2))
              asm.bra("rt_big_view_empty")
              asm.label("rt_big_view_empty_done")
              asm.lea(asm.abs_l(memory[VIEW] + VIEW_MAPPED), asm.a(6))
              asm.label("rt_big_view_mapping")
              asm.move(:l, asm.post(6), asm.d(5))
              asm.branch(:eq, "rt_big_view_row_done")
              asm.movea(:l, asm.d(5), asm.a(2))
              asm.lea(asm.idx(3, 0, 1, :w), asm.a(1))
              asm.add(:w, asm.post(6), asm.a(1))
              asm.movea(:l, asm.a(4), asm.a(0))
              asm.add(:w, asm.post(6), asm.a(0))
              asm.jsr(asm.ind(2))
              asm.bra("rt_big_view_mapping")
              asm.label("rt_big_view_row_done")
              asm.add(:l, asm.d(2), asm.d(4))
              asm.addq(:l, 1, asm.d(0))
              asm.add(:w, asm.imm(ROW_BYTES), asm.d(1))
              asm.and(:w, asm.imm((settings.rows * ROW_BYTES) - 1), asm.d(1))
              asm.dbra(asm.d(7), "rt_big_view_row")
              asm.movea(:l, asm.post(M68000::SP), asm.a(2))
            end

            # The game's changes to the view's rows, for a map it changes. D0 is the row after the
            # view's last as this begins.
            def emit_view_changes(asm, memory, settings)
              asm.tst(:l, asm.disp(2, FLAGS))
              asm.branch(:eq, "rt_big_view_changed")
              asm.tst(:w, asm.abs_l(memory[VIEW], VIEW_SHOWN))
              asm.branch(:eq, "rt_big_view_changed")
              asm.move(:l, asm.d(0), asm.d(6))
              asm.sub(:l, asm.imm(VIEW_ROWS), asm.d(6))
              asm.moveq(VIEW_ROWS - 1, asm.d(7))
              asm.label("rt_big_view_change")
              asm.move(:l, asm.d(6), asm.d(0))
              asm.moveq(0, asm.d(2))
              asm.move(:w, asm.disp(2, ROWS), asm.d(2))
              asm.cmp(:l, asm.d(2), asm.d(0))
              asm.branch(:cc, "rt_big_view_change_next")
              asm.move(:w, asm.d(0), asm.d(1))
              asm.and(:w, asm.imm(settings.rows - 1), asm.d(1))
              asm.lsl(:w, 7, asm.d(1))
              asm.lea(asm.idx(3, 0, 1, :w), asm.a(1))
              asm.move(:l, asm.abs_l(memory[VIEW], VIEW_FIRST), asm.d(1))
              asm.move(:w, asm.abs_l(memory[VIEW], VIEW_SHOWN), asm.d(3))
              asm.bsr("rt_big_row_changes")
              asm.label("rt_big_view_change_next")
              asm.addq(:l, 1, asm.d(6))
              asm.dbra(asm.d(7), "rt_big_view_change")
              asm.label("rt_big_view_changed")
            end

            # The columns (or rows) the view moved onto gathered, D register +moved+ how far and
            # +corner+ the view's corner along that way, +view+ cells wide: the ones past its far
            # edge where it moved on, the ones at its corner where it moved back.
            def emit_strips(asm, label, moved:, corner:, view:, wrap:, first:, count:, gather:)
              done = "#{label}_done"
              asm.clr(:w, asm.disp(4, count))
              asm.move(:l, asm.d(moved), asm.d(1))
              asm.branch(:eq, done)
              asm.move(:l, asm.d(corner), asm.d(0))
              asm.tst(:l, asm.d(1))
              asm.branch(:pl, "#{label}_on")
              asm.neg(:l, asm.d(1))
              asm.bra("#{label}_from")
              asm.label("#{label}_on")
              asm.add(:l, asm.imm(view), asm.d(0))
              asm.sub(:l, asm.d(1), asm.d(0))
              asm.label("#{label}_from")
              asm.move(:w, asm.d(1), asm.disp(4, count))
              asm.move(:w, asm.d(0), asm.d(2))
              asm.and(:w, asm.imm(wrap), asm.d(2))
              asm.move(:w, asm.d(2), asm.disp(4, first))
              asm.label("#{label}_each")
              asm.movem_push(:l, :d0, :d1, :d4, :d5)
              asm.bsr(gather)
              asm.movem_pop(:l, :d0, :d1, :d4, :d5)
              asm.addq(:l, 1, asm.d(0))
              asm.subq(:w, 1, asm.d(1))
              asm.branch(:ne, "#{label}_each")
              asm.label(done)
            end

            # rt_big_row: row D0 (a long) of the view's columns, from column D6, worked out into the
            # copy (A3): the cells left of the map empty, then the map's with the game's changes,
            # then empty ones right of it. A2 is the record. D0 to D5, A0 and A1 are used; D6 and D7
            # kept.
            def emit_row(asm, settings)
              asm.label("rt_big_row")
              asm.move(:w, asm.d(0), asm.d(2))
              asm.and(:w, asm.imm(settings.rows - 1), asm.d(2))
              asm.lsl(:w, 7, asm.d(2))
              asm.lea(asm.idx(3, 0, 2, :w), asm.a(1)) # the copy's row
              asm.move(:w, asm.d(6), asm.d(4))
              asm.add(:w, asm.d(4), asm.d(4))
              asm.and(:w, asm.imm(ROW_BYTES - 1), asm.d(4)) # where on it the view's first column goes
              asm.moveq(0, asm.d(3))
              asm.move(:w, asm.disp(2, ROWS), asm.d(3))
              asm.cmp(:l, asm.d(3), asm.d(0))
              asm.branch(:cc, "rt_big_row_empty")
              asm.move(:w, asm.disp(2, COLUMNS), asm.d(3))
              asm.cmp(:l, asm.d(3), asm.d(6))
              asm.branch(:ge, "rt_big_row_empty") # the view starts past the map's right edge
              asm.moveq(0, asm.d(5)) # the empty cells left of the map
              asm.move(:l, asm.d(6), asm.d(1)) # the map's first column on the screen
              asm.branch(:pl, "rt_big_row_from")
              asm.cmp(:l, asm.imm(-VIEW_COLUMNS), asm.d(6))
              asm.branch(:le, "rt_big_row_empty") # or ends before its left one
              asm.sub(:l, asm.d(1), asm.d(5))
              asm.moveq(0, asm.d(1))
              asm.label("rt_big_row_from")
              asm.sub(:l, asm.d(1), asm.d(3)) # the map's columns from there
              asm.moveq(VIEW_COLUMNS, asm.d(2))
              asm.sub(:w, asm.d(5), asm.d(2))
              asm.cmp(:w, asm.d(2), asm.d(3))
              asm.branch(:ls, "rt_big_row_counted")
              asm.move(:w, asm.d(2), asm.d(3)) # D3: the map's cells the view shows
              asm.label("rt_big_row_counted")
              asm.move(:w, asm.d(0), asm.d(2))
              asm.mulu(asm.disp(2, COLUMNS), asm.d(2))
              asm.add(:l, asm.d(1), asm.d(2))
              asm.add(:l, asm.d(2), asm.d(2))
              asm.movem_push(:l, :d1, :d2) # the first column, and where its cell is in the map
              asm.lea(asm.abs_l(ZEROS), asm.a(0))
              asm.move(:w, asm.d(5), asm.d(1))
              asm.bsr("rt_big_run")
              asm.movea(:l, asm.disp(2, CELLS), asm.a(0))
              asm.add(:l, asm.disp(M68000::SP, 4), asm.a(0))
              asm.move(:w, asm.d(3), asm.d(1))
              asm.bsr("rt_big_run")
              asm.lea(asm.abs_l(ZEROS), asm.a(0))
              asm.moveq(VIEW_COLUMNS, asm.d(1))
              asm.sub(:w, asm.d(5), asm.d(1))
              asm.sub(:w, asm.d(3), asm.d(1))
              asm.bsr("rt_big_run")
              asm.movem_pop(:l, :d1, :d2)
              asm.bsr("rt_big_row_changes")
              asm.rts
              asm.label("rt_big_row_empty")
              asm.lea(asm.abs_l(ZEROS), asm.a(0))
              asm.moveq(VIEW_COLUMNS, asm.d(1))
              asm.bra("rt_big_run")
              emit_row_changes(asm)
            end

            # rt_big_row_changes: the game's changes to a row just copied to A1: D0 its row, D1 the
            # first column copied and D3 how many. A byte of codes holding no change is passed over
            # in one test, which is most of them.
            def emit_row_changes(asm)
              asm.label("rt_big_row_changes")
              done = "rt_big_row_changed"
              asm.move(:l, asm.disp(2, FLAGS), asm.d(2))
              asm.branch(:eq, done)
              asm.movea(:l, asm.d(2), asm.a(0))
              asm.tst(:b, asm.idx(0, 0, 0, :w))
              asm.branch(:eq, done)
              asm.movem_push(:l, :d6, :d7, :a4)
              asm.movea(:l, asm.disp(2, WORDS), asm.a(4))
              asm.move(:w, asm.d(0), asm.d(2))
              asm.mulu(asm.disp(2, STRIDE), asm.d(2))
              asm.movea(:l, asm.disp(2, CODES), asm.a(0))
              asm.add(:l, asm.d(2), asm.a(0)) # the row's codes
              asm.add(:w, asm.d(1), asm.d(3)) # D3: the column past the last
              asm.move(:w, asm.disp(2, BYTE_SHIFT), asm.d(4))
              asm.move(:w, asm.d(1), asm.d(2))
              asm.lsr(:w, asm.d(4), asm.d(2)) # D2: the byte of codes
              asm.label("rt_big_row_byte")
              asm.moveq(0, asm.d(5))
              asm.move(:b, asm.idx(0, 0, 2, :w), asm.d(5))
              asm.branch(:eq, "rt_big_row_byte_done")
              asm.move(:w, asm.d(2), asm.d(6))
              asm.move(:w, asm.disp(2, BYTE_SHIFT), asm.d(4))
              asm.lsl(:w, asm.d(4), asm.d(6)) # D6: the column of the byte's first cell
              asm.move(:w, asm.disp(2, CELL_MASK), asm.d(7)) # D7: its cells, less one
              asm.label("rt_big_row_cell")
              asm.cmp(:w, asm.d(1), asm.d(6))
              asm.branch(:lt, "rt_big_row_cell_done")
              asm.cmp(:w, asm.d(3), asm.d(6))
              asm.branch(:ge, "rt_big_row_cell_done")
              asm.move(:w, asm.d(5), asm.d(4))
              asm.and(:w, asm.disp(2, CODE_MASK), asm.d(4))
              asm.branch(:eq, "rt_big_row_cell_done")
              asm.add(:w, asm.d(4), asm.d(4))
              asm.move(:w, asm.idx(4, 0, 4, :w), asm.d(0)) # the code's word
              asm.move(:w, asm.d(6), asm.d(4))
              asm.add(:w, asm.d(4), asm.d(4))
              asm.and(:w, asm.imm(ROW_BYTES - 1), asm.d(4))
              asm.move(:w, asm.d(0), asm.idx(1, 0, 4, :w))
              asm.label("rt_big_row_cell_done")
              asm.move(:w, asm.disp(2, BITS), asm.d(4))
              asm.lsr(:w, asm.d(4), asm.d(5))
              asm.addq(:w, 1, asm.d(6))
              asm.dbra(asm.d(7), "rt_big_row_cell")
              asm.label("rt_big_row_byte_done")
              asm.addq(:w, 1, asm.d(2))
              asm.move(:w, asm.disp(2, BYTE_SHIFT), asm.d(4))
              asm.move(:w, asm.d(2), asm.d(5))
              asm.lsl(:w, asm.d(4), asm.d(5))
              asm.cmp(:w, asm.d(3), asm.d(5))
              asm.branch(:lt, "rt_big_row_byte")
              asm.movem_pop(:l, :d6, :d7, :a4)
              asm.label(done)
              asm.rts
            end

            # rt_big_run: D1 words (none or more) from A0 to the copy's row A1, from D4 bytes along
            # it, coming round to its start past its end. D2 is used; A0 and D4 are left past the
            # words.
            def emit_run(asm)
              asm.label("rt_big_run")
              asm.tst(:w, asm.d(1))
              asm.branch(:eq, "rt_big_run_done")
              asm.move(:l, asm.a(2), asm.pre(M68000::SP))
              asm.label("rt_big_run_part")
              asm.lea(asm.idx(1, 0, 4, :w), asm.a(2))
              asm.move(:w, asm.imm(ROW_BYTES), asm.d(2))
              asm.sub(:w, asm.d(4), asm.d(2))
              asm.lsr(:w, 1, asm.d(2)) # the words to the row's end
              asm.cmp(:w, asm.d(1), asm.d(2))
              asm.branch(:ls, "rt_big_run_counted")
              asm.move(:w, asm.d(1), asm.d(2))
              asm.label("rt_big_run_counted")
              asm.sub(:w, asm.d(2), asm.d(1))
              asm.add(:w, asm.d(2), asm.d(4))
              asm.add(:w, asm.d(2), asm.d(4))
              asm.and(:w, asm.imm(ROW_BYTES - 1), asm.d(4))
              asm.lsr(:w, 1, asm.d(2)) # long words, with the odd word first
              asm.branch(:cc, "rt_big_run_even")
              asm.move(:w, asm.post(0), asm.post(2))
              asm.label("rt_big_run_even")
              asm.subq(:w, 1, asm.d(2))
              asm.branch(:mi, "rt_big_run_next")
              asm.label("rt_big_run_long")
              asm.move(:l, asm.post(0), asm.post(2))
              asm.dbra(asm.d(2), "rt_big_run_long")
              asm.label("rt_big_run_next")
              asm.tst(:w, asm.d(1))
              asm.branch(:ne, "rt_big_run_part")
              asm.movea(:l, asm.post(M68000::SP), asm.a(2))
              asm.label("rt_big_run_done")
              asm.rts
            end

            # rt_big_column: column D0 (a long) of the view's rows, from row D7, worked out into the
            # copy (A3): the cells above the map empty, then the map's with the game's changes, then
            # empty ones below it, each written down the column by rt_big_down. A2 is the record. D0
            # to D5, A0 and A1 are used; D6, D7 and A4 kept.
            def emit_column(asm, settings)
              asm.label("rt_big_column")
              asm.move(:l, asm.a(4), asm.pre(M68000::SP))
              asm.move(:w, asm.d(0), asm.d(1))
              asm.and(:w, asm.imm(PLANE_COLUMNS - 1), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(asm.idx(3, 0, 1, :w), asm.a(1)) # the copy's column
              asm.move(:w, asm.d(7), asm.d(2))
              asm.and(:w, asm.imm(settings.rows - 1), asm.d(2)) # where down it the view's first row goes
              asm.moveq(0, asm.d(4))
              asm.move(:w, asm.disp(2, COLUMNS), asm.d(4))
              asm.cmp(:l, asm.d(4), asm.d(0))
              asm.branch(:cc, "rt_big_column_empty")
              asm.move(:w, asm.disp(2, ROWS), asm.d(4))
              asm.cmp(:l, asm.d(4), asm.d(7))
              asm.branch(:ge, "rt_big_column_empty") # the view starts below the map
              asm.cmp(:l, asm.imm(-VIEW_ROWS), asm.d(7))
              asm.branch(:le, "rt_big_column_empty") # or ends above it
              # D5: the empty cells above the map; D3: the map's first row on the screen.
              asm.moveq(0, asm.d(5))
              asm.move(:w, asm.d(7), asm.d(3))
              asm.branch(:pl, "rt_big_column_from")
              asm.sub(:w, asm.d(3), asm.d(5))
              asm.moveq(0, asm.d(3))
              asm.label("rt_big_column_from")
              asm.sub(:w, asm.d(3), asm.d(4)) # the map's rows from there
              asm.moveq(VIEW_ROWS, asm.d(1))
              asm.sub(:w, asm.d(5), asm.d(1))
              asm.cmp(:w, asm.d(1), asm.d(4))
              asm.branch(:ls, "rt_big_column_counted")
              asm.move(:w, asm.d(1), asm.d(4)) # D4: the map's cells the view shows
              asm.label("rt_big_column_counted")
              asm.sub(:w, asm.d(4), asm.d(1))
              asm.move(:w, asm.d(1), asm.pre(M68000::SP)) # the empty cells below it
              asm.move(:w, asm.d(4), asm.pre(M68000::SP))
              asm.move(:w, asm.d(3), asm.d(1))
              asm.mulu(asm.disp(2, COLUMNS), asm.d(1))
              asm.add(:l, asm.d(0), asm.d(1))
              asm.add(:l, asm.d(1), asm.d(1))
              asm.move(:l, asm.d(1), asm.pre(M68000::SP)) # where the map's first cell is
              emit_column_zeros(asm, asm.d(5))
              asm.movea(:l, asm.disp(2, CELLS), asm.a(0))
              asm.add(:l, asm.post(M68000::SP), asm.a(0))
              asm.moveq(0, asm.d(3))
              asm.move(:w, asm.disp(2, COLUMNS), asm.d(3))
              asm.add(:l, asm.d(3), asm.d(3)) # the map's next row is this far on
              asm.move(:w, asm.post(M68000::SP), asm.d(1))
              asm.bsr("rt_big_down")
              asm.move(:w, asm.post(M68000::SP), asm.d(5))
              emit_column_zeros(asm, asm.d(5))
              emit_column_changes(asm, settings)
              asm.movea(:l, asm.post(M68000::SP), asm.a(4))
              asm.rts
              asm.label("rt_big_column_empty")
              asm.moveq(VIEW_ROWS, asm.d(5))
              emit_column_zeros(asm, asm.d(5))
              asm.movea(:l, asm.post(M68000::SP), asm.a(4))
              asm.rts
              emit_down(asm, settings)
            end

            # +count+ empty cells written down the column.
            def emit_column_zeros(asm, count)
              asm.lea(asm.abs_l(ZEROS), asm.a(0))
              asm.moveq(0, asm.d(3))
              asm.move(:w, count, asm.d(1))
              asm.bsr("rt_big_down")
            end

            # rt_big_down: D1 cells (none or more) down the copy's column A1 from ring row D2, each
            # read from A0, which moves on D3 bytes a cell, coming round to the column's top past
            # its foot. D4, D5 and A4 are used; A0 and D2 are left past the cells.
            def emit_down(asm, settings)
              asm.label("rt_big_down")
              asm.tst(:w, asm.d(1))
              asm.branch(:eq, "rt_big_down_done")
              asm.label("rt_big_down_part")
              asm.move(:w, asm.d(2), asm.d(4))
              asm.lsl(:w, 7, asm.d(4)) # ROW_BYTES a row
              asm.lea(asm.idx(1, 0, 4, :w), asm.a(4))
              asm.move(:w, asm.imm(settings.rows), asm.d(5))
              asm.sub(:w, asm.d(2), asm.d(5)) # the cells to the column's foot
              asm.cmp(:w, asm.d(1), asm.d(5))
              asm.branch(:ls, "rt_big_down_counted")
              asm.move(:w, asm.d(1), asm.d(5))
              asm.label("rt_big_down_counted")
              asm.sub(:w, asm.d(5), asm.d(1))
              asm.add(:w, asm.d(5), asm.d(2))
              asm.and(:w, asm.imm(settings.rows - 1), asm.d(2))
              asm.subq(:w, 1, asm.d(5))
              asm.label("rt_big_down_cell")
              asm.move(:w, asm.ind(0), asm.ind(4))
              asm.add(:l, asm.d(3), asm.a(0))
              asm.lea(asm.disp(4, ROW_BYTES), asm.a(4))
              asm.dbra(asm.d(5), "rt_big_down_cell")
              asm.tst(:w, asm.d(1))
              asm.branch(:ne, "rt_big_down_part")
              asm.label("rt_big_down_done")
              asm.rts
            end

            # The game's changes to the column just copied: D0 the column, D7 its first row. A row
            # with no change is passed over in one test.
            def emit_column_changes(asm, settings)
              done = "rt_big_column_changed"
              last = (settings.rows * ROW_BYTES) - 1
              asm.move(:l, asm.disp(2, FLAGS), asm.d(1))
              asm.branch(:eq, done)
              asm.movea(:l, asm.d(1), asm.a(0))
              asm.move(:w, asm.d(0), asm.d(2))
              asm.and(:w, asm.disp(2, CELL_MASK), asm.d(2))
              asm.mulu(asm.disp(2, BITS), asm.d(2)) # D2: how far up its byte the column's bits are
              asm.move(:w, asm.disp(2, BYTE_SHIFT), asm.d(4))
              asm.move(:w, asm.d(0), asm.d(5))
              asm.lsr(:w, asm.d(4), asm.d(5)) # D5: its byte along a row
              emit_ring_offset(asm, settings, column: 0, row: 7, into: 4, scratch: 1) # D4: its first cell in the copy
              asm.move(:w, asm.d(7), asm.d(1)) # D1: the row
              asm.moveq(VIEW_ROWS - 1, asm.d(3))
              asm.label("rt_big_column_row")
              asm.cmp(:w, asm.disp(2, ROWS), asm.d(1))
              asm.branch(:cc, "rt_big_column_row_done")
              asm.tst(:b, asm.idx(0, 0, 1, :w))
              asm.branch(:eq, "rt_big_column_row_done")
              asm.move(:w, asm.d(1), asm.d(0))
              asm.mulu(asm.disp(2, STRIDE), asm.d(0))
              asm.add(:l, asm.disp(2, CODES), asm.d(0))
              asm.movea(:l, asm.d(0), asm.a(1))
              asm.moveq(0, asm.d(0))
              asm.move(:b, asm.idx(1, 0, 5, :w), asm.d(0))
              asm.lsr(:w, asm.d(2), asm.d(0))
              asm.and(:w, asm.disp(2, CODE_MASK), asm.d(0))
              asm.branch(:eq, "rt_big_column_row_done")
              asm.add(:w, asm.d(0), asm.d(0))
              asm.movea(:l, asm.disp(2, WORDS), asm.a(1))
              asm.move(:w, asm.idx(1, 0, 0, :w), asm.idx(3, 0, 4, :w))
              asm.label("rt_big_column_row_done")
              asm.add(:w, asm.imm(ROW_BYTES), asm.d(4))
              asm.and(:w, asm.imm(last), asm.d(4))
              asm.addq(:w, 1, asm.d(1))
              asm.dbra(asm.d(3), "rt_big_column_row")
              asm.label(done)
            end

            # rt_big_upload: what each big layer's copy gathered, sent to its plane in the blank.
            def emit_upload(asm, memory, settings)
              asm.label("rt_big_upload")
              emit_pads_settled_before_upload(asm, memory, settings) if settings.samples
              # A full queue of cells also writes the maps in the middle of a pass
              # (Tiles#emit_queue_written_early), when there is nothing here to send, so a layer
              # with nothing is passed over with no register touched.
              settings.layers.each do |layer|
                state = memory[STATE] + (layer * STATE_BYTES)
                asm.tst(:w, asm.abs_l(state, PLAN))
                asm.branch(:eq, "rt_big_upload_next_#{layer}")
                asm.lea(asm.abs_l(state), asm.a(4))
                asm.lea(asm.abs_l(memory[copy_name(layer)]), asm.a(3))
                asm.move(:w, asm.imm(Tiles::PLANE_A_AT + (layer * (Tiles::PLANE_B_AT - Tiles::PLANE_A_AT))), asm.d(6))
                asm.bsr("rt_big_upload_layer")
                asm.label("rt_big_upload_next_#{layer}")
              end
              asm.bsr("rt_big_upload_views") if settings.samples
              asm.rts
              emit_upload_layer(asm, settings)
              emit_column_sent(asm, settings)
              emit_row_sent(asm, settings)
              emit_views_sent(asm, memory, settings) if settings.samples
            end

            # The processor's writes of a big map can outlast what a recording has read ahead, so a
            # read of the controllers left pending is made first (ControllerRead).
            def emit_pads_settled_before_upload(asm, memory, settings)
              at = ->(name, plus = 0) { asm.disp(5, memory.displacement(name) + plus) }
              none = "rt_big_upload_nothing"
              some = "rt_big_upload_something"
              settings.layers.each do |layer|
                asm.tst(:w, asm.abs_l(memory[STATE] + (layer * STATE_BYTES), PLAN))
                asm.branch(:ne, some)
              end
              asm.bra(none)
              asm.label(some)
              ControllerRead.emit_before_stage(asm, at, bytes: nil)
              asm.label(none)
            end

            # A4 is the layer's state, A3 its copy and D6 where its plane's map is in video memory.
            def emit_upload_layer(asm, settings)
              h = Console::GenesisHardware
              increment = ->(bytes) { h::VDP_REGISTER | (h::REG_INCREMENT << 8) | bytes }
              asm.label("rt_big_upload_layer")
              asm.move(:w, asm.disp(4, PLAN), asm.d(0))
              asm.cmp(:w, asm.imm(2), asm.d(0))
              # A whole view the processor writes waits for the other layer's (rt_big_upload_views).
              asm.branch(:eq, settings.samples ? "rt_big_uploaded" : "rt_big_upload_whole")
              asm.clr(:w, asm.disp(4, PLAN))
              asm.lea(asm.abs_l(h::VDP_CONTROL), asm.a(1))
              asm.lea(asm.abs_l(h::VDP_DATA), asm.a(2))
              asm.move(:w, asm.disp(4, COLUMN_COUNT), asm.d(5))
              asm.branch(:eq, "rt_big_upload_rows")
              asm.move(:w, asm.imm(increment.call(ROW_BYTES)), asm.ind(1))
              asm.move(:w, asm.disp(4, FIRST_COLUMN), asm.d(4))
              asm.subq(:w, 1, asm.d(5))
              asm.label("rt_big_upload_column")
              asm.bsr("rt_big_column_sent")
              asm.addq(:w, 1, asm.d(4))
              asm.dbra(asm.d(5), "rt_big_upload_column")
              asm.move(:w, asm.imm(increment.call(2)), asm.ind(1))
              asm.label("rt_big_upload_rows")
              asm.move(:w, asm.disp(4, ROW_COUNT), asm.d(5))
              asm.branch(:eq, "rt_big_uploaded")
              asm.move(:w, asm.disp(4, FIRST_ROW), asm.d(4))
              asm.subq(:w, 1, asm.d(5))
              asm.label("rt_big_upload_row")
              asm.bsr("rt_big_row_sent")
              asm.addq(:w, 1, asm.d(4))
              asm.dbra(asm.d(5), "rt_big_upload_row")
              asm.label("rt_big_uploaded")
              asm.rts
              emit_upload_whole(asm, settings) unless settings.samples
            end

            # The whole view, in a game that plays no recording: the plane's rows from the view's
            # first, each a row of the copy, copied by the chip in two runs, the rows from the
            # view's first to the plane's last and then from its first. The plan is cleared here.
            def emit_upload_whole(asm, settings)
              asm.label("rt_big_upload_whole")
              asm.clr(:w, asm.disp(4, PLAN))
              asm.move(:w, asm.disp(4, FIRST_ROW), asm.d(4))
              asm.move(:w, asm.imm(settings.rows), asm.d(5))
              asm.sub(:w, asm.d(4), asm.d(5)) # the rows from the view's first to the plane's last
              asm.cmp(:w, asm.imm(VIEW_ROWS), asm.d(5))
              asm.branch(:ls, "rt_big_upload_whole_first")
              asm.moveq(VIEW_ROWS, asm.d(5))
              asm.label("rt_big_upload_whole_first")
              asm.bsr("rt_big_rows_copied")
              asm.moveq(VIEW_ROWS, asm.d(0))
              asm.sub(:w, asm.d(5), asm.d(0))
              asm.branch(:eq, "rt_big_uploaded")
              asm.move(:w, asm.d(0), asm.d(5))
              asm.moveq(0, asm.d(4))
              asm.label("rt_big_rows_copied") # D5 rows from the plane's row D4
              asm.moveq(0, asm.d(0))
              asm.move(:w, asm.d(4), asm.d(0))
              asm.lsl(:w, 7, asm.d(0))
              asm.lea(asm.idx(3, 0, 0, :w), asm.a(0))
              asm.add(:w, asm.d(6), asm.d(0))
              asm.moveq(0, asm.d(1))
              asm.move(:w, asm.d(5), asm.d(1))
              asm.lsl(:w, 6, asm.d(1)) # PLANE_COLUMNS words a row
              asm.movem_push(:l, :a3)
              asm.jsr(asm.abs_l("rt_vram_copy"))
              asm.movem_pop(:l, :a3)
              asm.rts
            end

            # rt_big_upload_views: the whole views of a game that plays recordings, written by the
            # processor a row at a time, a row of each layer in turn from the top of the view, so
            # every row is in before the screen comes to draw it. What is the same for every row of
            # a layer is worked out once, so most of the time goes on the cells themselves.
            #
            # For layer 0 and then 1: D2 and D3 how far into the copy the next row is, D4 and D5 the
            # chip's command for that layer's first part in the ring's first row, A3 and A4 where
            # that part starts in the copy's first row.
            def emit_views_sent(asm, memory, settings)
              h = Console::GenesisHardware
              asm.label("rt_big_upload_views")
              asm.lea(asm.abs_l(h::VDP_CONTROL), asm.a(1))
              asm.lea(asm.abs_l(h::VDP_DATA), asm.a(2))
              settings.layers.each { |layer| emit_view_send_set_up(asm, memory, layer) }
              emit_leave_when_no_view_planned(asm, memory, settings)
              asm.moveq(VIEW_ROWS - 1, asm.d(7))
              asm.label("rt_big_upload_views_row")
              settings.layers.each { |layer| emit_view_row_sent(asm, memory, settings, layer) }
              asm.dbra(asm.d(7), "rt_big_upload_views_row")
              asm.label("rt_big_upload_views_done")
              asm.rts
              emit_cells_entry(asm)
              emit_cells_sent(asm)
            end

            # What a row of layer +layer+'s view takes, if its whole view is planned. The plan is
            # cleared here.
            def emit_view_send_set_up(asm, memory, layer)
              send = memory[SEND] + (layer * SEND_BYTES)
              offset, command, source = view_send_registers(asm, layer)
              done = "rt_big_upload_views_set_#{layer}"
              asm.clr(:l, asm.abs_l(send, SEND_FIRST))
              asm.lea(asm.abs_l(memory[STATE] + (layer * STATE_BYTES)), asm.a(0))
              asm.cmp(:w, asm.imm(PLAN_WHOLE), asm.disp(0, PLAN))
              asm.branch(:ne, done)
              asm.clr(:w, asm.disp(0, PLAN))
              asm.move(:w, asm.disp(0, COLUMN + 2), asm.d(0))
              asm.and(:w, asm.imm(PLANE_COLUMNS - 1), asm.d(0))
              asm.moveq(PLANE_COLUMNS, asm.d(6))
              asm.sub(:w, asm.d(0), asm.d(6)) # the cells to the plane's row's end
              asm.cmp(:w, asm.imm(WHOLE_CELLS), asm.d(6))
              asm.branch(:ls, "rt_big_upload_views_first_#{layer}")
              asm.moveq(WHOLE_CELLS, asm.d(6))
              asm.label("rt_big_upload_views_first_#{layer}")
              asm.move(:w, asm.d(6), asm.d(1))
              asm.bsr("rt_big_cells_entry")
              asm.move(:l, asm.a(6), asm.abs_l(send, SEND_FIRST))
              asm.clr(:l, asm.abs_l(send, SEND_REST))
              asm.moveq(WHOLE_CELLS, asm.d(1))
              asm.sub(:w, asm.d(6), asm.d(1))
              asm.branch(:eq, "rt_big_upload_views_rest_#{layer}")
              asm.bsr("rt_big_cells_entry")
              asm.move(:l, asm.a(6), asm.abs_l(send, SEND_REST))
              asm.label("rt_big_upload_views_rest_#{layer}")
              asm.moveq(0, offset)
              asm.move(:w, asm.disp(0, FIRST_ROW), offset)
              asm.lsl(:w, 7, offset)
              asm.add(:w, asm.d(0), asm.d(0))
              asm.lea(asm.abs_l(memory[copy_name(layer)]), source)
              asm.add(:w, asm.d(0), source)
              asm.moveq(0, command)
              asm.move(:w, asm.d(0), command)
              asm.swap(command)
              asm.add(:l, asm.imm(row_command(layer)), command)
              asm.label(done)
            end

            def emit_leave_when_no_view_planned(asm, memory, settings)
              settings.layers.each do |layer|
                asm.tst(:l, asm.abs_l(memory[SEND] + (layer * SEND_BYTES), SEND_FIRST))
                asm.branch(:ne, "rt_big_upload_views_planned")
              end
              asm.bra("rt_big_upload_views_done")
              asm.label("rt_big_upload_views_planned")
            end

            # The next row of layer +layer+'s view: its first part, then the rest of the plane's row
            # from its start. D0 and A0 are used.
            def emit_view_row_sent(asm, memory, settings, layer)
              send = memory[SEND] + (layer * SEND_BYTES)
              offset, command, source = view_send_registers(asm, layer)
              none = "rt_big_upload_views_none_#{layer}"
              whole = "rt_big_upload_views_whole_#{layer}"
              asm.move(:l, asm.abs_l(send, SEND_FIRST), asm.d(0))
              asm.branch(:eq, none)
              asm.movea(:l, asm.d(0), asm.a(6))
              asm.move(:l, offset, asm.d(0))
              asm.swap(asm.d(0)) # the row's address is the command's upper word
              asm.add(:l, command, asm.d(0))
              asm.move(:l, asm.d(0), asm.ind(1))
              asm.lea(asm.idx(source.reg, 0, offset.reg, :w), asm.a(0))
              asm.jsr(asm.ind(6))
              asm.move(:l, asm.abs_l(send, SEND_REST), asm.d(0))
              asm.branch(:eq, whole)
              asm.movea(:l, asm.d(0), asm.a(6))
              asm.lea(asm.abs_l(memory[copy_name(layer)]), asm.a(0))
              asm.add(:w, offset, asm.a(0))
              asm.move(:l, offset, asm.d(0))
              asm.swap(asm.d(0))
              asm.add(:l, asm.imm(row_command(layer)), asm.d(0))
              asm.move(:l, asm.d(0), asm.ind(1))
              asm.jsr(asm.ind(6))
              asm.label(whole)
              asm.add(:w, asm.imm(ROW_BYTES), offset)
              asm.and(:w, asm.imm((settings.rows * ROW_BYTES) - 1), offset)
              asm.label(none)
            end

            def view_send_registers(asm, layer) = [asm.d(2 + layer), asm.d(4 + layer), asm.a(3 + layer)]

            # The command that points the chip at the start of layer +layer+'s map, to write there.
            # A row further on adds its bytes to the upper word; the maps are in the last quarter
            # of video memory, so the lower word is fixed.
            def row_command(layer)
              plane = Tiles::PLANE_A_AT + (layer * (Tiles::PLANE_B_AT - Tiles::PLANE_A_AT))
              (Console::GenesisHardware::WRITE_VRAM & 0xFFFF_0000) | ((plane & 0x3FFF) << 16) | (Tiles.cell_command & 0xFFFF)
            end

            # rt_big_cells_entry: A6 where the copying code is entered for D1 cells (one or more) to
            # the chip's data port. D1 is used.
            def emit_cells_entry(asm)
              asm.label("rt_big_cells_entry")
              asm.lsr(:w, 1, asm.d(1)) # long words, the carry set for an odd cell
              asm.branch(:cs, "rt_big_cells_entry_odd")
              asm.lea(asm.abs_l("rt_big_cells_sent_even_end"), asm.a(6))
              asm.bra("rt_big_cells_entry_back")
              asm.label("rt_big_cells_entry_odd")
              asm.lea(asm.abs_l("rt_big_cells_sent_odd_end"), asm.a(6))
              asm.label("rt_big_cells_entry_back")
              asm.add(:w, asm.d(1), asm.d(1)) # an instruction a long word, two bytes each
              asm.sub(:w, asm.d(1), asm.a(6))
              asm.rts
            end

            # rt_big_cells_sent_even and rt_big_cells_sent_odd: cells from A0 written to the chip's
            # data port (A2), entered as far before the end as there are long words to write.
            def emit_cells_sent(asm)
              asm.label("rt_big_cells_sent")
              (WHOLE_CELLS / 2).times { asm.move(:l, asm.post(0), asm.ind(2)) }
              asm.label("rt_big_cells_sent_even_end")
              asm.rts
              (WHOLE_CELLS / 2).times { asm.move(:l, asm.post(0), asm.ind(2)) }
              asm.label("rt_big_cells_sent_odd_end")
              asm.move(:w, asm.post(0), asm.ind(2))
              asm.rts
            end

            # rt_big_column_sent: the plane's column D4 (counted round 64) written down from the
            # copy, the chip's address moving a plane row on after each word. D1, D0 and A0 are
            # used.
            def emit_column_sent(asm, settings)
              asm.label("rt_big_column_sent")
              asm.move(:w, asm.d(4), asm.d(1))
              asm.and(:w, asm.imm(PLANE_COLUMNS - 1), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              emit_address(asm, offset: 1)
              asm.lea(asm.idx(3, 0, 1, :w), asm.a(0))
              settings.rows.times { |row| asm.move(:w, asm.disp(0, row * ROW_BYTES), asm.ind(2)) }
              asm.rts
            end

            # rt_big_row_sent: the plane's row D4 (counted round its rows) written from the copy.
            # D0, D1 and A0 are used.
            def emit_row_sent(asm, settings)
              asm.label("rt_big_row_sent")
              asm.move(:w, asm.d(4), asm.d(1))
              asm.and(:w, asm.imm(settings.rows - 1), asm.d(1))
              asm.lsl(:w, 7, asm.d(1))
              emit_address(asm, offset: 1)
              asm.lea(asm.idx(3, 0, 1, :w), asm.a(0))
              (ROW_BYTES / 4).times { asm.move(:l, asm.post(0), asm.ind(2)) }
              asm.rts
            end

            # The chip pointed at D register +offset+ bytes past the plane's map (D6), to write
            # there. The maps are in the last quarter of video memory, so the command's second word
            # is fixed.
            def emit_address(asm, offset:)
              asm.move(:w, asm.d(6), asm.d(0))
              asm.add(:w, asm.d(offset), asm.d(0))
              asm.and(:w, asm.imm(0x3FFF), asm.d(0))
              asm.or(:w, asm.imm(Console::GenesisHardware::WRITE_VRAM >> 16), asm.d(0))
              asm.move(:w, asm.d(0), asm.ind(1))
              asm.move(:w, asm.imm(Tiles.cell_command & 0xFFFF), asm.ind(1))
            end
          end
        end
      end
    end
  end
end
