# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # A screen drawn from tiles, with its sprites in front: what a Game Boy Advance shows with its tile
          # and sprite hardware, which the PlayStation does not have. Its graphics chip draws whatever it is
          # sent, so the runtime sends the whole picture again at the end of every pass (rt_tiles_draw):
          # the backdrop, each background back to front, then each sprite. That is how the console's own 2D
          # games drew.
          #
          # A background is a plane: a picture of its whole map, 256 × 256 pixels or more, kept in video RAM
          # beside the screen's pages (PS1::TextureMemory#reserve_planes says where). A map is put on its
          # plane once, as it goes up: the plane emptied with a fill, then each cell's tile copied in from
          # the sheet of tiles kept further along video RAM, video RAM to video RAM (GP0 80h), a command of
          # four words. A changed cell is one more copy. Then each frame the plane is drawn as one textured
          # rectangle the size of the screen, its corner in the plane where the background is scrolled to. A
          # rectangle's place in its texture is a byte across and a byte down, which come round at 256 by
          # themselves, so the map comes round as a background does.
          #
          # A plane holds places in a colour table, 4 or 8 bits a texel (PS1::PlaneColors), not colours: so a
          # halfword of video RAM holds four texels or two, and the chip reads a quarter or half of what it
          # would at 15 bits as it draws the plane; and a colour the game changes is one entry of the
          # background's table written again (Runtime::Colors). The background up on the plane names its
          # table (PLANE_TABLE). A plane of more colours than a table holds keeps them at 15 bits. How deep
          # each plane is is fixed when the game is built (rt_plane_shifts), so a tile on the sheet, a cell
          # copied and the fill that empties the plane are each that many halfwords narrower.
          #
          # A texel of the plane that no tile draws is nought: the table's place 0, which holds 0000h, or the
          # colour 0000h itself, which the chip leaves undrawn, so what is behind shows through.
          #
          # A sprite is a picture the painted screen draws too (Runtime::Paint's rt_paint_blit), drawn in
          # front of every background, in the order the pass placed them (rt_sprite_place). The ones a pass
          # placed are kept in DRAWN, a row each, which a reader of the run reads back too.
          module Tiles
            h = Console::PS1Hardware

            # Each plane's state, PLANE_BYTES each: whether it is up, where it is scrolled to, the map's
            # width and height in pixels less one, which a place on it is masked with to come round, the colour
            # table of the background up on it as a textured rectangle names it (in the word's top half), how
            # many texels a halfword holds, as a shift (rt_plane_shifts), and how deep the background up on it
            # sits in the stack (IR::Stacking's level, BAR_LEVEL for a status bar).
            PLANES = "rt planes"
            PLANE_UP = 0
            PLANE_SCROLL_X = 4
            PLANE_SCROLL_Y = 8
            PLANE_WIDTH_MASK = 12
            PLANE_HEIGHT_MASK = 16
            PLANE_TABLE = 20
            PLANE_SHIFT = 24
            PLANE_LEVEL = 28
            PLANE_BYTES = 32
            MOST_PLANES = 4

            # A status bar takes no level of the stack: it is drawn in front of every background and behind
            # every sprite (Reference#repaint_view). Its plane's level is this, which no level is.
            BAR_LEVEL = -1
            # The row the status bar up shows from, kept between 0 and the screen's height (rt_bar_place); and
            # whether it hides the sprites under it, not nought for yes (rt_bar_covers). One bar shows at a time.
            BAR_TOP = "rt bar top"
            BAR_COVERS = "rt bar covers"
            # How many rows from the top the backgrounds are drawn in this pass: down to the top of the status
            # bar up, or the whole screen (Reference#scenery_rows).
            SCENERY_ROWS = "rt scenery rows"

            # The fill command (its colour in its low 24 bits) for what shows where nothing is drawn.
            BACKDROP = "rt backdrop"

            # In a game that shows a painted screen too (Screen#crosses), not nought while the screen up is drawn from
            # tiles: only then is the picture drawn whole as a pass ends (rt_tiles_draw). Nought from power-on.
            TILES_UP = "rt tiles up"

            # What the runtime draws a game's tiled screen with, worked out as the game is built
            # (Lowering::Picture#tiled_screen): each plane's place in video RAM
            # (TextureMemory::Plane), how many bits a texel each is kept at, the planes whose every
            # background draws every pixel (+opaque+), the planes a status bar goes up on
            # (+bar_planes+), and +levels+: nil where every sprite is drawn in front of every
            # background in the order the pass placed them, or how many levels the stack has, each
            # drawn in turn, its backgrounds and then its sprites (Reference#repaint_view);
            # +crosses+ for a game that shows a painted screen too (TILES_UP); +mixed_planes+ the
            # planes a see-through background goes up on, each drawn as its PLANE_MIXES word says;
            # +marked_planes+ the planes a background with cells in front of the sprites goes up on,
            # whose marked cells are drawn again after the sprites (PLANE_MARKS); +front_sprites+
            # for a game with sprites in front (FRONT_SPRITES_FROM).
            Screen = Data.define(:places, :depths, :opaque, :bar_planes, :levels, :crosses, :mixed_planes, :marked_planes,
                                 :front_sprites, :narrow_planes, :big_planes, :blank_cell)

            # ### Cells in front of the sprites
            #
            # A background told `cells_in_front: true` has some of its cells drawn over the sprites
            # (Reference#paint_cells_in_front). The chip has no priority bit and keeps no depth:
            # what it is sent later is drawn over what it was sent before. So the runtime sends
            # those cells again after the sprites, a textured rectangle from the background's own
            # plane for each run of them along a row.
            #
            # Which cells they are is a bit a cell of each plane's grid, set as a map goes up and as
            # a cell changes: MARK_ROW_BYTES a row (a word for each texture page of the plane, 32
            # cells), MARK_ROWS rows. A cell's mark comes to the runtime in the word naming its tile
            # (CELL_IN_FRONT). Only a game with such a background has the bits
            # (.reserve_front_memory).
            PLANE_MARKS = "rt plane marks"
            MARK_ROWS = 64
            MARK_ROW_BYTES = 8
            MARKS_PLANE_BYTES = MARK_ROWS * MARK_ROW_BYTES
            # The bit of the word naming a tile's place in video RAM that says its cell is in front.
            # A copy inside video RAM reads a place as ten bits across and nine down (psx-spx, "GPU
            # VRAM to VRAM Blits"), so the bit is taken off before the copy and names nothing to the
            # chip. As a number of 32 bits with its sign.
            CELL_IN_FRONT = -0x8000_0000

            # ### Sprites in front of those cells
            #
            # A sprite told `in_front: true` is drawn over the cells in front, and over everything
            # else (Reference#paint_sprites_in_front). Every pass places those sprites after all the
            # others and writes here how many were placed before them; they are drawn where they
            # were placed, and once more after the marked cells and a covering status bar.
            FRONT_SPRITES_FROM = "rt front sprites from"

            # The memory for what is drawn after the sprites: the marks, for a game with cells in
            # front (+cells+), and where the sprites in front start, for a game with any
            # (+sprites+).
            def self.reserve_front_memory(memory, cells:, sprites:)
              memory.reserve(PLANE_MARKS, MOST_PLANES * MARKS_PLANE_BYTES) if cells
              memory.reserve(FRONT_SPRITES_FROM, 4) if sprites
            end

            # A see-through background (`layer ..., transparency:`) is its plane drawn with the chip's own
            # semi-transparency (Console::PS1Hardware::GP0_SEMI_TRANSPARENT): every texel it draws mixed with the
            # pixel already under it, which is the backdrop, the planes behind it and the sprites at the levels
            # behind it, as the interpreter mixes the layer with what it painted first. Which way it mixes is the
            # background's, and another background can go up on the plane when a scene takes over, so the game
            # keeps a word for each plane (Lowering::Picture#emit_put_up writes it): the textured rectangle's
            # command, semi-transparent or not, with the way in the draw mode's bits (SEMI_TRANSPARENCY_MASK)
            # beside it; or PLANE_NOT_DRAWN for a background that shows nothing of itself (`transparency: 100`),
            # whose plane is passed over, which is all of what is behind it and nothing of it. Only a game with a
            # see-through background has it (#reserve_plane_mixes).
            PLANE_MIXES = "rt plane mixes"
            PLANE_NOT_DRAWN = 0

            def self.reserve_plane_mixes(memory) = memory.reserve(PLANE_MIXES, MOST_PLANES * 4)

            # The sprites the last pass placed: how many, a word, then a row of DRAWN_BYTES for each:
            # whose it is (Backends::SpriteNames#name_number), which picture (#picture_number), its place
            # across and down, and where the picture it is drawn as is in the painted art (one of its
            # picture's in other colours, for a sprite drawn with them), a word each.
            DRAWN = "rt drawn sprites"
            DRAWN_BYTES = 32
            DRAWN_WHOSE = 0
            DRAWN_PICTURE = 4
            DRAWN_X = 8
            DRAWN_Y = 12
            DRAWN_ART = 16
            DRAWN_LEVEL = 20 # how deep it sits, for a screen drawn level by level (Screen#levels)
            # Must be the places a game can keep (Guardrails::Checks::TooManySprites refuses more), so the
            # table never runs out: a sprite that found it full would be left out where the interpreter,
            # which has no cap for this console, draws it.
            MOST_SPRITES = Console::PLAYSTATION.sprite_places
            # A picture in a sprite's table: its number, and where it is in the painted art.
            POSE_BYTES = 8

            # A texture page's side (TextureMemory::PAGE_TEXELS, loaded after the runtime), which a plane is one
            # or two of each way.
            PAGE_SIDE = 256

            # The copy inside video RAM: then where from (y << 16 | x), where to, and height << 16 | width.
            COPY_IN_VRAM = h::GP0_COPY_IN_VRAM
            # A cell's side in texels, and the halfwords a texel takes at 15 bits; a plane of places takes fewer.
            CELL_TEXELS = 8
            SCREEN_SIZE = (h::SCREEN_HEIGHT << 16) | h::SCREEN_WIDTH
            # How far a halfword's texels count is shifted at each depth: one at 15 bits, two at 8, four at 4.
            SHIFT_BY_DEPTH = { 15 => 0, 8 => 1, 4 => 2 }.freeze

            module_function

            def reserve(memory)
              memory.reserve(PLANES, MOST_PLANES * PLANE_BYTES)
              memory.reserve(BACKDROP, 4)
              memory.reserve(TILES_UP, 4)
              reserve_sprites(memory)
              memory.reserve(BAR_TOP, 4)
              memory.reserve(BAR_COVERS, 4)
              memory.reserve(SCENERY_ROWS, 4)
            end

            # The sprites a pass placed alone (DRAWN), for a painted screen with sprites over it
            # (Runtime::Paint's rt_paint_sprites_shown draws them).
            def reserve_sprites(memory) = memory.reserve(DRAWN, 4 + (MOST_SPRITES * DRAWN_BYTES))

            # The routines that place sprites alone (#emit_sprites), for a painted screen with sprites over it.
            def emit_sprite_places(asm, memory) = emit_sprites(asm, ->(name) { Runtime.at(memory, name) }, levels: false)

            # +screen+ is what the game's tiled screen is drawn with (Screen); +faces+ whether the game also fills
            # the faces of a place, which leave the chip's texture window set; +colors+ whether its colours change
            # as it runs (Runtime::Colors).
            def emit(asm, memory, screen:, faces: false, colors: false)
              at = ->(name) { Runtime.at(memory, name) }
              marks = !screen.marked_planes.empty?
              emit_start(asm)
              emit_plane_routines(asm, at, marks: marks)
              emit_crossing(asm, at, screen.places.length) if screen.crosses
              emit_cell(asm, at, marks: marks)
              BigMaps.emit(asm, memory, blank: screen.blank_cell, marks: marks) unless screen.big_planes.empty?
              emit_sprites(asm, at, levels: !screen.levels.nil?)
              emit_front_sprites_start(asm, at) if screen.front_sprites
              emit_bar(asm, at) unless screen.bar_planes.empty?
              emit_draw(asm, at, screen, faces, colors)
              emit_sprites_at_level(asm, at) if screen.levels
              emit_plane_drawing(asm, at, bar: !screen.bar_planes.empty?, mixes: !screen.mixed_planes.empty?,
                                          narrow: !screen.narrow_planes.empty?)
              emit_marked_cell_drawing(asm, at, bar: !screen.bar_planes.empty?) if marks
              emit_plane_tables(asm, screen.places, screen.depths)
            end

            # rt_tiles_start: two pages, one drawn while the other is shown (Runtime::Paint's
            # rt_paint_screen), since the whole picture is drawn again every pass.
            def emit_start(asm)
              asm.label("rt_tiles_start")
              asm.j("rt_paint_screen") { asm.li(:a0, 1) }
            end

            # v0 = the state of the plane numbered a0.
            def emit_plane_state(asm, at)
              asm.sll(:v0, :a0, 5)
              asm.addu(:v0, :v0, :gp)
              asm.addiu(:v0, :v0, at.call(PLANES))
            end

            PUT_UP_KEPT = %i[s0 s1 s2 s3 s4 s5 s6 s7].freeze

            # rt_plane_put_up: a0 = the plane, a1 = the map's cells (Lowering::Picture#grid_label: a word a
            # cell, row by row, each the place in video RAM of the tile it shows, y << 16 | x, or nought for
            # none), or nought to keep the cells the plane holds (SceneryWrites#emit_put_up_keeping_cells), a2 = not nought to show it from its corner, a3 = how many columns the map's grid has as a
            # power of two (5 for 32, 6 for 64), t4 = how many rows it has, t5 = the background's colour table
            # (PLANE_TABLE), t6 = how deep it sits (PLANE_LEVEL). The map's grid is the plane's size until another
            # goes up on it, so the plane comes round where the map's grid does.
            # rt_plane_take_down: a0 = the plane. rt_plane_scroll: a0 = the plane, a1, a2 = where its view is.
            #
            # s4 and s5 are the plane's width and height in texels, s7 its shift (PLANE_SHIFT).
            #
            # In a game with cells in front (+marks+), a map going up sets its plane's marks too
            # (PLANE_MARKS): all of them cleared, and each cell's set from the word of its tile. A
            # plane that keeps its cells keeps its marks.
            def emit_plane_routines(asm, at, marks:)
              word = ->(index) { DrawList.word_offset_bytes(index) }
              # Past the registers kept, a word for where the plane's marks start.
              frame = 4 * (PUT_UP_KEPT.length + 1 + (marks ? 1 : 0))
              marks_at = 4 * (PUT_UP_KEPT.length + 1)
              asm.label("rt_plane_put_up")
              asm.addiu(:sp, :sp, -frame)
              asm.sw(:ra, 0, :sp)
              PUT_UP_KEPT.each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              emit_plane_state(asm, at)
              asm.li(:t0, 1)
              asm.sw(:t0, PLANE_UP, :v0)
              asm.beq(:a2, :zero, "rt_plane_put_up_view_kept")
              asm.sw(:zero, PLANE_SCROLL_X, :v0)
              asm.sw(:zero, PLANE_SCROLL_Y, :v0)
              asm.label("rt_plane_put_up_view_kept")
              asm.sw(:t5, PLANE_TABLE, :v0)
              asm.sw(:t6, PLANE_LEVEL, :v0)
              emit_plane_shift(asm, :s7, :a0)
              asm.sw(:s7, PLANE_SHIFT, :v0)
              asm.li(:t0, 8)
              asm.sllv(:s4, :t0, :a3) # the width in pixels
              asm.addiu(:t0, :s4, -1)
              asm.sw(:t0, PLANE_WIDTH_MASK, :v0)
              asm.sll(:s5, :t4, 3) # the height in pixels
              asm.addiu(:t0, :s5, -1)
              asm.sw(:t0, PLANE_HEIGHT_MASK, :v0)
              asm.move(:s6, :a3)
              emit_plane_place(asm, :s1, :a0)
              asm.sllv(:s3, :t4, :a3) # how many cells
              asm.beq(:a1, :zero, "rt_plane_put_up_end") # no cells: the plane keeps the ones it holds
              asm.move(:s2, :a1)
              emit_marks_clear(asm, at, marks_at) if marks
              # The plane emptied, a page's height at a time (a fill is at most 511 lines): every pixel
              # 0000h, which the chip does not draw.
              asm.move(:s0, :zero)
              asm.label("rt_plane_put_up_fill")
              DrawList.emit_command(asm, 3) { asm.lui(:a0, Console::PS1Hardware::GP0_FILL >> 16) }
              asm.sll(:t0, :s0, 16)
              asm.addu(:t0, :t0, :s1)
              asm.sw(:t0, word.call(1), :t1)
              asm.srlv(:t2, :s4, :s7) # the width in halfwords
              asm.li(:t0, PAGE_SIDE << 16)
              asm.or(:t0, :t0, :t2)
              asm.sw(:t0, word.call(2), :t1)
              asm.addiu(:s0, :s0, PAGE_SIDE)
              asm.slt(:t0, :s0, :s5)
              asm.bne(:t0, :zero, "rt_plane_put_up_fill")
              # Then each cell's tile, from the last cell back to the first.
              asm.label("rt_plane_put_up_cell")
              asm.addiu(:s3, :s3, -1)
              asm.bltz(:s3, "rt_plane_put_up_end")
              asm.sll(:t0, :s3, 2)
              asm.addu(:t0, :t0, :s2)
              asm.lw(:s0, 0, :t0)
              asm.beq(:s0, :zero, "rt_plane_put_up_cell")
              if marks
                asm.bltz(:s0, "rt_plane_put_up_marked")
                asm.label("rt_plane_put_up_copy")
              end
              DrawList.emit_command(asm, 4) { asm.lui(:a0, COPY_IN_VRAM >> 16) }
              asm.sw(:s0, word.call(1), :t1)
              asm.srlv(:t5, :s3, :s6)
              asm.sll(:t5, :t5, 19) # the row's top line, eight lines a row, in the top half
              asm.li(:t6, 1)
              asm.sllv(:t6, :t6, :s6)
              asm.addiu(:t6, :t6, -1)
              asm.and(:t6, :t6, :s3)
              asm.sll(:t6, :t6, 3)
              asm.srlv(:t6, :t6, :s7) # the column's left edge, in halfwords
              asm.addu(:t5, :t5, :t6)
              asm.addu(:t5, :t5, :s1)
              asm.sw(:t5, word.call(2), :t1)
              emit_cell_size(asm, :t0, :s7)
              asm.b("rt_plane_put_up_cell") { asm.sw(:t0, word.call(3), :t1) }
              emit_put_up_marked(asm, marks_at) if marks
              asm.label("rt_plane_put_up_end")
              asm.lw(:ra, 0, :sp)
              PUT_UP_KEPT.each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.jr(:ra) { asm.addiu(:sp, :sp, frame) }

              asm.label("rt_plane_take_down")
              emit_plane_state(asm, at)
              asm.jr(:ra) { asm.sw(:zero, PLANE_UP, :v0) }

              asm.label("rt_plane_scroll")
              emit_plane_state(asm, at)
              asm.sw(:a1, PLANE_SCROLL_X, :v0)
              asm.jr(:ra) { asm.sw(:a2, PLANE_SCROLL_Y, :v0) }
            end

            # Handing over to the other kind of screen replaces the whole picture (Reference#exec_screen): what was
            # up is gone, and comes back only by being put up again.
            #
            # rt_screen_cross: a0 = 1 for a screen drawn from tiles, 0 for a painted one. TILES_UP is set to it, every
            # plane is taken down, and both pages are made black, the painted screen's backdrop
            # (SceneHandover#backdrop_of), with fills (GP0 02h). A screen drawn from tiles fills its pages again as
            # each pass ends.
            def emit_crossing(asm, at, planes)
              h = Console::PS1Hardware
              asm.label("rt_screen_cross")
              asm.sw(:a0, at.call(TILES_UP), :gp)
              planes.times { |plane| asm.sw(:zero, at.call(PLANES) + (plane * PLANE_BYTES) + PLANE_UP, :gp) }
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              [0, Paint::SECOND_PAGE_TOP_LINE].each do |top|
                DrawList.emit_command(asm, 3) { asm.lui(:a0, h::GP0_FILL >> 16) }
                asm.lui(:t0, top)
                asm.sw(:t0, DrawList.word_offset_bytes(1), :t1)
                asm.li(:t0, SCREEN_SIZE)
                asm.sw(:t0, DrawList.word_offset_bytes(2), :t1)
              end
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
            end

            # +register+ = the corner in video RAM of the plane numbered +plane+ (a register), y << 16 | x,
            # from the table rt_plane_places. Changes t0 and t9.
            def emit_plane_place(asm, register, plane) = emit_plane_table_word(asm, register, plane, "rt_plane_places")

            # +register+ = the shift of the plane numbered +plane+ (PLANE_SHIFT), from the table rt_plane_shifts.
            # Changes t0 and t9.
            def emit_plane_shift(asm, register, plane) = emit_plane_table_word(asm, register, plane, "rt_plane_shifts")

            def emit_plane_table_word(asm, register, plane, table)
              asm.la(:t0, table)
              asm.sll(:t9, plane, 2)
              asm.addu(:t0, :t0, :t9)
              asm.lw(register, 0, :t0)
            end

            # +register+ = the size of a cell as a copy inside video RAM takes it, height << 16 | width in
            # halfwords, on a plane of the shift in +shift+. Changes t2.
            def emit_cell_size(asm, register, shift)
              asm.li(:t2, CELL_TEXELS)
              asm.srlv(:t2, :t2, shift)
              asm.lui(register, CELL_TEXELS)
              asm.or(register, register, :t2)
            end

            # The marks of the plane numbered a0 cleared, and where they start kept at +marks_at+
            # from sp. Changes t0 and t1.
            def emit_marks_clear(asm, at, marks_at)
              asm.sll(:t0, :a0, MARKS_PLANE_BYTES.bit_length - 1)
              asm.addu(:t0, :t0, :gp)
              asm.addiu(:t0, :t0, at.call(PLANE_MARKS))
              asm.sw(:t0, marks_at, :sp)
              asm.addiu(:t1, :t0, MARKS_PLANE_BYTES)
              asm.label("rt_plane_put_up_clear_marks")
              asm.addiu(:t0, :t0, 4)
              asm.bne(:t0, :t1, "rt_plane_put_up_clear_marks") { asm.sw(:zero, -4, :t0) }
            end

            # A marked cell of a map going up (rt_plane_put_up's s3 its place in the map's grid, s6
            # the grid's columns as a power of two, s0 its tile's place with CELL_IN_FRONT): its bit
            # set, and its tile copied as any other. Changes t0 to t5.
            def emit_put_up_marked(asm, marks_at)
              asm.label("rt_plane_put_up_marked")
              asm.lw(:t0, marks_at, :sp)
              asm.srlv(:t1, :s3, :s6) # the row
              asm.sll(:t1, :t1, MARK_ROW_BYTES.bit_length - 1)
              asm.addu(:t0, :t0, :t1)
              asm.li(:t2, 1)
              asm.sllv(:t2, :t2, :s6)
              asm.addiu(:t2, :t2, -1)
              asm.and(:t2, :t2, :s3) # the column
              asm.srl(:t3, :t2, 5)
              asm.sll(:t3, :t3, 2)
              asm.addu(:t0, :t0, :t3) # its word of the row
              asm.li(:t4, 1)
              asm.sllv(:t4, :t4, :t2) # its bit of the word: the count is the column's low five bits
              asm.lw(:t5, 0, :t0)
              asm.or(:t5, :t5, :t4)
              asm.sw(:t5, 0, :t0)
              emit_mark_bit_removed(asm, :s0)
              asm.b("rt_plane_put_up_copy")
            end

            # +place+, a register holding a tile's place in video RAM, with CELL_IN_FRONT taken off.
            def emit_mark_bit_removed(asm, place)
              asm.sll(place, place, 1)
              asm.srl(place, place, 1)
            end

            # rt_plane_cell: a0 = the plane, a1, a2 = the cell's column and row, a3 = where the tile
            # it is to show is in video RAM (y << 16 | x), t4, t5 = how many columns and rows the
            # map has. A cell outside the map is left alone (Reference#change_cell). The tile is
            # copied over the cell. In a game with cells in front (+marks+), a3 may hold
            # CELL_IN_FRONT, and the cell's mark is set or cleared by it.
            def emit_cell(asm, at, marks:)
              word = ->(index) { DrawList.word_offset_bytes(index) }
              asm.label("rt_plane_cell")
              asm.sltu(:t0, :a1, :t4)
              asm.beq(:t0, :zero, "rt_plane_cell_done")
              asm.sltu(:t0, :a2, :t5)
              asm.beq(:t0, :zero, "rt_plane_cell_done")
              emit_cell_mark(asm, at) if marks
              emit_plane_shift(asm, :t8, :a0)
              emit_plane_place(asm, :t6, :a0)
              asm.sll(:t7, :a2, 19)
              asm.addu(:t6, :t6, :t7)
              asm.sll(:t7, :a1, 3)
              asm.srlv(:t7, :t7, :t8)
              asm.addu(:t6, :t6, :t7)
              emit_cell_size(asm, :t9, :t8)
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              DrawList.emit_command(asm, 4) { asm.lui(:a0, COPY_IN_VRAM >> 16) }
              asm.sw(:a3, word.call(1), :t1)
              asm.sw(:t6, word.call(2), :t1)
              asm.sw(:t9, word.call(3), :t1)
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              asm.label("rt_plane_cell_done")
              asm.jr(:ra)
            end

            # The mark of the cell (a1, a2) on the plane numbered a0 set or cleared by CELL_IN_FRONT
            # in a3, which is then taken off a3. Changes t0 to t3.
            def emit_cell_mark(asm, at)
              asm.sll(:t0, :a0, MARKS_PLANE_BYTES.bit_length - 1)
              asm.sll(:t1, :a2, MARK_ROW_BYTES.bit_length - 1)
              asm.addu(:t0, :t0, :t1)
              asm.srl(:t1, :a1, 5)
              asm.sll(:t1, :t1, 2)
              asm.addu(:t0, :t0, :t1)
              asm.addu(:t0, :t0, :gp)
              asm.lw(:t2, at.call(PLANE_MARKS), :t0)
              asm.li(:t1, 1)
              asm.sllv(:t1, :t1, :a1) # the cell's bit: the count is the column's low five bits
              asm.nor(:t1, :zero, :t1)
              asm.and(:t2, :t2, :t1)
              asm.srl(:t3, :a3, 31) # 1 for a cell in front
              asm.sllv(:t3, :t3, :a1)
              asm.or(:t2, :t2, :t3)
              asm.sw(:t2, at.call(PLANE_MARKS), :t0)
              emit_mark_bit_removed(asm, :a3)
            end

            # rt_sprites_begin: no sprite placed yet this pass. rt_sprite_place: a0 = the table of the
            # sprite's pictures (how many, then for each its number and where it is in the painted art, a word
            # each: POSE_BYTES), a1 = which it shows, a2, a3 = where, t4 = whose it is, and on a screen drawn level
            # by level (+levels+, Screen#levels) t5 = how deep it sits. A number naming none of its pictures places
            # nothing (Reference#object_pose_image).
            def emit_sprites(asm, at, levels:)
              drawn = at.call(DRAWN)
              asm.label("rt_sprites_begin")
              asm.jr(:ra) { asm.sw(:zero, drawn, :gp) }

              asm.label("rt_sprite_place")
              asm.lw(:t0, 0, :a0)
              asm.sltu(:t1, :a1, :t0)
              asm.beq(:t1, :zero, "rt_sprite_place_done")
              asm.sll(:t1, :a1, 3)
              asm.addu(:t1, :t1, :a0)
              asm.lw(:t6, 8, :t1)
              asm.lw(:t1, 4, :t1)
              asm.lw(:t2, drawn, :gp)
              asm.sltiu(:t3, :t2, MOST_SPRITES)
              asm.beq(:t3, :zero, "rt_sprite_place_done")
              asm.sll(:t3, :t2, 5)
              asm.addu(:t3, :t3, :gp)
              asm.sw(:t4, drawn + 4 + DRAWN_WHOSE, :t3)
              asm.sw(:t5, drawn + 4 + DRAWN_LEVEL, :t3) if levels
              asm.sw(:t6, drawn + 4 + DRAWN_ART, :t3)
              asm.sw(:t1, drawn + 4 + DRAWN_PICTURE, :t3)
              asm.sw(:a2, drawn + 4 + DRAWN_X, :t3)
              asm.sw(:a3, drawn + 4 + DRAWN_Y, :t3)
              asm.addiu(:t2, :t2, 1)
              asm.sw(:t2, drawn, :gp)
              asm.label("rt_sprite_place_done")
              asm.jr(:ra)

              # rt_draw_order_fault: a run's list names none of its sprites (Lowering::Picture#emit_ordered_run),
              # v0 = the place it holds, a1 = how many sprites the run has. The game stops.
              fault = at.call(Frame::FAULT)
              asm.label("rt_draw_order_fault")
              asm.sw(:zero, fault + Frame::FAULT_LIST, :gp)
              asm.sw(:v0, fault + Frame::FAULT_FIRST, :gp)
              asm.sw(:a1, fault + Frame::FAULT_SECOND, :gp)
              asm.j("rt_fault") { asm.li(:a0, Frame::DRAW_ORDER_NAMES_NONE) }
            end

            # A status bar is a plane drawn from the row its top is at down to the bottom of the screen, its map
            # from its corner, never scrolled (Reference#paint_status_bar): one textured rectangle, since a bar's map
            # is one texture page at most (32 cells each way), no wider than the map, so the columns past it show
            # the backdrop rather than the map come round. The rows past its map are the plane's empty texels.
            #
            # rt_bar_place: a0 = the row its top is at, kept between 0 and the screen's height
            # (Reference#exec_place_bar). rt_bar_covers: a0 = not nought to hide the sprites under it.
            # rt_bar_draw: a0 = the bar's plane's state, a1 = the draw mode naming the page at its corner.
            def emit_bar(asm, at)
              h = Console::PS1Hardware
              word = ->(index) { DrawList.word_offset_bytes(index) }
              asm.label("rt_bar_place")
              asm.bgez(:a0, "rt_bar_place_below_top")
              asm.move(:a0, :zero)
              asm.label("rt_bar_place_below_top")
              asm.slti(:t0, :a0, h::SCREEN_HEIGHT)
              asm.bne(:t0, :zero, "rt_bar_place_on_screen")
              asm.li(:a0, h::SCREEN_HEIGHT)
              asm.label("rt_bar_place_on_screen")
              asm.jr(:ra) { asm.sw(:a0, at.call(BAR_TOP), :gp) }

              asm.label("rt_bar_covers")
              asm.jr(:ra) { asm.sw(:a0, at.call(BAR_COVERS), :gp) }

              asm.label("rt_bar_draw")
              asm.lw(:t4, at.call(BAR_TOP), :gp)
              asm.li(:t5, h::SCREEN_HEIGHT)
              asm.subu(:t5, :t5, :t4) # how many rows it shows
              asm.blez(:t5, "rt_bar_draw_none")
              asm.move(:t6, :a0)
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              DrawList.emit_command(asm, 1) { asm.move(:a0, :a1) }
              DrawList.emit_command(asm, 4) { asm.lui(:a0, h::GP0_TEXTURED_RECTANGLE >> 16) }
              asm.lw(:t0, at.call(Paint::PAGE_Y), :gp)
              asm.addu(:t0, :t0, :t4)
              asm.sll(:t0, :t0, 16)
              asm.sw(:t0, word.call(1), :t1)
              asm.lw(:t0, PLANE_TABLE, :t6) # its corner, 0 across and 0 down in the page, and its colour table
              asm.sw(:t0, word.call(2), :t1)
              asm.lw(:t0, PLANE_WIDTH_MASK, :t6)
              asm.addiu(:t0, :t0, 1)
              asm.slti(:t2, :t0, h::SCREEN_WIDTH)
              asm.bne(:t2, :zero, "rt_bar_draw_fits")
              asm.li(:t0, h::SCREEN_WIDTH)
              asm.label("rt_bar_draw_fits")
              asm.sll(:t5, :t5, 16)
              asm.or(:t0, :t0, :t5)
              asm.sw(:t0, word.call(3), :t1)
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              asm.label("rt_bar_draw_none")
              asm.jr(:ra)
            end

            # The registers rt_tiles_draw keeps: s0 and s1 walk the sprites, s2 and s3 are the status bar up's
            # plane state (nought for none) and draw mode, s4 the level being drawn (Screen#levels).
            DRAW_KEPT = %i[s0 s1 s2 s3 s4].freeze

            # rt_tiles_draw: the whole picture, into the page this pass draws (Runtime::Paint::PAGE_Y), as the
            # interpreter paints it (Reference#repaint_view). The backdrop is a fill of the page; then the status
            # bar up, if one is; then each plane that is up, the back one first, a textured rectangle the size of
            # the screen from its page of video RAM, down to the bar's top; then each sprite the pass placed, as
            # the painted screen draws a picture. A screen whose stack puts a background in front of a sprite, or
            # whose sprites change layer (Screen#levels), is drawn a level at a time instead: the planes at the
            # level, then the sprites at it. Last, a bar that covers sprites is drawn again over them, on the
            # backdrop.
            #
            # A plane that draws every pixel hides the backdrop and every plane behind it, so while one is up the
            # drawing starts at it: the front-most of them up is found first, and nothing behind it is sent to the
            # chip, which would fill the whole screen for each only to have it covered. Not while a status bar
            # shows, below whose top no plane is drawn.
            def emit_draw(asm, at, screen, faces, colors)
              h = Console::PS1Hardware
              bar = !screen.bar_planes.empty?
              frame = 4 * (DRAW_KEPT.length + 1)
              asm.label("rt_tiles_draw")
              if screen.crosses
                # A painted screen up draws itself.
                asm.lw(:t0, at.call(TILES_UP), :gp)
                asm.bne(:t0, :zero, "rt_tiles_draw_up")
                asm.jr(:ra)
                asm.label("rt_tiles_draw_up")
              end
              asm.addiu(:sp, :sp, -frame)
              asm.sw(:ra, 0, :sp)
              DRAW_KEPT.each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              # Must come first: the colours the pass changed are in their tables before anything reads them.
              asm.jal("rt_colors_shown") if colors
              asm.jal("rt_face_chip_put_back") if faces
              # A big map's cells coming into view are copied onto its plane before it is drawn.
              screen.big_planes.each { |plane| asm.jal("rt_big_follow") { asm.li(:a0, plane) } }
              # The texels copied into a plane since the last picture are read afresh, not from the chip's cache.
              DrawList.emit_command(asm, 1) { asm.lui(:a0, h::GP0_CLEAR_CACHE >> 16) }
              emit_bar_search(asm, at, screen) if bar
              unless screen.opaque.empty?
                asm.bne(:s2, :zero, "rt_tiles_draw_backdrop") if bar
                screen.opaque.sort.each do |plane|
                  asm.lw(:t0, at.call(PLANES) + (plane * PLANE_BYTES) + PLANE_UP, :gp)
                  asm.bne(:t0, :zero, "rt_tiles_draw_from_#{plane}")
                end
              end
              asm.label("rt_tiles_draw_backdrop")
              emit_backdrop_fill(asm, at, top: nil)
              # The backdrop and each background are a fill or rectangles the size of the screen, which the
              # chip takes long to draw: each goes to it as soon as the DMA is free (rt_draw_list_kick).
              asm.jal("rt_draw_list_kick")
              emit_bar_draw_call(asm, "rt_tiles_draw_scenery") if bar
              if screen.levels
                emit_draw_by_level(asm, at, screen)
              else
                emit_planes_then_sprites(asm, at, screen)
              end
              emit_marked_planes(asm, at, screen) unless screen.marked_planes.empty?
              emit_bar_over_sprites(asm, at) if bar
              emit_front_sprites_drawn(asm, at) if screen.front_sprites
              asm.lw(:ra, 0, :sp)
              DRAW_KEPT.each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.jr(:ra) { asm.addiu(:sp, :sp, frame) }
              emit_opaque_level_starts(asm, at, screen) if screen.levels
            end

            # A fill of the backdrop's colour, over the whole page, or from row +top+ (a register) down.
            def emit_backdrop_fill(asm, at, top:)
              h = Console::PS1Hardware
              asm.lw(:a0, at.call(BACKDROP), :gp)
              DrawList.emit_command(asm, 3)
              asm.lw(:t0, at.call(Paint::PAGE_Y), :gp)
              asm.addu(:t0, :t0, top) if top
              asm.sll(:t0, :t0, 16)
              asm.sw(:t0, DrawList.word_offset_bytes(1), :t1)
              if top
                asm.li(:t0, h::SCREEN_HEIGHT)
                asm.subu(:t0, :t0, top)
                asm.sll(:t0, :t0, 16)
                asm.ori(:t0, :t0, h::SCREEN_WIDTH)
              else
                asm.li(:t0, SCREEN_SIZE)
              end
              asm.sw(:t0, DrawList.word_offset_bytes(2), :t1)
            end

            # The status bar up, if one is: s2 = its plane's state, or nought, and s3 = the draw mode naming its page;
            # and SCENERY_ROWS set to the rows the backgrounds are drawn in, down to its top, or the whole screen.
            def emit_bar_search(asm, at, screen)
              asm.li(:t0, Console::PS1Hardware::SCREEN_HEIGHT)
              asm.sw(:t0, at.call(SCENERY_ROWS), :gp)
              asm.move(:s2, :zero)
              screen.bar_planes.each do |plane|
                state = at.call(PLANES) + (plane * PLANE_BYTES)
                other = "rt_tiles_draw_no_bar_on_#{plane}"
                asm.lw(:t0, state + PLANE_UP, :gp)
                asm.beq(:t0, :zero, other)
                asm.lw(:t0, state + PLANE_LEVEL, :gp)
                asm.bgez(:t0, other)
                asm.addiu(:s2, :gp, state)
                asm.li(:s3, plane_draw_mode(screen.places.fetch(plane), screen.depths.fetch(plane)))
                asm.lw(:t0, at.call(BAR_TOP), :gp)
                asm.sw(:t0, at.call(SCENERY_ROWS), :gp)
                asm.label(other)
              end
            end

            # The status bar up drawn, if one is (s2, s3), going on at +past+.
            def emit_bar_draw_call(asm, past)
              asm.beq(:s2, :zero, past)
              asm.move(:a0, :s2)
              asm.jal("rt_bar_draw") { asm.move(:a1, :s3) }
              asm.jal("rt_draw_list_kick")
              asm.label(past)
            end

            # rt_front_sprites_start: the sprites placed from here on are those in front.
            def emit_front_sprites_start(asm, at)
              asm.label("rt_front_sprites_start")
              asm.lw(:t0, at.call(DRAWN), :gp)
              asm.jr(:ra) { asm.sw(:t0, at.call(FRONT_SPRITES_FROM), :gp) }
            end

            # The sprites in front the pass placed, drawn again. A pass that hid the sprites placed
            # none, and left the count before them as an earlier pass had it, so the rows left can
            # come below nought.
            def emit_front_sprites_drawn(asm, at)
              drawn = at.call(DRAWN)
              asm.lw(:t0, at.call(FRONT_SPRITES_FROM), :gp)
              asm.lw(:s0, drawn, :gp)
              asm.sll(:t1, :t0, DRAWN_BYTES.bit_length - 1)
              asm.addiu(:s1, :gp, drawn + 4)
              asm.addu(:s1, :s1, :t1)
              asm.subu(:s0, :s0, :t0)
              asm.label("rt_tiles_draw_front_sprite")
              asm.blez(:s0, "rt_tiles_draw_front_sprites_end")
              asm.lw(:a0, DRAWN_ART, :s1)
              asm.lw(:a1, DRAWN_X, :s1)
              asm.lw(:a2, DRAWN_Y, :s1)
              asm.jal("rt_paint_blit")
              asm.addiu(:s1, :s1, DRAWN_BYTES)
              asm.b("rt_tiles_draw_front_sprite") { asm.addiu(:s0, :s0, -1) }
              asm.label("rt_tiles_draw_front_sprites_end")
            end

            # A status bar that covers sprites (Reference#paint_bar_over_sprites): its rows filled with the
            # backdrop again, over the sprites, and the bar drawn on that.
            def emit_bar_over_sprites(asm, at)
              asm.beq(:s2, :zero, "rt_tiles_draw_uncovered")
              asm.lw(:t0, at.call(BAR_COVERS), :gp)
              asm.beq(:t0, :zero, "rt_tiles_draw_uncovered")
              asm.lw(:t4, at.call(BAR_TOP), :gp)
              asm.slti(:t0, :t4, Console::PS1Hardware::SCREEN_HEIGHT)
              asm.beq(:t0, :zero, "rt_tiles_draw_uncovered")
              emit_backdrop_fill(asm, at, top: :t4)
              emit_bar_draw_call(asm, "rt_tiles_draw_uncovered")
            end

            # Each plane that is up, the back one first, and then every sprite, in the order the pass placed
            # them. A status bar's plane is drawn by itself (#emit_bar_draw_call).
            def emit_planes_then_sprites(asm, at, screen)
              (screen.places.length - 1).downto(0) do |plane|
                state = at.call(PLANES) + (plane * PLANE_BYTES)
                skip = "rt_tiles_draw_not_#{plane}"
                asm.lw(:t0, state + PLANE_UP, :gp)
                asm.beq(:t0, :zero, skip)
                if screen.bar_planes.include?(plane)
                  asm.lw(:t0, state + PLANE_LEVEL, :gp)
                  asm.bltz(:t0, skip)
                end
                asm.label("rt_tiles_draw_from_#{plane}") if screen.opaque.include?(plane)
                emit_plane_draw_call(asm, at, screen, state, plane)
                asm.label(skip)
              end
              drawn = at.call(DRAWN)
              asm.lw(:s0, drawn, :gp)
              asm.addiu(:s1, :gp, drawn + 4)
              asm.label("rt_tiles_draw_sprite")
              asm.beq(:s0, :zero, "rt_tiles_draw_sprites_end")
              asm.lw(:a0, DRAWN_ART, :s1)
              asm.lw(:a1, DRAWN_X, :s1)
              asm.lw(:a2, DRAWN_Y, :s1)
              asm.jal("rt_paint_blit")
              asm.addiu(:s1, :s1, DRAWN_BYTES)
              asm.b("rt_tiles_draw_sprite") { asm.addiu(:s0, :s0, -1) }
              asm.label("rt_tiles_draw_sprites_end")
            end

            # rt_plane_draw called for plane +plane+; in a game with a see-through background, with
            # a2 the textured rectangle's command, and for a plane one goes up on, a2 and the draw
            # mode's way of mixing read from its PLANE_MIXES word, and the plane passed over where
            # that is PLANE_NOT_DRAWN. +routine+ is another that takes the same arguments, and
            # +command+ says whether it reads a2 where no background is see-through; +passed_over+
            # names the label past the call.
            def emit_plane_draw_call(asm, at, screen, state, plane, routine: plane_draw_routine(screen, plane),
                                     command: !screen.mixed_planes.empty?, passed_over: "rt_tiles_draw_passed_over")
              h = Console::PS1Hardware
              mixed = screen.mixed_planes.include?(plane)
              not_drawn = "#{passed_over}_#{plane}"
              asm.addiu(:a0, :gp, state)
              if mixed
                asm.lw(:a2, at.call(PLANE_MIXES) + (plane * 4), :gp)
                asm.li(:a1, plane_draw_mode(screen.places.fetch(plane), screen.depths.fetch(plane)))
                asm.beq(:a2, :zero, not_drawn) { asm.andi(:t0, :a2, h::SEMI_TRANSPARENCY_MASK) }
                asm.jal(routine) { asm.or(:a1, :a1, :t0) }
              else
                asm.lui(:a2, h::GP0_TEXTURED_RECTANGLE >> 16) if command
                asm.li(:a1, plane_draw_mode(screen.places.fetch(plane), screen.depths.fetch(plane)))
                asm.jal(routine)
              end
              asm.jal("rt_draw_list_kick")
              asm.label(not_drawn) if mixed
            end

            # rt_plane_draw, or its entry for a plane narrower than the field it comes round in.
            def plane_draw_routine(screen, plane)
              screen.narrow_planes.include?(plane) ? "rt_plane_draw_narrow" : "rt_plane_draw"
            end

            # The marked cells of each plane that is up, drawn over the sprites, in the order the
            # planes are drawn in (Reference#paint_cells_in_front): the back plane first, and a
            # level at a time on a screen drawn level by level. Every marked plane, whatever the
            # drawing above started from: a marked cell of a plane another one hides is over that
            # one.
            def emit_marked_planes(asm, at, screen)
              back_first = screen.marked_planes.sort.reverse
              if screen.levels
                asm.move(:s4, :zero)
                asm.label("rt_tiles_draw_cells_level")
              end
              back_first.each do |plane|
                state = at.call(PLANES) + (plane * PLANE_BYTES)
                skip = "rt_tiles_draw_cells_not_#{plane}"
                asm.lw(:t0, state + PLANE_UP, :gp)
                asm.beq(:t0, :zero, skip)
                if screen.levels
                  asm.lw(:t0, state + PLANE_LEVEL, :gp)
                  asm.bne(:t0, :s4, skip)
                elsif screen.bar_planes.include?(plane)
                  asm.lw(:t0, state + PLANE_LEVEL, :gp)
                  asm.bltz(:t0, skip)
                end
                asm.addiu(:a3, :gp, at.call(PLANE_MARKS) + (plane * MARKS_PLANE_BYTES))
                emit_plane_draw_call(asm, at, screen, state, plane, routine: "rt_marked_cells_draw", command: true,
                                                                    passed_over: "rt_tiles_draw_cells_passed_over")
                asm.label(skip)
              end
              return unless screen.levels

              asm.addiu(:s4, :s4, 1)
              asm.slti(:t0, :s4, screen.levels)
              asm.bne(:t0, :zero, "rt_tiles_draw_cells_level")
            end

            # Where rt_marked_cells_draw keeps, from sp, what a command's routine would change: ra
            # and the registers kept come first.
            CELLS_COMMAND = 36
            CELLS_ROWS_SHOWN = 40
            CELLS_DRAW_MODE_SENT = 44
            CELLS_TOP = 48
            CELLS_HEIGHT = 52
            CELLS_TEXEL_ROW = 56
            CELLS_PIECE_END = 60
            CELLS_COLUMN_X = 64
            CELLS_COLUMN_TEXEL = 68
            CELLS_RUN_X = 72
            CELLS_RUN_TEXEL = 76
            CELLS_DRAW_MODE = 80
            CELLS_RUN_WIDTH = 84
            CELLS_FRAME = 88

            # rt_marked_cells_draw: a0 = a plane's state, a1 = the draw mode naming the page at its
            # corner, a2 = the rectangles' command, a3 = the plane's marks. Each row of cells on the
            # screen with a mark is drawn as rt_plane_draw draws the plane, a page at a time, a
            # textured rectangle for each run of marked cells side by side; a row with none costs a
            # test of its two words. Each run is cut to the screen, and in a game with a status bar
            # (+bar+) to the rows above its top, which the chip would not do for the bar.
            #
            # s0 is the state, s1 the draw mode, s2 the marks, s3 the row of the plane, in texels,
            # and s4 the screen's line of that row, above the screen for the first; s5 and s6 the
            # screen's column and the plane's at the left of a page's piece; s7 the piece's marks,
            # from the column it starts in, taken off as they are drawn.
            def emit_marked_cell_drawing(asm, at, bar:)
              h = Console::PS1Hardware
              asm.label("rt_marked_cells_draw")
              asm.addiu(:sp, :sp, -CELLS_FRAME)
              asm.sw(:ra, 0, :sp)
              PLANE_DRAW_KEPT.each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              asm.move(:s0, :a0)
              asm.move(:s1, :a1)
              asm.move(:s2, :a3)
              asm.sw(:a2, CELLS_COMMAND, :sp)
              asm.sw(:zero, CELLS_DRAW_MODE_SENT, :sp) # which no draw mode is
              if bar
                asm.lw(:t0, at.call(SCENERY_ROWS), :gp)
              else
                asm.li(:t0, h::SCREEN_HEIGHT)
              end
              asm.sw(:t0, CELLS_ROWS_SHOWN, :sp)
              asm.lw(:t0, PLANE_SCROLL_Y, :s0)
              asm.lw(:t1, PLANE_HEIGHT_MASK, :s0)
              asm.and(:t0, :t0, :t1)
              asm.andi(:t2, :t0, CELL_TEXELS - 1)
              asm.subu(:s4, :zero, :t2)
              asm.srl(:t0, :t0, 3)
              asm.sll(:s3, :t0, 3)
              emit_marked_row(asm)
              asm.label("rt_marked_cells_done")
              asm.lw(:ra, 0, :sp)
              PLANE_DRAW_KEPT.each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.jr(:ra) { asm.addiu(:sp, :sp, CELLS_FRAME) }
              emit_marked_run(asm, at)
            end

            # The rows of cells on the screen, top to bottom: for one with a mark, what a run of it
            # is drawn in (CELLS_TOP and on), then its pieces across. The rows with none are passed
            # over in a loop of their own that keeps what it reads in registers (t7 the plane's
            # height mask, t8 the rows shown): it is what a screen costs where nothing is marked,
            # and it calls nothing that would change them.
            def emit_marked_row(asm)
              h = Console::PS1Hardware
              asm.label("rt_marked_cells_rows")
              asm.lw(:t8, CELLS_ROWS_SHOWN, :sp)
              asm.lw(:t7, PLANE_HEIGHT_MASK, :s0)
              asm.label("rt_marked_cells_row")
              asm.slt(:t1, :s4, :t8)
              asm.beq(:t1, :zero, "rt_marked_cells_done")
              # A row's words are MARK_ROW_BYTES for CELL_TEXELS texels, so the row's line in the
              # plane is also how far into the marks they are.
              asm.addu(:t0, :s2, :s3)
              asm.lw(:t1, 0, :t0)
              asm.lw(:t2, 4, :t0)
              asm.or(:t1, :t1, :t2)
              asm.bne(:t1, :zero, "rt_marked_cells_drawn_row")
              asm.addiu(:s4, :s4, CELL_TEXELS)
              asm.addiu(:s3, :s3, CELL_TEXELS)
              asm.b("rt_marked_cells_row") { asm.and(:s3, :s3, :t7) }

              asm.label("rt_marked_cells_drawn_row")
              # The row cut to the screen: t3 its top line, t4 the texels cut off above, t5 its
              # height.
              asm.move(:t3, :s4)
              asm.move(:t4, :zero)
              asm.li(:t5, CELL_TEXELS)
              asm.bgez(:s4, "rt_marked_cells_top_shown")
              asm.subu(:t4, :zero, :s4)
              asm.addu(:t5, :t5, :s4)
              asm.move(:t3, :zero)
              asm.label("rt_marked_cells_top_shown")
              asm.lw(:t0, CELLS_ROWS_SHOWN, :sp)
              asm.subu(:t6, :t0, :t3)
              asm.slt(:t1, :t6, :t5)
              asm.beq(:t1, :zero, "rt_marked_cells_bottom_shown")
              asm.move(:t5, :t6)
              asm.label("rt_marked_cells_bottom_shown")
              asm.sw(:t3, CELLS_TOP, :sp)
              asm.sw(:t5, CELLS_HEIGHT, :sp)
              asm.addu(:t4, :t4, :s3)
              asm.andi(:t4, :t4, PAGE_SIDE - 1)
              asm.sw(:t4, CELLS_TEXEL_ROW, :sp)
              asm.lw(:t0, PLANE_SCROLL_X, :s0)
              asm.lw(:t1, PLANE_WIDTH_MASK, :s0)
              asm.and(:s6, :t0, :t1)
              asm.move(:s5, :zero)

              asm.label("rt_marked_cells_piece")
              # The piece: as far as the page's edge or the screen's (t2), and t0 its place in the
              # page.
              asm.andi(:t0, :s6, PAGE_SIDE - 1)
              asm.li(:t1, PAGE_SIDE)
              asm.subu(:t2, :t1, :t0)
              asm.li(:t1, h::SCREEN_WIDTH)
              asm.subu(:t1, :t1, :s5)
              asm.slt(:t3, :t1, :t2)
              asm.beq(:t3, :zero, "rt_marked_cells_piece_fits")
              asm.move(:t2, :t1)
              asm.label("rt_marked_cells_piece_fits")
              asm.addu(:t3, :s5, :t2)
              asm.sw(:t3, CELLS_PIECE_END, :sp)
              asm.srl(:t4, :s6, 8)
              asm.sll(:t4, :t4, 2)
              asm.addu(:t3, :s2, :s3)
              asm.addu(:t3, :t3, :t4)
              asm.lw(:s7, 0, :t3) # the page's word of the row
              asm.srl(:t4, :t0, 3) # the column the view starts in
              asm.srlv(:s7, :s7, :t4)
              asm.beq(:s7, :zero, "rt_marked_cells_piece_drawn")
              asm.andi(:t5, :t0, CELL_TEXELS - 1)
              asm.subu(:t6, :s5, :t5)
              asm.sw(:t6, CELLS_COLUMN_X, :sp) # where that column starts on the screen
              asm.sll(:t4, :t4, 3)
              asm.sw(:t4, CELLS_COLUMN_TEXEL, :sp) # ...and in the page
              # The draw mode of the page, as rt_plane_draw works it out.
              asm.lw(:t4, PLANE_SHIFT, :s0)
              asm.li(:t5, 2)
              asm.subu(:t5, :t5, :t4)
              asm.srl(:t6, :s6, 8)
              asm.sllv(:t6, :t6, :t5)
              asm.srl(:t4, :s3, 8)
              asm.sll(:t4, :t4, 4)
              asm.addu(:t6, :t6, :t4)
              asm.addu(:t6, :t6, :s1)
              asm.sw(:t6, CELLS_DRAW_MODE, :sp)
              asm.jal("rt_marked_cells_runs")

              asm.label("rt_marked_cells_piece_drawn")
              asm.lw(:t0, CELLS_PIECE_END, :sp)
              asm.lw(:t1, PLANE_WIDTH_MASK, :s0)
              asm.subu(:t2, :t0, :s5)
              asm.addu(:s6, :s6, :t2)
              asm.and(:s6, :s6, :t1)
              asm.move(:s5, :t0)
              asm.slti(:t1, :s5, h::SCREEN_WIDTH)
              asm.bne(:t1, :zero, "rt_marked_cells_piece")

              asm.addiu(:s4, :s4, CELL_TEXELS)
              asm.lw(:t0, PLANE_HEIGHT_MASK, :s0)
              asm.addiu(:s3, :s3, CELL_TEXELS)
              asm.b("rt_marked_cells_rows") { asm.and(:s3, :s3, :t0) }
            end

            # rt_marked_cells_runs: each run of marked cells of the piece (s7), drawn; returns when
            # none is left. Each command routine it calls writes over ra, so it pushes a word of
            # its own for its return address.
            def emit_marked_run(asm, at)
              word = ->(index) { DrawList.word_offset_bytes(index) }
              asm.label("rt_marked_cells_runs")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              # Everything the frame keeps is now 4 further from sp.
              kept = ->(place) { place + 4 }
              asm.label("rt_marked_cells_run")
              asm.beq(:s7, :zero, "rt_marked_cells_runs_end")
              asm.lw(:t0, kept.(CELLS_COLUMN_X), :sp)
              asm.lw(:t1, kept.(CELLS_COLUMN_TEXEL), :sp)
              asm.label("rt_marked_cells_skip")
              asm.andi(:t2, :s7, 1)
              asm.bne(:t2, :zero, "rt_marked_cells_run_starts")
              asm.srl(:s7, :s7, 1)
              asm.addiu(:t0, :t0, CELL_TEXELS)
              asm.b("rt_marked_cells_skip") { asm.addiu(:t1, :t1, CELL_TEXELS) }
              asm.label("rt_marked_cells_run_starts")
              asm.sw(:t0, kept.(CELLS_RUN_X), :sp)
              asm.sw(:t1, kept.(CELLS_RUN_TEXEL), :sp)
              asm.label("rt_marked_cells_run_goes_on")
              asm.srl(:s7, :s7, 1)
              asm.addiu(:t0, :t0, CELL_TEXELS)
              asm.addiu(:t1, :t1, CELL_TEXELS)
              asm.andi(:t2, :s7, 1)
              asm.bne(:t2, :zero, "rt_marked_cells_run_goes_on")
              asm.sw(:t0, kept.(CELLS_COLUMN_X), :sp)
              asm.sw(:t1, kept.(CELLS_COLUMN_TEXEL), :sp)
              # The run cut to the piece: t0 its end, t3 its start on the screen and t6 in the page.
              asm.lw(:t4, kept.(CELLS_PIECE_END), :sp)
              asm.slt(:t2, :t4, :t0)
              asm.beq(:t2, :zero, "rt_marked_cells_end_shown")
              asm.move(:t0, :t4)
              asm.label("rt_marked_cells_end_shown")
              asm.lw(:t3, kept.(CELLS_RUN_X), :sp)
              asm.lw(:t6, kept.(CELLS_RUN_TEXEL), :sp)
              asm.slt(:t2, :t3, :s5)
              asm.beq(:t2, :zero, "rt_marked_cells_start_shown")
              asm.subu(:t2, :s5, :t3)
              asm.addu(:t6, :t6, :t2)
              asm.move(:t3, :s5)
              asm.label("rt_marked_cells_start_shown")
              asm.subu(:t0, :t0, :t3)
              asm.blez(:t0, "rt_marked_cells_run") # all past the piece's end
              asm.sw(:t3, kept.(CELLS_RUN_X), :sp)
              asm.sw(:t6, kept.(CELLS_RUN_TEXEL), :sp)
              asm.sw(:t0, kept.(CELLS_RUN_WIDTH), :sp)
              asm.lw(:a0, kept.(CELLS_DRAW_MODE), :sp)
              asm.lw(:t0, kept.(CELLS_DRAW_MODE_SENT), :sp)
              asm.beq(:a0, :t0, "rt_marked_cells_mode_set")
              asm.sw(:a0, kept.(CELLS_DRAW_MODE_SENT), :sp)
              DrawList.emit_command(asm, 1)
              asm.label("rt_marked_cells_mode_set")
              asm.lw(:a0, kept.(CELLS_COMMAND), :sp)
              DrawList.emit_command(asm, 4)
              asm.lw(:t0, at.call(Paint::PAGE_Y), :gp)
              asm.lw(:t2, kept.(CELLS_TOP), :sp)
              asm.addu(:t0, :t0, :t2)
              asm.sll(:t0, :t0, 16)
              asm.lw(:t2, kept.(CELLS_RUN_X), :sp)
              asm.or(:t0, :t0, :t2)
              asm.sw(:t0, word.call(1), :t1)
              asm.lw(:t0, kept.(CELLS_TEXEL_ROW), :sp)
              asm.sll(:t0, :t0, 8)
              asm.lw(:t2, kept.(CELLS_RUN_TEXEL), :sp)
              asm.or(:t0, :t0, :t2)
              asm.lw(:t2, PLANE_TABLE, :s0)
              asm.or(:t0, :t0, :t2)
              asm.sw(:t0, word.call(2), :t1)
              asm.lw(:t0, kept.(CELLS_HEIGHT), :sp)
              asm.sll(:t0, :t0, 16)
              asm.lw(:t2, kept.(CELLS_RUN_WIDTH), :sp)
              asm.or(:t0, :t0, :t2)
              asm.sw(:t0, word.call(3), :t1)
              asm.b("rt_marked_cells_run")
              asm.label("rt_marked_cells_runs_end")
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
            end

            # The picture a level at a time (Reference#repaint_view), s4 the level: at each, the planes up whose
            # background sits there, the back one first, then the sprites placed at it (rt_sprites_draw_at_level).
            # A status bar's plane sits at no level (BAR_LEVEL), so is never one of them.
            def emit_draw_by_level(asm, at, screen)
              asm.move(:s4, :zero)
              asm.label("rt_tiles_draw_level")
              (screen.places.length - 1).downto(0) do |plane|
                state = at.call(PLANES) + (plane * PLANE_BYTES)
                skip = "rt_tiles_draw_not_#{plane}"
                asm.lw(:t0, state + PLANE_UP, :gp)
                asm.beq(:t0, :zero, skip)
                asm.lw(:t0, state + PLANE_LEVEL, :gp)
                asm.bne(:t0, :s4, skip)
                emit_plane_draw_call(asm, at, screen, state, plane)
                asm.label(skip)
              end
              asm.jal("rt_sprites_draw_at_level") { asm.move(:a0, :s4) }
              asm.addiu(:s4, :s4, 1)
              asm.slti(:t0, :s4, screen.levels)
              asm.bne(:t0, :zero, "rt_tiles_draw_level")
            end

            # Where the drawing starts from a plane that draws every pixel, on a screen drawn a level at a time: at
            # its level, with nothing behind it drawn. Planes behind it at its own level are still drawn, and
            # covered.
            def emit_opaque_level_starts(asm, at, screen)
              screen.opaque.each do |plane|
                asm.label("rt_tiles_draw_from_#{plane}")
                asm.lw(:s4, at.call(PLANES) + (plane * PLANE_BYTES) + PLANE_LEVEL, :gp)
                asm.b("rt_tiles_draw_level")
              end
            end

            # rt_sprites_draw_at_level: a0 = a level; every sprite the pass placed at it, in the order placed.
            def emit_sprites_at_level(asm, at)
              drawn = at.call(DRAWN)
              asm.label("rt_sprites_draw_at_level")
              asm.addiu(:sp, :sp, -16)
              asm.sw(:ra, 0, :sp)
              asm.sw(:s0, 4, :sp)
              asm.sw(:s1, 8, :sp)
              asm.sw(:s2, 12, :sp)
              asm.move(:s2, :a0)
              asm.lw(:s0, drawn, :gp)
              asm.addiu(:s1, :gp, drawn + 4)
              asm.label("rt_sprites_draw_at_level_next")
              asm.beq(:s0, :zero, "rt_sprites_draw_at_level_end")
              asm.lw(:t0, DRAWN_LEVEL, :s1)
              asm.bne(:t0, :s2, "rt_sprites_draw_at_level_other")
              asm.lw(:a0, DRAWN_ART, :s1)
              asm.lw(:a1, DRAWN_X, :s1)
              asm.lw(:a2, DRAWN_Y, :s1)
              asm.jal("rt_paint_blit")
              asm.label("rt_sprites_draw_at_level_other")
              asm.addiu(:s1, :s1, DRAWN_BYTES)
              asm.b("rt_sprites_draw_at_level_next") { asm.addiu(:s0, :s0, -1) }
              asm.label("rt_sprites_draw_at_level_end")
              asm.lw(:ra, 0, :sp)
              asm.lw(:s0, 4, :sp)
              asm.lw(:s1, 8, :sp)
              asm.lw(:s2, 12, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 16) }
            end

            # The draw mode naming the texture page at the corner of +place+ (TextureMemory::Plane), at +depth+ bits.
            def plane_draw_mode(place, depth)
              h = Console::PS1Hardware
              h::GP0_DRAW_MODE | (place.x / TextureMemory::PAGE_STEP_HALFWORDS) | ((place.y / TextureMemory::PAGE_TEXELS) << 4) |
                TextureMemory::DEPTH_BITS.fetch(depth) | h::DRAW_ON_SHOWN_PICTURE
            end

            PLANE_DRAW_KEPT = %i[s0 s1 s2 s3 s4 s5 s6 s7].freeze

            # rt_plane_draw: a0 = a plane's state, a1 = the draw mode naming the page at its corner. The screen is
            # covered by textured rectangles, each from one texture page of the plane: a rectangle's place in its
            # page is a byte each way, so each runs from where the view is in a page to that page's edge or the
            # screen's, and the next starts in the next page, back at the plane's first past its last (the map
            # comes round). A plane of one page each way is so drawn in up to two rectangles across and two down.
            #
            # s2 and s3 are the screen's line and the plane's at the top of a band, s4 the band's height; s5 and
            # s6 the screen's column and the plane's at the left of a rectangle, s7 its width.
            #
            # In a game with a status bar (+bar+) the bands go down to the bar's top (SCENERY_ROWS), and a bar at
            # the top of the screen leaves nothing of the plane to draw.
            #
            # In a game with a see-through background (+mixes+), a2 = the rectangles' command (#emit_plane_draw_call),
            # which no routine called here changes. Its low bits may hold the way the plane mixes, which land in the
            # command's colour, and a raw textured rectangle mixes no colour in.
            def emit_plane_drawing(asm, at, bar:, mixes: false, narrow: false)
              h = Console::PS1Hardware
              word = ->(index) { DrawList.word_offset_bytes(index) }
              rows = at.call(SCENERY_ROWS) if bar
              # In a narrow plane's game, the columns past which the plane in hand holds nothing are
              # kept above the registers kept.
              held_at = 4 * (PLANE_DRAW_KEPT.length + 1)
              frame = 4 * (PLANE_DRAW_KEPT.length + 1 + (narrow ? 1 : 0))
              if narrow
                asm.label("rt_plane_draw_narrow")
                asm.b("rt_plane_draw_entry") { asm.li(:t9, PAGE_SIDE) }
              end
              asm.label("rt_plane_draw")
              if narrow
                asm.li(:t9, 0x7FFF) # no plane comes round this far: all it comes round in is drawn
                asm.label("rt_plane_draw_entry")
              end
              if bar
                asm.lw(:t0, rows, :gp)
                asm.blez(:t0, "rt_plane_draw_none")
              end
              asm.addiu(:sp, :sp, -frame)
              asm.sw(:ra, 0, :sp)
              PLANE_DRAW_KEPT.each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              asm.sw(:t9, held_at, :sp) if narrow
              asm.move(:s0, :a0)
              asm.move(:s1, :a1)
              asm.lw(:t0, PLANE_SCROLL_Y, :s0)
              asm.lw(:t1, PLANE_HEIGHT_MASK, :s0)
              asm.and(:s3, :t0, :t1)
              asm.move(:s2, :zero)
              asm.label("rt_plane_draw_band")
              emit_run_to_page_edge(asm, :s4, :s3, h::SCREEN_HEIGHT, :s2, "rt_plane_draw_band_fits", limit_at: rows)
              asm.lw(:t0, PLANE_SCROLL_X, :s0)
              asm.lw(:t1, PLANE_WIDTH_MASK, :s0)
              asm.and(:s6, :t0, :t1)
              asm.move(:s5, :zero)
              asm.label("rt_plane_draw_piece")
              emit_run_to_page_edge(asm, :s7, :s6, h::SCREEN_WIDTH, :s5, "rt_plane_draw_piece_fits")
              if narrow
                # Past the page of a narrow plane nothing is drawn: the run to the next page is
                # skipped.
                asm.lw(:t0, held_at, :sp)
                asm.slt(:t0, :s6, :t0)
                asm.beq(:t0, :zero, "rt_plane_draw_piece_past")
              end
              # The page: the corner's, then for each page across as many 64s of halfwords as 256 texels take
              # (four at 15 bits, two at 8, one at 4), and one down.
              asm.lw(:t4, PLANE_SHIFT, :s0)
              asm.li(:t5, 2)
              asm.subu(:t5, :t5, :t4)
              asm.srl(:t0, :s6, 8)
              asm.sllv(:t0, :t0, :t5)
              asm.srl(:t1, :s3, 8)
              asm.sll(:t1, :t1, 4)
              asm.addu(:a0, :s1, :t0)
              DrawList.emit_command(asm, 1) { asm.addu(:a0, :a0, :t1) }
              if mixes
                DrawList.emit_command(asm, 4) { asm.move(:a0, :a2) }
              else
                DrawList.emit_command(asm, 4) { asm.lui(:a0, h::GP0_TEXTURED_RECTANGLE >> 16) }
              end
              asm.lw(:t0, at.call(Paint::PAGE_Y), :gp)
              asm.addu(:t0, :t0, :s2)
              asm.sll(:t0, :t0, 16)
              asm.or(:t0, :t0, :s5)
              asm.sw(:t0, word.call(1), :t1)
              asm.andi(:t2, :s3, PAGE_SIDE - 1)
              asm.sll(:t2, :t2, 8)
              asm.andi(:t3, :s6, PAGE_SIDE - 1)
              asm.or(:t2, :t2, :t3)
              asm.lw(:t4, PLANE_TABLE, :s0)
              asm.or(:t2, :t2, :t4)
              asm.sw(:t2, word.call(2), :t1)
              asm.sll(:t0, :s4, 16)
              asm.or(:t0, :t0, :s7)
              asm.sw(:t0, word.call(3), :t1)
              asm.label("rt_plane_draw_piece_past") if narrow
              asm.addu(:s5, :s5, :s7)
              asm.addu(:s6, :s6, :s7)
              asm.lw(:t1, PLANE_WIDTH_MASK, :s0)
              asm.and(:s6, :s6, :t1)
              asm.slti(:t0, :s5, h::SCREEN_WIDTH)
              asm.bne(:t0, :zero, "rt_plane_draw_piece")
              asm.addu(:s2, :s2, :s4)
              asm.addu(:s3, :s3, :s4)
              asm.lw(:t1, PLANE_HEIGHT_MASK, :s0)
              asm.and(:s3, :s3, :t1)
              if bar
                asm.lw(:t1, rows, :gp)
                asm.slt(:t0, :s2, :t1)
              else
                asm.slti(:t0, :s2, h::SCREEN_HEIGHT)
              end
              asm.bne(:t0, :zero, "rt_plane_draw_band")
              asm.lw(:ra, 0, :sp)
              PLANE_DRAW_KEPT.each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.jr(:ra) { asm.addiu(:sp, :sp, frame) }
              return unless bar

              asm.label("rt_plane_draw_none")
              asm.jr(:ra)
            end

            # +run+ = how far from +place+ (in the plane) to its page's edge, or from +shown+ to the screen's
            # edge at +screen+ (or at the row in the word +limit_at+ from gp), whichever is nearer. Changes t0 to t2.
            def emit_run_to_page_edge(asm, run, place, screen, shown, fits, limit_at: nil)
              asm.andi(:t0, place, PAGE_SIDE - 1)
              asm.li(:t1, PAGE_SIDE)
              asm.subu(run, :t1, :t0)
              if limit_at
                asm.lw(:t1, limit_at, :gp)
              else
                asm.li(:t1, screen)
              end
              asm.subu(:t1, :t1, shown)
              asm.slt(:t2, :t1, run)
              asm.beq(:t2, :zero, fits)
              asm.move(run, :t1)
              asm.label(fits)
            end

            # rt_plane_places: each plane's corner in video RAM, y << 16 | x, a word each; rt_plane_shifts: each
            # plane's shift (PLANE_SHIFT), a word each.
            def emit_plane_tables(asm, places, depths)
              asm.label("rt_plane_places")
              asm.data_words(places.map { |place| (place.y << 16) | place.x })
              asm.label("rt_plane_shifts")
              asm.data_words(depths.map { |depth| SHIFT_BY_DEPTH.fetch(depth) })
            end

            # The fill command that shows +color+ (a 15-bit colour) where nothing is drawn.
            def backdrop_command(color)
              Console::PS1Hardware::GP0_FILL | Console::PS1Hardware.command_color(color.to_i & 0x7FFF)
            end
          end
        end
      end
    end
  end
end
