# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # A map bigger than the color's grid. The console draws its background from a grid of
          # 32×32 cells that wraps round, 256 pixels each way, and its screen shows 20×18 of them —
          # 21×19 once the view is part way across a cell. So a bigger map is kept whole in the
          # cartridge (GBC::Art#big_map: each cell's tile and its colours, a row to a section), and
          # the cells the view is over are put in the grid as the view moves. Where a cell of the map
          # lands in the grid is its column and row, each counted round 32, so the grid always holds
          # the view's cells however far across the map the view is.
          #
          # The blank is too short to work cells out in, so that is done in the pass, as the game
          # moves the view (rt_background_scroll), into a copy of the grid in work memory (+buffer+,
          # laid out as GBC::Art lays out a grid). A view one cell along brings in one column and one
          # row, which go in a list (+staged+) the blank copies into the console's grid; anything
          # further — a jump, or the map just put up — is the whole view, and the whole copy goes in
          # by the console's own copying, as a grid put up does (Runtime::Picture's MAP_JOB), the frame
          # waiting for it.
          #
          # A cell past the map's edge is nothing, the backdrop — unless the map fits a grid of 64
          # cells each way and its background's maps are of one size, which comes round as the
          # interpreter's grid does (Reference#paint_background_window): a column past the grid's
          # last, 32 or 64 by the map's size, is its first again, and a row the same. A cell of the
          # grid past the map's own is nothing.
          module BigMaps
            STATE = "rt big map"
            ON = 0 # 1 while a big map is up
            MAP = 1 # Where its table of rows is (GBC::Art#big_map), and 1 if it comes round past its edges
            REPEATS = 3
            COLS = 4
            ROWS = 5
            WANT = 6 # The view's top-left cell, x then y, 16 bits each, below nought allowed
            DRAWN = 10 # The one the grid holds the cells around
            VALID = 14 # 1 once the grid holds a whole view
            STAGING = 15 # 1 while cells worked out go in the list for the blank too
            CELL = 16 # The cell being worked out, x then y
            COUNT = 20
            ALONG_Y = 21 # 1 to step down a column, 0 along a row
            STEP_X = 22
            STEP_Y = 23
            # The view's columns as the whole view is worked out (rt_big_whole), the same for every
            # row: how many are left of the map, on it, and right of it, and the map's column the
            # ones on it start at.
            LEAD = 24
            RUN = 25
            TRAIL = 26
            START = 27
            # For a map that comes round past its edges, the grid's columns and rows each come round
            # at, less one (31 or 63); nought for a map that stops at its edges.
            COL_WRAP = 28
            ROW_WRAP = 29
            # The view's columns past the grid's last column, from its first: on the map, then not.
            RUN2 = 30
            TRAIL2 = 31
            # Not nought where the blank missed some of the list's cells (rt_big_view).
            VIEW_MISSED = 32
            BYTES = 33

            # The cells the screen shows, across and down, with the one the view is part way into.
            VIEW_COLS = (Console::GBCHardware::SCREEN_WIDTH / 8) + 1
            VIEW_ROWS = (Console::GBCHardware::SCREEN_HEIGHT / 8) + 1

            # Bytes an entry of the big maps' table takes: where its rows are, a byte unused, its size.
            # A game with a bent big map has one byte more, its margin (#Columns).
            ENTRY_BYTES = 5

            # ### The columns a bent row reads
            #
            # A row bent with `scroll_each_row` starts before the screen's first column, or ends
            # past its last. So a background that bends keeps BENT_MARGIN columns more on each side
            # of the screen's own, which covers a bend of 8 pixels each way. A view that moves a
            # cell sideways still brings in one column. A row brought in is two cells longer.
            BENT_MARGIN = 1
            # In a game with a bent big map, what the big map up keeps, written as it is put up:
            # its margin (nought for one that does not bend), its columns, and how many cells in
            # the list for the blank leave no room for a column and a row. SIDES_STALE is not
            # nought once a map wider than the screen has been up, and NARROW is 1 while a bent map
            # no wider than it is up (#emit_sides_cleared).
            BEND_VIEW = "rt big map columns"
            MARGIN = 0
            KEPT_COLUMNS = 1
            NO_ROOM = 2
            SIDES_STALE = 3
            NARROW = 4
            BEND_BYTES = 5

            # The copy of the grid: the cells' tiles, then their colours. It starts on a multiple of
            # 32 (BUFFER_ALIGN), so a row of it is one high byte and a column the low byte's bottom five
            # bits (rt_big_whole); the console's copying wants a multiple of 16 of it besides.
            BUFFER_BYTES = 2048
            BUFFER_ALIGN = 32

            # The list for the blank: how many, then each cell's place in the grid, tile and colours.
            STAGED = "the cells for the blank"
            STAGED_MOST = 64
            # Cells in the list that leave no room for the column and the row a moved view writes.
            STAGED_NO_ROOM_FOR_EDGES = STAGED_MOST - VIEW_COLS - VIEW_ROWS + 1
            STAGED_BYTES = 1 + (STAGED_MOST * 4)

            # How many columns of a big map's view the grid keeps, as the runtime's code asks for
            # it. In a game with no bent big map it is the screen's, written into the code (+at+
            # is nil). Else it is read from BEND_VIEW at +at+, since the maps differ.
            Columns = Data.define(:at) do
              def self.of(memory) = new(memory.reserved?(BEND_VIEW) ? memory[BEND_VIEW] : nil)

              def read_from_memory? = !at.nil?

              def entry_bytes = read_from_memory? ? ENTRY_BYTES + 1 : ENTRY_BYTES

              # A = the columns.
              def emit_load(asm) = asm.load(:a, read_from_memory? ? [at + KEPT_COLUMNS] : VIEW_COLS)

              # A = the columns less one: the last column's place.
              def emit_load_last(asm)
                return asm.load(:a, VIEW_COLS - 1) unless read_from_memory?

                emit_load(asm)
                asm.dec(:a)
              end

              # Compare A with the columns. HL is used where they are read from memory.
              def emit_compare(asm)
                return asm.cp_a(VIEW_COLS) unless read_from_memory?

                asm.load(:hl, at + KEPT_COLUMNS)
                asm.cp_a([:hl])
              end

              # Compare A, the cells in the list, with the number that leaves no room for a column
              # and a row. HL is used where it is read from memory.
              def emit_compare_no_room(asm)
                return asm.cp_a(STAGED_NO_ROOM_FOR_EDGES) unless read_from_memory?

                asm.load(:hl, at + NO_ROOM)
                asm.cp_a([:hl])
              end

              # A held to no more than the columns. +label+ is a label of the caller's own. C is
              # used where they are read from memory.
              def emit_at_most(asm, label)
                if read_from_memory?
                  asm.load(:c, :a)
                  emit_load(asm)
                  asm.cp_a(:c)
                  asm.jump_relative(:c, label)
                  asm.load(:a, :c)
                else
                  asm.cp_a(VIEW_COLS)
                  asm.jump_relative(:c, label)
                  emit_load(asm)
                end
                asm.label(label)
              end
            end

            module_function

            def reserve(memory) = memory.reserve(STATE, BYTES)

            # +buffer+ and +staged+ are where the copy of the grid and the list for the blank are,
            # or nil for a game with no map bigger than the grid. +repeats+ for a game with a big
            # map that comes round past its edges. +scrolls+ for a game that moves a view, and
            # +held+ for one that puts a big map up where a scroll follows at once
            # (rt_big_put_up_held), +drops_cells+ for one whose put up takes out the cells still to
            # write (rt_picture_cells_drop), and +timed_sound+ for one with a sound driver or a
            # recording (#emit_return_if_not_moved).
            def emit(asm, memory, buffer: nil, staged: nil, repeats: false, scrolls: false, held: false,
                     timed_sound: false, drops_cells: false)
              at = memory[STATE]
              columns = Columns.of(memory)
              emit_want(asm, columns)
              return emit_none(asm) unless buffer

              emit_put_up(asm, memory, at, buffer, repeats, held, columns, drops_cells: drops_cells)
              emit_copy_in(asm, at, columns)
              emit_set(asm, at, staged, repeats, columns)
              emit_prepare(asm, memory, at, buffer, staged, scrolls, timed_sound, columns)
              emit_cells(asm, at, buffer, staged, repeats)
              emit_whole(asm, at, buffer, repeats, columns)
              emit_view(asm, at, staged)
            end

            # In the blank: a jump to +label+ where cells are still in the list, which is where the
            # display began to draw before they were all in (rt_big_view).
            def emit_jump_if_cells_wait(asm, memory, label)
              return unless memory.reserved?(STAGED)

              asm.load(:a, [memory[STAGED]])
              asm.and_a(:a)
              asm.jump_relative(:nz, label)
            end

            # At the top of rt_upload: where the blank before missed cells, it goes straight to
            # +rest+, past what that blank sent. The scroll and the first row's bend are then set
            # while the blank lasts, and the cells missed go in right after (#emit_view_if_missed).
            def emit_jump_if_cells_missed(asm, memory, rest)
              return unless memory.reserved?(STAGED)

              asm.load(:a, [memory[STATE] + VIEW_MISSED])
              asm.and_a(:a)
              asm.jump_relative(:nz, rest)
            end

            # In the blank, past the scroll and the first row's bend: the cells a blank missed
            # (rt_big_view), ahead of all that is left to send. They can take until the display is
            # part way down the frame, so nothing that must be set before it draws comes after them.
            def emit_view_if_missed(asm, memory)
              return unless memory.reserved?(STAGED)

              asm.load(:a, [memory[STATE] + VIEW_MISSED])
              asm.and_a(:a)
              asm.call(:nz, "rt_big_view")
            end

            def emit_none(asm)
              asm.label("rt_big_prepare")
              asm.label("rt_big_view")
              asm.and_a(:a) # carry clear
              asm.ret
            end

            # rt_big_want: DE = the view's x or y in pixels, made the cell it is in.
            #
            # rt_big_want_x: the same for x, made the first column the grid keeps: the cell less the
            # margin. With no margin in the game it is rt_big_want.
            def emit_want(asm, columns)
              asm.label("rt_big_want_x") unless columns.read_from_memory?
              asm.label("rt_big_want")
              emit_cell_of_pixels(asm)
              asm.ret
              return unless columns.read_from_memory?

              # Written out again rather than called: it runs each time a game moves a view.
              asm.label("rt_big_want_x")
              emit_cell_of_pixels(asm)
              asm.load(:a, [columns.at + MARGIN])
              asm.and_a(:a)
              asm.ret(:z)
              asm.dec(:de) # the margin is one column
              asm.ret
            end

            # DE = a place in pixels, made the cell it is in.
            def emit_cell_of_pixels(asm)
              3.times do
                asm.sra(:d)
                asm.rr(:e)
              end
            end

            # rt_big_put_up(map): big map +map+ of the table (art_big_maps) up as declared — its view at
            # the top-left corner, from where the lowering then scrolls it to where the game has it
            # (SceneryWrites#emit_writes_on_put_up) — and its whole view worked out and put in.
            # Whatever grid was up is not any more.
            #
            # rt_big_show(map): the same with the view left where it is: the background handed
            # another of its maps (Reference#exec_show_map).
            #
            # rt_big_put_up_held(map): rt_big_put_up with no view worked out, for a put-up where the
            # lowering scrolls straight after: rt_background_scroll then works out the whole view
            # once, where the game has it, instead of at the corner first and there after. The blank
            # sends nothing of the view until that scroll has run, since only a wait sends it.
            def emit_put_up(asm, memory, at, buffer, repeats, held, columns, drops_cells:)
              asm.label("rt_big_put_up")
              asm.xor_a(:a)
              asm.load(:hl, at + WANT)
              4.times { asm.load([:hli], :a) }
              asm.load(:hl, memory[Picture::SCROLL])
              asm.load([:hli], :a)
              asm.load([:hl], :a)
              emit_put_up_at_margin(asm, at, columns) if columns.read_from_memory?
              asm.label("rt_big_show")
              asm.load_hl_sp(2)
              asm.load(:a, [:hl])
              # rt_big_show's work is a routine of its own where another put-up shares it.
              named = held || columns.read_from_memory?
              if named
                asm.call("rt_big_named")
                asm.jump("rt_big_prepare")
                if held
                  asm.label("rt_big_put_up_held")
                  asm.load_hl_sp(2)
                  asm.load(:a, [:hl])
                end
                asm.label("rt_big_named")
              end
              # The cells still to write on the grid replaced are not this map's.
              asm.call("rt_picture_cells_drop") if drops_cells
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:hl, "art_big_maps")
              columns.entry_bytes.times { asm.add_hl(:de) }
              asm.load(:de, at + MAP)
              asm.load(:b, ENTRY_BYTES)
              asm.call("rt_copy_b")
              if columns.read_from_memory?
                emit_columns_set(asm, columns)
                emit_sides_cleared(asm, at, buffer, columns)
              end
              emit_wraps_set(asm, at) if repeats
              asm.xor_a(:a)
              asm.load([at + VALID], :a)
              asm.load(:a, 0xFF)
              asm.load([memory[Picture::GRID_UP]], :a)
              asm.load([memory[Picture::GRID_KEPT]], :a) if memory.reserved?(Picture::GRID_KEPT) # no grid's cells now
              # Its view can put a cell in any row of the console's grid, so a grid put up after it
              # copies every row (Picture#emit_background).
              asm.load(:a, Art::GRID_CELLS)
              asm.load([memory[Picture::GRID_ROWS]], :a)
              asm.load([memory[Picture::GRID_ROWS] + Picture::GRID_ROWS_REACHED], :a)
              asm.load(:a, 1)
              asm.load([at + ON], :a)
              named ? asm.ret : asm.jump("rt_big_prepare")
            end

            # Of a put-up in a game with a bent big map: the map named (rt_big_named), and the view
            # at the corner started a margin left of it.
            def emit_put_up_at_margin(asm, at, columns)
              asm.load_hl_sp(2)
              asm.load(:a, [:hl])
              asm.call("rt_big_named")
              asm.load(:a, [columns.at + MARGIN])
              asm.cpl
              asm.inc(:a) # nought, or 0xFF: minus one, both bytes of it
              asm.load([at + WANT], :a)
              asm.load([at + WANT + 1], :a)
              asm.jump("rt_big_prepare")
            end

            # What BEND_VIEW holds for the map just named, from the byte after its entry, which HL
            # points at: its margin, the screen's columns with a margin each side, and the cells in
            # the list that leave no room for one of those and a column.
            def emit_columns_set(asm, columns)
              asm.load(:a, [:hl])
              asm.load([columns.at + MARGIN], :a)
              asm.add_a(:a)
              asm.add_a(VIEW_COLS)
              asm.load([columns.at + KEPT_COLUMNS], :a)
              asm.load(:c, :a)
              asm.load(:a, STAGED_MOST - VIEW_ROWS + 1)
              asm.sub_a(:c)
              asm.load([columns.at + NO_ROOM], :a)
            end

            # A map no wider than the screen has nothing off its sides, so while one that bends is
            # up, the copy's columns past the screen's own must hold nothing, to the grid's last:
            # its rows are brought in without them (#emit_side_columns_skipped), and a row bent
            # far enough shows them. A wider map that was up before leaves its cells there.
            #
            # It also sets NARROW, 1 for a bent map no wider than the screen, else nought.
            def emit_sides_cleared(asm, at, buffer, columns)
              asm.load(:a, [at + COLS])
              asm.cp_a(VIEW_COLS + 1)
              asm.jump_relative(:c, "rt_big_sides_narrow")
              asm.load(:a, 1)
              asm.load([columns.at + SIDES_STALE], :a)
              asm.xor_a(:a)
              asm.load([columns.at + NARROW], :a)
              asm.jump_relative("rt_big_sides_done")
              asm.label("rt_big_sides_narrow")
              asm.load(:a, [columns.at + MARGIN])
              asm.load([columns.at + NARROW], :a) # the margin of a bent map is one column
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_big_sides_done")
              asm.load(:a, [columns.at + SIDES_STALE])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_big_sides_done")
              asm.xor_a(:a)
              asm.load([columns.at + SIDES_STALE], :a)
              asm.load(:hl, buffer + VIEW_COLS)
              asm.load(:de, VIEW_COLS) # from past a row's last cell to the next row's first of these
              asm.load(:b, Art::GRID_CELLS * 2) # the rows of tiles, then the rows of colours
              asm.label("rt_big_sides_row")
              (Art::GRID_CELLS - VIEW_COLS).times { asm.load([:hli], :a) }
              asm.add_hl(:de)
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_big_sides_row")
              asm.label("rt_big_sides_done")
            end

            # In rt_big_prepare, B = the row of the view coming in: for a bent map no wider than
            # the screen, seen from its first column, the screen's own columns alone are brought
            # in. The columns beside them are off the map and hold nothing already
            # (#emit_sides_cleared), so the row brings in the cells an unbent one does.
            #
            # A bent big map always comes round, at 32 columns when it is this narrow, as the
            # grid does. So "from its first column" is the margin's column landing on the grid's
            # last: WANT plus one, counted round 32, is nought.
            def emit_side_columns_skipped(asm, at, columns)
              asm.load(:a, [at + WANT])
              asm.inc(:a)
              asm.and_a(31)
              asm.jump_relative(:nz, "rt_big_prepare_row")
              asm.load(:a, [columns.at + NARROW])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_big_prepare_row")
              asm.call("rt_big_from_want") # A = 1: one across, past the margin's column
              asm.load(:a, VIEW_COLS)
              asm.load(:b, 0)
              asm.jump("rt_big_cells")
              asm.label("rt_big_prepare_row")
            end

            # COL_WRAP and ROW_WRAP for the map just named: for one that comes round, the grid's size
            # each way less one, 31 for up to 32 cells and 63 past (IR::TileMap.grid); nought for
            # one that stops at its edges.
            def emit_wraps_set(asm, at)
              asm.load(:a, [at + REPEATS])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_big_wraps_none")
              [[COLS, COL_WRAP], [ROWS, ROW_WRAP]].each do |size, wrap|
                asm.load(:a, [at + size])
                asm.cp_a(Art::GRID_CELLS + 1)
                asm.load(:a, Art::GRID_CELLS - 1)
                asm.jump_relative(:c, "rt_big_wrap_#{wrap}")
                asm.load(:a, (Art::GRID_CELLS * 2) - 1)
                asm.label("rt_big_wrap_#{wrap}")
                asm.load([at + wrap], :a)
              end
              asm.jump_relative("rt_big_wraps_done")
              asm.label("rt_big_wraps_none")
              asm.load([at + COL_WRAP], :a)
              asm.load([at + ROW_WRAP], :a)
              asm.label("rt_big_wraps_done")
            end

            # A big map the game changes (`set_tile`) is kept in work memory while it is up, so a cell
            # changed stays changed as the view moves away and back; put up again it is as declared.
            #
            # rt_big_copy_in(map, to): big map +map+ of the table, from the cartridge, a row after
            # another into work memory at +to+.
            def emit_copy_in(asm, at, columns)
              asm.label("rt_big_copy_in")
              asm.load_hl_sp(6)
              asm.load(:a, [:hl])
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:hl, "art_big_maps")
              columns.entry_bytes.times { asm.add_hl(:de) }
              asm.load(:a, [:hli]) # where its rows are
              asm.load([at + CELL], :a)
              asm.load(:a, [:hli])
              asm.load([at + CELL + 1], :a)
              asm.inc(:hl)
              asm.load(:a, [:hli]) # a row's bytes: its columns × 2
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:a, [:hl])
              asm.load([at + COUNT], :a)
              asm.load(:h, :d)
              asm.load(:l, :e)
              asm.add_hl(:hl)
              asm.load(:a, :l)
              asm.load([at + CELL + 2], :a)
              asm.load(:a, :h)
              asm.load([at + CELL + 3], :a)
              asm.load_hl_sp(2)
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hl])
              asm.load(:d, :a)
              asm.push(:de)
              asm.label("rt_big_copy_in_row")
              asm.load(:a, [at + CELL])
              asm.load(:l, :a)
              asm.load(:a, [at + CELL + 1])
              asm.load(:h, :a)
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:a, [:hli])
              asm.load(:b, :a)
              asm.load(:a, [:hli])
              asm.select_rom_bank
              asm.load(:a, :l)
              asm.load([at + CELL], :a)
              asm.load(:a, :h)
              asm.load([at + CELL + 1], :a)
              asm.load(:h, :b)
              asm.load(:l, :c)
              asm.load(:a, [at + CELL + 2])
              asm.load(:c, :a)
              asm.load(:a, [at + CELL + 3])
              asm.load(:b, :a)
              asm.pop(:de)
              asm.call("rt_copy_bc")
              asm.push(:de)
              asm.load(:hl, at + COUNT)
              asm.dec([:hl])
              asm.jump_relative(:nz, "rt_big_copy_in_row")
              asm.pop(:de)
              asm.jump("rt_bank_back")
            end

            # rt_big_set(col, row, cell): the cell of the big map up at (+col+, +row+) made +cell+ —
            # its tile in the low byte and its colours in the next — in work memory, and in the grid
            # too while the view is over it. A cell off the map changes nothing.
            def emit_set(asm, at, staged, repeats, columns)
              asm.label("rt_big_set")
              asm.load(:a, [at + ON])
              asm.and_a(:a)
              asm.ret(:z)
              # On the map: both at nought or above and below its size (the high bytes nought).
              [[10, COLS, CELL], [6, ROWS, CELL + 2]].each do |from, size, cell|
                asm.load_hl_sp(from + 1)
                asm.load(:a, [:hli])
                asm.or_a([:hl])
                asm.inc(:hl)
                asm.or_a([:hl])
                asm.ret(:nz)
                asm.load_hl_sp(from)
                asm.load(:a, [:hl])
                asm.load(:hl, at + size)
                asm.cp_a([:hl])
                asm.ret(:nc)
                asm.load([at + cell], :a)
                asm.xor_a(:a)
                asm.load([at + cell + 1], :a)
              end
              # Its two bytes in work memory: its row's place (the map's table of rows) + col × 2.
              asm.load(:a, [at + CELL + 2])
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.add_hl(:hl)
              asm.add_hl(:de)
              asm.load(:a, [at + MAP])
              asm.load(:e, :a)
              asm.load(:a, [at + MAP + 1])
              asm.load(:d, :a)
              asm.add_hl(:de)
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hl])
              asm.load(:d, :a)
              asm.load(:a, [at + CELL])
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.add_hl(:de)
              asm.push(:hl)
              asm.load_hl_sp(4) # the cell, past the place just pushed
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hl])
              asm.pop(:hl)
              asm.load([:hl], :e)
              asm.inc(:hl)
              asm.load([:hl], :a)
              # In the view the grid holds: column and row each less than the view's size past its corner
              # — counted round the grid, for a map that comes round past its edges.
              compare_columns = -> { columns.emit_compare(asm) }
              compare_rows = -> { asm.cp_a(VIEW_ROWS) }
              [[CELL, DRAWN, compare_columns, COL_WRAP], [CELL + 2, DRAWN + 2, compare_rows, ROW_WRAP]].each do |cell, drawn, compare_size, wrap|
                if repeats
                  asm.load(:a, [at + wrap])
                  asm.and_a(:a)
                  asm.jump_relative(:z, "rt_big_set_plain_#{wrap}")
                  asm.load(:b, :a)
                  asm.load(:a, [at + drawn])
                  asm.load(:c, :a)
                  asm.load(:a, [at + cell])
                  asm.sub_a(:c)
                  asm.and_a(:b)
                  compare_size.call
                  asm.ret(:nc)
                  asm.jump_relative("rt_big_set_seen_#{wrap}")
                  asm.label("rt_big_set_plain_#{wrap}")
                end
                asm.load(:a, [at + drawn])
                asm.load(:c, :a)
                asm.load(:a, [at + drawn + 1])
                asm.load(:b, :a)
                asm.load(:a, [at + cell])
                asm.sub_a(:c)
                asm.load(:c, :a)
                asm.load(:a, 0)
                asm.sbc_a(:b)
                asm.ret(:nz)
                asm.load(:a, :c)
                compare_size.call
                asm.ret(:nc)
                asm.label("rt_big_set_seen_#{wrap}") if repeats
              end
              asm.load(:a, [staged])
              asm.cp_a(STAGED_MOST)
              asm.jump(:nc, "rt_big_prepare_whole")
              asm.load(:a, 1)
              asm.load([at + STAGING], :a)
              asm.load(:b, 0)
              asm.jump("rt_big_cells")
            end

            # A return where the view's cell (WANT) is the one the grid holds (DRAWN), its x and y
            # two bytes each. A list too long to leave room for a column and a row works out the
            # whole view here as it does for a view that moved: it goes in by the console's copy,
            # where the processor writes a list's cells one at a time.
            #
            # ### Why sound on a timer changes this
            #
            # The console's copy can need the display off, and the display switched off and on
            # starts the screen's frame over (Pan Docs, "LCD Control"). Sound that keeps its time
            # by the frames counted from the first one then runs late. So beside such sound
            # (+timed_sound+) the cells stay in the list for the blank, however many.
            def emit_return_if_not_moved(asm, at, staged, timed_sound, columns)
              asm.load(:hl, at + WANT)
              asm.load(:de, at + DRAWN)
              4.times do |byte|
                if byte.positive?
                  asm.inc(:hl)
                  asm.inc(:de)
                end
                asm.load(:a, [:de])
                asm.cp_a([:hl])
                asm.jump_relative(:nz, "rt_big_prepare_moved")
              end
              emit_return_unless_whole_view(asm, staged, timed_sound, columns)
              asm.label("rt_big_prepare_moved")
            end

            def emit_return_unless_whole_view(asm, staged, timed_sound, columns)
              return asm.ret if timed_sound

              asm.load(:a, [staged])
              columns.emit_compare_no_room(asm)
              asm.ret(:c)
              asm.jump("rt_big_prepare_whole")
            end

            # rt_big_prepare, in the pass: what the view's move needs worked out — one column and one
            # row for a cell's move, the whole view for anything else.
            #
            # In a game that moves a view (+scrolls+), a view still on the cell the grid holds
            # returns at once (#emit_return_if_not_moved). Most passes of a smooth scroll stay on
            # one cell, and so does the second scroll of a pass that put the map up.
            def emit_prepare(asm, memory, at, buffer, staged, scrolls, timed_sound, columns)
              asm.label("rt_big_prepare")
              asm.load(:a, [at + ON])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:a, [at + VALID])
              asm.and_a(:a)
              asm.jump(:z, "rt_big_prepare_whole")
              emit_return_if_not_moved(asm, at, staged, timed_sound, columns) if scrolls
              [[WANT, DRAWN, STEP_X], [WANT + 2, DRAWN + 2, STEP_Y]].each do |want, drawn, step|
                asm.load(:hl, at + want)
                asm.load(:de, at + drawn)
                asm.call("rt_big_step")
                asm.load([at + step], :a)
                asm.cp_a(2)
                asm.jump(:z, "rt_big_prepare_whole")
              end
              # Room in the list for a column and a row, or the whole view after all.
              asm.load(:a, [staged])
              columns.emit_compare_no_room(asm)
              asm.jump(:nc, "rt_big_prepare_whole")
              asm.call("rt_big_drawn_is_wanted")
              asm.load(:a, 1)
              asm.load([at + STAGING], :a)
              # One cell across: the column coming into view, at the left or past the right.
              asm.load(:a, [at + STEP_X])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_big_prepare_down")
              asm.cp_a(1)
              asm.load(:a, 0)
              asm.jump_relative(:nz, "rt_big_prepare_left")
              columns.emit_load_last(asm)
              asm.label("rt_big_prepare_left")
              asm.load(:b, 0)
              asm.call("rt_big_from_want")
              asm.load(:a, VIEW_ROWS)
              asm.load(:b, 1)
              asm.call("rt_big_cells")
              asm.label("rt_big_prepare_down")
              # One cell down: the row coming into view, at the top or past the bottom.
              asm.load(:a, [at + STEP_Y])
              asm.and_a(:a)
              asm.ret(:z)
              asm.cp_a(1)
              asm.load(:b, 0)
              asm.jump_relative(:nz, "rt_big_prepare_top")
              asm.load(:b, VIEW_ROWS - 1)
              asm.label("rt_big_prepare_top")
              emit_side_columns_skipped(asm, at, columns) if columns.read_from_memory?
              asm.xor_a(:a)
              asm.call("rt_big_from_want")
              columns.emit_load(asm)
              asm.load(:b, 0)
              asm.jump("rt_big_cells")

              # The whole view into the copy, row by row, and the whole copy put up from the next
              # blank on.
              asm.label("rt_big_prepare_whole")
              asm.call("rt_big_drawn_is_wanted")
              asm.xor_a(:a)
              asm.load([at + STAGING], :a)
              asm.load([staged], :a) # the whole copy goes in: nothing left to copy cell by cell
              asm.load([at + VIEW_MISSED], :a)
              asm.inc(:a)
              asm.load([at + VALID], :a)
              asm.call("rt_big_whole")
              job = memory[Picture::MAP_JOB]
              asm.load(:a, buffer & 0xFF)
              asm.load([job + 1], :a)
              asm.load(:a, buffer >> 8)
              asm.load([job + 2], :a)
              asm.xor_a(:a)
              asm.load([job + 3], :a)
              asm.load(:a, Console::GBCHardware::TILE_MAP0 >> 8)
              asm.load([job + 4], :a)
              asm.load_high(:a, Memory::CURRENT_BANK)
              asm.load([job + 5], :a)
              asm.load(:a, 32)
              asm.load([job], :a)
              asm.ret

              # rt_big_step: HL = a wanted cell's x or y, DE = the drawn one's: A = 0 the same, 1 one
              # further, 0xFF one back, 2 any further than that.
              asm.label("rt_big_step")
              asm.load(:a, [:de])
              asm.load(:c, :a)
              asm.inc(:de)
              asm.load(:a, [:de])
              asm.load(:b, :a)
              asm.load(:a, [:hli])
              asm.sub_a(:c)
              asm.load(:c, :a)
              asm.load(:a, [:hl])
              asm.sbc_a(:b)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_big_step_back")
              asm.load(:a, :c)
              asm.cp_a(2)
              asm.ret(:c)
              asm.load(:a, 2)
              asm.ret
              asm.label("rt_big_step_back")
              asm.inc(:a)
              asm.jump_relative(:nz, "rt_big_step_far")
              asm.load(:a, :c)
              asm.cp_a(0xFF)
              asm.ret(:z)
              asm.label("rt_big_step_far")
              asm.load(:a, 2)
              asm.ret

              asm.label("rt_big_drawn_is_wanted")
              asm.load(:hl, at + WANT)
              asm.load(:de, at + DRAWN)
              asm.load(:b, 4)
              asm.jump("rt_copy_b")

              # rt_big_from_want: the cell to work out from is A across and B down from the view's.
              asm.label("rt_big_from_want")
              [[WANT, CELL, :a], [WANT + 2, CELL + 2, :b]].each do |want, cell, by|
                asm.load(:e, by)
                asm.load(:a, [at + want])
                asm.add_a(:e)
                asm.load([at + cell], :a)
                asm.load(:a, [at + want + 1])
                asm.adc_a(0)
                asm.load([at + cell + 1], :a)
              end
              asm.ret
            end

            # rt_big_cells: A cells from CELL, along a row (B = 0) or down a column (B = 1), each its
            # tile and colours into the copy of the grid — and into the list for the blank while
            # STAGING asks for it.
            def emit_cells(asm, at, buffer, staged, repeats)
              h = Console::GBCHardware
              asm.label("rt_big_cells")
              asm.load([at + COUNT], :a)
              asm.load(:a, :b)
              asm.load([at + ALONG_Y], :a)
              asm.label("rt_big_cell")
              emit_cell_brought_round(asm, at) if repeats
              # On the map: both 16-bit places at nought or above and below its size.
              asm.load(:a, [at + CELL + 1])
              asm.and_a(:a)
              asm.jump(:nz, "rt_big_cell_empty")
              asm.load(:a, [at + CELL + 3])
              asm.and_a(:a)
              asm.jump(:nz, "rt_big_cell_empty")
              asm.load(:a, [at + CELL])
              asm.load(:hl, at + COLS)
              asm.cp_a([:hl])
              asm.jump(:nc, "rt_big_cell_empty")
              asm.load(:a, [at + CELL + 2])
              asm.load(:hl, at + ROWS)
              asm.cp_a([:hl])
              asm.jump(:nc, "rt_big_cell_empty")
              # Its row's entry in the map's table of rows, three bytes: where the row is, its bank.
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.add_hl(:hl)
              asm.add_hl(:de)
              asm.load(:a, [at + MAP])
              asm.load(:e, :a)
              asm.load(:a, [at + MAP + 1])
              asm.load(:d, :a)
              asm.add_hl(:de)
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              asm.load(:a, [:hl])
              asm.select_rom_bank
              # HL = the row + the column × 2: the cell's tile, then its colours.
              asm.load(:a, [at + CELL])
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.add_hl(:de)
              asm.load(:a, [:hli])
              asm.load(:b, :a)
              asm.load(:c, [:hl])
              asm.call("rt_bank_back")
              asm.jump_relative("rt_big_cell_put")
              asm.label("rt_big_cell_empty")
              asm.load(:bc, 0)
              asm.label("rt_big_cell_put")
              # DE = its place in the grid: (row round 32) × 32 + (column round 32).
              asm.load(:a, [at + CELL + 2])
              asm.and_a(31)
              asm.load(:l, :a)
              asm.load(:h, 0)
              5.times { asm.add_hl(:hl) }
              asm.load(:a, [at + CELL])
              asm.and_a(31)
              asm.or_a(:l)
              asm.load(:l, :a)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.push(:de)
              asm.load(:de, buffer)
              asm.add_hl(:de)
              asm.load([:hl], :b) # the tile, and 1024 on its colours
              asm.load(:de, 1024)
              asm.add_hl(:de)
              asm.load([:hl], :c)
              asm.pop(:de)
              asm.load(:a, [at + STAGING])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_big_cell_next")
              # ...and in the list: the grid's address, the tile, the colours.
              asm.load(:hl, staged)
              asm.load(:a, [:hl])
              asm.inc([:hl])
              asm.inc(:hl)
              asm.push(:de)
              asm.load(:e, :a)
              asm.load(:d, 0)
              4.times { asm.add_hl(:de) }
              asm.pop(:de)
              asm.load(:a, :e)
              asm.load([:hli], :a)
              asm.load(:a, :d)
              asm.or_a(h::TILE_MAP0 >> 8)
              asm.load([:hli], :a)
              asm.load(:a, :b)
              asm.load([:hli], :a)
              asm.load(:a, :c)
              asm.load([:hl], :a)
              asm.label("rt_big_cell_next")
              # The next cell along, and one fewer to work out.
              asm.load(:a, [at + ALONG_Y])
              asm.and_a(:a)
              asm.load(:hl, at + CELL)
              asm.jump_relative(:z, "rt_big_cell_step")
              asm.load(:hl, at + CELL + 2)
              asm.label("rt_big_cell_step")
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_big_cell_stepped")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.label("rt_big_cell_stepped")
              asm.load(:hl, at + COUNT)
              asm.dec([:hl])
              asm.jump(:nz, "rt_big_cell")
              asm.ret
            end

            # The cell at CELL brought round into the grid, for a map that comes round past its edges:
            # its column and row each kept to the grid's size (COL_WRAP, ROW_WRAP), the high bytes
            # nought. Its place in the grid, the bottom five bits of each, stays the same, and the next
            # cell along counts on from it. B is used.
            def emit_cell_brought_round(asm, at)
              asm.load(:a, [at + COL_WRAP])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_big_cell_round")
              [[CELL, COL_WRAP], [CELL + 2, ROW_WRAP]].each do |cell, wrap|
                asm.load(:a, [at + wrap])
                asm.load(:b, :a)
                asm.load(:a, [at + cell])
                asm.and_a(:b)
                asm.load([at + cell], :a)
                asm.xor_a(:a)
                asm.load([at + cell + 1], :a)
              end
              asm.label("rt_big_cell_round")
            end

            # rt_big_whole: the whole view into the copy of the grid, a row of the map at a time, as a
            # map just put up or a jump of the view wants. Worked out a cell at a time (rt_big_cells),
            # each cell asks whether it is on the map, finds its row in the map's table, puts the
            # row's bank in view and back, and works out its place in the grid: some seventy
            # instructions, and the view's 21 by 19 cells held the pass that put a map up for two
            # frames past its own. A row of the view is one row of the map, its cells one after
            # another in one bank, so here each row is found and its bank put in view once, and its
            # cells copied with sixteen instructions each and three more where the grid's row comes round.
            #
            # Which of the view's columns are left of the map, on it and right of it is the same for
            # every row, so it is worked out first (lead, run, trail, from START): a cell off the map
            # is nothing, the backdrop, as rt_big_cells makes it. A row off the map is all nothing.
            # A map that comes round has its columns worked out round the grid instead
            # (#emit_whole_columns_round), and its rows brought round as each is found.
            def emit_whole(asm, at, buffer, repeats, columns)
              asm.label("rt_big_whole")
              if repeats
                asm.load(:a, [at + COL_WRAP])
                asm.and_a(:a)
                asm.jump(:nz, "rt_big_whole_round")
              end
              asm.load(:a, [at + WANT + 1])
              asm.bit(7, :a)
              asm.jump_relative(:z, "rt_big_whole_right")
              # The view starts left of the map: -x columns of it are off it, up to the whole view.
              asm.load(:a, [at + WANT])
              asm.cpl
              asm.load(:c, :a)
              asm.load(:a, [at + WANT + 1])
              asm.cpl
              asm.load(:b, :a)
              asm.inc(:bc)
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_big_whole_lead_all")
              asm.load(:a, :c)
              columns.emit_compare(asm)
              asm.jump_relative(:c, "rt_big_whole_lead_some")
              asm.label("rt_big_whole_lead_all")
              columns.emit_load(asm)
              asm.label("rt_big_whole_lead_some")
              asm.load([at + LEAD], :a)
              asm.xor_a(:a)
              asm.load([at + START], :a)
              asm.jump_relative("rt_big_whole_run")
              asm.label("rt_big_whole_right")
              asm.xor_a(:a)
              asm.load([at + LEAD], :a)
              asm.load(:a, [at + WANT])
              asm.load([at + START], :a)
              asm.load(:a, [at + WANT + 1])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_big_whole_no_run") # 256 or more across: past a map's last column
              asm.label("rt_big_whole_run")
              # On the map: as many as are left of its columns from START, up to what the view has left.
              asm.load(:a, [at + START])
              asm.load(:b, :a)
              asm.load(:a, [at + COLS])
              asm.sub_a(:b)
              asm.jump_relative(:c, "rt_big_whole_no_run")
              asm.jump_relative(:z, "rt_big_whole_no_run")
              asm.load(:b, :a)
              asm.load(:a, [at + LEAD])
              asm.load(:c, :a)
              columns.emit_load(asm)
              asm.sub_a(:c)
              asm.cp_a(:b)
              asm.jump_relative(:c, "rt_big_whole_run_set")
              asm.load(:a, :b)
              asm.jump_relative("rt_big_whole_run_set")
              asm.label("rt_big_whole_no_run")
              asm.xor_a(:a)
              asm.label("rt_big_whole_run_set")
              asm.load([at + RUN], :a)
              asm.load(:b, :a)
              asm.load(:a, [at + LEAD])
              asm.add_a(:b)
              asm.load(:b, :a)
              columns.emit_load(asm)
              asm.sub_a(:b)
              asm.load([at + TRAIL], :a)
              if repeats # nothing past the grid's last column for a map that stops at its edges
                asm.xor_a(:a)
                asm.load([at + RUN2], :a)
                asm.load([at + TRAIL2], :a)
              end
              # Each row of the view.
              asm.label("rt_big_whole_each_row")
              asm.load(:c, 0)
              asm.label("rt_big_whole_rows")
              asm.push(:bc)
              asm.call("rt_big_whole_row")
              asm.pop(:bc)
              asm.inc(:c)
              asm.load(:a, :c)
              asm.cp_a(VIEW_ROWS)
              asm.jump_relative(:nz, "rt_big_whole_rows")
              asm.jump("rt_bank_back")

              emit_whole_columns_round(asm, at, columns) if repeats
              emit_whole_row(asm, at, buffer, repeats, columns)
              emit_whole_cells(asm)
            end

            # rt_big_whole_round, A the grid's columns less one (COL_WRAP): the view's columns round
            # the grid. They start at the view's column round the grid (START) and run to the grid's
            # last column or the view's, those below the map's size on it (RUN) and the rest not
            # (TRAIL); the view's columns are fewer than the grid's, so they come round once at
            # most, and go on from the grid's first column, on the map (RUN2) and past it (TRAIL2).
            # B, C, H and L are used.
            def emit_whole_columns_round(asm, at, columns)
              asm.label("rt_big_whole_round")
              asm.load(:b, :a)
              asm.load(:a, [at + WANT])
              asm.and_a(:b)
              asm.load([at + START], :a)
              asm.load(:l, :a)
              asm.xor_a(:a)
              asm.load([at + LEAD], :a)
              asm.load(:a, :b) # the columns to the grid's last: its size less START
              asm.inc(:a)
              asm.sub_a(:l)
              columns.emit_at_most(asm, "rt_big_round_first")
              asm.load(:h, :a)
              asm.load(:a, [at + COLS]) # on the map: its columns from START, up to the first part
              asm.sub_a(:l)
              asm.jump_relative(:c, "rt_big_round_first_off")
              asm.jump_relative(:z, "rt_big_round_first_off")
              asm.cp_a(:h)
              asm.jump_relative(:c, "rt_big_round_first_on")
              asm.load(:a, :h)
              asm.jump_relative("rt_big_round_first_on")
              asm.label("rt_big_round_first_off")
              asm.xor_a(:a)
              asm.label("rt_big_round_first_on")
              asm.load([at + RUN], :a)
              asm.load(:l, :a)
              asm.load(:a, :h)
              asm.sub_a(:l)
              asm.load([at + TRAIL], :a)
              columns.emit_load(asm) # the rest, from the grid's first column
              asm.sub_a(:h)
              asm.load(:h, :a)
              asm.load(:a, [at + COLS])
              asm.cp_a(:h)
              asm.jump_relative(:c, "rt_big_round_second_on")
              asm.load(:a, :h)
              asm.label("rt_big_round_second_on")
              asm.load([at + RUN2], :a)
              asm.load(:l, :a)
              asm.load(:a, :h)
              asm.sub_a(:l)
              asm.load([at + TRAIL2], :a)
              asm.jump("rt_big_whole_each_row")
            end

            # rt_big_whole_row: row C of the view. DE = its first cell's tile in the copy: the grid's
            # row (the map's row round 32) × 32, and the view's first column round 32.
            def emit_whole_row(asm, at, buffer, repeats, columns)
              asm.label("rt_big_whole_row")
              asm.load(:a, [at + WANT + 2])
              asm.add_a(:c)
              asm.load([at + CELL + 2], :a)
              asm.load(:a, [at + WANT + 3])
              asm.adc_a(0)
              asm.load([at + CELL + 3], :a)
              if repeats # the row round the grid, for a map that comes round
                asm.load(:a, [at + ROW_WRAP])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_big_whole_row_round")
                asm.load(:b, :a)
                asm.load(:a, [at + CELL + 2])
                asm.and_a(:b)
                asm.load([at + CELL + 2], :a)
                asm.xor_a(:a)
                asm.load([at + CELL + 3], :a)
                asm.label("rt_big_whole_row_round")
              end
              asm.load(:a, [at + CELL + 2])
              asm.and_a(31)
              asm.load(:l, :a)
              asm.load(:h, 0)
              5.times { asm.add_hl(:hl) }
              asm.load(:de, buffer)
              asm.add_hl(:de)
              asm.load(:a, [at + WANT])
              asm.and_a(31)
              asm.or_a(:l)
              asm.load(:e, :a)
              asm.load(:d, :h)
              # On the map: the row at nought or above and below its size.
              asm.load(:a, [at + CELL + 3])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_big_whole_row_off")
              asm.load(:a, [at + CELL + 2])
              asm.load(:hl, at + ROWS)
              asm.cp_a([:hl])
              asm.jump_relative(:nc, "rt_big_whole_row_off")
              # Its entry in the map's table of rows, three bytes: where the row is, its bank.
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.load(:b, :h)
              asm.load(:c, :l)
              asm.add_hl(:hl)
              asm.add_hl(:bc)
              asm.load(:a, [at + MAP])
              asm.load(:c, :a)
              asm.load(:a, [at + MAP + 1])
              asm.load(:b, :a)
              asm.add_hl(:bc)
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:a, [:hli])
              asm.load(:b, :a)
              asm.load(:a, [:hl])
              asm.select_rom_bank
              asm.push(:bc) if repeats # the row's first cell, for the columns past the grid's last
              # HL = the row + START × 2: the first cell on the map's tile, then its colours.
              asm.load(:a, [at + START])
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.add_hl(:bc)
              asm.load(:a, [at + LEAD])
              asm.call("rt_big_whole_nothing")
              asm.load(:a, [at + RUN])
              asm.call("rt_big_whole_cells")
              asm.load(:a, [at + TRAIL])
              if repeats
                asm.call("rt_big_whole_nothing")
                asm.pop(:hl)
                asm.load(:a, [at + RUN2])
                asm.call("rt_big_whole_cells")
                asm.load(:a, [at + TRAIL2])
              end
              asm.jump_relative("rt_big_whole_nothing")
              asm.label("rt_big_whole_row_off")
              columns.emit_load(asm)
            end

            # rt_big_whole_nothing: A cells of nothing from DE on, none for 0. HL is kept.
            # rt_big_whole_cells: A cells of the map from HL, into the copy from DE on, none for 0.
            def emit_whole_cells(asm)
              asm.label("rt_big_whole_nothing")
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:b, :a)
              asm.label("rt_big_whole_nothing_cell")
              asm.xor_a(:a)
              asm.load([:de], :a)
              emit_colours_place(asm)
              asm.xor_a(:a)
              asm.load([:de], :a)
              emit_tiles_place(asm)
              emit_next_column(asm, "rt_big_whole_nothing_on")
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_big_whole_nothing_cell")
              asm.ret

              asm.label("rt_big_whole_cells")
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:b, :a)
              asm.label("rt_big_whole_cell")
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              emit_colours_place(asm)
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              emit_tiles_place(asm)
              emit_next_column(asm, "rt_big_whole_cell_on")
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_big_whole_cell")
              asm.ret
            end

            # DE from a cell's tile in the copy to its colours, 1024 on, and back.
            def emit_colours_place(asm)
              asm.load(:a, :d)
              asm.add_a(4)
              asm.load(:d, :a)
            end

            def emit_tiles_place(asm)
              asm.load(:a, :d)
              asm.sub_a(4)
              asm.load(:d, :a)
            end

            # DE to the next column of the grid's row, round from its 32nd to its first: the row
            # starts on a multiple of 32, so only E's bottom five bits move.
            def emit_next_column(asm, label)
              asm.inc(:e)
              asm.load(:a, :e)
              asm.and_a(31)
              asm.jump_relative(:nz, label)
              asm.load(:a, :e)
              asm.sub_a(32)
              asm.load(:e, :a)
              asm.label(label)
            end

            # rt_big_view, in the blank: the list's cells into the console's grid — each tile into the
            # first bank of video memory and its colours into the second — and the list empty.
            #
            # ### Why it looks at the display once they are written
            #
            # Picture memory takes no write while the display draws from it (Pan Docs, "Accessing
            # VRAM and OAM"), and the processor writes these cells itself, after whatever else the
            # blank had to take, so a long list can run past the blank. What was written after it is
            # lost. So the display is looked at once the list is written, and where it had begun to
            # draw the list is kept and the pass waits (#emit_jump_if_cells_wait). A list that goes
            # in costs that one look, which the shorter write of each cell's bank pays for.
            #
            # ### Cells a blank missed
            #
            # The next blank writes the whole list again, ahead of all but the scroll and the first
            # row's bend (#emit_view_if_missed), and this time each cell waits for a moment the
            # display is not drawing, with interrupts held off from the look to the cell's two
            # writes, as rt_cells_write_rest writes a cell. That gets to the end whatever sound
            # takes of the blank. Every line the display draws ends with a gap where STAT reads mode
            # 0, and the next line's sprite scan, 80 dots, comes before picture memory is read again
            # (Pan Docs, "STAT"). The two writes take less than that, so none is lost. With
            # interrupts off, the wait cannot step over a gap. A cell written so, in the row the
            # display is drawing, can show part old and part new for that one frame.
            def emit_view(asm, at, staged)
              asm.label("rt_big_view")
              asm.load(:a, [staged])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:b, :a)
              asm.load(:hl, staged + 1)
              asm.load(:c, Console::GBCHardware::VBK & 0xFF)
              asm.load(:a, [at + VIEW_MISSED])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_big_view_missed_cell")
              emit_view_cells(asm)
              asm.call("rt_big_view_looked")
              asm.jump_relative(:z, "rt_big_view_all_in")
              asm.load(:a, 1)
              asm.load([at + VIEW_MISSED], :a)
              asm.ret

              emit_missed_view_cells(asm)
              asm.label("rt_big_view_all_in")
              asm.xor_a(:a)
              asm.load([staged], :a)
              asm.load([at + VIEW_MISSED], :a)
              asm.ret

              asm.label("rt_big_view_looked")
              TileCopies.emit_return_if_still_in_blank(asm, "rt_big_view_looked")
            end

            # B cells of the list from HL into the grid, C the low byte of the bank switch.
            def emit_view_cells(asm)
              asm.label("rt_big_view_cell")
              emit_view_cell_place(asm)
              emit_view_cell_writes(asm)
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_big_view_cell")
            end

            # The same, each cell at a moment the display is not drawing.
            def emit_missed_view_cells(asm)
              asm.label("rt_big_view_missed_cell")
              emit_view_cell_place(asm)
              asm.di
              asm.label("rt_big_view_missed_wait")
              asm.load_high(:a, Console::GBCHardware::STAT)
              asm.and_a(0x02)
              asm.jump_relative(:nz, "rt_big_view_missed_wait")
              emit_view_cell_writes(asm)
              asm.ei
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_big_view_missed_cell")
            end

            # DE = the grid's address of the list's cell at HL.
            def emit_view_cell_place(asm)
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
            end

            # The cell's tile and colours, from HL into DE in the two banks.
            def emit_view_cell_writes(asm)
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              asm.load(:a, 1)
              asm.load_high([:c], :a)
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              asm.xor_a(:a)
              asm.load_high([:c], :a)
            end
          end
        end
      end
    end
  end
end
