# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # A background whose map is bigger than a plane, or whose maps differ in size
          # (IR::TileMap.streams?): a level several screens long. The map stays in main memory, two
          # bytes a cell, and its plane (Runtime::Tiles) is a ring round the view. The plane is
          # RING_COLUMNS by RING_ROWS cells and holds the cells of the WINDOW the screen can show,
          # each at its map place come round in the plane: column c at c mod RING_COLUMNS, row r at
          # r mod RING_ROWS. A place outside the map holds an empty tile, so what is behind shows
          # through, where the interpreter shows it. The plane is then drawn exactly as any other,
          # up to four rectangles.
          #
          # As the pass ends, before the planes are drawn (rt_big_follow), the cells coming into the
          # window are copied in from the sheet of tiles: nothing for a view that has not crossed a
          # cell, a column or a row for one that has, the whole window after a jump. Nothing is
          # shown meanwhile, since the picture is drawn into the page that is not on the screen, so
          # a view is never shown half changed.
          #
          # ### Why a ring and not a sprite for each cell
          #
          # The console's official library draws a background from a map of cells kept in main
          # memory by sending each cell in view as a sprite every frame (libgs: GsSortBg, with
          # cells of the size the game gives it, and GsSortFixBg16, with cells of 16 by 16). On a
          # screen of 320 by 240 that is about 1,270 sprites a layer for cells of 8 by 8, as here,
          # and about 336 for cells of 16 by 16, every frame, moving or not. The ring sends nothing
          # for a view standing still and a few dozen copies of video RAM to video RAM (psx-spx,
          # "GPU VRAM to VRAM Blits") for one that scrolls, and draws the layer as the other planes
          # are drawn.
          module BigMaps
            h = Console::PS1Hardware

            # Each plane's state for the big map on it, BYTES each: the address of the showing map's
            # cells (nought for no big map), the map's size in cells, the window's corner cell (the
            # leftmost column and the top row the plane holds), and whether the plane holds the
            # window at all.
            STATE = "rt big maps"
            CELLS = 0
            COLUMNS = 4
            ROWS = 8
            WINDOW_COLUMN = 12
            WINDOW_ROW = 16
            FILLED = 20
            BYTES = 32

            # The record of one map, BYTES_A_MAP each, a background's maps one after another: its
            # columns and rows (the columns in the low half), its cells in the program, the copy
            # of them in main memory the game changes (nought where it changes none), and the
            # word saying which map the copy holds, one more than its number, or nought where the
            # game has changed it since.
            BYTES_A_MAP = 16
            SIZE = 0
            SOURCE = 4
            COPY = 8
            HOLDS = 12

            # A cell, two bytes: the tile's place in video RAM, its column and its line in steps of
            # 8 halfwords and lines (the sheet's tiles are 8 of each apart), and in the top bit,
            # that the cell is in front of the sprites.
            def self.cell_code(place)
              front = place.negative? ? 0x8000 : 0
              front | ((place & 0x3FF) >> 3) | ((((place >> 16) & 0x1FF) >> 3) << 7)
            end

            # The ring's size in cells, the screen's columns and rows of cells and one more, and the
            # ring as the plane (512 by 256 pixels).
            WINDOW_COLUMNS = (h::SCREEN_WIDTH / 8) + 1
            WINDOW_ROWS = (h::SCREEN_HEIGHT / 8) + 1
            RING_COLUMNS = 64
            RING_ROWS = 32
            # The most cells a copy of a map moves at a turn: four words.
            CELLS_A_TURN = 8

            def self.reserve(memory) = memory.reserve(STATE, Tiles::MOST_PLANES * BYTES)

            module_function

            # +blank+ is the cell of an empty tile (.cell_code), +marks+ whether the game has cells
            # in front of the sprites, whose bits a copy sets as rt_plane_cell does.
            def emit(asm, memory, blank:, marks:)
              at = ->(name) { Runtime.at(memory, name) }
              emit_follow(asm, at)
              emit_fill(asm, at, blank: blank, marks: marks)
              emit_show(asm, at)
              emit_cell(asm, at, marks: marks)
            end

            # +register+ = the state of the big map on the plane numbered +plane+ (a register).
            def emit_state(asm, at, register, plane)
              asm.sll(register, plane, BYTES.bit_length - 1)
              asm.addu(register, register, :gp)
              asm.addiu(register, register, at.call(STATE))
            end

            # +register+ = the state of the plane numbered +plane+ (Runtime::Tiles::PLANES).
            def emit_plane_state(asm, at, register, plane)
              asm.sll(register, plane, Tiles::PLANE_BYTES.bit_length - 1)
              asm.addu(register, register, :gp)
              asm.addiu(register, register, at.call(Tiles::PLANES))
            end

            # rt_big_follow: a0 = a plane. The window moved to where the view is, and the cells that
            # came into it copied in; a view moved more than a window away has the whole window
            # copied. s0 = the plane, s1 and s2 = the window's corner cell the view needs, s3 and
            # s4 how far that is from the one held.
            def emit_follow(asm, at)
              asm.label("rt_big_follow")
              emit_state(asm, at, :t0, :a0)
              emit_plane_state(asm, at, :t1, :a0)
              asm.lw(:t2, CELLS, :t0)
              asm.beq(:t2, :zero, "rt_big_follow_none")
              asm.lw(:t2, Tiles::PLANE_UP, :t1)
              asm.beq(:t2, :zero, "rt_big_follow_none")
              asm.addiu(:sp, :sp, -24)
              asm.sw(:ra, 0, :sp)
              %i[s0 s1 s2 s3 s4].each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              asm.move(:s0, :a0)
              asm.lw(:s1, Tiles::PLANE_SCROLL_X, :t1)
              asm.lw(:s2, Tiles::PLANE_SCROLL_Y, :t1)
              asm.sra(:s1, :s1, 3)
              asm.sra(:s2, :s2, 3)
              asm.lw(:t2, FILLED, :t0)
              asm.beq(:t2, :zero, "rt_big_follow_all")
              asm.lw(:t3, WINDOW_COLUMN, :t0)
              asm.lw(:t4, WINDOW_ROW, :t0)
              asm.subu(:s3, :s1, :t3)
              asm.subu(:s4, :s2, :t4)
              asm.or(:t2, :s3, :s4)
              asm.beq(:t2, :zero, "rt_big_follow_done")
              # Further than the window across or down: none of what is held stays.
              asm.addiu(:t2, :s3, WINDOW_COLUMNS - 1)
              asm.sltiu(:t2, :t2, (2 * WINDOW_COLUMNS) - 1)
              asm.beq(:t2, :zero, "rt_big_follow_all")
              asm.addiu(:t2, :s4, WINDOW_ROWS - 1)
              asm.sltiu(:t2, :t2, (2 * WINDOW_ROWS) - 1)
              asm.beq(:t2, :zero, "rt_big_follow_all")

              # The columns that came in, on the side the view moved to, over the rows now needed.
              asm.beq(:s3, :zero, "rt_big_follow_rows")
              asm.bgtz(:s3, "rt_big_follow_right")
              asm.move(:a1, :s1)
              asm.subu(:a3, :zero, :s3)
              asm.b("rt_big_follow_columns")
              asm.label("rt_big_follow_right")
              asm.subu(:a1, :s1, :s3)
              asm.addiu(:a1, :a1, WINDOW_COLUMNS)
              asm.move(:a3, :s3)
              asm.label("rt_big_follow_columns")
              asm.move(:a0, :s0)
              asm.move(:a2, :s2)
              asm.jal("rt_big_fill") { asm.li(:t4, WINDOW_ROWS) }

              # Then the rows that came in, across the columns now needed.
              asm.label("rt_big_follow_rows")
              asm.beq(:s4, :zero, "rt_big_follow_done")
              asm.bgtz(:s4, "rt_big_follow_below")
              asm.move(:a2, :s2)
              asm.subu(:t4, :zero, :s4)
              asm.b("rt_big_follow_strip")
              asm.label("rt_big_follow_below")
              asm.subu(:a2, :s2, :s4)
              asm.addiu(:a2, :a2, WINDOW_ROWS)
              asm.move(:t4, :s4)
              asm.label("rt_big_follow_strip")
              asm.move(:a0, :s0)
              asm.move(:a1, :s1)
              asm.li(:a3, WINDOW_COLUMNS)
              asm.jal("rt_big_fill")
              asm.b("rt_big_follow_done")

              asm.label("rt_big_follow_all")
              asm.move(:a0, :s0)
              asm.move(:a1, :s1)
              asm.move(:a2, :s2)
              asm.li(:a3, WINDOW_COLUMNS)
              asm.jal("rt_big_fill") { asm.li(:t4, WINDOW_ROWS) }

              asm.label("rt_big_follow_done")
              emit_state(asm, at, :t0, :s0)
              asm.sw(:s1, WINDOW_COLUMN, :t0)
              asm.sw(:s2, WINDOW_ROW, :t0)
              asm.li(:t1, 1)
              asm.sw(:t1, FILLED, :t0)
              asm.lw(:ra, 0, :sp)
              %i[s0 s1 s2 s3 s4].each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.addiu(:sp, :sp, 24)
              asm.label("rt_big_follow_none")
              asm.jr(:ra)
            end

            # rt_big_fill: a0 = a plane with a big map, a1, a2 = the first column and row of the
            # map, a3 and t4 = how many columns and rows. Each cell is copied to its place in the
            # ring, from the sheet, a command of four words: where a column or row is outside the
            # map, the empty tile. The command's routine changes only t1 to t3, so the rest stay
            # in registers: s0 the cells, s1 and s2 the map's size, s3 the row and s4 the rows
            # left, s5 and s6 the first column and how many, s7 the plane's corner, a0 the
            # command, a1 the size of a cell, a2 the plane's shift, a3 its marks, t4 the column
            # and t5 the columns left, t6 the columns of the row in the map (nought for a row
            # outside it), t7 the row's cells, t8 the ring row's place, t9 the ring row's marks.
            def emit_fill(asm, at, blank:, marks:)
              h = Console::PS1Hardware
              kept = %i[s0 s1 s2 s3 s4 s5 s6 s7]
              frame = 4 * (kept.length + 1)
              asm.label("rt_big_fill")
              asm.addiu(:sp, :sp, -frame)
              asm.sw(:ra, 0, :sp)
              kept.each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              emit_state(asm, at, :t0, :a0)
              asm.lw(:s0, CELLS, :t0)
              asm.lw(:s1, COLUMNS, :t0)
              asm.lw(:s2, ROWS, :t0)
              asm.move(:s3, :a2)
              asm.move(:s4, :t4)
              asm.move(:s5, :a1)
              asm.move(:s6, :a3)
              emit_plane_state(asm, at, :t0, :a0)
              asm.lw(:a2, Tiles::PLANE_SHIFT, :t0)
              Tiles.emit_plane_place(asm, :s7, :a0)
              Tiles.emit_cell_size(asm, :a1, :a2)
              if marks
                asm.sll(:a3, :a0, Tiles::MARKS_PLANE_BYTES.bit_length - 1)
                asm.addu(:a3, :a3, :gp)
                asm.addiu(:a3, :a3, at.call(Tiles::PLANE_MARKS))
              end
              asm.lui(:a0, h::GP0_COPY_IN_VRAM >> 16)

              asm.label("rt_big_fill_row")
              asm.sltu(:t0, :s3, :s2)
              asm.move(:t6, :zero)
              asm.beq(:t0, :zero, "rt_big_fill_outside_row")
              asm.move(:t6, :s1)
              asm.label("rt_big_fill_outside_row")
              asm.multu(:s3, :s1)
              asm.andi(:t8, :s3, RING_ROWS - 1)
              if marks
                asm.sll(:t9, :t8, Tiles::MARK_ROW_BYTES.bit_length - 1)
                asm.addu(:t9, :t9, :a3)
              end
              asm.sll(:t8, :t8, 19) # eight lines a row, in the top half
              asm.addu(:t8, :t8, :s7)
              asm.mflo(:t7)
              asm.sll(:t7, :t7, 1)
              asm.addu(:t7, :t7, :s0)
              asm.move(:t4, :s5)
              asm.move(:t5, :s6)

              asm.label("rt_big_fill_cell")
              asm.sltu(:t0, :t4, :t6)
              asm.beq(:t0, :zero, "rt_big_fill_blank") { asm.sll(:t0, :t4, 1) }
              asm.addu(:t0, :t0, :t7)
              asm.lhu(:t0, 0, :t0)
              asm.b("rt_big_fill_have")
              asm.label("rt_big_fill_blank")
              asm.li(:t0, blank)
              asm.label("rt_big_fill_have")
              emit_mark(asm) if marks
              DrawList.emit_command(asm, 4)
              emit_cell_place(asm, :t2, :t3, :t0)
              asm.sw(:t2, DrawList.word_offset_bytes(1), :t1)
              asm.andi(:t3, :t4, RING_COLUMNS - 1)
              asm.sll(:t3, :t3, 3)
              asm.srlv(:t3, :t3, :a2)
              asm.addu(:t3, :t3, :t8)
              asm.sw(:t3, DrawList.word_offset_bytes(2), :t1)
              asm.sw(:a1, DrawList.word_offset_bytes(3), :t1)
              asm.addiu(:t5, :t5, -1)
              asm.bgtz(:t5, "rt_big_fill_cell") { asm.addiu(:t4, :t4, 1) }
              asm.addiu(:s4, :s4, -1)
              asm.bgtz(:s4, "rt_big_fill_row") { asm.addiu(:s3, :s3, 1) }

              asm.lw(:ra, 0, :sp)
              kept.each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.jr(:ra) { asm.addiu(:sp, :sp, frame) }
            end

            # +place+ = where in video RAM the tile of the cell in +cell+ is, y << 16 | x, through
            # +spare+. The bit saying the cell is in front is left out.
            def emit_cell_place(asm, place, spare, cell)
              asm.andi(place, cell, 0x7F)
              asm.sll(place, place, 3)
              asm.srl(spare, cell, 7)
              asm.andi(spare, spare, 0x3F)
              asm.sll(spare, spare, 19)
              asm.or(place, place, spare)
            end

            # The mark of the cell of column t4 (in the ring row whose marks are at t9) set or
            # cleared by the top bit of its cell in t0, as rt_plane_cell does. Changes v0, t2 and
            # t3.
            def emit_mark(asm)
              asm.andi(:v0, :t4, RING_COLUMNS - 1)
              asm.srl(:v0, :v0, 5)
              asm.sll(:v0, :v0, 2)
              asm.addu(:v0, :v0, :t9)
              asm.lw(:t2, 0, :v0)
              asm.li(:t3, 1)
              asm.sllv(:t3, :t3, :t4) # the count is the column's low five bits
              asm.nor(:t3, :zero, :t3)
              asm.and(:t2, :t2, :t3)
              asm.srl(:t3, :t0, 15)
              asm.sllv(:t3, :t3, :t4)
              asm.or(:t2, :t2, :t3)
              asm.sw(:t2, 0, :v0)
            end

            # rt_big_show: a0 = a plane, a1 = the records of a background's maps, a2 = which map.
            # The map shown from now: its cells, copied from the program into main memory where the
            # game changes them and the copy does not already hold it as declared, and the window on
            # the plane to be copied whole.
            def emit_show(asm, at)
              asm.label("rt_big_show")
              asm.sll(:t0, :a2, BYTES_A_MAP.bit_length - 1)
              asm.addu(:a1, :a1, :t0)
              asm.lw(:t1, SIZE, :a1)
              asm.lw(:t2, SOURCE, :a1)
              asm.lw(:t3, COPY, :a1)
              asm.lw(:t4, HOLDS, :a1)
              asm.beq(:t3, :zero, "rt_big_show_cells")
              asm.addiu(:t5, :a2, 1)
              asm.lw(:t6, 0, :t4)
              asm.beq(:t6, :t5, "rt_big_show_copied")
              asm.sw(:t5, 0, :t4)
              asm.andi(:t6, :t1, 0xFFFF)
              asm.srl(:t7, :t1, 16)
              asm.multu(:t6, :t7)
              asm.move(:t6, :t2)
              asm.move(:t7, :t3)
              asm.mflo(:t8)
              asm.addiu(:t8, :t8, CELLS_A_TURN - 1)
              asm.srl(:t8, :t8, CELLS_A_TURN.bit_length - 1)
              asm.label("rt_big_show_copy")
              asm.lw(:t9, 0, :t6)
              asm.lw(:v0, 4, :t6)
              asm.lw(:v1, 8, :t6)
              asm.lw(:t0, 12, :t6)
              asm.sw(:t9, 0, :t7)
              asm.sw(:v0, 4, :t7)
              asm.sw(:v1, 8, :t7)
              asm.sw(:t0, 12, :t7)
              asm.addiu(:t6, :t6, 16)
              asm.addiu(:t8, :t8, -1)
              asm.bgtz(:t8, "rt_big_show_copy") { asm.addiu(:t7, :t7, 16) }
              asm.label("rt_big_show_copied")
              asm.move(:t2, :t3)
              asm.label("rt_big_show_cells")
              emit_state(asm, at, :t0, :a0)
              asm.sw(:t2, CELLS, :t0)
              asm.andi(:t3, :t1, 0xFFFF)
              asm.sw(:t3, COLUMNS, :t0)
              asm.srl(:t3, :t1, 16)
              asm.sw(:t3, ROWS, :t0)
              asm.jr(:ra) { asm.sw(:zero, FILLED, :t0) }
            end

            # rt_big_cell: a0 = a plane, a1 = the records of a background's maps the game changes,
            # a2 = which is showing, a3, t4 = the cell's column and row, t5 = the cell. A place
            # outside the map is left alone (Reference#change_cell). The copy in main memory is
            # written, and the plane too where it holds the map and the cell is in the window; a
            # cell that comes into the window later is read from the copy.
            def emit_cell(asm, at, marks:)
              asm.label("rt_big_cell")
              asm.sll(:t0, :a2, BYTES_A_MAP.bit_length - 1)
              asm.addu(:a1, :a1, :t0)
              asm.lw(:t1, SIZE, :a1)
              asm.lw(:t3, COPY, :a1)
              asm.lw(:t6, HOLDS, :a1)
              asm.andi(:t0, :t1, 0xFFFF)
              asm.sltu(:t2, :a3, :t0)
              asm.beq(:t2, :zero, "rt_big_cell_done")
              asm.srl(:t7, :t1, 16)
              asm.sltu(:t2, :t4, :t7)
              asm.beq(:t2, :zero, "rt_big_cell_done")
              asm.sw(:zero, 0, :t6) # the copy no longer holds the map as declared
              asm.multu(:t4, :t0)
              asm.mflo(:t2)
              asm.addu(:t2, :t2, :a3)
              asm.sll(:t2, :t2, 1)
              asm.addu(:t2, :t2, :t3)
              asm.sh(:t5, 0, :t2)
              emit_state(asm, at, :t0, :a0)
              asm.lw(:t1, CELLS, :t0)
              asm.bne(:t1, :t3, "rt_big_cell_done")
              asm.lw(:t1, FILLED, :t0)
              asm.beq(:t1, :zero, "rt_big_cell_done")
              asm.lw(:t1, WINDOW_COLUMN, :t0)
              asm.subu(:t1, :a3, :t1)
              asm.sltiu(:t1, :t1, WINDOW_COLUMNS)
              asm.beq(:t1, :zero, "rt_big_cell_done")
              asm.lw(:t1, WINDOW_ROW, :t0)
              asm.subu(:t1, :t4, :t1)
              asm.sltiu(:t1, :t1, WINDOW_ROWS)
              asm.beq(:t1, :zero, "rt_big_cell_done")
              asm.andi(:a1, :a3, RING_COLUMNS - 1)
              asm.andi(:a2, :t4, RING_ROWS - 1)
              emit_cell_place(asm, :a3, :t1, :t5)
              if marks
                asm.srl(:t1, :t5, 15)
                asm.sll(:t1, :t1, 31) # Runtime::Tiles::CELL_IN_FRONT
                asm.or(:a3, :a3, :t1)
              end
              asm.li(:t4, RING_COLUMNS)
              asm.j("rt_plane_cell") { asm.li(:t5, RING_ROWS) }
              asm.label("rt_big_cell_done")
              asm.jr(:ra)
            end
          end
        end
      end
    end
  end
end
