# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # The picture: what the game sets for its sprites and its background while a pass runs,
          # kept in work memory, and copied to the console in the blank after the pass.
          #
          # The console's own picture memory can only be written while it is not drawing, so
          # nothing the game does writes it directly. A pass writes copies instead — of the sprite
          # table (Memory::SHADOW_OAM), of the colours, of where the background is scrolled to —
          # and rt_upload copies them in, in the blank: the sprite table all at once by the
          # console's own copy (OAM DMA), the colours if they changed, the scroll. A background put
          # up is a bigger copy, the rows of its grid that can differ, as many as the blank holds with
          # the display on and the rest with it off for the end of that blank (#emit_map_rows); the
          # pass is not counted as shown until it is, so a reader never sees a picture half put up
          # (see Frame).
          #
          # Everything the game's pictures are made of — the tiles, the palettes, the pieces each
          # sprite picture is cut into, the grids — is worked out while the program is built
          # (GBC::Art) and kept in the cartridge, and the tiles go into the console's memory once,
          # at power-on, while the screen is still off.
          module Picture
            # Where each of the runtime's own picture places is, by name.
            SHADOW_PALETTES = "rt picture palettes" # 64 bytes for the backgrounds, then 64 for the sprites
            # The palettes the blank sends from the copy: a bit for each, the backgrounds' byte, then the sprites'.
            PALETTES_CHANGED = "rt picture palettes changed"
            # The colours the pictures are drawn in now, in a game that can draw them in others
            # (Lowering::Picture#drawn_palettes).
            DRAWN_COLORS = "the colours drawn now"
            SCROLL = "rt picture scroll" # X, then y
            NEXT_SPRITE = "rt picture next sprite" # The next free entry of the sprite table's copy (low byte)
            SPRITES_ENDED = "rt picture sprites ended" # NEXT_SPRITE as the last sprite pass ended
            MAP_JOB = "rt picture map job" # The grid being put up: rows left, where from, where to, its bank
            # 1 while a grid's rows are finished with the display off, until the blank's copies are done
            MAP_DISPLAY_OFF = "rt picture map display off"
            # The display's switches the game wants, which the blank writes to the console's LCDC
            # register: the screen on or off, which grid the background is read from, and the
            # sprite layer on or off — all forty sprites at once, with the sprite table left as it
            # is (rt_sprites_on, rt_sprites_off).
            LCDC_WANTED = "rt picture lcdc"
            OVERLAP = "rt picture overlap" # Two sprites' masks and where they meet, while they are tested
            GRID_UP = "rt picture grid up" # The number of the grid up, or being put up
            # In a game that puts a background up again (Lowering::Picture#reserves_grid_kept?): the number of
            # the grid whose cells the background holds, and the window's for a status bar, which a changed cell
            # leaves as they are (GRID_UP and BAR_UP do not). A put-up that keeps the cells it holds
            # (rt_background_put_up_kept, rt_bar_put_up_kept) copies nothing while its grid is the one there.
            GRID_KEPT = "rt picture grid kept"
            BAR_KEPT = "rt picture bar kept"
            # Reserved where a cell of a background can be changed before its line runs
            # (Lowering::Picture#keep_cell_before_line), so the runtime carries the routines that
            # keep it
            KEPT_BEFORE_LINE = "rt picture cells kept before line"
            # The rows of the console's grid that can hold cells, the rest of its rows empty: those
            # of the grid last put up (the rows its maps reach, GBC::Art#grid), and those its put up
            # reaches, which is more while it is still being copied in (#emit_background).
            GRID_ROWS = "rt picture grid rows"
            GRID_ROWS_REACHED = 1
            # The cells of the background changed during the pass, written in the blank after it:
            # how many, then for each where it is in the console's grid (16 bits), its tile and its
            # colours. A pass that fills it goes on in the far list (FAR_CELLS). Kept to what the
            # blank has time for beside the sprites and the rest of the pass's picture: a cell is about
            # 25 of the blank's 2280 instruction cycles (#emit_cells_in_fours), so the blank holds
            # fewer than this keeps. One it
            # does not reach waits for the display at the top of the frame it shows, which is still
            # whole for a bar low on the screen.
            # Its count's top bit is FAR_CELLS_IN_USE, set while the far list holds cells too, so a
            # blank and a pass that never reach the far list find both lists empty in one test.
            CELLS = "rt picture cells"
            CELLS_KEPT = 127
            FAR_CELLS_IN_USE = 0x80
            # A game with a painted screen and no `set_tile` has no cells to change, and every byte
            # it keeps low stays out of the half of work memory its pictures take turns in (Paint).
            # A game that changes cells has the whole list, whichever scene paints.
            PAINTED_CELLS_ROOM = 32
            # In a game that asks for it, counted up to 1 while the game changes a cell to show on the
            # frame being drawn (`now: true`, #emit_background_cell). A byte, with room for a run of
            # the cartridge to write a word: started from CELLS_SHOWN_WITH_THE_PASS instead of
            # nought it never reaches 1, and the cell shows with the rest of its pass (HeadlessRun).
            CELL_SHOWN_NOW = "rt picture cell shown now"
            CELL_SHOWN_NOW_BYTES = 4
            CELLS_SHOWN_WITH_THE_PASS = 0x80
            # A bit of the same byte, set while a grid put up in a pass is waiting to be copied in the blank
            # (#emit_grid_put_up_noted), cleared once it is all up (rt_picture_cells). The blank copies the grid
            # before it writes the cells noted in CELLS, over a cell written straight into video memory, so
            # while it is set a cell shown now is noted like any other and not written in the pass: the
            # counter's test for it (#emit_background_cell) never finds nought.
            GRID_PUT_UP_PENDING = 0x40
            CELL_BYTES = 4
            # The cells a pass changes past CELLS_KEPT go on in a list of their own in a bank of work
            # memory nothing else uses (Memory: the banked half, 0xD000, holds bank 1 but while a
            # routine switches another in), so a whole screen changed in one pass is kept for the
            # blanks after it rather than written while the display draws, which held the pass on the
            # display between its lines. FAR_CELLS is where the list is up to, two addresses: where
            # the next cell goes, then the first the blanks have still to write. Both are
            # FAR_CELLS_AT while the list is empty (rt_cells_far_emptied).
            FAR_CELLS = "rt picture far cells"
            FAR_CELLS_FIRST = 2
            FAR_CELLS_BANK = 5
            FAR_CELLS_AT = Memory::HIGH_START
            FAR_CELLS_END = Memory::HIGH_END
            # The shadow of the background maps (Lowering::Picture#shadow_map?): a copy of each
            # map's cells in work memory, in a bank of its own so the far list's bank stays put.
            # It is at the switchable half's start in that bank: the background's tiles first (1024
            # bytes, 32 cells a row), then the window's, then each map's colours SHADOW_COLORS_FROM
            # on from its tiles. So a cell's place in the shadow is its place in the console's grid
            # plus SHADOW_OFFSET, for either map (0x9800 and 0x9C00), and its colours
            # SHADOW_COLORS_FROM further on.
            SHADOW_BANK = 6
            SHADOW_AT = 0xD000
            SHADOW_COLORS_FROM = 0x800
            SHADOW_OFFSET = SHADOW_AT - Console::GBCHardware::TILE_MAP0
            # The half rows of the shadow (16 cells, the console's copy's block) changed since the
            # blank
            # copied them: a bit each, 128 of them, 64 for each map's 32 rows of two, in 16 bytes,
            # the
            # background's first; then a byte that is not nought while any bit is set. In one page
            # so
            # a bit's byte is found by adding to the page's low byte.
            SHADOW_DIRTY = "rt picture shadow dirty"
            # 1 where the last share kept its wakes held, so that the next one plays them.
            SHARE_WAS_HELD = "rt picture share was held"
            # Where the copies that can take several blanks had got to (#emit_upload_share_held).
            UPLOAD_PROGRESS = "rt picture upload progress"
            SHADOW_DIRTY_BYTES = 16
            SHADOW_DIRTY_ANY = SHADOW_DIRTY_BYTES
            # A pass that ends this many lines or fewer before the blank does not stop to keep
            # where the copies are (#emit_upload_share_begin_call): it could miss the blank.
            NEAR_BLANK_LINES = 8
            SHADOW_HALF_ROW_BYTES = 16
            # A background bent row by row (`scroll_each_row`): how far each of the screen's rows
            # sits along, worked out once a pass into a table of the bend's own (the lowering keeps
            # one for each bend) and shown from BENDS in the frame after, as the scroll is.
            # BENDS_FROM is the table of the background up, BENDING 1 while that background has a
            # bend (rt_bends_on, rt_bends_off), and BEND_BASE the scroll the shown rows are along
            # from.
            BENDS = "rt picture bends"
            BENDS_FROM = "rt picture bends from"
            BEND_BASE = "rt picture bend base"
            BENDING = "rt picture bending"
            # Not nought once a pass has worked out a bend whose rows can differ from the pass
            # before's (Lowering::Picture#emit_note_bend_worked), until they are copied: late cells
            # copy the table first only then. BENDS_COPIED_EARLY where they have, until the copy at
            # the upload's end is passed over. Reserved only by a game that has such a bend and
            # changes cells.
            BENDS_MAY_DIFFER = "rt picture bends may differ"
            BENDS_COPIED_EARLY = 2
            # The rows the copy ahead of late cells copies on each turn of its loop: what the loop
            # itself costs is time taken from the blank.
            ROWS_A_COPY_TURN = 8
            # A fade or tint (#emit_tint): what the colours are moved toward (TOWARD_*), the colour, and how
            # far (two bytes); then the palettes whose colours are owed to the copy the blank sends, a bit
            # for each (the backgrounds' byte, then the sprites'), and 1 while the walk's tables are owed.
            TINT = "rt picture tint"
            TINT_STEPS = 3
            TINT_COLORS_OWED = 5
            TINT_TABLES_OWED = 7
            TINT_BYTES = 8
            # In a game that fades or tints: a table for each channel, red's, green's and blue's, of
            # what each of its 32 values is walked to (#emit_tint_tables), all in one page; and in
            # quick memory, the low byte of where a run of colours being walked ends.
            WALK_TABLES = "rt picture walk tables"
            WALK_TABLE_BYTES = 32
            WALK_END = "rt picture walk end"
            # The sprites placed this pass, for a reader of the run: how many, then for each whose it
            # is (one up), which picture, and where, x and y (16 bits each) — DRAWN_BYTES a sprite.
            DRAWN = "rt picture drawn"
            DRAWN_BYTES = 7
            MOST_DRAWN = 40
            # A game whose sprites' lists borrow the eight (Art#lends?, #emit_lend_colors): which
            # list each of the eight holds, one up so that nought is none; then a bit for each of the
            # eight a sprite was placed in this pass, the same for the pass before, and a bit for each
            # of the eight lent this pass, whose colours are owed to the copy the blank sends; and how
            # many times a sprite found all eight in use (LENT_MISSED bytes in, sixteen bits, held at
            # the most it can count),
            # which a profile of the game reports (Diagnostics::GBCProfiler).
            LENT = "rt picture lent"
            LENT_MISSED = 8 + 3
            # 1 while the sprite being placed has yet to place a piece, so has borrowed no list.
            LENT_PENDING = LENT_MISSED + 2
            LENT_BYTES = LENT_PENDING + 1
            # In a game whose scenes number their own lists (Art::TooManyLentLists, #emit_lend_scene):
            # where the scene up keeps its own lists' colours, then their families, two bytes each,
            # and the bank both are in.
            LENT_TABLE = "rt picture lent table"
            LENT_TABLE_BYTES = 5
            # And in that game, the bank in view while the sprite being placed has its pieces read
            # (rt_sprite, rt_sprite_one_piece). Borrowing a list on the sprite's first piece puts the
            # scene's own table in view to copy its colours, and then the game's bank back, since
            # the controller cannot be asked which bank it showed; the pieces' bank is put back from
            # here after.
            PIECES_BANK = "rt picture pieces bank"
            # In a game whose scenes number their lists in pages (Art::TooManySceneLists): the page
            # each of the eight got its list from, beside its number at LENT; then the page of the
            # list being asked for, and the page of the sprite being placed. A scene with one page
            # leaves the last at nought (#emit_lend_tables); in one with more, each sprite writes
            # its own as it is placed (Lowering::Picture#emit_note_lending_sprite). Kept in one
            # page of memory, so that adding a slot to the low byte never carries.
            LENT_PAGES = "rt picture lent pages"
            LENT_PAGES_BYTES = 8 + 2
            LENT_ASKED_PAGE = 8
            LENT_SPRITE_PAGE = 9
            # In that game, in one page of memory: for each of the eight, how many sprites placed in
            # it on the pass before have yet to ask this pass, counted only on a pass that needs it
            # (#emit_lend_exact); the last pass's number (LENT_LAST_PASS); where the record of the
            # sprite being placed is, as the low byte of its address (LENT_SPRITE_AT); this pass's
            # number, with its bit 0 set once the counts are made (LENT_STAMP), after it so that
            # one walks to the other; the record aged next (LENT_AGE); then a record for each
            # sprite's number: the number of the pass it was last placed in, with which of the
            # eight in its low three bits, nought for none.
            LENT_COUNTS = "rt picture lent counts"
            LENT_LAST_PASS = 8
            LENT_SPRITE_AT = 9
            LENT_STAMP = 10
            LENT_AGE = 11
            LENT_PLACED_BY = 12
            # A record for each sprite a screen declares, and at least one for each place the
            # console has for sprites. A screen can declare more than it has places for: sprites
            # that one pass never shows together share a place (IR::ShownTogether), and not a number
            # (Art#number_lent_sprites). The records are in one page of memory.
            LENT_MOST_SPRITES = 40
            LENT_MOST_RECORDS = 256 - LENT_PLACED_BY
            # A pass's number is kept in the high five bits of a record, so it steps by eight, and
            # nought is left to mean no pass: LENT_PASS_NUMBERS of them, over and over.
            LENT_PASS_STEP = 8
            LENT_PASS_NUMBERS = (256 / LENT_PASS_STEP) - 1
            # ### How soon a record is aged
            #
            # A record written on pass p must be cleared before p's number is the last pass's again,
            # which is at the start of pass p + LENT_PASS_NUMBERS + 1. A record is looked at once
            # every so many passes, T. The first look after pass p can be the start of p + 1, which
            # keeps it, since p is then the last pass. So the look that clears it comes no later
            # than p + 1 + T, and p + 1 + T < p + LENT_PASS_NUMBERS + 1 gives
            # T <= LENT_PASS_NUMBERS - 1.
            LENT_MOST_PASSES_BETWEEN_AGEING = LENT_PASS_NUMBERS - 1
            # In a game whose lists come in families (Art#lent_family): the family of the list each
            # of the eight holds, one up, nought where it is not yet known, so that a list that
            # finds none of the eight free tells its family's holder by reading eight bytes rather
            # than the cartridge; then the family of the list being asked for, one up, nought where
            # it is not yet known. Kept in one page of memory, so that adding the slot to the low
            # byte never carries.
            LENT_FAMILIES = "rt picture lent families"
            LENT_FAMILIES_BYTES = 8 + 1
            LENT_ASKED_FAMILY = 8

            # A status bar (`status_bar`), in a game that has one: the console's window, read from
            # the second grid. BAR is the row its top is at, the number of the grid in the window's
            # grid (0xFF for none, or one with a cell changed), and 0xFF while the grid's rows are
            # still being copied in; BAR_JOB is that copy, kept as MAP_JOB keeps the background's.
            BAR = "rt picture bar"
            BAR_UP = 1
            BAR_PENDING = 2
            # In a game that tells its bar to cover sprites: whether it does, and whether the frame
            # being drawn has had the sprites switched off under it (#emit_bar_covers).
            BAR_COVERS = "rt picture bar covers"
            BAR_HID_SPRITES = 1
            BAR_JOB = "rt picture bar job"
            # The window's left edge, which the console counts from seven pixels left of the screen.
            WINDOW_LEFT = 7

            # A game whose screens bring their own tiles in (GBC::Art::Room): the number of the room
            # asked for last (nought for none), which is in picture memory once the blank after the
            # asking has brought it in; the one waiting for that blank (nought for none); and 1 while
            # the display is held off for it. rt_upload is then rt_tiles_bring_in around the plain
            # upload, which #emit_upload labels rt_upload_now.
            ROOMS = "rt picture rooms"
            ROOM_PENDING = 1
            ROOM_DISPLAY_OFF = 2

            # The display's switch that raises its interrupt as each line ends (STAT's mode-0 bit).
            STAT_HBLANK = 0x08
            # ...and the one that raises it as the display starts the line LYC names.
            STAT_LINE_MATCH = 0x40
            STAT_MODE = 0x03 # STAT's low two bits: nought between the lines' drawing
            STAT_MODE_BLANK = 0x01 # ...and one in the blank, its last line too
            STAT_MODE_DRAWING = 0x03 # ...and three while a line is drawn, until its interrupt is asked for

            # A grid is put up as fast as the blank allows (#emit_map_rows). A row is its tiles and
            # its cells' colours, 64 bytes, which the console's own copy does in under a third of a
            # line of the display; so each go copies ROWS_A_LINE rows for every line left before
            # LAST_COPY_LINE, and the blank's last line is spare for what a go costs besides.
            ROWS_A_LINE = 3
            LAST_COPY_LINE = 152 # The line of the blank a go of rows must be done by

            module_function

            def reserve(memory, lends: false, groups: false, bar_rows: nil, rooms: false, cells_shown_now: false,
                        bar_covers: false, painting: false, grids_kept: false, shadow_map: false, drawn: true, lent_sprites: 0)
              if grids_kept
                memory.reserve(GRID_KEPT, 1)
                memory.reserve(BAR_KEPT, 1) if bar_rows
              end
              memory.reserve(ROOMS, 3) if rooms
              memory.reserve(BAR_COVERS, 2) if bar_covers
              memory.reserve(CELL_SHOWN_NOW, CELL_SHOWN_NOW_BYTES) if cells_shown_now
              memory.reserve_in_page(SHADOW_DIRTY, SHADOW_DIRTY_BYTES + 1) if shadow_map
              if bar_rows
                memory.reserve(BAR, 3)
                memory.reserve(BAR_JOB, 6)
              end
              memory.reserve(LENT, LENT_BYTES) if lends
              memory.reserve_in_page(LENT_FAMILIES, LENT_FAMILIES_BYTES) if lends && lends != :paged
              if lends == :by_scene || lends == :paged
                memory.reserve(LENT_TABLE, LENT_TABLE_BYTES)
                memory.reserve(PIECES_BANK, 1)
              end
              memory.reserve_in_page(LENT_PAGES, LENT_PAGES_BYTES) if lends == :paged
              memory.reserve_in_page(LENT_COUNTS, LENT_PLACED_BY + [lent_sprites, LENT_MOST_SPRITES].max) if lends == :paged
              PictureGroups.reserve(memory) if groups
              memory.reserve(SHADOW_PALETTES, 128)
              memory.reserve(PALETTES_CHANGED, 2)
              memory.reserve(SCROLL, 2)
              memory.reserve(NEXT_SPRITE, 1)
              memory.reserve(SPRITES_ENDED, 1)
              memory.reserve(MAP_JOB, 6)
              memory.reserve(MAP_DISPLAY_OFF, 1)
              memory.reserve(CELLS, 1 + ((painting ? PAINTED_CELLS_ROOM : CELLS_KEPT) * CELL_BYTES))
              memory.reserve(FAR_CELLS, 4)
              memory.reserve(BENDS, Console::GBCHardware::SCREEN_HEIGHT)
              memory.reserve(BENDS_FROM, 2)
              memory.reserve(BEND_BASE, 1)
              memory.reserve(BENDING, 1)
              memory.reserve(LCDC_WANTED, 1)
              memory.reserve(OVERLAP, OVERLAP_BYTES)
              memory.reserve(GRID_UP, 1)
              memory.reserve(GRID_ROWS, 2)
              memory.reserve(TINT, TINT_BYTES)
              reserve_drawn(memory) if drawn
            end

            # The table of the sprites a pass placed. Only the game's own side reads it, with bank 1
            # in view, so a game that switches banks asks for it after every place it holds in view
            # (Lowering#sections).
            def reserve_drawn(memory) = memory.reserve(DRAWN, 1 + (MOST_DRAWN * DRAWN_BYTES))

            # The tables a fade or tint is looked up in, for a game that has one (Lowering#walks_colors?).
            def reserve_walk_tables(memory)
              memory.reserve_in_page(WALK_TABLES, 3 * WALK_TABLE_BYTES)
              memory.reserve_quick(WALK_END, 1)
            end

            # +runs+ are the tiles the game paints from lists (Lowering::TileRuns#run_uploads).
            # +drawn_palettes+ is where a game that draws a background with other colours keeps the
            # colours its pictures are drawn in now (Lowering::Picture#drawn_palettes), or nil for
            # one whose colours are the art's from power-on: a fade moves those.
            # +lends+ means the sprites' lists borrow the console's eight as the game runs (Art#lends?),
            # which needs +drawn_palettes+. +palettes_in_use+ are the numbers of the palettes the game
            # can show, backgrounds' 0 to 7 and sprites' 8 to 15 (Art#palettes_in_use): a fade
            # moves those alone. +groups+ means it has pictures grouped by room (Runtime::PictureGroups).
            # +bar_rows+ is how many rows of the window's grid a game's status bars fill, the most of
            # any of them, or nil for a game with none.
            # +rooms+ means its screens bring their own tiles in (#emit_rooms), and +room_colors+ their
            # own colours with them, which needs +drawn_palettes+. +lent_families+ means its sprites'
            # lists that are lent come in families (Art#lent_family). +backdrop+ is the first screen's,
            # shown until the first frame, or nil where the first list holds it (Art#first_screen_backdrop).
            # +banked_colors+ means its backgrounds' colour tables are kept in banks (#emit_background_colors_far).
            # +lends+ is :by_scene when each scene numbers its own lists (:paged when in pages too), and +first_kept_list+ is then
            # the number, one up, of the first list every scene keeps (Art#first_kept_list).
            # +tall_pieces+ means the console draws every sprite piece 8×16 (Art#tall_pieces?).
            # +bar_maps+ means a status bar has several maps to show (#emit_bar_show).
            # +walks_colors+ means the game fades or tints (#emit_tint), and +channel_fades+ that one of
            # its fades counts a channel's steps (#emit_tint_channel_tables). +walks_by_share+ means
            # a fade or a tint moves by a share (#emit_tint_tables). +walk_asm+ is the section the
            # walk goes in when it is kept in a bank, nil when it is in view.
            def emit(asm, memory, sprite_tiles:, background_tiles:, runs: [], drawn_palettes: nil, lends: false,
                     palettes_in_use:, groups: false, bar_rows: nil, bar_maps: false, rooms: false,
                     room_colors: false, lent_families: false, backdrop: nil, banked_colors: false, first_kept_list: nil,
                     tall_pieces: false, sprites_over_picture: false, indexes_in_banks: false, walks_colors: false,
                     channel_fades: false, shadow_map: false, drops_cells: false, drops_bar_cells: false, lent_sprites: 0,
                     walks_by_share: false, walk_asm: nil, share_asm: nil, rows_bent: false, scrolls: false,
                     scrolls_down: false)
              # Colors written past the blank hold the rest of the upload, the scroll with it, into
              # the frame's first lines: a scroll that moves is then set ahead of the colors
              # (#emit_scroll_first). Rows that bend set theirs row by row
              # (#emit_first_row_unless_drawn).
              scroll_first = scrolls && !rows_bent && recolors?(memory)
              emit_start(asm, memory, sprite_tiles: sprite_tiles, background_tiles: background_tiles,
                                      drawn_palettes: drawn_palettes, bar: !bar_rows.nil?, backdrop: backdrop,
                                      tall_pieces: tall_pieces,
                                      full_halves: full_palette_halves(palettes_in_use))
              emit_rooms(asm, memory, colors: room_colors, in_bank: indexes_in_banks) if rooms
              emit_upload(asm, memory, groups: groups, bar: !bar_rows.nil?, label: rooms ? "rt_upload_now" : "rt_upload",
                                       over_picture: sprites_over_picture, shadow: shadow_map, share_asm: share_asm,
                                       scroll_first: scroll_first, down_first: scrolls_down,
                                       bends_late: rows_bent && recolors?(memory))
              emit_oam_dma_held(asm)
              PictureGroups.emit(asm, memory) if groups
              emit_repack_tiles(asm)
              TileCopies.emit(asm, memory, runs)
              emit_sprites(asm, memory, lends: lends, tall_pieces: tall_pieces, over_picture: sprites_over_picture,
                                        index_in_bank: indexes_in_banks, lent_sprites: lent_sprites)
              emit_lend_colors(asm, memory, drawn_palettes, families: lent_families,
                                                            first_kept: (first_kept_list if lends == :by_scene || lends == :paged),
                                                            kept_in_bank: indexes_in_banks,
                                                            paged: lends == :paged, sprites: lent_sprites) if lends
              emit_background(asm, memory, bar: !bar_rows.nil?, grids_in_bank: indexes_in_banks, shadow: shadow_map,
                                  drops_cells: drops_cells)
              if bar_rows
                emit_bar(asm, memory, bar_rows, grids_in_bank: indexes_in_banks, shadow: shadow_map,
                                                drops_cells: drops_bar_cells)
              end
              if shadow_map
                emit_shadow_rows(asm)
                emit_shadow_dirty(asm, memory)
                emit_shadow_fill(asm, memory, memory[MAP_JOB], "rt_shadow_fill", SHADOW_AT)
                emit_shadow_fill(asm, memory, memory[BAR_JOB], "rt_bar_shadow_fill", SHADOW_AT + 1024) if bar_rows
              end
              emit_bar_covers(asm, memory) if memory.reserved?(BAR_COVERS)
              emit_bar_show(asm) if bar_maps
              if drops_bar_cells
                emit_cells_far_to_near(asm, memory) unless drops_cells
                emit_cells_drop(asm, memory, "rt_bar_cells_drop", drops: :window_cells)
              end
              emit_choices(asm, memory)
              emit_overlap(asm, memory, index_in_bank: indexes_in_banks)
              emit_tint(asm, memory, drawn_palettes, palettes_in_use, walks: walks_colors, channel_fades: channel_fades,
                                                                  by_share: walks_by_share, walk_asm: walk_asm)
              emit_background_colors(asm, memory, drawn_palettes) if drawn_palettes
              emit_background_colors_far(asm) if banked_colors
            end

            # The sprite's first piece going into the sprite table borrows its list (rt_lend_list)
            # and puts the one of the eight it is in into the sprite's attributes, at +attributes+,
            # for this piece and the rest. Keeps BC, DE and HL.
            def emit_lend_on_first_piece(asm, memory, attributes)
              pending = memory[LENT] + LENT_PENDING
              asm.load(:a, [pending])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_lend_on_first_piece_done")
              %i[bc de hl].each { |pair| asm.push(pair) }
              asm.xor_a(:a)
              asm.load([pending], :a)
              asm.load_high(:a, Calls.arg(memory, 0, 5))
              asm.inc(:a)
              asm.load(:c, :a) # the list, one up
              asm.call("rt_lend_list")
              asm.load_high(:a, attributes)
              asm.or_a(:e)
              asm.load_high(attributes, :a)
              if memory.reserved?(PIECES_BANK)
                asm.load(:a, [memory[PIECES_BANK]])
                asm.select_rom_bank
              end
              %i[hl de bc].each { |pair| asm.pop(pair) }
              asm.label("rt_lend_on_first_piece_done")
            end

            # Written down for a reader of the run, in the list of what was drawn: whose, which
            # picture, where — rt_sprite's numbers, +args+ (Calls.arg) — or, the list full, nothing,
            # on to +full+.
            def emit_drawn_note(asm, memory, args, full)
              asm.load(:a, [memory[DRAWN]])
              asm.cp_a(MOST_DRAWN)
              asm.jump_relative(:nc, full)
              asm.load(:e, :a)
              asm.inc(:a)
              asm.load([memory[DRAWN]], :a)
              asm.load(:l, :e)
              asm.load(:h, 0)
              3.times { asm.add_hl(:hl) }
              asm.load(:a, :l) # × 8, less one: × 7
              asm.sub_a(:e)
              asm.load(:l, :a)
              asm.load(:a, :h)
              asm.sbc_a(0)
              asm.load(:h, :a)
              asm.load(:de, memory[DRAWN] + 1)
              asm.add_hl(:de)
              [args.call(3) + 1, args.call(3) + 2, args.call(3) + 3, args.call(1), args.call(1) + 1,
               args.call(2), args.call(2) + 1].each do |from|
                asm.load_high(:a, from)
                asm.load([:hli], :a)
              end
            end

            # rt_sprite_one_piece: rt_sprite_args_set for a sprite drawn as one piece, whose piece —
            # its dx, dy, tile and bank — rt_sprite_posed noted from the sprite's block
            # (KeptSprites::SpriteArgs#piece): the pictures' table is not read, nor its bank put in
            # view, and the piece is placed as rt_sprite places each of a picture's.
            def emit_one_piece_sprite(asm, memory, args, lends)
              asm.label("rt_sprite_one_piece")
              if lends
                asm.load(:a, 1)
                asm.load([memory[LENT] + LENT_PENDING], :a)
              end
              # Its piece is read from where rt_sprite_posed noted it, with the game's bank in view.
              if memory.reserved?(PIECES_BANK)
                asm.load_high(:a, Memory::CURRENT_BANK)
                asm.load([memory[PIECES_BANK]], :a)
              end
              emit_drawn_note(asm, memory, args, "rt_sprite_one_piece_noted")
              asm.label("rt_sprite_one_piece_noted")
              asm.load(:hl, KeptSprites::SpriteArgs.new(memory, lends).piece)
              asm.jump("rt_gbc_place_piece")
            end

            # Lending the eight sprite lists. A Color draws a sprite's piece in one of eight lists of
            # four colours. A game whose sprites wear more lists than that between them lends the
            # eight out, the way the console's own games do: rt_lend_list, with C the game's list
            # number (art_lent_palettes) one up, answers E, which of the eight a sprite wearing it is
            # placed in. rt_sprite asks it as the sprite's first piece goes into the sprite table
            # (LENT_PENDING), so a sprite that draws nothing — off the screen, or past the table's
            # forty — borrows nothing.
            #
            # One holding that list already is the answer. A list holding none takes one nothing was
            # placed in this pass or the pass before — so one a sprite placed later in this pass still
            # wears is never taken from under it — and its colours are copied into the colours drawn
            # now. rt_sprites_end notes the palettes lent owed, and the pass's end walks those alone
            # through the fade in force into the copy the blank sends (rt_tint_owed), so they reach the
            # screen in the same blank as the sprite table that first reads them.
            #
            # A game whose scenes number their lists in pages tells which are free another way
            # (#emit_lend_exact). In the rest, a list that finds none free takes one holding a
            # list of its own family that nothing was placed in this pass (+families+,
            # #emit_lend_family), its colours copied in the same way: a sprite stepping through its
            # lists a frame at a time keeps the one it wore. A list that still finds all eight in
            # use is placed in the first, in whatever colours it holds, and counted (LENT_MISSED),
            # since nothing in the picture tells the author it happened.
            #
            # Like the Advance's lending, a list gives its one back only once a whole pass has gone
            # by without anything placed in it, since nothing shows part way through a pass which lists
            # the rest will wear. So with all eight in use, a thing that comes on the pass another
            # goes is drawn for that pass in colours not its own.
            #
            # In a game whose scenes number their own lists (+first_kept+, #emit_lend_scene), a list
            # numbered from +first_kept+ up is one every scene keeps, and its colours are in
            # art_lent_palettes; one below is the scene up's own, read from the bank its table is in.
            #
            # +kept_in_bank+ means the lists every scene keeps, and their families, are in a bank of
            # their own as well (GBC#roomier_view), read as a scene's own are.
            #
            # In a game whose scenes number their lists in pages (+paged+, Art::TooManySceneLists),
            # a scene's own list is told by its page as well as its number: the page the sprite
            # being placed keeps its lists in is written before it is placed (LENT_SPRITE_PAGE), and
            # each of the eight holds the page its list came from (LENT_PAGES). A list every scene
            # keeps, or one two pages' sprites share, is in no page, so is asked for as page nought:
            # one name for it, and one of the eight however many sprites ask for it.
            def emit_lend_colors(asm, memory, drawn_palettes, families: false, first_kept: nil, kept_in_bank: false,
                                 paged: false, sprites:)
              lent = memory[LENT]
              pages = paged ? memory[LENT_PAGES] : nil
              fams = families ? memory[LENT_FAMILIES] : nil
              sprite_colors = drawn_palettes + 64
              asm.label("rt_lend_list")
              emit_lend_asked_page(asm, pages) if paged
              # Is the list held already? The eight are looked at one after another, each with the
              # answer it gives (D its bit, E which it is) ready at its own label.
              asm.load(:hl, lent)
              8.times do |slot|
                # Where the search goes on, past a number that matched and a page that did not.
                asm.label("rt_lend_search_#{slot}") if paged && slot.positive?
                asm.load(:a, [:hli])
                asm.cp_a(:c)
                asm.jump_relative(:z, "rt_lend_held_#{slot}")
              end
              paged ? asm.jump("rt_lend_not_held") : asm.jump_relative("rt_lend_not_held")
              (1..7).reverse_each do |slot|
                asm.label("rt_lend_held_#{slot}")
                asm.load(:de, ((1 << slot) << 8) | slot)
                if paged
                  emit_lend_held_page(asm, pages, slot)
                else
                  asm.jump_relative("rt_lend_placed")
                end
              end
              asm.label("rt_lend_held_0")
              asm.load(:de, 0x0100)
              emit_lend_held_page(asm, pages, 0) if paged
              # Held in slot E (bit D): placed in it again this pass.
              asm.label("rt_lend_placed")
              asm.load(:a, [lent + 8])
              asm.or_a(:d)
              asm.load([lent + 8], :a)
              emit_lend_note_placed(asm, memory) if paged
              asm.label("rt_lend_answer")
              asm.ret
              emit_lend_note_counted(asm, memory) if paged
              asm.label("rt_lend_not_held")
              # B = the ones placed in this pass or the one before.
              if paged
                asm.load(:a, :b)
                asm.load([pages + LENT_ASKED_PAGE], :a)
              end
              asm.load(:a, [lent + 8])
              asm.load(:b, :a)
              if paged
                # All eight placed in this pass: none can be had for the rest of it, so nothing
                # is counted and no record matters. A sprite missed leaves its own as it was.
                asm.inc(:a)
                asm.jump(:z, "rt_lend_none_free")
              end
              asm.load(:a, [lent + 9])
              asm.or_a(:b)
              asm.load(:b, :a)
              if families
                asm.xor_a(:a) # the family of the list asked for is not yet known
                asm.load([fams + LENT_ASKED_FAMILY], :a)
                asm.load(:a, :b)
              end
              # All eight worn in this pass or the one before: none is free, which a fade of every
              # sprite makes the usual answer, so the eight are not looked at one by one.
              asm.inc(:a)
              if paged
                asm.jump(:z, "rt_lend_exact") # none free by this: the exact rule may still find one
              else
                asm.jump_relative(:z, "rt_lend_none_free")
              end
              asm.load(:hl, lent)
              asm.load(:de, 0x0100)
              asm.label("rt_lend_free")
              asm.load(:a, :b)
              asm.and_a(:d)
              asm.jump_relative(:z, "rt_lend_take")
              asm.inc(:hl)
              asm.inc(:e)
              asm.sla(:d)
              asm.jump_relative(:nz, "rt_lend_free")
              asm.label("rt_lend_none_free")
              if families
                asm.call("rt_lend_family")
                asm.jump_relative(:nz, "rt_lend_take")
              end
              # Every one in use: counted, and placed in the first.
              asm.load(:hl, lent + LENT_MISSED)
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_lend_missed")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_lend_missed")
              asm.dec([:hl]) # held at the most: 0xFFFF
              asm.dec(:hl)
              asm.dec([:hl])
              asm.label("rt_lend_missed")
              asm.load(:e, 0)
              asm.jump("rt_lend_answer")
              asm.label("rt_lend_take")
              asm.load([:hl], :c)
              if paged
                # The page this list came from is what the one taken now holds.
                asm.load(:a, :e)
                asm.add_a(pages & 0xFF)
                asm.load(:l, :a)
                asm.load(:h, pages >> 8)
                asm.load(:a, [pages + LENT_ASKED_PAGE])
                asm.load([:hl], :a)
              end
              if families
                # What is known of the family of the list now held (LENT_FAMILIES).
                asm.load(:a, :e)
                asm.add_a(fams & 0xFF)
                asm.load(:l, :a)
                asm.load(:h, fams >> 8)
                asm.load(:a, [fams + LENT_ASKED_FAMILY])
                asm.load([:hl], :a)
              end
              asm.load(:a, [lent + 10]) # the one taken owes its colours
              asm.or_a(:d)
              asm.load([lent + 10], :a)
              asm.push(:de)
              if first_kept
                # The list's colours, from its table (rt_lend_colors_at)...
                asm.call("rt_lend_colors_at")
                asm.pop(:de)
                asm.push(:de)
                asm.push(:af)
              else
                # The list's colours, from art_lent_palettes + 8 × the list...
                asm.load(:a, :c)
                asm.dec(:a)
                asm.load(:l, :a)
                asm.load(:h, 0)
                3.times { asm.add_hl(:hl) }
                asm.load(:de, "art_lent_palettes")
                asm.add_hl(:de)
                asm.pop(:de)
                asm.push(:de)
              end
              # ...into the sprites' colours drawn now + 8 × the one it took.
              asm.load(:a, :e)
              3.times { asm.add_a(:a) }
              asm.add_a(sprite_colors & 0xFF)
              asm.load(:e, :a)
              asm.load(:a, sprite_colors >> 8)
              asm.adc_a(0)
              asm.load(:d, :a)
              asm.load(:b, 8)
              if first_kept
                asm.pop(:af)
                asm.call("rt_lend_copy")
              else
                asm.call("rt_copy_b")
              end
              asm.pop(:de)
              asm.jump("rt_lend_placed")
              if paged
                emit_lend_exact(asm, memory, sprites)
              end
              emit_lend_family(asm, fams, first_kept: first_kept, lent: lent) if families
              emit_lend_tables(asm, memory, first_kept, kept_in_bank, pages: pages, sprites: sprites) if first_kept
            end

            # ### Which of the eight a paged game can take
            #
            # A list two pages' sprites wear, or one every scene keeps, has many wearers, so in
            # pages what says one of the eight can be taken is what the sprites did, not what lists
            # they can wear. One of the eight is free when every sprite placed in it on the last
            # pass has asked again and nothing was placed in it on this pass. A sprite not placed
            # this pass (hidden, off the screen) never asks, so what it wore waits out the pass.
            #
            # Counting that costs a walk of the sprites, and it is needed only when a list is held
            # by none of the eight and none is free by the cheaper test (nothing placed in it in
            # this pass or the last), which is always free by the exact one too. So the count is
            # made then, at most once a pass, and a sprite placed after it takes itself off. A
            # scene whose sprites fit in the eight never pays for it.

            # As a pass begins: its number is the next one round, with nothing counted yet, and
            # records are aged, so that none is left to be read as the last pass's when its number
            # comes round (LENT_MOST_PASSES_BETWEEN_AGEING). +sprites+ is how many numbers the
            # game's sprites have.
            def emit_lend_new_pass(asm, memory, sprites)
              counts = memory[LENT_COUNTS]
              asm.load(:hl, counts + LENT_STAMP)
              asm.load(:a, [:hl])
              asm.and_a(0x100 - LENT_PASS_STEP)
              asm.load(:c, :a) # the pass just ended, now the last
              asm.load([counts + LENT_LAST_PASS], :a)
              asm.add_a(LENT_PASS_STEP)
              asm.jump_relative(:nz, "rt_lend_new_pass_number")
              asm.load(:a, LENT_PASS_STEP) # nought is no pass
              asm.label("rt_lend_new_pass_number")
              asm.load([:hl], :a)
              lent_records_aged_per_pass(sprites).times do |nth|
                asm.load(:hl, counts + LENT_AGE)
                asm.load(:a, [:hl])
                asm.sub_a(1)
                asm.jump_relative(:nc, "rt_lend_age_#{nth}")
                asm.load(:a, sprites - 1)
                asm.label("rt_lend_age_#{nth}")
                asm.load([:hl], :a)
                asm.add_a((counts + LENT_PLACED_BY) & 0xFF)
                asm.load(:l, :a)
                asm.load(:a, [:hl])
                asm.and_a(0x100 - LENT_PASS_STEP)
                asm.cp_a(:c)
                asm.jump_relative(:z, "rt_lend_aged_#{nth}")
                asm.load([:hl], 0)
                asm.label("rt_lend_aged_#{nth}")
              end
            end

            # How many records are aged as a pass begins, so that each of +sprites+ is looked at
            # often enough.
            def lent_records_aged_per_pass(sprites) = sprites.fdiv(LENT_MOST_PASSES_BETWEEN_AGEING).ceil

            # The sprite being placed is in slot E of the eight: its record says so, with this
            # pass's number. Keeps BC and DE.
            def emit_lend_note_placed(asm, memory)
              asm.load(:hl, memory[LENT_COUNTS] + LENT_STAMP)
              asm.load(:a, [:hld])
              asm.bit(0, :a)
              asm.jump_relative(:nz, "rt_lend_note_counted")
              asm.or_a(:e)
              asm.load(:l, [:hl]) # LENT_SPRITE_AT, so HL is at the record
              asm.load([:hl], :a)
            end

            # The same on a pass that has counted. A sprite placed on the last pass in another of
            # the eight takes itself off that one's count. One placed in the same one leaves the
            # count as it is: a count is read only for a palette nothing was placed in this pass,
            # and this sprite has just been placed in that one.
            #
            # ### Telling the three cases apart with one XOR
            #
            # XOR leaves a one for each bit where two bytes differ. The record is XORed with the
            # last pass's number and this sprite's palette, E, packed the same way. Nought: the
            # same pass and the same palette, so nothing to do. A result below LENT_PASS_STEP has
            # no difference in the high five bits, so the record is of the last pass and only the
            # palette differs; XOR with E again then gives the palette it was in. Anything else
            # is of another pass, or no pass (nought), and is in no count. The record is not
            # cleared, since it is written straight after.
            #
            # LENT_STAMP has bit 0 set on this path, so one less than it is this pass's number.
            # The counts and the records are reserved in one page, so H stays.
            def emit_lend_note_counted(asm, memory)
              counts = memory[LENT_COUNTS]
              asm.label("rt_lend_note_counted")
              asm.load(:l, [:hl]) # LENT_SPRITE_AT, so HL is at the record
              asm.load(:a, [counts + LENT_LAST_PASS])
              asm.or_a(:e)
              asm.xor_a([:hl])
              asm.jump_relative(:z, "rt_lend_note_write") # the same pass and palette
              asm.cp_a(LENT_PASS_STEP)
              asm.jump_relative(:nc, "rt_lend_note_write") # not placed on the last pass
              asm.xor_a(:e) # the palette it was in
              asm.add_a(counts & 0xFF)
              asm.load(:l, :a)
              asm.dec([:hl])
              asm.load(:a, [counts + LENT_SPRITE_AT])
              asm.load(:l, :a)
              asm.label("rt_lend_note_write")
              asm.load(:a, [counts + LENT_STAMP])
              asm.dec(:a)
              asm.or_a(:e)
              asm.load([:hl], :a)
              asm.ret
            end

            # The list's number matched what slot +slot+ of the eight holds: the same list only if
            # it came from the same page, and otherwise the search goes on. Slot 0's stub is the
            # last and falls through into rt_lend_placed.
            def emit_lend_held_page(asm, pages, slot)
              asm.load(:a, [pages + slot])
              asm.cp_a(:b)
              return asm.jump_relative(:nz, "rt_lend_search_1") if slot.zero?

              asm.jump_relative(:z, "rt_lend_placed")
              slot == 7 ? asm.jump("rt_lend_not_held") : asm.jump_relative("rt_lend_search_#{slot + 1}")
            end

            # Every one of the eight was placed in this pass or the last: the first that nothing was
            # placed in this pass and nothing is waited on for is taken, the sprites counted now if
            # they have not been. With none, the list is missed.
            def emit_lend_exact(asm, memory, sprites)
              counts = memory[LENT_COUNTS]
              lent = memory[LENT]
              asm.label("rt_lend_exact")
              emit_lend_take_off(asm, memory) # it has asked, so is not waited on
              asm.load(:hl, counts + LENT_STAMP)
              asm.bit(0, [:hl])
              asm.jump_relative(:nz, "rt_lend_counted")
              emit_lend_count(asm, memory, sprites)
              asm.label("rt_lend_counted")
              asm.load(:a, [lent + 8])
              asm.load(:b, :a) # the ones placed in this pass
              asm.load(:hl, counts)
              asm.load(:de, 0x0100)
              asm.label("rt_lend_unwaited")
              asm.load(:a, :b)
              asm.and_a(:d)
              asm.jump_relative(:nz, "rt_lend_waited")
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_lend_unwaited_found")
              asm.label("rt_lend_waited")
              asm.inc(:l)
              asm.inc(:e)
              asm.sla(:d)
              asm.jump_relative(:nz, "rt_lend_unwaited")
              asm.jump("rt_lend_none_free")
              asm.label("rt_lend_unwaited_found") # HL = where its number is held, as rt_lend_take takes it
              asm.load(:a, :e)
              asm.add_a(lent & 0xFF)
              asm.load(:l, :a)
              asm.load(:a, lent >> 8)
              asm.adc_a(0)
              asm.load(:h, :a)
              asm.jump("rt_lend_take")
            end

            # The record of the sprite being placed is cleared, and if it was placed on the last
            # pass, it is taken off the count of the one it was in. The record XOR the last pass's
            # number is below LENT_PASS_STEP only for a record of that pass, and is then its
            # palette. Before the counts are made they mean nothing, and are made from nought.
            # Written where it is used, which is one place. Keeps BC.
            def emit_lend_take_off(asm, memory)
              counts = memory[LENT_COUNTS]
              asm.load(:hl, counts + LENT_LAST_PASS)
              asm.load(:a, [:hli])
              asm.load(:l, [:hl]) # LENT_SPRITE_AT, so HL is at the record
              asm.xor_a([:hl])
              asm.load([:hl], 0)
              asm.cp_a(LENT_PASS_STEP)
              asm.jump_relative(:nc, "rt_lend_taken_off")
              asm.add_a(counts & 0xFF)
              asm.load(:l, :a)
              asm.dec([:hl])
              asm.label("rt_lend_taken_off")
            end

            # For each of the eight, how many records say a sprite was placed in it on the last
            # pass, and this pass's number marked as counted. Written where it is used, which is one
            # place. Keeps BC.
            def emit_lend_count(asm, memory, sprites)
              counts = memory[LENT_COUNTS]
              asm.push(:bc)
              asm.load(:hl, counts)
              asm.xor_a(:a)
              8.times { asm.load([:hli], :a) }
              # The counts are in one page, so HL walks on from them a byte at a time.
              asm.load(:a, [:hli]) # LENT_LAST_PASS
              asm.load(:c, :a)
              asm.inc(:l)
              asm.set(0, [:hl]) # LENT_STAMP
              asm.inc(:l)
              asm.inc(:l) # LENT_PLACED_BY
              asm.load(:b, sprites)
              asm.load(:d, :h)
              asm.label("rt_lend_count_sprite")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.and_a(0x100 - LENT_PASS_STEP)
              asm.cp_a(:c)
              asm.jump_relative(:nz, "rt_lend_count_next")
              asm.load(:a, :e)
              asm.and_a(LENT_PASS_STEP - 1)
              asm.add_a(counts & 0xFF)
              asm.load(:e, :a)
              asm.load(:a, [:de])
              asm.inc(:a)
              asm.load([:de], :a)
              asm.label("rt_lend_count_next")
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_lend_count_sprite")
              asm.pop(:bc)
            end

            # B = the page of the list rt_lend_list is asked for (C, one up): the page the sprite
            # being placed keeps its lists in, or nought for a list in no page: one the scene's
            # sprites share between pages (Art#assign_scene_lists_to_pages) or one every scene
            # keeps, both numbered past the last number a page holds. Keeps C.
            def emit_lend_asked_page(asm, pages)
              asm.load(:a, :c)
              asm.cp_a(Art::PAGE_LISTS + 1)
              asm.sbc_a(:a) # every bit set for a list of a page, none for one past them
              asm.load(:b, :a)
              asm.load(:a, [pages + LENT_SPRITE_PAGE])
              asm.and_a(:b)
              asm.load(:b, :a)
            end

            # rt_lend_family: C = a list, one up, that found none of the eight free. One that holds a
            # list of its family (Art#lent_family) and that nothing was placed in this pass is
            # its: NZ, with HL at it, E which it is and D its bit, as rt_lend_take takes them. Z for
            # none. A sprite stepping through its lists takes the one it wore the frame before.
            #
            # ### Why the slot is found by family and not from the sprite's own previous slot
            #
            # This is the way of a game whose lists can each be worn by one sprite alone. A game
            # whose scenes number their lists in pages has too many that are not, and counts what
            # the sprites did instead (#emit_lend_exact). Here, taking a slot is safe only when
            # nothing placed later in the pass still wears the list it holds. A list no other sprite
            # wears is that case, and that is all a family is (Art#lent_family). The sprite's
            # previous slot (KeptSprites::LENT_GROUP) holds its previous list, but it cannot say
            # whether that list is one only this sprite wears. A list another sprite shares may sit
            # in that slot, and a sprite placed later in the pass would find it gone and be drawn in
            # other colours. So the family of the list asked for has to be known first, and that
            # read is the cost named in the tracker, not a way round it. A cut that leaves the
            # family unread needs each list's family beside the sprite's own pose rows, in the
            # cartridge's data.
            #
            # The family of what each of the eight holds is kept (LENT_FAMILIES), read from the
            # cartridge once, as a slot is asked about and not yet known, so a fade of many sprites
            # reads one family for each list it asks for and not one for each of the eight besides.
            def emit_lend_family(asm, fams, lent:, first_kept: nil)
              asm.label("rt_lend_family")
              asm.load(:a, :c)
              asm.call(first_kept ? "rt_lend_family_of_asked" : "rt_lend_family_of")
              asm.inc(:a)
              asm.load([fams + LENT_ASKED_FAMILY], :a)
              asm.dec(:a)
              asm.ret(:z) # a list of no family
              asm.load(:a, [fams + LENT_ASKED_FAMILY])
              asm.load(:b, :a) # its family, one up
              asm.load(:hl, fams)
              asm.load(:de, 0x0100)
              asm.label("rt_lend_family_slot")
              asm.load(:a, [lent + 8])
              asm.and_a(:d)
              asm.jump_relative(:nz, "rt_lend_family_next") # worn this pass
              asm.load(:a, [:hl])
              asm.cp_a(:b)
              asm.jump_relative(:z, "rt_lend_family_found")
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_lend_family_next") # known, and another's
              asm.call("rt_lend_slot_family")
              asm.cp_a(:b)
              asm.jump_relative(:z, "rt_lend_family_found")
              asm.label("rt_lend_family_next")
              asm.inc(:hl)
              asm.inc(:e)
              asm.sla(:d)
              asm.jump_relative(:nz, "rt_lend_family_slot")
              asm.xor_a(:a) # Z: none
              asm.ret
              asm.label("rt_lend_family_found")
              asm.call("rt_lend_slot_place")
              asm.or_a(1) # NZ
              asm.ret

              # rt_lend_slot_place: E = a slot: HL = where it holds its list.
              asm.label("rt_lend_slot_place")
              asm.load(:a, :e)
              asm.add_a(lent & 0xFF)
              asm.load(:l, :a)
              asm.load(:a, lent >> 8)
              asm.adc_a(0)
              asm.load(:h, :a)
              asm.ret

              # rt_lend_slot_family: HL at slot E's family, not yet known: A = the family of the
              # list it holds, one up, kept there. Keeps B, DE and HL.
              asm.label("rt_lend_slot_family")
              asm.push(:hl)
              asm.call("rt_lend_slot_place")
              asm.load(:a, [:hl])
              asm.call("rt_lend_family_of")
              asm.inc(:a)
              asm.pop(:hl)
              asm.load([:hl], :a)
              asm.ret

              # A = a list, one up: A = its family (0 for none), for the list being asked for, which
              # has nothing else to keep but C.
              if first_kept
                asm.label("rt_lend_family_of_asked")
                asm.push(:bc)
                asm.call("rt_lend_family_at")
                asm.call("rt_lend_byte")
                asm.pop(:bc)
                asm.ret
              end

              # A = a list, one up: A = its family (0 for none). Keeps BC, DE and HL.
              asm.label("rt_lend_family_of")
              if first_kept
                %i[bc de hl].each { |pair| asm.push(pair) }
                asm.call("rt_lend_family_at")
                asm.call("rt_lend_byte")
                %i[hl de bc].each { |pair| asm.pop(pair) }
                asm.ret
                return
              end

              asm.push(:de)
              asm.push(:hl)
              asm.dec(:a)
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:hl, "art_lent_families")
              asm.add_hl(:de)
              asm.load(:a, [:hl])
              asm.pop(:hl)
              asm.pop(:de)
              asm.ret
            end

            # The lists a scene numbers of its own (Art::TooManyLentLists). A scene's sprites wear
            # lists by numbers that mean other lists in another scene, so rt_lend_scene, called as a
            # scene arrives with HL at its record (Art#lent_scene_label: where its colours and its
            # families are, and their bank), notes that record (LENT_TABLE) and forgets each of the
            # eight that held a list of the scene before's own: that number means another list now.
            # Those are free again at once, since the scene before's sprites are not placed from here.
            # One holding a list every scene keeps stays as it is.
            def emit_lend_tables(asm, memory, first_kept, kept_in_bank, pages: nil, sprites:)
              lent = memory[LENT]
              table = memory[LENT_TABLE]
              asm.label("rt_lend_scene")
              asm.load(:de, table)
              asm.load(:b, LENT_TABLE_BYTES)
              asm.call("rt_copy_b")
              asm.load(:hl, lent)
              asm.load(:d, 1) # the bit of the one being looked at
              asm.label("rt_lend_scene_next")
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_lend_scene_kept")
              asm.cp_a(first_kept)
              asm.jump_relative(:nc, "rt_lend_scene_kept")
              asm.xor_a(:a)
              asm.load([:hl], :a)
              asm.load(:a, :d)
              asm.cpl
              asm.load(:e, :a)
              [8, 9].each do |at|
                asm.load(:a, [lent + at])
                asm.and_a(:e)
                asm.load([lent + at], :a)
              end
              asm.label("rt_lend_scene_kept")
              asm.inc(:hl)
              asm.sla(:d)
              asm.jump_relative(:nz, "rt_lend_scene_next")
              if pages
                # Nothing of the scene left is placed again, so each record is cleared and a kept
                # list stays held, for a sprite that asks. Unless they are cleared, the sprites of
                # the scene left are waited on, and a number a scene shares with them may be a
                # hidden sprite's, which never asks. The counts need nothing: rt_sprites_begin
                # starts them over before any sprite asks.
                #
                # A sprite in no scene was placed in the last pass too, and its record goes with the
                # rest, so on this pass it is not waited on: a new list can take its palette before
                # it asks. It then asks as any sprite does and takes another. Where the pass wears
                # eight lists or fewer there is one for it. With more, it can be the one that
                # misses, in place of one that asked after it. A scene with one page asks for page
                # nought, which no sprite of it writes.
                asm.load(:hl, memory[LENT_COUNTS] + LENT_PLACED_BY)
                asm.load(:b, sprites)
                asm.xor_a(:a)
                asm.load([pages + LENT_SPRITE_PAGE], :a)
                asm.label("rt_lend_scene_sprite")
                asm.load([:hli], :a)
                asm.dec(:b)
                asm.jump_relative(:nz, "rt_lend_scene_sprite")
              end
              asm.ret

              # rt_lend_colors_at: C = a list, one up: HL = its colours, A = the bank they are in
              # (nought for the part always in view). A list every scene keeps is in art_lent_palettes,
              # counted down from the top.
              asm.label("rt_lend_colors_at")
              asm.load(:a, :c)
              asm.cp_a(first_kept)
              asm.jump_relative(:c, "rt_lend_colors_own")
              asm.load(:a, Art::MOST_LENT)
              asm.sub_a(:c)
              asm.load(:l, :a)
              asm.load(:h, 0)
              3.times { asm.add_hl(:hl) }
              asm.load(:de, "art_lent_palettes")
              asm.add_hl(:de)
              emit_kept_lists_bank(asm, "art_lent_palettes", kept_in_bank)
              asm.ret
              asm.label("rt_lend_colors_own")
              asm.dec(:a)
              asm.load(:l, :a)
              asm.load(:h, 0)
              3.times { asm.add_hl(:hl) }
              asm.load(:a, [table])
              asm.load(:e, :a)
              asm.load(:a, [table + 1])
              asm.load(:d, :a)
              asm.add_hl(:de)
              emit_add_page_stride(asm, pages + LENT_ASKED_PAGE, Art::PAGE_LISTS * 8, "rt_lend_colors_page") if pages
              asm.load(:a, [table + 4])
              asm.ret

              emit_lend_family_at(asm, table, first_kept, kept_in_bank) unless pages

              # rt_lend_byte: A = the byte at HL, with bank A in view while it is read (nought for the
              # part always in view), and the caller's bank put back after.
              asm.label("rt_lend_byte")
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_lend_byte_far")
              asm.load(:a, [:hl])
              asm.ret
              asm.label("rt_lend_byte_far")
              asm.load(:c, :a)
              asm.load_high(:a, Memory::CURRENT_BANK)
              asm.load(:b, :a)
              asm.load(:a, :c)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.load(:c, [:hl])
              asm.load(:a, :b)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.load(:a, :c)
              asm.ret

              # rt_lend_copy(HL = from, DE = to, B = how many, A = the bank HL is in).
              KeptSprites.emit_in_bank(asm, "rt_lend_copy", "rt_copy_b")
            end

            # rt_lend_family_at: A = a list, one up: HL = where its family is, A = the bank.
            def emit_lend_family_at(asm, table, first_kept, kept_in_bank)
              asm.label("rt_lend_family_at")
              asm.load(:c, :a)
              asm.cp_a(first_kept)
              asm.jump_relative(:c, "rt_lend_family_own")
              asm.load(:a, Art::MOST_LENT)
              asm.sub_a(:c)
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:hl, "art_lent_families")
              asm.add_hl(:de)
              emit_kept_lists_bank(asm, "art_lent_families", kept_in_bank)
              asm.ret
              asm.label("rt_lend_family_own")
              asm.dec(:a)
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:a, [table + 2])
              asm.load(:l, :a)
              asm.load(:a, [table + 3])
              asm.load(:h, :a)
              asm.add_hl(:de)
              asm.load(:a, [table + 4])
              asm.ret
            end

            # HL moved on by the page held at +page_at+ times +stride+ bytes: to where that page of
            # a scene's lists begins. Keeps A and DE.
            def emit_add_page_stride(asm, page_at, stride, label)
              asm.push(:af)
              asm.push(:de)
              asm.load(:a, [page_at])
              asm.load(:de, stride)
              asm.label("#{label}_next")
              asm.and_a(:a)
              asm.jump_relative(:z, "#{label}_done")
              asm.add_hl(:de)
              asm.dec(:a)
              asm.jump_relative("#{label}_next")
              asm.label("#{label}_done")
              asm.pop(:de)
              asm.pop(:af)
            end

            # A = the bank +table+ of the lists every scene keeps is in: nought, the part always in
            # view, unless +in_bank+.
            def emit_kept_lists_bank(asm, table, in_bank)
              if in_bank
                asm.load_bank_of(:a, table)
              else
                asm.xor_a(:a)
              end
            end

            # rt_background_colors: HL = a table of a background's colours (Lowering::Picture
            # #emit_background_colors) — how many palettes, a bit for each palette it names, then for
            # each its number and its four colours — into the colours the pictures are drawn in now,
            # those palettes noted owed: the pass's end walks them alone through the fade in force into
            # the copy the blank sends (rt_tint_owed).
            def emit_background_colors(asm, memory, drawn_palettes)
              owed = memory[TINT] + TINT_COLORS_OWED
              asm.label("rt_background_colors")
              asm.load(:a, [:hli])
              asm.load(:b, :a)
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:a, [owed])
              asm.or_a(:c)
              asm.load([owed], :a)
              asm.label("rt_background_colors_next")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:a, [:hli]) # the palette: drawn_palettes + 8 × its number
              3.times { asm.add_a(:a) }
              asm.add_a(drawn_palettes & 0xFF)
              asm.load(:e, :a)
              asm.load(:a, drawn_palettes >> 8)
              asm.adc_a(0)
              asm.load(:d, :a)
              8.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.dec(:b)
              asm.jump_relative("rt_background_colors_next")
            end

            # rt_background_colors_far: the same, for a table kept in a bank of the cartridge (C), in a
            # game too big for the part always in view (GBC#roomier_view): the bank is put in view
            # while it is read, and the game's put back after.
            def emit_background_colors_far(asm)
              asm.label("rt_background_colors_far")
              asm.load(:a, :c)
              asm.select_rom_bank
              asm.call("rt_background_colors")
              asm.jump("rt_bank_back")
            end

            # What a fade or a tint moves every colour toward: black, white, or a colour of the
            # game's, as every console's walk names them.
            TOWARD_BLACK = PaletteWalk::TOWARD_BLACK
            TOWARD_WHITE = PaletteWalk::TOWARD_WHITE
            TOWARD_COLOR = PaletteWalk::TOWARD_COLOR

            # A colour has three channels of five bits, red in the lowest.
            CHANNEL_MAX = 31

            # At power-on, with the screen off: every tile into the console's memory, every
            # palette into the copy and the console. The data is the game's (GBC::Art, by the
            # labels Picture#data_section writes); how many tiles there are is known as the
            # cartridge is built, so the copies are written out for them.
            #
            # Sprite tiles go 128 to a bank at 0x8000; background tiles 256 to a bank, the first
            # 128 at 0x9000 and the next 128 at 0x8800 — the console's other way of counting
            # tiles, which a background's cells use, so the two kinds never meet.
            def emit_start(asm, memory, full_halves:, sprite_tiles:, background_tiles:, drawn_palettes: nil, bar: false, backdrop: nil,
                           tall_pieces: false)
              h = Console::GBCHardware
              asm.label("rt_picture_start")
              asm.call("rt_cells_far_emptied")
              if bar # the window's grid holds no bar yet, and the window starts at the left edge
                asm.load(:a, 0xFF)
                asm.load([memory[BAR] + BAR_UP], :a)
                asm.load([memory[BAR_KEPT]], :a) if memory.reserved?(BAR_KEPT)
                asm.load(:a, WINDOW_LEFT)
                asm.load_high(h::WX, :a)
              end
              chunks = []
              sprite_tiles.times.each_slice(128).with_index do |slice, bank|
                chunks << ["art_sprite_tiles", slice.first, slice.length, bank, h::VRAM]
              end
              background_tiles.times.each_slice(128).with_index do |slice, half|
                chunks << ["art_background_tiles", slice.first, slice.length, half / 2, half.even? ? 0x9000 : 0x8800]
              end
              # Each chunk of at most 128 tiles by the console's own copy (rt_gdma), as the display is
              # off from power-on until the first frame. Every scene's tiles go in here, so with the
              # processor copying them a byte at a time, the tiles a game's later scenes draw held
              # its first picture back; the console's copy moves 16 bytes in the time the
              # processor moves two. The tiles' sections start on 16 bytes (Art#data_section), as
              # it needs.
              chunks.each do |label, first, count, bank, to|
                asm.load(:a, bank)
                asm.load_high(h::VBK, :a)
                asm.load_bank_of(:a, label)
                asm.select_rom_bank
                asm.load(:hl, label)
                asm.load(:de, first * 16)
                asm.add_hl(:de)
                asm.load(:de, to)
                asm.load(:c, count - 1) # blocks of 16, less one
                asm.call("rt_gdma")
              end
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.call("rt_bank_back")
              # The palettes: the game's into the copy, then the copy into the console — and into the
              # colours the pictures are drawn in now, for a game that draws a background in others.
              if drawn_palettes
                asm.load(:hl, "art_palettes")
                asm.load(:de, drawn_palettes)
                asm.load(:b, 128)
                asm.call("rt_copy_b")
              end
              asm.load(:hl, "art_palettes")
              asm.load(:de, memory[SHADOW_PALETTES])
              asm.load(:b, 128)
              asm.call("rt_copy_b")
              asm.load(:a, 0xFF) # every palette sent
              asm.load([memory[PALETTES_CHANGED]], :a)
              asm.load([memory[PALETTES_CHANGED] + 1], :a)
              if backdrop
                # The first screen's backdrop, which the screen shows until the first frame, in place
                # of the first list's first colour as the console is given the lists. The copy then
                # has its own back, and is sent at the first frame (Art#first_screen_backdrop).
                shadow = memory[SHADOW_PALETTES]
                asm.load(:a, backdrop & 0xFF)
                asm.load([shadow], :a)
                asm.load(:a, backdrop >> 8)
                asm.load([shadow + 1], :a)
                asm.call("rt_picture_write_palettes")
                asm.load(:hl, "art_palettes")
                asm.load(:a, [:hli])
                asm.load([shadow], :a)
                asm.load(:a, [:hl])
                asm.load([shadow + 1], :a)
                asm.load(:a, 1) # the first background palette sent again, at the first frame
                asm.load([memory[PALETTES_CHANGED]], :a)
              else
                asm.call("rt_picture_write_palettes")
              end
              # The sprite layer starts on; a painted screen turns it off (rt_screen, rt_paint_start)
              # and the next sprite pass on a tiled one turns it on again (rt_sprites_end). A game
              # whose pieces are 8×16 has them so from the first frame: it is one switch for every
              # entry, and nothing turns it back.
              asm.load(:a, h::LCDC_ON | h::LCDC_SPRITES_ON | h::LCDC_BG_PRIORITY | (tall_pieces ? h::LCDC_TALL_SPRITES : 0))
              asm.load([memory[LCDC_WANTED]], :a)
              asm.ret

              # The bank the game had in view, back in view after the runtime borrowed the window.
              asm.label("rt_bank_back")
              asm.load_high(:a, Memory::CURRENT_BANK)
              asm.select_rom_bank
              asm.ret

              # B bytes from HL to DE (none for 0 is 256).
              asm.label("rt_copy_b")
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              asm.inc(:de)
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_copy_b")
              asm.ret

              # BC bytes from HL to DE.
              asm.label("rt_copy_bc")
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.ret(:z)
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              asm.inc(:de)
              asm.dec(:bc)
              asm.jump_relative("rt_copy_bc")

              # The console's own copy into picture memory (general-purpose DMA): C + 1 blocks of 16
              # bytes from HL to DE, the processor stopped while it runs. It is eight times quicker
              # than the processor copying, which is what lets a blank hold a grid's rows.
              #
              # In a game that counts the frames its screen is off for, the timer's ticks count them
              # (Frame#emit_dark_tick), and the processor stopped answers none: a tick that comes
              # while one waits is lost. So a copy that would stop it for longer than a tick is made
              # GDMA_MOST_BLOCKS at a time, a waiting tick answered between.
              asm.label("rt_gdma")
              emit_gdma_in_parts(asm) if Frame.dark?(memory)
              asm.label("rt_gdma_whole")
              asm.load(:a, :h)
              asm.load_high(h::HDMA1, :a)
              asm.load(:a, :l)
              asm.load_high(h::HDMA2, :a)
              asm.load(:a, :d)
              asm.load_high(h::HDMA3, :a)
              asm.load(:a, :e)
              asm.load_high(h::HDMA4, :a)
              asm.load(:a, :c)
              asm.load_high(h::HDMA5, :a)
              asm.ret

              emit_palettes_write(asm, memory, full_halves)
              emit_palettes_sent(asm, ends_early: recolors?(memory))
            end

            # For the backgrounds' half and the sprites', whether the game can show all eight of its
            # palettes (+palettes_in_use+ as #emit takes them).
            def full_palette_halves(palettes_in_use)
              palettes_in_use.partition { |number| number < Art::PALETTES }.map { |half| half.uniq.length == Art::PALETTES }
            end

            # Whether the game can change a list of colours as it runs: it fades or tints, or draws
            # a picture in other colours than it was declared with, and so keeps those drawn now.
            def recolors?(memory) = memory.reserved?(WALK_TABLES) || memory.reserved?(DRAWN_COLORS)

            # rt_picture_write_palettes: the palettes changed (PALETTES_CHANGED) from the copy into
            # the console, the backgrounds' 64 bytes, then the sprites'.
            #
            # ### Why the display is looked at once they are written
            #
            # The console takes no write to its colours while the display draws a line (Pan Docs,
            # "LCD Color Palettes"), and the blank can be nearly full before this runs: a sound
            # program's interrupts take their share of it. So in a game that can change a palette as
            # it runs, all are written at once and then the display is asked. Still in the blank,
            # every write is in and the bits are cleared. Past it, what was lost is not known, so
            # every bit stays set, the rest of the upload is run and the pass waits
            # (#emit_palettes_late). The next blank sends them before anything else, a half at a
            # time with a look after each (rt_picture_palettes_again, #emit_upload_again): a half
            # seen to be in is done with, so the other goes in turn however short the blank is. A
            # game that cannot change a palette as it runs misses none, and has no look.
            #
            # All eight of a half changed, as a fade or tint makes them, is one run of 64 bytes
            # (rt_picture_palettes_all), which keeps the blank's time for the rest. +full_halves+
            # says which halves the game can show all eight of; the other goes a palette at a time
            # with nothing spent asking.
            def emit_palettes_write(asm, memory, full_halves)
              h = Console::GBCHardware
              changed = memory[PALETTES_CHANGED]
              looks = recolors?(memory)
              asm.label("rt_picture_write_palettes")
              2.times do |half|
                emit_palettes_half_load(asm, memory, half)
                if looks && full_halves[half]
                  emit_palettes_half_sent(asm, "rt_picture_half_#{half}")
                else
                  asm.call("rt_picture_palettes_sent")
                end
              end
              if looks # a line of the screen: not the blank, or its last line, which reads as line 0
                asm.load_high(:a, h::LY)
                asm.cp_a(h::SCREEN_HEIGHT)
                asm.jump_relative(:c, "rt_picture_palettes_ask")
                asm.label("rt_picture_palettes_written")
              end
              asm.xor_a(:a)
              asm.load([changed], :a)
              asm.load([changed + 1], :a)
              asm.ret
              return unless looks

              emit_palettes_late(asm, memory)
              emit_palettes_again(asm, memory, full_halves)
              emit_palettes_all(asm) if full_halves.any?
              asm.label("rt_picture_palettes_in")
              TileCopies.emit_return_if_still_in_blank(asm, "rt_picture_palettes_in")
            end

            # What rt_picture_write_palettes does where the screen is at one of its lines as the
            # last palette was written. rt_picture_palettes_in asks for the blank's last line, line
            # 0's scan and a screen switched off, where every write is in. Past those, the return
            # into rt_upload is dropped, the rest of the upload is run from here, and the carry
            # tells rt_upload's caller to wait for another blank. A write that is in pays nothing
            # for this.
            #
            # While a background bends row by row, the rest is left for that next blank. A line
            # takes its scroll as the line above it ends (rt_hblank_interrupt), so the scroll set
            # in the middle of a frame puts the line being drawn out of its place.
            #
            # Must be reached only from rt_upload: the other calls write with the screen off.
            def emit_palettes_late(asm, memory)
              asm.label("rt_picture_palettes_ask")
              asm.call("rt_picture_palettes_in")
              asm.jump_relative(:z, "rt_picture_palettes_written")
              asm.pop(:hl) # the return into rt_upload
              if memory.reserved?(BENDING)
                asm.load(:a, [memory[BENDING]])
                asm.and_a(:a)
                asm.jump_relative(:nz, "rt_picture_palettes_wait")
              end
              asm.call("rt_upload_rest")
              asm.label("rt_picture_palettes_wait")
              asm.scf
              asm.ret
            end

            # HL, D and C as rt_picture_palettes_sent takes them, for the backgrounds' half (0) or
            # the sprites' (1).
            def emit_palettes_half_load(asm, memory, half)
              h = Console::GBCHardware
              asm.load(:hl, memory[SHADOW_PALETTES] + (half * 64))
              asm.load(:a, [memory[PALETTES_CHANGED] + half])
              asm.load(:d, :a)
              asm.load(:c, [h::BCPD, h::OCPD][half] & 0xFF)
            end

            # The half loaded (#emit_palettes_half_load) sent: all eight by rt_picture_palettes_all.
            # +name+ starts the labels it makes.
            def emit_palettes_half_sent(asm, name)
              asm.load(:a, :d)
              asm.inc(:a)
              asm.jump_relative(:z, "#{name}_all")
              asm.call("rt_picture_palettes_sent")
              asm.jump_relative("#{name}_sent")
              asm.label("#{name}_all")
              asm.call("rt_picture_palettes_all")
              asm.label("#{name}_sent")
            end

            # rt_picture_palettes_again: the palettes whose bits are still set, a half at a time,
            # each looked at once it is written and its bits cleared where every write is in. It
            # ends where one was not.
            def emit_palettes_again(asm, memory, full_halves)
              changed = memory[PALETTES_CHANGED]
              asm.label("rt_picture_palettes_again")
              2.times do |half|
                asm.load(:a, [changed + half])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_picture_again_done_#{half}")
                emit_palettes_half_load(asm, memory, half)
                full_halves[half] ? emit_palettes_half_sent(asm, "rt_picture_again_#{half}") : asm.call("rt_picture_palettes_sent")
                asm.call("rt_picture_palettes_in")
                asm.ret(:nz)
                asm.xor_a(:a)
                asm.load([changed + half], :a)
                asm.label("rt_picture_again_done_#{half}")
              end
              asm.ret
            end

            # rt_picture_palettes_all: all eight palettes of a half, HL = their copy and C as
            # rt_picture_palettes_sent takes them. Its loop is 16 bytes a turn, so the turning
            # costs a few instructions for the whole half.
            def emit_palettes_all(asm)
              asm.label("rt_picture_palettes_all")
              asm.load(:a, 0x80) # the first palette's place, moving on after each write
              asm.dec(:c)
              asm.load_high([:c], :a)
              asm.inc(:c)
              asm.load(:b, 4)
              asm.label("rt_picture_palettes_all_next")
              16.times do
                asm.load(:a, [:hli])
                asm.load_high([:c], :a)
              end
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_picture_palettes_all_next")
              asm.ret
            end

            # rt_picture_palettes_sent: D = a bit for each of eight palettes, the lowest first, HL =
            # their copy, C = the low byte of the port their colours are written to (BCPD or OCPD),
            # with the one that picks where the next is written (BCPS or OCPS) just below it. Pan Docs,
            # "LCD Color Palettes": a byte of 0x80 + where puts the next write there and has each
            # write after move one on, so a run of neighbouring palettes changed together is its
            # place picked once and eight bytes a palette written, and one not changed costs a test.
            # All eight changed, as a fade or tint makes them, is one place picked and 64 bytes.
            # +ends_early+ returns as the last changed one is written, which keeps the blank's time
            # in a game that looks at the display after.
            def emit_palettes_sent(asm, ends_early:)
              asm.label("rt_picture_palettes_sent")
              asm.load(:e, 0x80)
              asm.label("rt_picture_palette_next")
              asm.load(:a, :d)
              asm.and_a(:a)
              asm.ret(:z)
              asm.srl(:d)
              asm.jump_relative(:nc, "rt_picture_palette_passed")
              asm.load(:a, :e)
              asm.dec(:c)
              asm.load_high([:c], :a)
              asm.inc(:c)
              asm.label("rt_picture_palette_written")
              8.times do
                asm.load(:a, [:hli])
                asm.load_high([:c], :a)
              end
              asm.load(:a, :e)
              asm.add_a(8)
              asm.load(:e, :a)
              asm.srl(:d)
              asm.jump_relative(:c, "rt_picture_palette_written") # the next is where the writes are
              asm.ret(:z) if ends_early # none left, so the rest of the palettes need no stepping over
              asm.label("rt_picture_palette_passed")
              asm.load(:a, :l)
              asm.add_a(8)
              asm.load(:l, :a)
              asm.load(:a, :h)
              asm.adc_a(0)
              asm.load(:h, :a)
              asm.load(:a, :e)
              asm.add_a(8)
              asm.load(:e, :a)
              asm.jump_relative("rt_picture_palette_next")
            end

            # The most blocks of 16 bytes one general-purpose copy moves in a game that counts the
            # frames its screen is off for (#emit_gdma_in_parts). The processor stops for 32 of the
            # screen's cycles a block, and the timer ticks every Frame::DARK_COUNTS of its counts, 8
            # of those cycles each: 32 blocks stop it for well under one tick.
            GDMA_MOST_BLOCKS = 32

            # rt_gdma's start in a game that counts the frames its screen is off for: more than
            # GDMA_MOST_BLOCKS blocks (C, one less) as copies of that many by rt_gdma_whole, each
            # moving HL and DE on, then the rest; fewer go straight to rt_gdma_whole. HL, DE and BC
            # are kept, as rt_gdma keeps them.
            def emit_gdma_in_parts(asm)
              asm.load(:a, :c)
              asm.cp_a(GDMA_MOST_BLOCKS)
              asm.jump_relative(:c, "rt_gdma_whole")
              %i[bc de hl].each { |pair| asm.push(pair) }
              asm.label("rt_gdma_part")
              asm.push(:bc)
              asm.load(:c, GDMA_MOST_BLOCKS - 1)
              asm.call("rt_gdma_whole")
              asm.pop(:bc)
              [%i[l h], %i[e d]].each do |low, high|
                asm.load(:a, low)
                asm.add_a((GDMA_MOST_BLOCKS * 16) & 0xFF)
                asm.load(low, :a)
                asm.load(:a, high)
                asm.adc_a((GDMA_MOST_BLOCKS * 16) >> 8)
                asm.load(high, :a)
              end
              asm.load(:a, :c)
              asm.sub_a(GDMA_MOST_BLOCKS)
              asm.load(:c, :a)
              asm.cp_a(GDMA_MOST_BLOCKS)
              asm.jump_relative(:nc, "rt_gdma_part")
              asm.call("rt_gdma_whole")
              %i[hl de bc].each { |pair| asm.pop(pair) }
              asm.ret
            end

            # Tiles the game paints from a list (Lowering::TileRuns).
            #
            # rt_repack_tiles: BC tiles from the Advance's way of keeping one — 32 bytes, eight rows
            # of four, each byte two pixels with the left one in its low four bits — at HL, into the
            # Color's at DE: 16 bytes, eight rows of two, the low bit of each of the row's pixels in
            # the first byte and the high bit in the second, the leftmost pixel in bit 7. A Color tile
            # holds places 0 to 3, so a place past them is made 0, black.
            def emit_repack_tiles(asm)
              asm.label("rt_repack_tiles")
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.ret(:z)
              asm.push(:bc)
              asm.load(:a, 8) # rows
              asm.label("rt_repack_row")
              asm.push(:af)
              asm.push(:de)
              asm.load(:b, 0) # the low bits
              asm.load(:d, 0) # the high bits
              asm.load(:e, 4) # bytes a row
              asm.label("rt_repack_byte")
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              # A place past the four a list of the Color's holds draws black, as a place past the end
              # of the run's colours does in the interpreter: place 0, where the black backdrop shows.
              [[0x0C, 0], [0xC0, 4]].each do |past, low|
                asm.and_a(past)
                asm.jump_relative(:z, "rt_repack_in_four_#{low}")
                asm.res(low, :c)
                asm.res(low + 1, :c)
                asm.label("rt_repack_in_four_#{low}")
                asm.load(:a, :c)
              end
              asm.srl(:c) # the left pixel's low bit...
              asm.rl(:b)
              asm.srl(:c) # ...and its high bit
              asm.rl(:d)
              asm.srl(:c)
              asm.srl(:c)
              asm.srl(:c) # the right pixel's low bit...
              asm.rl(:b)
              asm.srl(:c) # ...and its high bit
              asm.rl(:d)
              asm.dec(:e)
              asm.jump_relative(:nz, "rt_repack_byte")
              asm.load(:a, :b)
              asm.load(:c, :d)
              asm.pop(:de)
              asm.load([:de], :a)
              asm.inc(:de)
              asm.load(:a, :c)
              asm.load([:de], :a)
              asm.inc(:de)
              asm.pop(:af)
              asm.dec(:a)
              asm.jump_relative(:nz, "rt_repack_row")
              asm.pop(:bc)
              asm.dec(:bc)
              asm.jump("rt_repack_tiles")
            end

            # The sprite table's copy with interrupts held off. While the copy runs the processor can
            # read nothing but its quick memory, and every interrupt's routine is in the cartridge:
            # taken then, the processor would read nonsense and run it, until the console started
            # again. The copy starts as the blank does (rt_sleep_until_vblank), when the display
            # raises nothing, but the timer's interrupt comes when it comes in a game that plays a
            # recording, and a copy that starts late for any reason would meet the one that bends a
            # row (rt_hblank_interrupt). Held off, an interrupt is answered as soon as the copy is
            # done, which holds a recording's next sample back by a little. Every caller has
            # interrupts on, so they go back on.
            # The end of a routine that changed who wants the display's interrupt, in a game whose
            # sound program wakes on it (Runtime::LineWakes): the line it interrupts at set again. A
            # wake due now is left for the next interrupt: these run in the blank's copies, which a
            # wake played here would push into the frame.
            def emit_wake_rearmed(asm)
              %i[af bc de hl].each { |pair| asm.push(pair) }
              asm.call("rt_wake_arm")
              %i[hl de bc af].each { |pair| asm.pop(pair) }
              asm.ret
            end

            # The sprite table to the console, unless a painted screen is up with no sprites over
            # it. +in_line+ writes #emit_oam_dma_held's steps out here: a call and a return fewer
            # ahead of the colors, which pays for the scroll set ahead of them when they run late.
            def emit_sprite_table_copy(asm, memory, over_picture:, in_line:)
              unless over_picture
                asm.load(:a, [memory[Paint::SCREEN_KIND]])
                asm.cp_a(Paint::PAINTED)
              end
              unless in_line
                return over_picture ? asm.call("rt_oam_dma_held") : asm.call(:nz, "rt_oam_dma_held")
              end

              asm.jump_relative(:z, "rt_upload_no_sprites") unless over_picture
              asm.di
              asm.call(Memory::OAM_DMA)
              asm.ei
              asm.label("rt_upload_no_sprites")
            end

            # The scroll, ahead of a write of the colors. That write can run into the frame's first
            # lines, and a scroll set after it is set once line 0 has begun. The colors it loses go
            # again in the next blank, but row 0 would have been drawn with the frame before's
            # scroll.
            #
            # The scroll down the screen goes early only where the game moves it (+down+): a write
            # the other games have no use for, ahead of the colors, can send them past the blank.
            def emit_scroll_first(asm, memory, down:)
              h = Console::GBCHardware
              asm.load(:a, [memory[SCROLL]])
              asm.load_high(h::SCX, :a)
              return unless down

              asm.load(:a, [memory[SCROLL] + 1])
              asm.load_high(h::SCY, :a)
            end

            # Row 0's place, in A, written to the screen's scroll across, unless the display is on
            # and has started to draw past its scan of line 0. From then on the line interrupt
            # hands each row its place as the line above ends, and row 0's written after it would
            # put the row coming out of its place. Interrupts are off, so no line ends between the
            # look and the write. B is spent.
            def emit_first_row_unless_drawn(asm)
              h = Console::GBCHardware
              asm.load(:b, :a)
              asm.di
              asm.load_high(:a, h::LY)
              asm.cp_a(h::SCREEN_HEIGHT)
              asm.jump_relative(:nc, "rt_bends_first_row_write")
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_bends_first_row_drawn")
              asm.load_high(:a, h::LCDC) # off, it reads as line 0 and the blank, and nothing is drawn
              asm.add_a(:a) # carry from LCDC_ON, bit 7
              asm.jump_relative(:nc, "rt_bends_first_row_write")
              asm.load_high(:a, h::STAT)
              asm.and_a(STAT_MODE)
              asm.dec(:a) # the blank's mode, 1: its last line reads as line 0
              asm.jump_relative(:z, "rt_bends_first_row_write")
              asm.dec(:a) # line 0's scan, 2
              asm.jump_relative(:nz, "rt_bends_first_row_drawn")
              asm.label("rt_bends_first_row_write")
              asm.load(:a, :b)
              asm.load_high(h::SCX, :a)
              asm.label("rt_bends_first_row_drawn")
              asm.ei
            end

            # The bends of rows 1 and 2 into BENDS as soon as row 0's place is set, HL at row 0's
            # bend. The line interrupt reads each as the line above ends, which colors written late
            # can bring before rt_bends_copy has run. A and HL are spent.
            def emit_bend_rows_after_first(asm, memory)
              asm.inc(:hl)
              asm.load(:a, [:hli])
              asm.load([memory[BENDS] + 1], :a)
              asm.load(:a, [:hl])
              asm.load([memory[BENDS] + 2], :a)
            end

            def emit_oam_dma_held(asm)
              asm.label("rt_oam_dma_held")
              asm.di
              asm.call(Memory::OAM_DMA)
              asm.ei
              asm.ret
            end

            # In the blank: the sprite table, the colours if they changed, the scroll and the
            # screen's switches; and the rows of a grid being put up. Carry set when a grid is still
            # being put up, so the frame waits for another blank before it counts as shown.
            #
            # The sprite table is not copied while a painted screen is up: the sprite layer is off
            # there (Paint#emit_screen), so nothing would show it, and the copy takes a fair part of
            # the blank the painted screen's tiles need. The blank that puts a tiled screen back up
            # copies it, as that screen's kind is up by then.
            #
            # The rows' bends are copied last. The blank is the only time video memory can be
            # written, and a grid being put up takes as much of it as it can; the bends are work
            # memory, which can be written at any time, so they wait until the video memory is done
            # with: a grid row written once the blank is over is lost, as the display is reading.
            #
            # In a game with pictures grouped by room (+groups+), the groups the sprites placed need
            # are copied in too (Runtime::PictureGroups), before the screen's switches, which keep the
            # sprite layer off while one is still being copied in.
            #
            # A game whose sprites are shown over a painted screen (+over_picture+) copies the sprite
            # table on every screen, since the sprites show there too, and leaves the picture that
            # much less of the blank.
            #
            # In a game that copies tiles (TileCopies), a blank after one the tiles missed starts at
            # rt_upload_rest, once they are in (#emit_upload_again). So does one after cells of a
            # big map missed theirs, ahead of the scroll (BigMaps#emit_jump_if_cells_missed).
            def emit_upload(asm, memory, groups: false, bar: false, label: "rt_upload", over_picture: false, shadow: false,
                            share_asm: nil, scroll_first: false, down_first: false, bends_late: false)
              h = Console::GBCHardware
              pending = memory[PictureGroups::JOB] + PictureGroups::PENDING if groups
              copies = TileCopies.any?(memory)
              asm.label(label)
              BigMaps.emit_jump_if_cells_missed(asm, memory, "rt_upload_rest")
              emit_sprite_table_copy(asm, memory, over_picture: over_picture, in_line: scroll_first)
              emit_scroll_first(asm, memory, down: down_first) if scroll_first
              asm.load(:hl, memory[PALETTES_CHANGED])
              asm.load(:a, [:hli])
              asm.or_a([:hl])
              asm.call(:nz, "rt_picture_write_palettes")
              asm.label("rt_upload_rest")
              asm.load(:hl, memory[SCROLL])
              asm.load(:a, [:hli])
              asm.load_high(h::SCX, :a) unless bends_late # rt_bends_first_row writes it then
              asm.load(:a, [:hl])
              asm.load_high(h::SCY, :a)
              if bar # the row the status bar's window starts at
                asm.load(:a, [memory[BAR]])
                asm.load_high(h::WY, :a)
              end
              asm.call("rt_bends_first_row")
              BigMaps.emit_view_if_missed(asm, memory)
              if groups
                asm.call("rt_groups_upload")
                asm.sbc_a(:a) # 0xFF while a group is still being copied in, nought once all are
                asm.load([pending], :a)
              end
              asm.load_high(:a, h::LCDC) # the screen's switches, left on if it is on
              asm.and_a(h::LCDC_ON)
              asm.load(:b, :a)
              asm.load(:a, [memory[LCDC_WANTED]])
              asm.and_a(~h::LCDC_ON & 0xFF)
              asm.or_a(:b)
              if groups
                asm.load(:c, :a)
                asm.load(:a, [pending])
                asm.cpl
                asm.or_a(~h::LCDC_SPRITES_ON & 0xFF)
                asm.and_a(:c)
              end
              asm.load_high(h::LCDC, :a)
              asm.call("rt_bar_covers_first_row") if memory.reserved?(BAR_COVERS)
              asm.call("rt_tile_copies") # the tiles the pass changed
              # The cells a big map's view brought in (Runtime::BigMaps).
              asm.call("rt_big_view")
              # A grid being put up, and a painted screen's tiles: as much of each as the blank holds.
              # A status bar's grid first, which is a few rows: the carry marks that either has rows left,
              # and the cells changed wait for both.
              if bar
                asm.call("rt_bar_map_job")
                asm.sbc_a(:a)
                asm.load([memory[BAR] + BAR_PENDING], :a)
              end
              asm.call("rt_picture_map_job")
              if bar
                asm.jump_relative(:c, "rt_upload_jobs")
                asm.load(:a, [memory[BAR] + BAR_PENDING])
                asm.add_a(:a) # carry from 0xFF
                asm.label("rt_upload_jobs")
              end
              asm.push(:af)
              # once the grid is all up, the cells changed since, and for a game on the shadow the
              # half rows marked
              asm.call(:nc, "rt_picture_cells")
              if shadow # one load, one test, when no half row is marked: the blank is tight
                asm.load(:a, [memory[SHADOW_DIRTY] + SHADOW_DIRTY_ANY])
                asm.and_a(:a)
                asm.call(:nz, "rt_shadow_rows_copy")
              end
              asm.call("rt_paint_upload")
              asm.call("rt_bends_copy")
              asm.call("rt_picture_display_back_on")
              asm.jump_relative(:c, "rt_upload_more")
              asm.load(:a, [memory[CELLS]]) # cells the blank did not reach (rt_picture_cells_kept)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_upload_more") # ...or the far list's (FAR_CELLS_IN_USE)
              if shadow # ...or half rows of the shadow not copied yet
                asm.load(:a, [memory[SHADOW_DIRTY] + SHADOW_DIRTY_ANY])
                asm.and_a(:a)
                asm.jump_relative(:nz, "rt_upload_more")
              end
              if groups
                asm.load(:a, [pending])
                asm.add_a(:a) # carry from 0xFF
                asm.jump_relative(:c, "rt_upload_more")
              end
              if copies # ...or tiles copied past the blank
                asm.load(:a, [memory[TileCopies::STATE] + TileCopies::LEFT])
                asm.and_a(:a)
                asm.jump_relative(:nz, "rt_upload_more")
              end
              # ...or a big map's cells written past it.
              BigMaps.emit_jump_if_cells_wait(asm, memory, "rt_upload_more")
              asm.pop(:af)
              asm.ret
              asm.label("rt_upload_more")
              asm.pop(:af)
              asm.scf
              asm.ret

              # As many more rows of a grid being put up as the blank holds, or all of them while
              # the screen is off. Carry set when some are left.
              emit_map_job(asm, memory[MAP_JOB], "rt_picture_map_job", "rt_picture_map_rows")

              # The display back on once the blank's copies are all done, where a grid's rows were
              # finished with it off (#emit_map_rows, MAP_DISPLAY_OFF): the cells changed, a status
              # bar's rows and the bends went in with it off too. Flags as they were, for rt_upload.
              asm.label("rt_picture_display_back_on")
              asm.push(:af)
              asm.load(:a, [memory[MAP_DISPLAY_OFF]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_picture_display_left_on")
              asm.xor_a(:a)
              asm.load([memory[MAP_DISPLAY_OFF]], :a)
              DriverTimer.emit_screen_on(asm, memory)
              asm.label("rt_picture_display_left_on")
              asm.pop(:af)
              asm.ret

              # The rows' bends for the frame about to be drawn, from the scroll just set: the first
              # row's set now, and each row after it as the line before it ends
              # (rt_hblank_interrupt), which is switched on here while the background up bends and
              # off while it does not. Switched in the blank, not where the game asks, so the frame
              # being drawn as a pass changes it is drawn whole, as the pass before had it.
              asm.label("rt_bends_first_row")
              asm.load(:a, [memory[BENDING]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_bends_first_row_flat")
              # From memory, not read back from SCX: a line interrupt taken since the scroll was set
              # can have left a bent row's place there.
              asm.load(:a, [memory[SCROLL]])
              asm.load([memory[BEND_BASE]], :a)
              asm.load(:b, :a)
              asm.load(:a, [memory[BENDS_FROM]])
              asm.load(:l, :a)
              asm.load(:a, [memory[BENDS_FROM] + 1])
              asm.load(:h, :a)
              asm.load(:a, :b)
              asm.add_a([:hl])
              bends_late ? emit_first_row_unless_drawn(asm) : asm.load_high(h::SCX, :a)
              emit_bend_rows_after_first(asm, memory) if bends_late
              # On already, which in a game whose wakes keep the display's interrupt on is asked of
              # the display's own switch.
              asm.load_high(:a, LineWakes.any?(memory) ? h::STAT : h::IE)
              asm.and_a(LineWakes.any?(memory) ? STAT_HBLANK : h::INT_STAT)
              asm.ret(:nz)
              asm.load_high(:a, h::IF) # the line interrupt asked for while it was off is not answered
              asm.and_a(~h::INT_STAT & 0xFF)
              asm.load_high(h::IF, :a)
              asm.load_high(:a, h::STAT)
              asm.or_a(STAT_HBLANK)
              asm.load_high(h::STAT, :a)
              asm.load_high(:a, h::IE)
              asm.or_a(h::INT_STAT)
              asm.load_high(h::IE, :a)
              LineWakes.any?(memory) ? emit_wake_rearmed(asm) : asm.ret
              asm.label("rt_bends_first_row_flat")
              if bends_late
                asm.load(:a, [memory[SCROLL]])
                asm.load_high(h::SCX, :a)
              end
              if LineWakes.any?(memory)
                asm.load_high(:a, h::STAT)
                asm.and_a(STAT_HBLANK)
                asm.ret(:z)
                asm.load_high(:a, h::STAT)
                asm.and_a(~STAT_HBLANK & 0xFF)
                asm.load_high(h::STAT, :a)
                emit_wake_rearmed(asm)
              else
                asm.load_high(:a, h::IE)
                asm.and_a(~h::INT_STAT & 0xFF)
                asm.load_high(h::IE, :a)
                asm.ret
              end

              # The rest of the rows into BENDS, for the line interrupt to read, after the blank's
              # video memory (rt_upload). It keeps ahead of the display: a row is copied many times
              # over in the time the display draws one line. Flags as they were, for rt_upload.
              asm.label("rt_bends_copy")
              asm.push(:af)
              asm.load(:a, [memory[BENDING]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_bends_copy_done")
              if memory.reserved?(BENDS_MAY_DIFFER) # not again after late cells copied them
                asm.load(:a, [memory[BENDS_MAY_DIFFER]])
                asm.cp_a(BENDS_COPIED_EARLY)
                asm.load(:a, 0) # keeps the flags
                asm.load([memory[BENDS_MAY_DIFFER]], :a)
                asm.jump_relative(:z, "rt_bends_copy_done")
              end
              emit_bend_rows_copy(asm, memory, "rt_bends_copy_row", rows_a_turn: 1)
              asm.label("rt_bends_copy_done")
              asm.pop(:af)
              asm.ret

              # rt_bends_on(), HL the bend's table: a background with a bend is up, from the next
              # blank (rt_bends_first_row). rt_bends_off(): one without.
              asm.label("rt_bends_on")
              asm.load(:a, :l)
              asm.load([memory[BENDS_FROM]], :a)
              asm.load(:a, :h)
              asm.load([memory[BENDS_FROM] + 1], :a)
              asm.load(:a, 1)
              asm.load([memory[BENDING]], :a)
              asm.ret
              asm.label("rt_bends_off")
              asm.xor_a(:a)
              asm.load([memory[BENDING]], :a)
              asm.ret

              # At the end of each line drawn: the next line along by its bend. After the last, the
              # first, for the frame after the blank — which a pass running late leaves to this.
              memory.in_sound_view do # it can come with the sound bank in view
                asm.label("rt_hblank_interrupt")
                %i[af de hl].each { |pair| asm.push(pair) }
                covers = memory.reserved?(BAR_COVERS)
                if LineWakes.any?(memory)
                  emit_line_interrupt_shared(asm, memory)
                else
                  emit_line_before_bar(asm, memory) if covers
                  emit_next_row_bent(asm, memory, "rt_hblank_interrupt")
                end
                asm.label("rt_hblank_interrupt_done")
                %i[hl de af].each { |pair| asm.pop(pair) }
                asm.reti
              end

              # The cells changed during the pass (CELLS), each its tile into the first bank of video
              # memory and its colours into the second.
              asm.label("rt_picture_cells")
              emit_grid_put_up_done(asm, memory)
              asm.load(:hl, memory[CELLS])
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.ret(:z)
              asm.bit(7, :a) # FAR_CELLS_IN_USE
              asm.jump(:nz, "rt_picture_cells_with_far")
              asm.load(:b, :a)
              asm.xor_a(:a)
              asm.load([:hli], :a)
              asm.label("rt_picture_cells_from")
              asm.load(:a, 1) # the colours' bank, which a group of four starts in and each cell leaves
              asm.load_high(h::VBK, :a)
              # As long as the blank lasts each goes straight in. With the display off every cell goes
              # in now. What the blank does not reach goes in while the display draws, between its
              # lines, cell by cell for as long as each is on lines the display has not reached yet
              # (rt_picture_cells_late), so the frame shows it whole. From the first cell it has
              # reached, which would show the top of the screen without the pass's changes and the
              # rest with them, that cell and every one after it, in order, are kept in CELLS for the
              # next blank (rt_picture_cells_kept), and rt_upload says there is more to copy: the
              # wait copies them in the blanks after, and the pass is shown once all of it is in, as
              # a pass that runs late is.
              asm.label("rt_picture_cells_next")
              emit_cells_in_fours(asm, memory)
              emit_blank_write_begins(asm, memory)
              asm.load_high(:a, h::LY)
              asm.cp_a(h::SCREEN_HEIGHT)
              asm.jump_relative(:nc, "rt_picture_cells_in_blank")
              asm.load_high(:a, h::LCDC)
              asm.bit(7, :a)
              emit_blank_write_ends(asm, memory) # the late writes hold interrupts off their own way
              asm.jump(:nz, memory.reserved?(BENDS_MAY_DIFFER) ? "rt_picture_cells_late_bent" : "rt_picture_cells_late")
              asm.label("rt_picture_cells_in_blank")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              2.times do |bank|
                bank.zero? ? asm.xor_a(:a) : asm.load(:a, bank)
                asm.load_high(h::VBK, :a)
                asm.load(:a, [:hli])
                asm.load([:de], :a)
              end
              emit_blank_write_ends(asm, memory)
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_picture_cells_next")
              asm.label("rt_picture_cells_done")
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.ret

              # CELLS with the far list after it: CELLS's cells as above, then the far list's. Where
              # CELLS stops for the next blank the display is drawing, so the far list, which writes
              # only in the blank, writes nothing and waits for that blank too.
              asm.label("rt_picture_cells_with_far")
              asm.and_a(~FAR_CELLS_IN_USE & 0xFF)
              asm.jump(:z, "rt_picture_cells_far")
              asm.load(:b, :a)
              asm.load(:a, FAR_CELLS_IN_USE)
              asm.load([:hli], :a)
              asm.call("rt_picture_cells_from")
              asm.jump("rt_picture_cells_far")

              # The B cells from HL on, moved to the front of CELLS for the next blank, in order.
              asm.label("rt_picture_cells_kept")
              asm.ei # a late cell's test leaves interrupts off where it could still be written
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.load(:a, [memory[CELLS]]) # FAR_CELLS_IN_USE, or nought
              asm.or_a(:b)
              asm.load([memory[CELLS]], :a)
              asm.load(:de, memory[CELLS] + 1)
              asm.label("rt_picture_cells_move")
              4.times do # four bytes a cell
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_picture_cells_move")
              asm.ret

              emit_bends_copy_before_late_cells(asm, memory) if memory.reserved?(BENDS_MAY_DIFFER)
              emit_cells_late(asm)

              emit_upload_whole(asm, memory, share_asm)
            end

            # rt_upload in as many blanks as it takes. On the sound driver's timer a blank's share
            # ends with the wakes held for it played (rt_timer_share_over), except where the blank
            # sent no copies, its room taken by a long wake before it and the wake held in it. Those
            # wakes stay held, so the next blank is all the copies'. Played there too, a wake that
            # comes due about once a frame plays beside every blank and the copies stop. No two
            # shares in a row keep them: kept longer, more wakes than the next blank has room
            # for are left to play.
            def emit_upload_whole(asm, memory, share_asm)
              h = Console::GBCHardware
              shares = upload_shares?(memory)
              if shares
                memory.reserve(UPLOAD_PROGRESS, 1)
                memory.reserve(SHARE_WAS_HELD, 1)
              end
              asm.label("rt_upload_whole")
              asm.call("rt_upload")
              asm.ret(:nc)
              if shares
                asm.jump_relative("rt_upload_share_end")
                asm.label("rt_upload_next_share")
                emit_upload_again(asm, memory)
                asm.jump_relative(:c, "rt_upload_share_end")
                asm.ret
                asm.label("rt_upload_share_end")
                asm.call_banked("rt_upload_share_held")
                asm.dec(:b)
                asm.jump_relative(:nz, "rt_upload_plays_wakes")
                asm.label("rt_upload_holds_wakes") # the reader of a run takes this as a share with none played
                asm.jump_relative("rt_upload_wait")
                asm.label("rt_upload_plays_wakes")
                asm.call("rt_timer_share_over")
              end
              again = TileCopies.any?(memory) || recolors?(memory) # a blank after has copies of its own
              asm.label("rt_upload_wait") if shares || again
              asm.call("rt_sleep_until_vblank")
              if shares
                asm.jump_relative("rt_upload_next_share")
              elsif again
                emit_upload_again(asm, memory)
                asm.jump_relative(:c, "rt_upload_wait")
                asm.ret
              else
                asm.jump_relative("rt_upload_whole")
              end
              return unless shares

              emit_upload_share_begin(share_asm, memory)
              emit_upload_share_held(share_asm, memory)
            end

            # The upload in a blank after the pass's first. Where tiles or palettes missed the blank
            # before, they go first of all, the palettes ahead of the tiles, and the sprite table,
            # sent in the first, is left out. Where tiles miss this one too the blank is over, and
            # nothing else is tried in it.
            def emit_upload_again(asm, memory)
              tiles = TileCopies.any?(memory)
              looks = recolors?(memory)
              return asm.call("rt_upload") unless tiles || looks

              if tiles
                left = memory[TileCopies::STATE] + TileCopies::LEFT
                asm.load(:hl, left)
                asm.load(:a, [:hl])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_upload_again_no_tiles")
                asm.load([:hl], TileCopies::AGAIN)
                emit_palettes_again_call(asm, memory) if looks
                asm.call("rt_tile_copies")
                asm.load(:hl, left)
                asm.load(:a, [:hl])
                asm.dec(:a) # TileCopies::MISSED
                asm.scf
                asm.jump_relative(:z, "rt_upload_again_done")
                asm.load([:hl], 0)
                asm.call("rt_upload_rest")
                asm.jump_relative("rt_upload_again_done")
                asm.label("rt_upload_again_no_tiles")
              end
              if looks
                asm.load(:hl, memory[PALETTES_CHANGED])
                asm.load(:a, [:hli])
                asm.or_a([:hl])
                asm.jump_relative(:z, "rt_upload_again_whole")
                asm.call("rt_picture_palettes_again")
                asm.scf # the blank ended before they were in: wait for another
                asm.jump_relative(:nz, "rt_upload_again_done")
                emit_wait_unless_blank(asm) if memory.reserved?(BENDING)
                asm.call("rt_upload_rest")
                asm.jump_relative("rt_upload_again_done")
                asm.label("rt_upload_again_whole")
              end
              asm.call("rt_upload")
              asm.label("rt_upload_again_done")
            end

            # While a background bends row by row, the rest of the upload is not run among the first
            # line of the frame, where the palettes can still be written: the scroll it sets there
            # can come after that line has handed the next one its own (rt_hblank_interrupt). The
            # palettes are in, and the next blank sends the rest.
            def emit_wait_unless_blank(asm)
              asm.load_high(:a, Console::GBCHardware::STAT)
              asm.and_a(STAT_MODE)
              asm.dec(:a) # the blank's mode, 1
              asm.scf
              asm.jump_relative(:nz, "rt_upload_again_done")
            end

            # The palettes whose bits are set sent again (rt_picture_palettes_again), where any are.
            # Spends A, and BC, DE and HL with them.
            def emit_palettes_again_call(asm, memory)
              asm.load(:hl, memory[PALETTES_CHANGED])
              asm.load(:a, [:hli])
              asm.or_a([:hl])
              asm.call(:nz, "rt_picture_palettes_again")
            end

            # rt_upload_share_begin, in a bank: called as a pass ends, before its wait for the
            # blank (#emit_upload_share_begin_call). It keeps where the copies are, so that the
            # first share is judged as the ones after it are. A, B, H and L are spent.
            def emit_upload_share_begin(asm, memory)
              asm.label("rt_upload_share_begin")
              asm.call("rt_upload_share_held")
              asm.xor_a(:a)
              asm.load([memory[SHARE_WAS_HELD]], :a)
              asm.ret
            end

            def upload_shares?(memory) = DriverTimer.any?(memory) && !DriverTimer.blank?(memory)

            # Where a pass ends, before its wait for the blank: the call of rt_upload_share_begin.
            # It is left out where the blank is only a few lines off, since the time it takes could
            # make the pass miss the blank. The places kept are then an earlier pass's, so the first
            # share reads as having sent something, unless this pass has the same copies to make and
            # it made none of them. A pass that ends inside a blank waits for the next one, and has
            # the time. A, B, D, E, H and L are spent.
            def emit_upload_share_begin_call(asm)
              h = Console::GBCHardware
              asm.load_high(:a, h::LY)
              asm.sub_a(h::SCREEN_HEIGHT - NEAR_BLANK_LINES)
              asm.cp_a(NEAR_BLANK_LINES)
              asm.jump_relative(:c, "rt_upload_near_blank")
              asm.call_banked("rt_upload_share_begin")
              asm.label("rt_upload_near_blank")
            end

            # rt_upload_share_held, in a bank: B = 1 where the wakes held for a share's blank stay
            # held, and SHARE_WAS_HELD is set to it. They stay held where the copies that can take
            # several blanks are where the last share left them, and it did not keep them. Their
            # places are kept as one sum (UPLOAD_PROGRESS), so two changes that cancel read as
            # none, which holds the wakes a blank longer. A, H and L are spent. A call from the
            # part always in view loses A and the flags on the way back, so the answer is in B.
            def emit_upload_share_held(asm, memory)
              asm.label("rt_upload_share_held")
              asm.load(:b, 0)
              places = { CELLS => 1, FAR_CELLS => 4, Paint::LIST_DONE => 2, MAP_JOB => 1, BAR_JOB => 1,
                         PictureGroups::JOB => 3, SHADOW_DIRTY => SHADOW_DIRTY_BYTES + 1,
                         TileCopies::STATE => TileCopies::LOADS_STATE_BYTES }
              # A half of the palettes written past the blank keeps its bits, so a share that got
              # neither in reads as one that sent nothing.
              places[PALETTES_CHANGED] = 2 if recolors?(memory)
              places.each do |name, bytes|
                next unless memory.reserved?(name)

                asm.load(:hl, memory[name])
                asm.load(:a, :b)
                bytes.times do
                  asm.add_a([:hl])
                  asm.inc(:hl)
                end
                asm.load(:b, :a)
              end
              # A big map's cells that missed their blank change the sum, as they miss and again as
              # they go in, so the share that puts them in does not read as one that sent nothing.
              if memory.reserved?(BigMaps::STAGED)
                asm.load(:hl, memory[BigMaps::STATE] + BigMaps::VIEW_MISSED)
                asm.load(:a, :b)
                asm.add_a([:hl])
                asm.load(:b, :a)
              end
              # A painted run sent in part keeps its place, and its entry says what is left.
              if memory.reserved?(Paint::LIST_DONE)
                asm.load(:hl, memory[Paint::LIST_DONE])
                asm.load(:a, [:hli])
                asm.load(:h, [:hl])
                asm.load(:l, :a)
                asm.load(:a, :b)
                asm.add_a([:hl])
                asm.inc(:hl)
                asm.add_a([:hl])
                asm.load(:b, :a)
              end
              asm.load(:hl, memory[UPLOAD_PROGRESS])
              asm.load(:a, :b)
              asm.cp_a([:hl])
              asm.load([:hl], :a) # leaves Z as the compare set it
              asm.load(:b, 0)
              asm.load(:hl, memory[SHARE_WAS_HELD])
              asm.jump_relative(:nz, "rt_upload_share_told")
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_upload_share_told")
              asm.inc(:b)
              asm.label("rt_upload_share_told")
              asm.load([:hl], :b)
              asm.ret
            end

            # Sprites. A pass's sprites are written into the copy of the table front-most first,
            # which is the order the console draws them in (an earlier entry in front), from
            # rt_sprites_begin to rt_sprites_end, which switches off every entry after the last one
            # written that the pass before left on, and turns the sprite layer on when the screen up
            # is drawn from tiles (a painted one keeps it off: rt_screen). A sprite is its picture's
            # pieces, each an entry; a piece
            # wholly off the screen is left out, since the table's place is a byte and a place far
            # off the screen would come round onto it.
            #
            # In a game whose sprites' lists borrow the eight (+lends+), a pass's start makes this
            # pass's eight the pass before's, and its end copies the colours of any list lent in it.
            #
            # A piece is on the screen while any row of it is: one 8×16 (+tall_pieces+) still shows
            # its lower half when it stands up to fifteen rows above the top.
            #
            # A game whose sprites are shown over a painted screen (+over_picture+) turns the sprite
            # layer on whatever screen is up: it has painted screens only (Checks::SpriteOverPictureBesideTiles),
            # and its sprites are drawn over the picture by the display, never into it.
            def emit_sprites(asm, memory, lends: false, tall_pieces: false, over_picture: false, index_in_bank: false,
                             lent_sprites: 0)
              args = ->(i) { Calls.arg(memory, i, 4) }
              asm.label("rt_sprites_begin")
              if lends
                asm.load(:hl, memory[LENT] + 8)
                asm.load(:a, [:hl])
                asm.load([:hl], 0)
                asm.inc(:hl)
                asm.load([:hl], :a)
              end
              emit_lend_new_pass(asm, memory, lent_sprites) if lends == :paged
              asm.xor_a(:a)
              asm.load([memory[NEXT_SPRITE]], :a)
              asm.load([memory[DRAWN]], :a)
              asm.ret

              asm.label("rt_sprites_end")
              asm.call("rt_picture_not_up_stop")
              if lends
                # The palettes lent this pass, owed (Picture#emit_tint).
                asm.load(:hl, memory[LENT] + 10)
                asm.load(:a, [:hl])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_sprites_end_lent")
                asm.load([:hl], 0)
                asm.load(:hl, memory[TINT] + TINT_COLORS_OWED + 1)
                asm.or_a([:hl])
                asm.load([:hl], :a)
                asm.label("rt_sprites_end_lent")
              end
              # The sprites shown from here, on a screen drawn from tiles (rt_screen).
              if over_picture
                asm.call("rt_sprites_on")
              else
                asm.load(:a, [memory[Paint::SCREEN_KIND]])
                asm.cp_a(Paint::PAINTED)
                asm.call(:nz, "rt_sprites_on")
              end
              # Switched off: the entries the pass before wrote past where this one ended, each given
              # a Y of 0, which puts it above the screen (Pan Docs, "OAM"). Every entry past where the
              # pass before ended is off already, so the work is the entries this pass dropped, not
              # the whole rest of the table: a pass of four sprites is not thirty-six entries cleared.
              asm.load(:a, [memory[SPRITES_ENDED]])
              asm.load(:c, :a)
              asm.load(:a, [memory[NEXT_SPRITE]])
              asm.load([memory[SPRITES_ENDED]], :a)
              asm.load(:l, :a)
              asm.load(:h, Memory::SHADOW_OAM >> 8)
              asm.label("rt_sprites_end_next")
              asm.load(:a, :l)
              asm.cp_a(:c)
              asm.ret(:nc)
              asm.load([:hl], 0) # Y of 0: above the screen, not drawn
              4.times { asm.inc(:l) }
              asm.jump_relative("rt_sprites_end_next")

              # The console's sprite layer on, or off, in the switches the blank writes (LCDC_WANTED).
              # Off hides every sprite at once; the table is kept either way, and so is the list of
              # what the game placed, which a reader of the run takes as what it drew.
              asm.label("rt_sprites_on")
              asm.load(:a, [memory[LCDC_WANTED]])
              asm.or_a(Console::GBCHardware::LCDC_SPRITES_ON)
              asm.load([memory[LCDC_WANTED]], :a)
              asm.ret
              asm.label("rt_sprites_off")
              asm.load(:a, [memory[LCDC_WANTED]])
              asm.and_a(~Console::GBCHardware::LCDC_SPRITES_ON & 0xFF)
              asm.load([memory[LCDC_WANTED]], :a)
              asm.ret

              # rt_sprite(picture, x, y, attributes): HL in the pictures' table is the picture's
              # pieces — a count, then for each its dx, dy, tile and bank. The attributes are the
              # palette and whether it is drawn behind the background (OBJ_BEHIND), as the sprite
              # table keeps them — in a game that lends its lists, with none of the eight named yet.
              # rt_sprite_fixed(record): the same, from a record in the cartridge of the four
              # numbers, sixteen bits each, put where rt_sprite's numbers are put. A game that lends
              # its lists places none this way (Lowering::Picture#fixed_sprite), and one that did
              # would borrow nothing.
              asm.label("rt_sprite_fixed")
              asm.load_hl_sp(2)
              asm.load(:a, [:hli])
              asm.load(:h, [:hl])
              asm.load(:l, :a)
              [args.call(0), args.call(1), args.call(2), args.call(3), args.call(3) + 2].each do |to|
                asm.load(:a, [:hli])
                asm.load_high(to, :a)
                asm.load(:a, [:hli])
                asm.load_high(to + 1, :a)
              end
              if lends
                asm.xor_a(:a)
                asm.load([memory[LENT] + LENT_PENDING], :a)
              end
              asm.jump_relative("rt_sprite_taken")

              # In a game that lends its lists, rt_sprite(list, picture, x, y, attributes): the list
              # handed first, so the other four keep their places, and lent as the first piece goes in.
              # rt_sprite_args_set is the same with the numbers written where rt_take_args puts them
              # already, by a caller that works each out with nothing that takes numbers of its own.
              asm.label("rt_sprite")
              asm.load_hl_sp(2)
              asm.load(:b, lends ? 20 : 16)
              asm.call("rt_take_args")
              asm.label("rt_sprite_args_set")
              if lends
                asm.load(:a, 1)
                asm.load([memory[LENT] + LENT_PENDING], :a)
              end
              asm.label("rt_sprite_taken")
              emit_drawn_note(asm, memory, args, "rt_sprite_noted")
              asm.label("rt_sprite_noted")
              asm.load_high(:a, args.call(0)) # the picture's entry: the table + 3 × its number
              asm.load(:l, :a)
              asm.load_high(:a, args.call(0) + 1)
              asm.load(:h, :a)
              # The pieces' bank in view while they are read, and the game's back after. Only the
              # borrowing of a scene's own list switches it while a piece is placed, and puts it back
              # from PIECES_BANK (#emit_lend_on_first_piece).
              emit_banked_entry(asm, "art_pictures", in_bank: index_in_bank)
              asm.load([memory[PIECES_BANK]], :a) if memory.reserved?(PIECES_BANK)
              asm.load(:h, :d)
              asm.load(:l, :e) # HL = the picture's pieces
              asm.load(:a, [:hli])
              asm.and_a(:a)
              asm.jump(:z, "rt_bank_back")
              asm.load([memory[KeptSprites::PIECES_PLACED]], :a) if KeptSprites.any?(memory)
              asm.load(:c, :a) # how many pieces
              # With the table full no piece can go in, so none is worked out: a crowd of more
              # pieces than the table holds paid for every one past it.
              asm.load(:a, [memory[NEXT_SPRITE]])
              asm.cp_a(Console::GBCHardware::OAM_SIZE)
              asm.jump(:nc, "rt_bank_back")
              asm.label("rt_sprite_piece")
              asm.push(:bc)
              asm.call("rt_gbc_place_piece")
              asm.pop(:bc)
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_sprite_piece")
              asm.jump("rt_bank_back")
              emit_one_piece_sprite(asm, memory, args, lends) if KeptSprites.any?(memory)

              # One piece at HL (dx, dy, tile, bank), HL moved past it: its place on the screen
              # worked out in 16 bits, and an entry written unless it is wholly off the screen or the
              # table is full.
              asm.label("rt_gbc_place_piece")
              # On the screen only when -8 < x < 160 and -8 < y < 144 (-16 < y for a tall piece):
              # x + 8 and y + 16 (the table's places), worked out in 16 bits from the low halves of x
              # and y, then fit a byte and
              # are not past the screen.
              # B = the table's x: x + dx + 8.
              asm.load_high(:a, args.call(1))
              asm.add_a([:hl])
              asm.load(:e, :a)
              asm.load_high(:a, args.call(1) + 1)
              asm.adc_a(0)
              asm.load(:d, :a)
              asm.inc(:hl)
              asm.load(:a, :e)
              asm.add_a(8)
              asm.load(:b, :a)
              asm.load(:a, :d)
              asm.adc_a(0)
              asm.jump_relative(:nz, "rt_gbc_piece_off_dy")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_gbc_piece_off_dy")
              asm.cp_a(168)
              asm.jump_relative(:nc, "rt_gbc_piece_off_dy")
              # C = the table's y: y + dy + 16, on the screen when 9..159 (1..159 for a tall piece).
              asm.load_high(:a, args.call(2))
              asm.add_a([:hl])
              asm.load(:e, :a)
              asm.load_high(:a, args.call(2) + 1)
              asm.adc_a(0)
              asm.load(:d, :a)
              asm.inc(:hl)
              asm.load(:a, :e)
              asm.add_a(16)
              asm.load(:c, :a)
              asm.load(:a, :d)
              asm.adc_a(0)
              asm.jump_relative(:nz, "rt_gbc_piece_off")
              asm.load(:a, :c)
              asm.cp_a(tall_pieces ? 1 : 9)
              asm.jump_relative(:c, "rt_gbc_piece_off")
              asm.cp_a(160)
              asm.jump_relative(:nc, "rt_gbc_piece_off")
              asm.load(:a, [memory[NEXT_SPRITE]])
              asm.cp_a(Console::GBCHardware::OAM_SIZE)
              asm.jump_relative(:nc, "rt_gbc_piece_off") # the table is full
              asm.load(:d, :h)
              asm.load(:e, :l) # DE = the piece's tile and bank
              asm.load(:l, :a)
              asm.add_a(4)
              asm.load([memory[NEXT_SPRITE]], :a)
              asm.load(:h, Memory::SHADOW_OAM >> 8)
              asm.load([:hl], :c)
              asm.inc(:l)
              asm.load([:hl], :b)
              asm.inc(:l)
              asm.load(:a, [:de])
              asm.load([:hli], :a)
              asm.inc(:de)
              asm.load(:a, [:de]) # the attributes: the piece's bank and mirroring, then the sprite's
              asm.inc(:de)
              asm.load(:b, :a)
              emit_lend_on_first_piece(asm, memory, args.call(3)) if lends
              asm.load_high(:a, args.call(3))
              asm.or_a(:b)
              asm.load([:hl], :a)
              asm.load(:h, :d)
              asm.load(:l, :e)
              asm.ret
              asm.label("rt_gbc_piece_off_dy") # HL at the piece's dy
              asm.inc(:hl)
              asm.label("rt_gbc_piece_off") # HL at its tile
              asm.inc(:hl)
              asm.inc(:hl)
              asm.ret
            end

            # One cell of the background changed (Reference#exec_set_tile): rt_background_cell(col,
            # row, size, cell) — +size+ the map's columns and, in its second byte, its rows; +cell+
            # the tile and, in its second byte, the cell's colours — changes the cell in the
            # console's grid, its tile in the first bank of video memory and its colours in the
            # second, and a cell off the map changes nothing.
            #
            # In the blank after the pass, with the rest of the pass's picture: the cell waits in
            # CELLS, so the frame being drawn still shows the pass before, as the interpreter shows
            # it. A pass that fills CELLS goes on in the far list (FAR_CELLS), which the blanks write
            # after CELLS, so the cells stay in the order the game changed them and the last change
            # of a cell is the one that stands, with nothing to search. Only a pass that fills both,
            # more cells than a whole grid has, has them written where it asks (rt_cells_write_now).
            #
            # On the frame being drawn, for a cell the game asks to see there (CELL_SHOWN_NOW): it is
            # written where the game asks, so the rows the display has not reached show it. Where CELLS
            # holds cells already it goes into CELLS as well, so a change of the same cell waiting there
            # cannot put the older tile back in the blank. Where CELLS is empty nothing waits to do that,
            # and the cell is left out: a pass of cells all written there costs one write a cell, which
            # is what lets a window's rows be laid a few at a time. While a grid put up in the pass is
            # waiting to be copied (GRID_PUT_UP_PENDING) the cell is noted instead of written, since the
            # blank would copy the grid over it.
            #
            # A grid with a cell changed is no longer the one declared, so the next put up of it puts
            # it up again (GRID_UP), as declared.
            def emit_background_cell(asm, memory, label: "rt_background_cell", grid: Console::GBCHardware::TILE_MAP0,
                                     up: memory[GRID_UP], shadow: false)
              h = Console::GBCHardware
              arg = ->(i) { Calls.arg(memory, i, 4) }
              asm.label(label)
              asm.load_hl_sp(2)
              asm.load(:b, 16)
              asm.call("rt_take_args")
              # Where the game comes in having written the numbers where they are read
              # (Lowering::Picture#emit_cell_numbers): the column and the row whole, the map's size
              # and the cell their two low bytes, which are all of them that are read.
              asm.label("#{label}_taken")
              [0, 1].each do |i| # the column and the row: from nought, and short of the map's size
                asm.load_high(:a, arg.call(i) + 1)
                asm.load(:b, :a)
                asm.load_high(:a, arg.call(i) + 2)
                asm.or_a(:b)
                asm.load(:b, :a)
                asm.load_high(:a, arg.call(i) + 3)
                asm.or_a(:b)
                asm.ret(:nz)
                asm.load_high(:a, arg.call(2) + i)
                asm.load(:c, :a)
                asm.load_high(:a, arg.call(i))
                asm.cp_a(:c)
                asm.ret(:nc)
              end
              asm.load_high(:a, arg.call(1)) # HL = the cell's place in the grid: 32 cells a row
              asm.load(:l, :a)
              asm.load(:h, 0)
              5.times { asm.add_hl(:hl) }
              asm.load_high(:a, arg.call(0))
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.add_hl(:de)
              asm.load(:de, grid)
              asm.add_hl(:de)
              asm.load_high(:a, arg.call(3)) # BC = the cell
              asm.load(:c, :a)
              asm.load_high(:a, arg.call(3) + 1)
              asm.load(:b, :a)
              # Where the game comes in having worked the cell's place out itself, for a row and a
              # cell written in the program and a column known to be on the map
              # (Lowering::Picture#emit_cell_at_known_row, #emit_cell_at_known_place): HL the place,
              # BC the cell, which stays in BC to the end, so a status bar's text, a cell a letter,
              # is never written into quick memory and read back.
              asm.label("#{label}_at_hl")
              emit_shadow_store(asm) if shadow
              asm.load(:a, 0xFF)
              asm.load([up], :a)
              if memory.reserved?(CELL_SHOWN_NOW)
                asm.load(:a, [memory[CELL_SHOWN_NOW]])
                asm.dec(:a)
                asm.jump(:z, "#{label}_shown")
              end
              # Into the cells for the blank: HL where it goes, then the cell; past the first list's
              # room, into the far list (rt_cells_push_far).
              asm.label("#{label}_queued")
              asm.load(:a, [memory[CELLS]])
              asm.cp_a(CELLS_KEPT)
              asm.jump(:nc, shadow ? "rt_shadow_mark" : "rt_cells_push_far")
              emit_cell_push_near(asm, memory)
              if memory.reserved?(CELL_SHOWN_NOW)
                # Written as soon as the display allows, whatever line it is on. A test of whether it
                # has passed the cell's lines already, to leave such a cell to the blank, costs more
                # than the wait it saves: the wait is for one line's drawing at most, and a game's
                # pass starts as the display starts, above most of its cells. With the display off,
                # or in the blank, STAT reads a mode that never waits. The wait leaves A nought.
                # One wait covers both bytes: the gap lasts 87 dots or more (Pan Docs, "STAT") and the
                # polling loop finds it within 16, which leaves room for two writes and two bank
                # switches, about 13 cycles at double speed.
                asm.label("#{label}_shown")
                asm.di
                asm.xor_a(:a)
                asm.load_high(h::VBK, :a)
                asm.label("#{label}_wait")
                asm.load_high(:a, h::STAT)
                asm.and_a(0x02)
                asm.jump_relative(:nz, "#{label}_wait")
                asm.load([:hl], :c) # the tile, in bank 0
                asm.inc(:a) # A is nought after the wait: bank 1 next
                asm.load_high(h::VBK, :a)
                asm.load([:hl], :b) # the colours
                asm.xor_a(:a)
                asm.load_high(h::VBK, :a) # A nought again: bank 0
                asm.ei
                # With nothing waiting in CELLS no older change of this cell is there to put its tile back in
                # the blank, and the cell is in video memory for good: it is not queued as well. (While a grid
                # put up is being copied the blank would copy it over the cell, so the counter's
                # GRID_PUT_UP_PENDING bit keeps a cell from being written here at all: it waits for the
                # blank, after the grid.) Jumped to, not called, so this returns to the game.
                asm.load(:a, [memory[CELLS]])
                asm.and_a(:a)
                asm.ret(:z)
                asm.jump("#{label}_queued")
              end
            end

            # Four of CELLS's cells at once, at the top of rt_picture_cells_next, while four are left and
            # the blank has two whole lines or more to go; otherwise on to the one-cell write below it.
            #
            # ### Why four, and why only above the last two lines
            # The blank is ten lines of 456 dots (Pan Docs, "LCD Status": mode 1), 2280 instruction
            # cycles at double speed, and video memory can be written all through it. A cell written
            # on its own reads the line (LY) first, so it never starts after the blank ends, and
            # switches the video memory bank (VBK) twice, to put its tile in bank 0 and its colours
            # in bank 1: 35 cycles. A line two or more above the last (LY 151 or less) leaves at
            # least the last two whole lines, 456 cycles, which four cells and an interrupt or two
            # fit in with room to spare, so four are written with one look at the line. From LY 152
            # only the last line is sure, 228 cycles, and a cell that lands in line 0, where the
            # display reads video memory, is lost. A recording's interrupts can take more than that
            # room, so in a game that plays one they are held off from the look to the writes' end
            # (#emit_blank_write_begins).
            #
            # And the bank is switched once a cell: the first of each pair starts in bank 1 with its
            # colours and ends in bank 0 with its tile, the second the other way round, so the four
            # start and end in bank 1, as the one-cell write leaves it. A cell changed twice in the
            # pass still ends with its last value: each cell is whole before the next. About 25 cycles
            # a cell.
            #
            # On the last two lines, or while the display draws or is off, cells go one at a time below.
            def emit_cells_in_fours(asm, memory)
              h = Console::GBCHardware
              asm.load(:a, :b)
              asm.cp_a(4)
              asm.jump_relative(:c, "rt_picture_cells_one")
              emit_blank_write_begins(asm, memory)
              asm.load_high(:a, h::LY)
              asm.sub_a(h::SCREEN_HEIGHT)
              asm.cp_a(h::LINES - h::SCREEN_HEIGHT - 2) # 144 to 151: the last two lines still to come
              asm.jump_relative(:nc, "rt_picture_cells_one")
              2.times do
                emit_cell_colors_first(asm)
                emit_cell_tile_first(asm)
              end
              asm.load(:a, :b)
              asm.sub_a(4)
              asm.load(:b, :a)
              emit_blank_write_ends(asm, memory)
              asm.jump_relative(:nz, "rt_picture_cells_next")
              asm.jump_relative("rt_picture_cells_done")
              asm.label("rt_picture_cells_one")
            end

            # Interrupts held off from the look at the line to the last write it allows for, in a
            # game that plays a recording: its samples come by interrupt, and one taken in between,
            # with what else waits, makes the writes late, past the blank, where they are lost.
            def emit_blank_write_begins(asm, memory)
              asm.di if Clips.any?(memory)
            end

            def emit_blank_write_ends(asm, memory)
              asm.ei if Clips.any?(memory)
            end

            # The cell at HL written from the colours' bank (VBK 1): its colours, then its tile in bank 0.
            # HL on to the next cell.
            def emit_cell_colors_first(asm)
              emit_cell_place(asm)
              asm.inc(:hl)
              asm.load(:a, [:hld]) # its colours, HL back to its tile
              asm.load([:de], :a)
              asm.xor_a(:a)
              asm.load_high(Console::GBCHardware::VBK, :a)
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              asm.inc(:hl)
            end

            # The cell at HL written from the tiles' bank (VBK 0): its tile, then its colours in bank 1.
            def emit_cell_tile_first(asm)
              emit_cell_place(asm)
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              asm.load(:a, 1)
              asm.load_high(Console::GBCHardware::VBK, :a)
              asm.load(:a, [:hli])
              asm.load([:de], :a)
            end

            # DE = the place in the grid of the cell at HL, HL on to its tile.
            def emit_cell_place(asm)
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
            end

            # The table of the background up into BENDS, +rows_a_turn+ rows on each turn of the loop
            # +label+ names. A, B, D, E, H and L are spent.
            def emit_bend_rows_copy(asm, memory, label, rows_a_turn:)
              asm.load(:a, [memory[BENDS_FROM]])
              asm.load(:l, :a)
              asm.load(:a, [memory[BENDS_FROM] + 1])
              asm.load(:h, :a)
              asm.load(:de, memory[BENDS])
              asm.load(:b, Console::GBCHardware::SCREEN_HEIGHT / rows_a_turn)
              asm.label(label)
              rows_a_turn.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.dec(:b)
              asm.jump_relative(:nz, label)
            end

            # Late cells hold the upload past the blank, so rows of a bend that can differ are
            # copied for the line interrupt first: copied after the cells, the rows the display
            # has drawn by then show the pass before's. Other rows are left to the copy at the
            # upload's end. On into rt_picture_cells_late, B and HL as they were.
            def emit_bends_copy_before_late_cells(asm, memory)
              asm.label("rt_picture_cells_late_bent")
              asm.load(:a, [memory[BENDING]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_picture_cells_late")
              asm.load(:a, [memory[BENDS_MAY_DIFFER]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_picture_cells_late")
              asm.load(:a, BENDS_COPIED_EARLY)
              asm.load([memory[BENDS_MAY_DIFFER]], :a)
              asm.push(:bc)
              asm.push(:hl)
              emit_bend_rows_copy(asm, memory, "rt_picture_cells_bends_row", rows_a_turn: ROWS_A_COPY_TURN)
              asm.pop(:hl)
              asm.pop(:bc)
            end

            # rt_picture_cells_late: the B cells from HL on that the blank did not reach, while the display
            # draws. Each whose lines the display has not reached yet (rt_cell_ahead) goes in between
            # two of its lines, as rt_cells_write_rest writes one; at the first it has reached, that
            # cell and the rest are kept for the next blank (rt_picture_cells_kept), in order, so a cell
            # changed twice in the pass ends with its last value.
            def emit_cells_late(asm)
              h = Console::GBCHardware
              asm.label("rt_picture_cells_late")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hld])
              asm.load(:d, :a)
              asm.call("rt_cell_ahead") # interrupts off from its look at the line, C the row's line
              asm.jump_relative(:nc, "rt_picture_cells_kept")
              asm.label("rt_picture_cells_late_write")
              asm.inc(:hl)
              asm.inc(:hl)
              [0, 1].each do |bank| # nothing here spends C: it is the row's first line
                bank.zero? ? asm.xor_a(:a) : asm.load(:a, bank)
                asm.load_high(h::VBK, :a)
                asm.label("rt_picture_cells_late_wait_#{bank}")
                asm.load_high(:a, h::STAT)
                asm.and_a(0x02)
                asm.jump_relative(:nz, "rt_picture_cells_late_wait_#{bank}")
                asm.load(:a, [:hli])
                asm.load([:de], :a)
              end
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.ei
              asm.dec(:b)
              asm.ret(:z)
              emit_cell_in_same_row(asm)
              emit_cell_ahead(asm)
            end

            # A cell in the same row of the same map as the one just written shows on the same
            # lines, so only the line is asked again, and a row of cells costs the whole question
            # once. E and D are still that cell's place and C its row's first line, HL at the next
            # cell. Most of a late cell's time goes to the line's own interrupt and the sound's, so
            # every instruction saved here is worth more than two.
            def emit_cell_in_same_row(asm)
              h = Console::GBCHardware
              asm.inc(:hl)
              asm.load(:a, [:hld]) # the next cell's D, HL back at its E
              asm.cp_a(:d)
              asm.jump_relative(:nz, "rt_picture_cells_late")
              asm.load(:a, [:hl])
              asm.xor_a(:e)
              asm.and_a(0xE0) # a row is 32 cells
              asm.jump_relative(:nz, "rt_picture_cells_late")
              asm.load(:e, [:hl])
              asm.di
              asm.load_high(:a, h::LY)
              asm.add_a(2)
              asm.cp_a(:c)
              asm.jump_relative(:c, "rt_picture_cells_late_write")
              asm.jump("rt_picture_cells_kept")
            end

            # rt_cell_ahead(DE, a cell's place in a map): carry set when the display, drawing now, has not
            # reached any line the cell shows on, so it can be written and show this frame; clear when
            # it has. A cell is on screen where the background shows its map, from the background's
            # scroll down (SCY), the top rows' cells cut off above the first line counting as reached;
            # and where the window shows its map, from the window's top (WY). A cell of a map neither
            # shows is never reached. Two lines ahead of the display, for the wait before its write.
            #
            # With carry set, interrupts are off, from before the line was read, and stay off for
            # the caller to write: a wake of the sound driver taken between the two can last past
            # the two lines, and the cell would go in after its first rows were drawn. C is then
            # the first line of the cell's row, or 255 where the display will not reach it. Keeps
            # B, DE and HL.
            def emit_cell_ahead(asm)
              h = Console::GBCHardware
              asm.label("rt_cell_ahead")
              asm.push(:hl)
              # C = the cell's row times eight: D's low two bits over E's top three.
              asm.load(:a, :e)
              asm.and_a(0xE0)
              asm.load(:c, :a)
              asm.load(:a, :d)
              asm.and_a(0x03)
              asm.or_a(:c)
              asm.rrca
              asm.rrca
              asm.load(:c, :a)
              # The background's map is the cell's when LCDC's bit for it matches D's, 0x9C00's.
              asm.load_high(:a, h::LCDC)
              asm.load(:h, :a)
              asm.rrca # LCDC_BG_MAP1 where D has its own
              asm.xor_a(:d)
              asm.and_a(0x04)
              asm.jump_relative(:nz, "rt_cell_ahead_window")
              asm.load_high(:a, h::SCY)
              asm.load(:l, :a)
              asm.load(:a, :c)
              asm.sub_a(:l)
              asm.cp_a(256 - 7) # the top rows, cut off above the first line
              asm.jump_relative(:c, "rt_cell_ahead_line")
              asm.pop(:hl) # reached: carry is clear
              asm.ret
              asm.label("rt_cell_ahead_window")
              asm.bit(5, :h) # the window on
              asm.jump_relative(:z, "rt_cell_ahead_yes")
              asm.load(:a, :h)
              asm.swap(:a) # LCDC_WINDOW_MAP1 where D has its own
              asm.xor_a(:d)
              asm.and_a(0x04)
              asm.jump_relative(:nz, "rt_cell_ahead_yes")
              asm.load_high(:a, h::WY)
              asm.add_a(:c)
              asm.jump_relative(:c, "rt_cell_ahead_yes") # past the last line
              asm.label("rt_cell_ahead_line") # A = the cell's first line
              asm.cp_a(h::SCREEN_HEIGHT)
              asm.jump_relative(:nc, "rt_cell_ahead_yes") # below the screen
              asm.label("rt_cell_ahead_ask") # A = the first line, or 255
              asm.load(:c, :a)
              asm.di
              asm.load_high(:a, h::LY)
              asm.add_a(2)
              asm.cp_a(:c) # carry when the display is more than two lines above the cell
              asm.pop(:hl)
              asm.ret
              asm.label("rt_cell_ahead_yes")
              asm.load(:a, 255)
              asm.jump_relative("rt_cell_ahead_ask")
            end

            # A grid put up while the display is on is copied in the blank before the cells (rt_upload): note
            # it in the byte cells shown now count in (GRID_PUT_UP_PENDING). Leaves A changed. Nothing where
            # no game shows a cell now.
            def emit_grid_put_up_noted(asm, memory)
              return unless memory.reserved?(CELL_SHOWN_NOW)

              asm.load(:a, [memory[CELL_SHOWN_NOW]])
              asm.or_a(GRID_PUT_UP_PENDING)
              asm.load([memory[CELL_SHOWN_NOW]], :a)
            end

            # The grid is all up and the cells noted since are about to be written: cells shown now go straight
            # in again. Leaves A changed, which rt_picture_cells loads anyway.
            def emit_grid_put_up_done(asm, memory)
              return unless memory.reserved?(CELL_SHOWN_NOW)

              asm.load(:a, [memory[CELL_SHOWN_NOW]])
              asm.and_a(~GRID_PUT_UP_PENDING & 0xFF)
              asm.load([memory[CELL_SHOWN_NOW]], :a)
            end

            # The cell at HL (a place in the console's grid), its tile in C and its colours in B,
            # stored in the shadow (SHADOW_BANK) as well as noted for the blank: the bank is put in
            # view for the two stores and the game's bank back. Keeps BC and HL; leaves A and DE
            # changed.
            def emit_shadow_store(asm)
              h = Console::GBCHardware
              asm.push(:hl)
              asm.load(:a, SHADOW_BANK)
              asm.load_high(h::SVBK, :a)
              asm.load(:de, SHADOW_OFFSET)
              asm.add_hl(:de)
              asm.load([:hl], :c)
              asm.load(:de, SHADOW_COLORS_FROM)
              asm.add_hl(:de)
              asm.load([:hl], :b)
              asm.load(:a, 1)
              asm.load_high(h::SVBK, :a)
              asm.pop(:hl)
            end

            # rt_shadow_fill, rt_bar_shadow_fill: the grid just put up, copied into its shadow, as
            # many rows as the put-up reaches (the job's first byte): each row's 32 tiles, then its
            # 32 cells' colours (a grid in the cartridge is its tiles, 1024 bytes, then its
            # colours). The shadow is in work memory, which the console's own copy cannot write, so
            # the processor copies it. The put-up job (MAP_JOB, BAR_JOB) is read as the blank's copy
            # reads it. Returns to the game's bank.
            def emit_shadow_fill(asm, memory, job, label, at)
              h = Console::GBCHardware
              asm.label(label)
              asm.load(:a, [job])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:c, :a) # the rows
              asm.load(:a, [job + 5])
              asm.select_rom_bank
              asm.load(:a, [job + 1])
              asm.load(:l, :a)
              asm.load(:a, [job + 2])
              asm.load(:h, :a)
              asm.load(:a, SHADOW_BANK)
              asm.load_high(h::SVBK, :a)
              asm.push(:hl)
              asm.load(:de, at)
              asm.load(:b, :c)
              asm.call("rt_shadow_rows")
              asm.pop(:hl)
              asm.load(:de, 1024)
              asm.add_hl(:de)
              asm.load(:de, at + SHADOW_COLORS_FROM)
              asm.load(:b, :c)
              asm.call("rt_shadow_rows")
              asm.load(:a, 1)
              asm.load_high(h::SVBK, :a)
              asm.jump("rt_bank_back")
            end

            # The half rows of the shadow changed (SHADOW_DIRTY), marked as the pass changes cells
            # and
            # copied in the blank. A half row is 16 cells, the console's copy's block, and a map's
            # 32 rows
            # are 64 of them: both maps' half rows are numbered from the background's first, so
            # half row N
            # is at 16 × N from the shadow's start (tiles, and colours SHADOW_COLORS_FROM on) and
            # from the
            # first map's start in video memory.
            #
            # ### rt_shadow_mark
            # A cell past the first list of cells (CELLS), where HL is its place in the console's
            # grid:
            # its half row's bit is set, and the any-byte. Half row N is bit N mod 8 of byte N / 8,
            # with N
            # = (high byte mod 8) × 16 + low byte / 16, which the table of masks turns into the bit.
            # Straight-line, 45 instruction cycles (Pan Docs, "CPU Instruction Set"). It is jumped
            # to, and
            # returns to the game.
            #
            # ### rt_shadow_rows_copy
            # Called by rt_upload after the cells the first list holds (rt_picture_cells), when any
            # half
            # row is marked, and nothing if some of the first list's are still waiting for a blank:
            # the
            # cells go in the order they were changed, and the rows are the last changes.
            # Each marked half row in the blank, lowest first, by the console's own copy (rt_gdma):
            # the
            # tiles from the shadow to video memory's first bank, then the colours to its second. A
            # copy
            # starts only while the blank has two lines or more to go (LY 144 to 151), so it ends
            # inside
            # the blank, when video memory is open (Pan Docs, "VRAM DMA transfers"); a half row not
            # copied by then stays marked for the next blank. With the display off every one is
            # copied.
            # The bits are cleared as the rows are copied, and the any-byte once none are left.
            def emit_shadow_dirty(asm, memory)
              h = Console::GBCHardware
              dirty = memory[SHADOW_DIRTY]
              any = dirty + SHADOW_DIRTY_ANY
              asm.label("rt_shadow_mark")
              asm.load(:a, :l)
              asm.swap(:a)
              asm.and_a(7)
              asm.load(:e, :a) # the bit's number
              asm.load(:a, :h)
              asm.and_a(7)
              asm.add_a(:a)
              asm.load(:d, :a)
              asm.load(:a, :l)
              asm.rlca
              asm.and_a(1)
              asm.or_a(:d) # the byte's number
              asm.add_a(dirty & 0xFF)
              asm.load(:c, :a)
              asm.load(:hl, "rt_shadow_masks")
              asm.load(:d, 0)
              asm.add_hl(:de)
              asm.load(:a, [:hl])
              asm.load(:l, :c)
              asm.load(:h, dirty >> 8)
              asm.or_a([:hl])
              asm.load([:hl], :a)
              asm.load(:a, 1)
              asm.load([any], :a)
              asm.ret
              asm.label("rt_shadow_masks")
              asm.data_bytes(1, 2, 4, 8, 16, 32, 64, 128)

              asm.label("rt_shadow_rows_copy")
              asm.load(:a, [memory[CELLS]])
              asm.and_a(:a)
              asm.ret(:nz)
              asm.load_high(:a, h::LCDC)
              asm.bit(7, :a)
              asm.jump_relative(:z, "rt_shadow_rows_scan") # display off: video memory is open
              asm.load_high(:a, h::STAT)
              asm.and_a(STAT_MODE)
              asm.cp_a(STAT_MODE_BLANK)
              asm.ret(:nz) # the display is drawing: the rows wait
              asm.label("rt_shadow_rows_scan")
              asm.load(:hl, dirty)
              asm.load(:c, 0) # the number of the first half row of this byte
              asm.label("rt_shadow_rows_byte")
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_shadow_rows_byte_done")
              asm.load(:d, 1) # the bit being looked at
              asm.load(:e, :c) # its half row
              asm.label("rt_shadow_rows_bit")
              asm.load(:a, [:hl])
              asm.and_a(:d)
              asm.jump_relative(:z, "rt_shadow_rows_next")
              emit_blank_write_begins(asm, memory)
              asm.load_high(:a, h::LCDC)
              asm.bit(7, :a)
              asm.jump_relative(:z, "rt_shadow_rows_go")
              asm.load_high(:a, h::LY)
              asm.cp_a(h::SCREEN_HEIGHT)
              # The blank's last line, read as nought, or the display drawing; then too near the
              # blank's end to start one.
              Clips.any?(memory) ? asm.jump_relative(:c, "rt_shadow_rows_wait") : asm.ret(:c)
              asm.cp_a(LAST_COPY_LINE)
              Clips.any?(memory) ? asm.jump_relative(:nc, "rt_shadow_rows_wait") : asm.ret(:nc)
              asm.label("rt_shadow_rows_go")
              asm.push(:hl)
              asm.push(:bc)
              asm.push(:de)
              asm.call("rt_shadow_half_row")
              asm.pop(:de)
              asm.pop(:bc)
              asm.pop(:hl)
              emit_blank_write_ends(asm, memory)
              asm.load(:a, [:hl])
              asm.xor_a(:d)
              asm.load([:hl], :a)
              asm.label("rt_shadow_rows_next")
              asm.inc(:e)
              asm.sla(:d)
              asm.jump_relative(:nz, "rt_shadow_rows_bit")
              asm.label("rt_shadow_rows_byte_done")
              asm.load(:a, :c)
              asm.add_a(8)
              asm.load(:c, :a)
              asm.inc(:hl)
              asm.cp_a(SHADOW_DIRTY_BYTES * 8)
              asm.jump_relative(:nz, "rt_shadow_rows_byte")
              asm.xor_a(:a)
              asm.load([:hl], :a) # HL is the any-byte: none are left
              asm.ret
              if Clips.any?(memory)
                asm.label("rt_shadow_rows_wait") # the rows wait, with interrupts let on again
                asm.ei
                asm.ret
              end

              # Half row E: its tiles, then its colours.
              asm.label("rt_shadow_half_row")
              asm.load(:l, :e)
              asm.load(:h, 0)
              4.times { asm.add_hl(:hl) } # × 16
              asm.load(:b, :h)
              asm.load(:c, :l)
              asm.load(:hl, h::TILE_MAP0)
              asm.add_hl(:bc)
              asm.load(:d, :h)
              asm.load(:e, :l) # DE = where it goes
              asm.load(:hl, SHADOW_AT)
              asm.add_hl(:bc)
              asm.load(:c, 0) # one block
              asm.load(:a, SHADOW_BANK)
              asm.load_high(h::SVBK, :a)
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.call("rt_gdma")
              asm.load(:a, :h)
              asm.add_a(SHADOW_COLORS_FROM >> 8)
              asm.load(:h, :a)
              asm.load(:a, 1)
              asm.load_high(h::VBK, :a)
              asm.call("rt_gdma")
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.inc(:a)
              asm.load_high(h::SVBK, :a)
              asm.ret
            end

            # rt_shadow_rows(B rows, HL from, DE to): rows of 32 bytes copied. The place it goes is
            # a multiple of 32, so a row's low byte never carries into the high one before its last
            # byte: the first 31 step on by the low byte alone (5 cycles a byte, with the two
            # loads).
            def emit_shadow_rows(asm)
              asm.label("rt_shadow_rows")
              31.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:e)
              end
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              asm.inc(:de)
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_shadow_rows")
              asm.ret
            end

            # A cell into CELLS, which has room for it: A how many it holds, HL where the cell goes,
            # BC the cell. The last thing rt_background_cell does.
            def emit_cell_push_near(asm, memory)
              asm.inc(:a)
              asm.load([memory[CELLS]], :a)
              asm.dec(:a)
              asm.push(:hl)
              asm.load(:l, :a)
              asm.load(:h, 0)
              2.times { asm.add_hl(:hl) } # four bytes a cell
              asm.load(:de, memory[CELLS] + 1)
              asm.add_hl(:de)
              asm.pop(:de)
              asm.load(:a, :e)
              asm.load([:hli], :a)
              asm.load(:a, :d)
              asm.load([:hli], :a)
              asm.load(:a, :c)
              asm.load([:hli], :a)
              asm.load([:hl], :b)
              asm.ret
            end

            # The far list (FAR_CELLS). rt_cells_push_far: a cell into it, CELLS being full; HL where
            # the cell goes, BC the cell. Bank 1 is put back in view after, as the game left it: an
            # interrupt reads only the always-there half of work memory, so it can come while another
            # bank is in view (as it does while a painting is worked on, Runtime::Paint). Once the far
            # list is full too, both lists are written while the display draws (rt_cells_write_now)
            # and the cell starts CELLS again.
            def emit_cells_far(asm, memory)
              h = Console::GBCHardware
              far = memory[FAR_CELLS]
              asm.label("rt_cells_push_far") # A = CELLS's count
              asm.or_a(FAR_CELLS_IN_USE)
              asm.load([memory[CELLS]], :a)
              asm.load(:d, :h)
              asm.load(:e, :l) # DE = the cell's place
              asm.load(:hl, far)
              asm.load(:a, [:hli])
              asm.load(:h, [:hl])
              asm.load(:l, :a) # HL = where it goes
              asm.load(:a, :h)
              asm.cp_a(FAR_CELLS_END >> 8)
              asm.jump_relative(:z, "rt_cells_push_far_full")
              asm.load(:a, FAR_CELLS_BANK)
              asm.load_high(h::SVBK, :a)
              asm.load(:a, :e)
              asm.load([:hli], :a)
              asm.load(:a, :d)
              asm.load([:hli], :a)
              asm.load(:a, :c)
              asm.load([:hli], :a)
              asm.load(:a, :b)
              asm.load([:hli], :a)
              asm.load(:a, 1)
              asm.load_high(h::SVBK, :a)
              asm.load(:a, :l)
              asm.load([far], :a)
              asm.load(:a, :h)
              asm.load([far + 1], :a)
              asm.ret
              asm.label("rt_cells_push_far_full")
              asm.load(:h, :d)
              asm.load(:l, :e)
              # CELLS is full whenever the far list is in use while a pass runs (rt_upload_whole holds
              # the next pass until both are written), but its count is read rather than assumed.
              asm.load(:a, [memory[CELLS]])
              asm.and_a(~FAR_CELLS_IN_USE & 0xFF)
              asm.call("rt_cells_write_now")
              emit_cell_push_near(asm, memory)

              # rt_cells_far_span: HL = the far list's first cell the blanks have still to write, BC =
              # just past its last, with zero set when it holds none.
              asm.label("rt_cells_far_span")
              asm.load(:hl, far)
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:a, [:hli])
              asm.load(:b, :a)
              asm.load(:a, [:hli])
              asm.load(:h, [:hl])
              asm.load(:l, :a)
              asm.cp_a(:c)
              asm.ret(:nz)
              asm.load(:a, :h)
              asm.cp_a(:b)
              asm.ret

              # rt_cells_far_emptied: the far list empty, from its start; at power-on too.
              asm.label("rt_cells_far_emptied")
              asm.load(:hl, far)
              2.times do
                asm.load([:hl], FAR_CELLS_AT & 0xFF)
                asm.inc(:hl)
                asm.load([:hl], FAR_CELLS_AT >> 8)
                asm.inc(:hl)
              end
              asm.load(:a, [memory[CELLS]])
              asm.and_a(~FAR_CELLS_IN_USE & 0xFF)
              asm.load([memory[CELLS]], :a)
              asm.ret

              # rt_cells_far_kept(HL): the far list's cells from HL on are left for the next blank.
              asm.label("rt_cells_far_kept")
              asm.load(:a, :l)
              asm.load([far + FAR_CELLS_FIRST], :a)
              asm.load(:a, :h)
              asm.load([far + FAR_CELLS_FIRST + 1], :a)
              asm.load(:a, [memory[CELLS]])
              asm.or_a(FAR_CELLS_IN_USE)
              asm.load([memory[CELLS]], :a)
              asm.ret
              emit_cells_far_written(asm, memory)
            end

            # rt_cells_far_to_near: the far list's first cells moved to CELLS's end while it has room,
            # for a pass that took cells out of CELLS (rt_bar_show, its one caller), so the cells after
            # go after them; and the far list emptied once nothing is left in it.
            def emit_cells_far_to_near(asm, memory)
              h = Console::GBCHardware
              asm.label("rt_cells_far_to_near")
              asm.call("rt_cells_far_span")
              asm.jump(:z, "rt_cells_far_emptied")
              asm.load(:a, [memory[CELLS]]) # rt_bar_show left FAR_CELLS_IN_USE clear
              asm.cp_a(CELLS_KEPT)
              asm.jump(:nc, "rt_cells_far_kept") # full: the far list stays as it is
              asm.push(:hl)
              asm.load(:l, :a)
              asm.load(:h, 0)
              2.times { asm.add_hl(:hl) }
              asm.load(:de, memory[CELLS] + 1)
              asm.add_hl(:de)
              asm.load(:d, :h)
              asm.load(:e, :l) # DE = just past CELLS's last cell
              asm.pop(:hl)
              asm.load(:a, FAR_CELLS_BANK)
              asm.load_high(h::SVBK, :a)
              asm.label("rt_cells_far_to_near_cell")
              CELL_BYTES.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.load(:a, [memory[CELLS]]) # in the always-there half, whichever bank is in view
              asm.inc(:a)
              asm.load([memory[CELLS]], :a)
              asm.cp_a(CELLS_KEPT)
              asm.jump_relative(:nc, "rt_cells_far_to_near_full")
              asm.load(:a, :l)
              asm.cp_a(:c)
              asm.jump_relative(:nz, "rt_cells_far_to_near_cell")
              asm.load(:a, :h)
              asm.cp_a(:b)
              asm.jump_relative(:nz, "rt_cells_far_to_near_cell")
              asm.label("rt_cells_far_to_near_full")
              asm.load(:a, 1)
              asm.load_high(h::SVBK, :a)
              asm.load(:a, :l)
              asm.cp_a(:c)
              asm.jump(:nz, "rt_cells_far_kept")
              asm.load(:a, :h)
              asm.cp_a(:b)
              asm.jump(:nz, "rt_cells_far_kept")
              asm.jump("rt_cells_far_emptied")
            end

            # The far list written: in the blank, and while the display draws once it is full.
            def emit_cells_far_written(asm, memory)
              h = Console::GBCHardware
              # rt_picture_cells_far: the far list in the blank, after CELLS, as many as the blank
              # holds, or all of them with the display off. Unlike CELLS, a cell the blank does not
              # reach waits for the next blank: the far list is a big change, one the display would
              # reach long before it was written between its lines.
              asm.label("rt_picture_cells_far")
              asm.call("rt_cells_far_span")
              asm.ret(:z)
              asm.load(:a, FAR_CELLS_BANK)
              asm.load_high(h::SVBK, :a)
              asm.label("rt_picture_cells_far_next")
              emit_blank_write_begins(asm, memory)
              asm.load_high(:a, h::LY)
              asm.cp_a(h::SCREEN_HEIGHT)
              asm.jump_relative(:nc, "rt_picture_cells_far_in_blank")
              asm.load_high(:a, h::LCDC)
              asm.bit(7, :a)
              emit_blank_write_ends(asm, memory)
              asm.jump_relative(:nz, "rt_picture_cells_far_left")
              asm.label("rt_picture_cells_far_in_blank")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              2.times do |bank|
                asm.load(:a, bank)
                asm.load_high(h::VBK, :a)
                asm.load(:a, [:hli])
                asm.load([:de], :a)
              end
              emit_blank_write_ends(asm, memory)
              asm.load(:a, :l)
              asm.cp_a(:c)
              asm.jump_relative(:nz, "rt_picture_cells_far_next")
              asm.load(:a, :h)
              asm.cp_a(:b)
              asm.jump_relative(:nz, "rt_picture_cells_far_next")
              emit_far_bank_back(asm)
              asm.jump("rt_cells_far_emptied")
              asm.label("rt_picture_cells_far_left")
              emit_far_bank_back(asm)
              asm.jump("rt_cells_far_kept")

              # rt_cells_write_far_now: the far list written while the display draws, as
              # rt_cells_write_rest writes CELLS, and emptied.
              asm.label("rt_cells_write_far_now")
              asm.call("rt_cells_far_span")
              asm.ret(:z)
              asm.load(:a, FAR_CELLS_BANK)
              asm.load_high(h::SVBK, :a)
              asm.label("rt_cells_write_far_next")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              asm.di
              [0, 1].each do |bank|
                asm.load(:a, bank)
                asm.load_high(h::VBK, :a)
                asm.label("rt_cells_write_far_wait_#{bank}")
                asm.load_high(:a, h::STAT)
                asm.and_a(0x02)
                asm.jump_relative(:nz, "rt_cells_write_far_wait_#{bank}")
                asm.load(:a, [:hli])
                asm.load([:de], :a)
              end
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.ei
              asm.load(:a, :l)
              asm.cp_a(:c)
              asm.jump_relative(:nz, "rt_cells_write_far_next")
              asm.load(:a, :h)
              asm.cp_a(:b)
              asm.jump_relative(:nz, "rt_cells_write_far_next")
              asm.load(:a, 1)
              asm.load_high(h::SVBK, :a)
              asm.jump("rt_cells_far_emptied")
            end

            # Video memory's bank 0 and work memory's bank 1 in view again, as the far list's loops
            # found them.
            def emit_far_bank_back(asm)
              h = Console::GBCHardware
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.inc(:a)
              asm.load_high(h::SVBK, :a)
            end

            # Cells written while the display is drawing, to make room once both lists are full. Video
            # memory can be written between the lines the display reads but not while it reads one
            # (STAT's low two bits, 3 while it reads video memory), so each write waits for a moment
            # it is not reading, with the interrupt held off from the wait to the write and open
            # between cells. rt_cells_write_now(A, how many CELLS holds) writes CELLS and then the far
            # list, keeps HL and BC (the cell being changed), and comes back with A nought, CELLS's new
            # length. rt_cells_write_rest is its loop over CELLS: HL the next cell, B how many are left.
            def emit_cells_write_now(asm, memory)
              h = Console::GBCHardware
              asm.label("rt_cells_write_now")
              asm.push(:hl)
              asm.push(:bc)
              asm.load(:b, :a)
              asm.load(:hl, memory[CELLS] + 1)
              asm.and_a(:a) # none: rt_cells_write_rest would take B nought for 256
              asm.call(:nz, "rt_cells_write_rest")
              asm.call("rt_cells_write_far_now")
              asm.pop(:bc)
              asm.pop(:hl)
              asm.xor_a(:a)
              asm.ret
              asm.label("rt_cells_write_rest")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              asm.di
              [0, 1].each do |bank|
                asm.load(:a, bank)
                asm.load_high(h::VBK, :a)
                asm.load(:a, [:hli])
                asm.load(:c, :a)
                asm.label("rt_cells_write_now_wait_#{bank}")
                asm.load_high(:a, h::STAT)
                asm.and_a(0x02)
                asm.jump_relative(:nz, "rt_cells_write_now_wait_#{bank}")
                asm.load(:a, :c)
                asm.load([:de], :a)
              end
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.ei
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_cells_write_rest")
              asm.load([memory[CELLS]], :a)
              asm.ret
            end

            # The background. rt_background_put_up(grid) starts putting a grid up — its tiles
            # and then its cells' colours, 32 rows of 32 each, kept by GBC::Art — and the blanks
            # copy it in (rt_upload); rt_background_scroll(x, y) sets where the view sits.
            #
            # rt_background_put_up_unscrolled(grid) is the same with the view put back at the
            # top-left corner first, even when the grid is up already: the blank copies SCROLL into
            # the console's two scroll registers, so a background the game never scrolls is where it
            # was declared. A background's statement and a scene's arrival put up with it, and where
            # the game has one scrolled is written straight after
            # (IR::SceneHandover#writes_on_put_up); handing a background another of its maps keeps
            # the view where it is (rt_big_show likewise, beside rt_big_put_up).
            #
            # A grid put up copies the rows that can differ, not all 32. A screen's map is 18 rows,
            # and the rows of the grid past it are empty, so a grid's put up copies the rows its maps
            # reach and the rows the grid it replaces could have cells in (GRID_ROWS), and leaves the
            # rest, empty in both. The 1152 bytes of a screen's 18 rows fit in a blank beside the
            # sprite table, and what the blank has no time for goes in with the display off
            # (#emit_map_rows): so a screen comes up in the frame it takes over, as a console's own
            # games bring one in.
            # rt_background_put_up_kept(grid): rt_background_put_up_unscrolled for a background put up again
            # (Lowering::Picture#background_put_up), which keeps the cells the game changed while its grid is
            # the one the background holds (GRID_KEPT), as the interpreter keeps them (Reference#put_up_background).
            def emit_background_put_up_kept(asm, memory)
              asm.label("rt_background_put_up_kept")
              asm.xor_a(:a)
              asm.load([memory[SCROLL]], :a)
              asm.load([memory[SCROLL] + 1], :a)
              asm.load_hl_sp(2)
              asm.load(:a, [:hl])
              asm.load(:hl, memory[GRID_KEPT])
              asm.cp_a([:hl])
              asm.ret(:z)
              asm.jump("rt_background_put_up")
            end

            # The cells changed before a background's line runs, which are not on the screen yet.
            #
            # rt_cells_keep_taken(col, row, size, cell), its numbers written as
            # rt_background_cell_taken's are and HL the start of a place a map row follows row in,
            # two bytes a cell, writes the cell there. A cell off the map writes nothing.
            #
            # rt_cells_replay, HL such a place, B its rows and C its columns, puts each cell of it
            # marked as kept (bit 4 of its second byte, which the console ignores in a cell's
            # colours: Pan Docs, "BG Map Attributes") on the grid, as a cell changed now, and
            # unmarks it.
            #
            # rt_cells_forget, HL the place and BC its bytes, unmarks all of it.
            def emit_kept_cells(asm, memory)
              arg = ->(i) { Calls.arg(memory, i, 4) }
              asm.label("rt_cells_keep_taken")
              [0, 1].each do |i| # the column and the row: from nought, and short of the map's size
                asm.load_high(:a, arg.call(i) + 1)
                asm.load(:b, :a)
                asm.load_high(:a, arg.call(i) + 2)
                asm.or_a(:b)
                asm.load(:b, :a)
                asm.load_high(:a, arg.call(i) + 3)
                asm.or_a(:b)
                asm.ret(:nz)
                asm.load_high(:a, arg.call(2) + i)
                asm.load(:c, :a)
                asm.load_high(:a, arg.call(i))
                asm.cp_a(:c)
                asm.ret(:nc)
              end
              asm.load(:de, 0) # DE = the row's cells before it
              asm.load_high(:a, arg.call(1))
              asm.load(:b, :a)
              asm.load_high(:a, arg.call(2))
              asm.load(:c, :a)
              asm.label("rt_cells_keep_row")
              asm.load(:a, :b)
              asm.or_a(:a)
              asm.jump_relative(:z, "rt_cells_keep_column")
              asm.load(:a, :e)
              asm.add_a(:c)
              asm.load(:e, :a)
              asm.load(:a, :d)
              asm.adc_a(0)
              asm.load(:d, :a)
              asm.dec(:b)
              asm.jump_relative("rt_cells_keep_row")
              asm.label("rt_cells_keep_column")
              asm.load_high(:a, arg.call(0))
              asm.add_a(:e)
              asm.load(:e, :a)
              asm.load(:a, :d)
              asm.adc_a(0)
              asm.load(:d, :a)
              asm.add_hl(:de)
              asm.add_hl(:de) # two bytes a cell
              asm.load_high(:a, arg.call(3))
              asm.load([:hli], :a)
              asm.load_high(:a, arg.call(3) + 1)
              asm.load([:hl], :a)
              asm.ret
              emit_replay_kept_cells(asm)
              emit_forget_kept_cells(asm)
            end

            private def emit_replay_kept_cells(asm)
              asm.label("rt_cells_replay")
              asm.load(:de, Console::GBCHardware::TILE_MAP0)
              asm.label("rt_cells_replay_row")
              asm.push(:bc)
              asm.push(:de)
              asm.label("rt_cells_replay_cell")
              asm.inc(:hl) # the cell's second byte, which says it is kept
              asm.load(:a, [:hl])
              asm.and_a(0x10)
              asm.jump_relative(:z, "rt_cells_replay_next")
              asm.load(:a, [:hl])
              asm.and_a(0xEF)
              asm.load([:hl], :a) # not kept any more
              asm.push(:hl)
              asm.push(:de)
              asm.push(:bc)
              asm.load(:b, :a) # BC the cell
              asm.dec(:hl)
              asm.load(:c, [:hl])
              asm.load(:h, :d)
              asm.load(:l, :e)
              asm.call("rt_background_cell_at_hl")
              asm.pop(:bc)
              asm.pop(:de)
              asm.pop(:hl)
              asm.label("rt_cells_replay_next")
              asm.inc(:hl)
              asm.inc(:de)
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_cells_replay_cell")
              asm.pop(:de)
              asm.load(:a, :e) # the grid's row below, HL staying the place's
              asm.add_a(32)
              asm.load(:e, :a)
              asm.load(:a, :d)
              asm.adc_a(0)
              asm.load(:d, :a)
              asm.pop(:bc)
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_cells_replay_row")
              asm.ret
            end

            private def emit_forget_kept_cells(asm)
              asm.label("rt_cells_forget")
              asm.xor_a(:a)
              asm.load([:hli], :a)
              asm.dec(:bc)
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.jump_relative(:nz, "rt_cells_forget")
              asm.ret
            end

            def emit_background(asm, memory, bar: false, grids_in_bank: false, shadow: false, drops_cells: false)
              h = Console::GBCHardware
              emit_background_cell(asm, memory, shadow: shadow)
              emit_cells_write_now(asm, memory)
              emit_cells_far(asm, memory)
              emit_cells_far_to_near(asm, memory) if drops_cells
              emit_cells_drop(asm, memory, "rt_picture_cells_drop", drops: :background_cells) if drops_cells
              # ...and one of a status bar's, in the window's grid (#emit_bar).
              if bar
                emit_background_cell(asm, memory, label: "rt_bar_cell", grid: h::TILE_MAP1, up: memory[BAR] + BAR_UP,
                                                    shadow: shadow)
              end
              emit_background_put_up_kept(asm, memory) if memory.reserved?(GRID_KEPT)
              emit_kept_cells(asm, memory) if memory.reserved?(KEPT_BEFORE_LINE)
              asm.label("rt_background_put_up_unscrolled")
              asm.xor_a(:a)
              asm.load([memory[SCROLL]], :a)
              asm.load([memory[SCROLL] + 1], :a)
              asm.label("rt_background_put_up")
              asm.load_hl_sp(2)
              asm.load(:a, [:hl]) # the grid's number: nothing to do when it is the one up
              asm.load(:hl, memory[GRID_UP])
              asm.cp_a([:hl])
              asm.ret(:z)
              asm.label("rt_picture_put_up") # A = the grid's number
              asm.call("rt_picture_cells_drop") if drops_cells
              asm.load([memory[GRID_UP]], :a)
              asm.load([memory[GRID_KEPT]], :a) if memory.reserved?(GRID_KEPT)
              asm.load(:hl, memory[BigMaps::STATE] + BigMaps::ON) # a big map is not up any more
              asm.load([:hl], 0)
              asm.load(:e, :a) # its entry in the grids' table
              asm.load(:d, 0)
              asm.load(:hl, "art_grids")
              Art::GRID_ENTRY_BYTES.times { asm.add_hl(:de) }
              emit_grids_bank_in_view(asm, grids_in_bank)
              asm.load(:a, [:hli])
              asm.load([memory[MAP_JOB] + 1], :a)
              asm.load(:a, [:hli])
              asm.load([memory[MAP_JOB] + 2], :a)
              asm.load(:a, [:hli])
              asm.load([memory[MAP_JOB] + 5], :a)
              asm.load(:b, [:hl]) # the rows its maps reach
              asm.call("rt_bank_back") if grids_in_bank
              asm.xor_a(:a) # the first row of the console's grid
              asm.load([memory[MAP_JOB] + 3], :a)
              asm.load(:a, h::TILE_MAP0 >> 8)
              asm.load([memory[MAP_JOB] + 4], :a)
              # The rows that can hold cells now: the last grid's, once it was all in, or else
              # all its put up reached.
              asm.load(:a, [memory[MAP_JOB]])
              asm.and_a(:a)
              asm.load(:a, [memory[GRID_ROWS]])
              asm.jump_relative(:z, "rt_picture_rows_known")
              asm.load(:a, [memory[GRID_ROWS] + GRID_ROWS_REACHED])
              asm.label("rt_picture_rows_known")
              asm.cp_a(:b) # ...or this grid's, if more
              asm.jump_relative(:nc, "rt_picture_rows_most")
              asm.load(:a, :b)
              asm.label("rt_picture_rows_most")
              asm.load([memory[MAP_JOB]], :a)
              asm.load([memory[GRID_ROWS] + GRID_ROWS_REACHED], :a)
              asm.load(:a, :b)
              asm.load([memory[GRID_ROWS]], :a)
              asm.call("rt_shadow_fill") if shadow
              emit_grid_put_up_noted(asm, memory)
              asm.load_high(:a, h::LCDC) # with the screen off it goes in now
              asm.bit(7, :a)
              asm.ret(:nz)

              emit_map_rows(asm, memory, memory[MAP_JOB], "rt_picture_map_rows", memory[MAP_DISPLAY_OFF])

              # A change of the kind of screen takes everything down: the grid with nothing in it
              # (GBC::Art's first) goes up, at the scroll's start.
              asm.label("rt_picture_take_down")
              asm.xor_a(:a)
              asm.load(:hl, memory[SCROLL])
              asm.load([:hli], :a)
              asm.load([:hl], :a)
              asm.jump("rt_picture_put_up")

              asm.label("rt_background_scroll")
              asm.load_hl_sp(6) # y, then x, from the top of the stack: their low bytes
              asm.load(:a, [:hl])
              asm.load([memory[SCROLL]], :a)
              asm.load_hl_sp(2)
              asm.load(:a, [:hl])
              asm.load([memory[SCROLL] + 1], :a)
              # ...and, for a map bigger than the grid, the cell each is in (Runtime::BigMaps).
              big = memory[BigMaps::STATE]
              [[6, BigMaps::WANT, "rt_big_want_x"], [2, BigMaps::WANT + 2, "rt_big_want"]].each do |from, want, cell_of|
                asm.load_hl_sp(from)
                asm.load(:a, [:hli])
                asm.load(:e, :a)
                asm.load(:a, [:hl])
                asm.load(:d, :a)
                asm.call(cell_of)
                asm.load(:a, :e)
                asm.load([big + want], :a)
                asm.load(:a, :d)
                asm.load([big + want + 1], :a)
              end
              asm.jump("rt_big_prepare")
            end

            # A screen's own tiles (GBC::Art::Room), brought in as it comes up.
            #
            # rt_tiles_put_up(room) marks the room numbered +room+ is the one wanted, and does nothing
            # when it is in picture memory already. Its tiles are thousands of bytes — more than one
            # blank can copy while the display draws — so the blank after the pass that wanted it
            # holds the display off, copies them in at once, does the rest of its work (a grid put up
            # whole then, since the display is off) and switches the display back on (rt_upload, around
            # rt_upload_now). The picture is the screen's, whole, from the frame after: the one frame
            # the display is off shows nothing, which is the cut a game moving between two parts of a
            # big world makes anyway, rather than a picture half of old tiles and half of new.
            #
            # A game whose screens bring their own COLOURS in too (+colors+, Art#room_colors?) copies
            # the room's palettes (art_room_colors) into the colours drawn now as it asks, and the pass's
            # end walks those through the fade or tint in force into the copy the blank sends
            # (rt_background_colors, rt_tint_owed): so they reach the console in the same blank as the tiles, already faded as the rest.
            #
            # With +in_bank+ the tables of every room's tiles and colours are in one bank of the
            # cartridge rather than the part always in view (GBC#roomier_view): each
            # reading of them puts that bank in view, and the game's back after.
            def emit_rooms(asm, memory, colors: false, in_bank: false)
              h = Console::GBCHardware
              asm.label("rt_tiles_put_up")
              asm.load_hl_sp(2)
              asm.load(:a, [:hl]) # the room's number
              asm.load(:hl, memory[ROOMS])
              asm.cp_a([:hl])
              asm.ret(:z)
              asm.load([:hl], :a)
              asm.load([memory[ROOMS] + ROOM_PENDING], :a)
              if colors # its entry in the table, a word a room, one up
                asm.dec(:a)
                asm.add_a(:a)
                asm.load(:e, :a)
                asm.load(:d, 0)
                asm.load(:hl, "art_room_colors")
                asm.add_hl(:de)
                if in_bank
                  asm.load_bank_of(:a, "art_room_colors")
                  asm.select_rom_bank
                end
                asm.load(:a, [:hli])
                asm.load(:h, [:hl])
                asm.load(:l, :a)
                if in_bank
                  asm.call("rt_background_colors")
                  asm.jump("rt_bank_back")
                else
                  asm.jump("rt_background_colors")
                end
              else
                asm.ret
              end

              asm.label("rt_upload")
              asm.load(:a, [memory[ROOMS] + ROOM_PENDING])
              asm.and_a(:a)
              asm.call(:nz, "rt_tiles_bring_in")
              asm.call("rt_upload_now")
              asm.push(:af)
              asm.load(:a, [memory[ROOMS] + ROOM_DISPLAY_OFF])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_upload_display_on")
              asm.xor_a(:a)
              asm.load([memory[ROOMS] + ROOM_DISPLAY_OFF], :a)
              DriverTimer.emit_screen_on(asm, memory)
              asm.label("rt_upload_display_on")
              asm.pop(:af)
              asm.ret

              # A = the room wanted: the display off, in the blank, and every chunk of the room's list
              # copied in by the console's own copy.
              asm.label("rt_tiles_bring_in")
              asm.add_a(:a) # its entry in the rooms' table, a word, one up
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:hl, "art_rooms")
              asm.add_hl(:de)
              asm.dec(:hl)
              asm.dec(:hl)
              if in_bank
                asm.load_bank_of(:a, "art_rooms")
                asm.select_rom_bank
              end
              asm.load(:a, [:hli])
              asm.load(:h, [:hl])
              asm.load(:l, :a)
              asm.xor_a(:a)
              asm.load([memory[ROOMS] + ROOM_PENDING], :a)
              if colors # a room that brings colours alone in holds the display on: no chunk to copy
                asm.load(:a, [:hl])
                asm.and_a(:a)
                if in_bank
                  asm.jump(:z, "rt_bank_back")
                else
                  asm.ret(:z)
                end
              end
              asm.load_high(:a, h::LCDC)
              asm.bit(7, :a)
              asm.jump_relative(:z, "rt_tiles_chunk") # off already
              emit_display_off_in_blank(asm, memory)
              if in_bank && memory.restarts_screen_timer? # the list's bank, which the far call put away
                asm.load_bank_of(:a, "art_rooms")
                asm.select_rom_bank
              end
              asm.load(:a, 1)
              asm.load([memory[ROOMS] + ROOM_DISPLAY_OFF], :a)
              asm.label("rt_tiles_chunk")
              asm.load(:a, [:hli]) # how many tiles: nought after the last chunk
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_tiles_brought_in")
              asm.dec(:a)
              asm.load(:c, :a) # blocks of 16, less one
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a) # DE = where they are
              if in_bank
                # The chunk's own bank is last in its entry (GBC::Art#emit_room_tables), so the whole
                # entry is read from the rooms' bank before the tiles' bank is put in view, and the
                # rooms' put back for the next chunk.
                asm.load(:a, [:hli])
                asm.load_high(h::VBK, :a)
                asm.load(:a, [:hli])
                asm.load(:b, :a)
                asm.load(:a, [:hli]) # where they go: B low, A high
                asm.push(:af)
                asm.load(:a, [:hli])
                asm.select_rom_bank
                asm.pop(:af)
              else
                asm.load(:a, [:hli])
                asm.select_rom_bank
                asm.load(:a, [:hli])
                asm.load_high(h::VBK, :a)
                asm.load(:a, [:hli])
                asm.load(:b, :a)
                asm.load(:a, [:hli]) # where they go: B low, A high
              end
              asm.push(:hl)
              asm.load(:h, :d)
              asm.load(:l, :e)
              asm.load(:d, :a)
              asm.load(:e, :b)
              asm.call("rt_gdma")
              asm.pop(:hl)
              if in_bank
                asm.load_bank_of(:a, "art_rooms")
                asm.select_rom_bank
              end
              asm.jump_relative("rt_tiles_chunk")
              asm.label("rt_tiles_brought_in")
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.jump("rt_bank_back")
            end

            # The display off, for a screen that brings its tiles in: in the blank only, since off
            # while it draws it can harm the console (Pan Docs, "LCD Control"). A long wake of the
            # sound can take the blank's interrupt late, so that the blank is over by here: then
            # the next one is waited for, and the frame with it. Interrupts are held off from the
            # look to the switch, or a wake between them could outlast the blank. Lines 144 to 152
            # are looked for; the last reads nought, and counts as too late. A sound timer set
            # again as the display comes back is stopped first (DriverTimer.emit_screen_off).
            # A and the flags are spent.
            def emit_display_off_in_blank(asm, memory)
              h = Console::GBCHardware
              asm.label("rt_tiles_look")
              asm.di
              asm.load_high(:a, h::LY)
              asm.cp_a(h::SCREEN_HEIGHT)
              asm.jump_relative(:nc, "rt_tiles_off")
              asm.ei
              asm.call("rt_sleep_until_vblank")
              asm.jump_relative("rt_tiles_look")
              asm.label("rt_tiles_off")
              asm.load_high(:a, h::LCDC)
              asm.res(7, :a)
              DriverTimer.emit_screen_off(asm, memory, "rt_tiles_timer_stops") { asm.ei }
            end

            # The table of where each grid is (art_grids) put in view, where it is kept in a bank
            # (+in_bank+, GBC#roomier_view): the reader takes its entry's bytes and puts
            # the game's bank back (rt_bank_back), since it returns to the game's code, which is in a
            # bank of its own. Keeps HL.
            def emit_grids_bank_in_view(asm, in_bank)
              return unless in_bank

              asm.load_bank_of(:a, "art_grids")
              asm.select_rom_bank
            end

            # A grid being put up, as many rows a blank as it holds: +job+ is where it is kept — the
            # rows left, where the next comes from, where it goes and the bank it is in (MAP_JOB,
            # BAR_JOB). +label+ copies more rows, or all of them while the screen is off; +rows+ is
            # that copy alone.
            def emit_map_job(asm, job, label, rows)
              asm.label(label)
              asm.load(:a, [job])
              asm.and_a(:a)
              asm.ret(:z) # nothing being put up: carry clear from the AND
              asm.call(rows)
              asm.load(:a, [job])
              asm.and_a(:a)
              asm.ret(:z)
              asm.scf
              asm.ret
            end

            # The next rows of the grid being put up, from where +job+ has got to, each row's 32
            # tiles into bank 0 of the console's grid and its 32 cells' colours, 1024 bytes on, into
            # bank 1. While the screen is off, all of them at once. While it is on, all of them if
            # the lines of the blank left hold them (ROWS_A_LINE, LAST_COPY_LINE), whatever else the
            # blank did first: a row written once the display draws again would be lost.
            #
            # Rows the blank has no time for go in with the display off. Where they are more than
            # the lines left hold, the display is switched off at once, with more than a line of
            # the blank still to come, the rows copied, and the display left off until the
            # blank's copies are all done (MAP_DISPLAY_OFF, rt_picture_display_back_on): so the
            # screen is up in the frame it takes over, as a screen that brings its own tiles comes
            # up (#emit_rooms), and as the console's own games bring a screen in. The one frame the
            # display is off shows nothing, where waiting would have held the game and its picture
            # a frame. A screen's 18 rows fill the blank beside the sprite table alone, so this is
            # the screen whose colours change as it arrives (one fading in, or held white), and a
            # grid of more rows than a screen. Deciding before the copy, not after part of it,
            # keeps the switch off the blank's last line, whose LY reads nought, too near the
            # display starting again: the rows a line holds are a guess, and the copy can run
            # longer. Rows are copied only in the blank (STAT's mode), since the display is never
            # switched off while it draws: started while it draws — a pass that ended late — or
            # on the blank's last line, the rows wait for the next blank, and the frame with them.
            def emit_map_rows(asm, memory, job, label, display_off)
              h = Console::GBCHardware
              asm.label(label)
              asm.load(:a, [job])
              asm.and_a(:a)
              asm.ret(:z) # none left
              asm.load_high(:a, h::LCDC)
              asm.bit(7, :a)
              asm.load(:b, Art::GRID_CELLS)
              asm.jump_relative(:z, "#{label}_counted") # off: every row left
              # Interrupts off from the look to the switch: one taken between them, a long wake of
              # the sound, would put the switch on a line being drawn.
              asm.di
              asm.load_high(:a, h::STAT)
              asm.and_a(STAT_MODE)
              asm.cp_a(STAT_MODE_BLANK)
              asm.jump_relative(:nz, "#{label}_later") # the display is drawing
              asm.load_high(:a, h::LY)
              asm.cp_a(h::SCREEN_HEIGHT)
              asm.jump_relative(:c, "#{label}_later") # the blank's last line, read as nought: too late
              asm.cp_a(LAST_COPY_LINE)
              asm.jump_relative(:nc, "#{label}_display_off") # no line left for a go
              asm.load(:b, :a) # B = the lines left, times ROWS_A_LINE
              asm.load(:a, LAST_COPY_LINE)
              asm.sub_a(:b)
              asm.load(:b, :a)
              (ROWS_A_LINE - 1).times { asm.add_a(:b) }
              asm.load(:b, :a)
              asm.load(:a, [job])
              asm.cp_a(:b)
              asm.jump_relative(:c, "#{label}_fits") # every row left fits
              asm.jump_relative(:z, "#{label}_fits")
              asm.label("#{label}_display_off")
              asm.load_high(:a, h::LCDC)
              asm.res(7, :a)
              DriverTimer.emit_screen_off(asm, memory, "#{label}_timer_stops") { asm.ei }
              asm.load(:a, 1)
              asm.load([display_off], :a)
              asm.load(:b, Art::GRID_CELLS)
              asm.jump_relative("#{label}_counted")
              asm.label("#{label}_later")
              asm.reti # the rows wait for the next blank, interrupts on again
              asm.label("#{label}_fits")
              asm.ei
              asm.label("#{label}_counted")
              asm.load(:a, [job])
              asm.cp_a(:b)
              asm.jump_relative(:nc, "#{label}_some")
              asm.load(:b, :a) # fewer left than that: the rest
              asm.label("#{label}_some")
              asm.sub_a(:b)
              asm.load([job], :a)
              asm.load(:a, [job + 5])
              asm.select_rom_bank
              asm.load(:a, :b) # rows × 32 bytes = rows × 2 blocks of 16
              asm.add_a(:a)
              asm.dec(:a)
              asm.load(:c, :a)
              asm.push(:bc)
              asm.load(:a, [job + 1]) # HL = where these rows come from
              asm.load(:l, :a)
              asm.load(:a, [job + 2])
              asm.load(:h, :a)
              asm.load(:a, [job + 3]) # DE = where they go
              asm.load(:e, :a)
              asm.load(:a, [job + 4])
              asm.load(:d, :a)
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.call("rt_gdma") # the tiles (rt_gdma keeps HL, DE and BC)
              asm.push(:hl)
              asm.push(:bc)
              asm.load(:bc, 1024)
              asm.add_hl(:bc)
              asm.pop(:bc)
              asm.load(:a, 1)
              asm.load_high(h::VBK, :a)
              asm.call("rt_gdma") # the cells' colours
              asm.xor_a(:a)
              asm.load_high(h::VBK, :a)
              asm.pop(:hl)
              asm.pop(:bc) # B = the rows copied: BC = the bytes they were, 32 a row
              asm.load(:c, :b)
              asm.load(:b, 0)
              5.times do
                asm.sla(:c)
                asm.rl(:b)
              end
              asm.add_hl(:bc) # the next row comes from just past these
              asm.load(:a, :l)
              asm.load([job + 1], :a)
              asm.load(:a, :h)
              asm.load([job + 2], :a)
              asm.load(:h, :d)
              asm.load(:l, :e)
              asm.add_hl(:bc) # ...and goes just past these
              asm.load(:a, :l)
              asm.load([job + 3], :a)
              asm.load(:a, :h)
              asm.load([job + 4], :a)
              asm.jump("rt_bank_back")
            end

            # The status bar (Reference#paint_status_bar): the console's window, which the display
            # draws from its top row, WY, to the bottom of the screen, over the background and under
            # the sprites, reading its cells from the second grid. The bar's grid goes there; the
            # window is switched on in the display's switches the blank writes (LCDC_WANTED), and WY
            # is written from BAR in the blank (rt_upload).
            #
            # rt_bar_put_up(grid, top): the bar's grid into the window's — +rows+ of it, the most any
            # bar of the game fills, so a shorter bar after a taller one leaves none of it behind —
            # unless it is the one there already, with the window on and its top at +top+, the row
            # the bar was declared at, until it is placed (Reference#bar_top_shown).
            # rt_place_bar(top): its top at +top+, kept between 0 and the bottom of the screen.
            # rt_bar_take_down: the window off, for a screen with no bar; and its grid forgotten too
            # when the kind of screen changes, since a painted screen keeps its own grid there.
            def emit_bar(asm, memory, rows, grids_in_bank: false, shadow: false, drops_cells: false)
              h = Console::GBCHardware
              top = Calls.arg(memory, 0, 1)
              kept = memory.reserved?(BAR_KEPT)
              # rt_bar_put_up_kept(grid, top): rt_bar_put_up for a bar put up again, which keeps the cells
              # the game changed while its grid is the one the window holds (BAR_KEPT).
              if kept
                asm.label("rt_bar_put_up_kept")
                asm.load_hl_sp(2)
                asm.load(:a, [:hl])
                asm.load([memory[BAR]], :a)
                asm.load_hl_sp(6)
                asm.load(:a, [:hl])
                asm.load(:hl, memory[BAR_KEPT])
                asm.cp_a([:hl])
                asm.jump(:z, "rt_bar_on")
                asm.jump("rt_bar_grid_in_a")
              end
              asm.label("rt_bar_put_up")
              asm.load_hl_sp(2)
              asm.load(:a, [:hl]) # the top, a row of the screen already
              asm.load([memory[BAR]], :a)
              asm.load_hl_sp(6)
              asm.load(:a, [:hl]) # the grid's number
              asm.label("rt_bar_grid_in_a")
              asm.load(:hl, memory[BAR] + BAR_UP)
              asm.cp_a([:hl])
              asm.jump_relative(:z, "rt_bar_on")
              # The cells still to write on the grid replaced are not the new one's.
              asm.call("rt_bar_cells_drop") if drops_cells
              asm.load([:hl], :a)
              asm.load([memory[BAR_KEPT]], :a) if kept
              asm.load(:e, :a) # its entry in the grids' table
              asm.load(:d, 0)
              asm.load(:hl, "art_grids")
              Art::GRID_ENTRY_BYTES.times { asm.add_hl(:de) }
              emit_grids_bank_in_view(asm, grids_in_bank)
              asm.load(:a, [:hli])
              asm.load([memory[BAR_JOB] + 1], :a)
              asm.load(:a, [:hli])
              asm.load([memory[BAR_JOB] + 2], :a)
              asm.load(:a, [:hl])
              asm.load([memory[BAR_JOB] + 5], :a)
              asm.call("rt_bank_back") if grids_in_bank
              asm.xor_a(:a)
              asm.load([memory[BAR_JOB] + 3], :a)
              asm.load(:a, h::TILE_MAP1 >> 8)
              asm.load([memory[BAR_JOB] + 4], :a)
              asm.load(:a, rows)
              asm.load([memory[BAR_JOB]], :a)
              asm.call("rt_bar_shadow_fill") if shadow
              emit_grid_put_up_noted(asm, memory)
              asm.load_high(:a, h::LCDC) # with the screen off it goes in now
              asm.bit(7, :a)
              asm.call(:z, "rt_bar_map_rows")
              asm.label("rt_bar_on")
              asm.load(:a, [memory[LCDC_WANTED]])
              asm.or_a(h::LCDC_WINDOW_ON | h::LCDC_WINDOW_MAP1)
              asm.load([memory[LCDC_WANTED]], :a)
              asm.ret

              asm.label("rt_place_bar")
              asm.load_hl_sp(2)
              asm.load(:b, 4)
              asm.call("rt_take_args")
              asm.load_high(:a, top + 3)
              asm.bit(7, :a)
              asm.jump_relative(:nz, "rt_place_bar_top") # above the top: the top
              asm.load(:b, :a)
              asm.load_high(:a, top + 2)
              asm.or_a(:b)
              asm.load(:b, :a)
              asm.load_high(:a, top + 1)
              asm.or_a(:b)
              asm.load(:a, h::SCREEN_HEIGHT)
              asm.jump_relative(:nz, "rt_place_bar_at") # far past the bottom: the bottom
              asm.load_high(:a, top)
              asm.cp_a(h::SCREEN_HEIGHT)
              asm.jump_relative(:c, "rt_place_bar_at")
              asm.load(:a, h::SCREEN_HEIGHT)
              asm.jump_relative("rt_place_bar_at")
              asm.label("rt_place_bar_top")
              asm.xor_a(:a)
              asm.label("rt_place_bar_at")
              asm.load([memory[BAR]], :a)
              asm.ret

              asm.label("rt_bar_take_down")
              asm.load(:a, 0xFF)
              asm.load([memory[BAR] + BAR_UP], :a)
              asm.load([memory[BAR_KEPT]], :a) if memory.reserved?(BAR_KEPT)
              asm.label("rt_bar_off")
              asm.load(:a, [memory[LCDC_WANTED]])
              asm.and_a(~h::LCDC_WINDOW_ON & 0xFF)
              asm.load([memory[LCDC_WANTED]], :a)
              asm.ret

              emit_map_job(asm, memory[BAR_JOB], "rt_bar_map_job", "rt_bar_map_rows")
              emit_map_rows(asm, memory, memory[BAR_JOB], "rt_bar_map_rows", memory[MAP_DISPLAY_OFF])
            end

            # A bar that covers sprites (StatusBar#covers_sprites=). The Color's window has no say over
            # the sprites: they are drawn over it, or under the background's own tiles, and that is
            # all. But the display reads its switches as it goes, so the switch for the whole sprite
            # layer can be turned off partway down a frame, which is what the console's own games
            # do for a menu. Everything from that line down has no sprites, and a sprite across the
            # line shows its part above.
            #
            # The line before the bar's top raises the display's interrupt, and it waits for the
            # end of that line so the switch goes over between the two. A screen with bent rows
            # has that interrupt on every line already, and asks there instead.
            #
            # rt_bar_covers_first_row, in the blank after the switches are written, sets that up
            # for the frame about to be drawn. rt_bar_sprites_back, in the frame's interrupt, turns
            # the sprites on again, for a pass running late, whose blank writes no switches.
            def emit_bar_covers(asm, memory)
              h = Console::GBCHardware
              covers = memory[BAR_COVERS]
              return emit_bar_covers_beside_wakes(asm, memory) if LineWakes.any?(memory)

              asm.label("rt_bar_covers_first_row")
              asm.load(:a, [covers])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_bar_covers_none")
              asm.load(:a, [memory[LCDC_WANTED]])
              asm.and_a(h::LCDC_WINDOW_ON)
              asm.jump_relative(:z, "rt_bar_covers_none")
              asm.load(:a, [memory[BAR]])
              asm.and_a(:a)
              asm.call(:z, "rt_bar_hide_sprites") # a bar at the top covers the whole frame
              asm.load(:a, [memory[BAR]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_bar_covers_none")
              asm.load(:b, :a)
              asm.load(:a, [memory[BENDING]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_bar_covers_bent")
              asm.load(:a, :b)
              asm.dec(:a)
              asm.load_high(h::LYC, :a)
              asm.load_high(:a, h::STAT)
              asm.and_a(~STAT_HBLANK & 0xFF)
              asm.or_a(STAT_LINE_MATCH)
              asm.load_high(h::STAT, :a)
              asm.load_high(:a, h::IF)
              asm.and_a(~h::INT_STAT & 0xFF)
              asm.load_high(h::IF, :a)
              asm.load_high(:a, h::IE)
              asm.or_a(h::INT_STAT)
              asm.load_high(h::IE, :a)
              asm.ret
              asm.label("rt_bar_covers_none")
              asm.load(:a, [memory[BENDING]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_bar_covers_bent")
              asm.load_high(:a, h::STAT)
              asm.and_a(~STAT_LINE_MATCH & 0xFF)
              asm.load_high(h::STAT, :a)
              asm.ret
              asm.label("rt_bar_covers_bent")
              asm.load_high(:a, h::STAT)
              asm.and_a(~STAT_LINE_MATCH & 0xFF)
              asm.or_a(STAT_HBLANK)
              asm.load_high(h::STAT, :a)
              asm.ret
              emit_bar_sprites_switches(asm, memory)
            end

            # The same where the sound program wakes on the display's interrupt too: the line the
            # bar wants is kept for Runtime::LineWakes, which sets LYC to it or to the next wake's.
            def emit_bar_covers_beside_wakes(asm, memory)
              h = Console::GBCHardware
              covers = memory[BAR_COVERS]
              line = memory[LineWakes::BAR_LINE]
              asm.label("rt_bar_covers_first_row")
              asm.load(:a, [covers])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_bar_covers_none")
              asm.load(:a, [memory[LCDC_WANTED]])
              asm.and_a(h::LCDC_WINDOW_ON)
              asm.jump_relative(:z, "rt_bar_covers_none")
              asm.load(:a, [memory[BAR]])
              asm.and_a(:a)
              asm.call(:z, "rt_bar_hide_sprites") # a bar at the top covers the whole frame
              asm.load(:a, [memory[BAR]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_bar_covers_none")
              asm.load(:b, :a)
              asm.load(:a, [memory[BENDING]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_bar_covers_bent")
              asm.load(:a, :b)
              asm.load([line], :a)
              asm.load_high(:a, h::STAT)
              asm.and_a(~STAT_HBLANK & 0xFF)
              asm.or_a(STAT_LINE_MATCH)
              asm.load_high(h::STAT, :a)
              asm.load_high(:a, h::IE)
              asm.or_a(h::INT_STAT)
              asm.load_high(h::IE, :a)
              emit_wake_rearmed(asm)
              asm.label("rt_bar_covers_none")
              asm.xor_a(:a)
              asm.load([line], :a)
              asm.load(:a, [memory[BENDING]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_bar_covers_bent")
              emit_wake_rearmed(asm)
              asm.label("rt_bar_covers_bent")
              asm.xor_a(:a)
              asm.load([line], :a)
              asm.load_high(:a, h::STAT)
              asm.or_a(STAT_HBLANK)
              asm.load_high(h::STAT, :a)
              emit_wake_rearmed(asm)
              emit_bar_sprites_switches(asm, memory)
            end

            # rt_bar_hide_sprites and rt_bar_sprites_back (#emit_bar_covers).
            def emit_bar_sprites_switches(asm, memory)
              h = Console::GBCHardware
              covers = memory[BAR_COVERS]

              asm.label("rt_bar_hide_sprites")
              asm.load(:a, [memory[LCDC_WANTED]])
              asm.and_a(h::LCDC_WINDOW_ON)
              asm.ret(:z)
              asm.load_high(:a, h::LCDC)
              asm.and_a(~h::LCDC_SPRITES_ON & 0xFF)
              asm.load_high(h::LCDC, :a)
              asm.load(:a, 1)
              asm.load([covers + BAR_HID_SPRITES], :a)
              asm.ret

              asm.label("rt_bar_sprites_back")
              asm.load(:a, [covers + BAR_HID_SPRITES])
              asm.and_a(:a)
              asm.ret(:z)
              asm.xor_a(:a)
              asm.load([covers + BAR_HID_SPRITES], :a)
              asm.load(:a, [memory[LCDC_WANTED]])
              asm.and_a(h::LCDC_SPRITES_ON)
              asm.load(:b, :a)
              asm.load_high(:a, h::LCDC)
              asm.or_a(:b)
              asm.load_high(h::LCDC, :a)
              asm.ret
            end

            # In the display's interrupt, on a screen with no bent rows: the line before the bar's
            # top has begun, so wait for its end and switch the sprites off.
            def emit_line_before_bar(asm, memory)
              h = Console::GBCHardware
              asm.load(:a, [memory[BENDING]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_hblank_interrupt_bent")
              asm.label("rt_hblank_interrupt_wait")
              asm.load_high(:a, h::STAT)
              asm.and_a(STAT_MODE)
              asm.jump_relative(:nz, "rt_hblank_interrupt_wait")
              asm.call("rt_bar_hide_sprites")
              asm.jump_relative("rt_hblank_interrupt_done")
              asm.label("rt_hblank_interrupt_bent")
            end

            # The display's interrupt in a game whose sound program wakes on it too
            # (Runtime::LineWakes): a covering bar's line or a bent row's work, where this is one,
            # and then the wake, where one can be due.
            def emit_line_interrupt_shared(asm, memory)
              h = Console::GBCHardware
              wakes = LineWakes
              covers = memory.reserved?(BAR_COVERS)
              # A bent row first, by the shortest way: its scroll has to be written before the line
              # ends, and LY is what says which row, so every instruction before the read counts.
              asm.load_high(:a, h::LY)
              asm.dec(:a)
              asm.cp_a(h::SCREEN_HEIGHT - 2)
              asm.jump_relative(:nc, "rt_hblank_interrupt_other")
              asm.load(:e, :a)
              asm.load_high(:a, h::STAT)
              asm.and_a(STAT_HBLANK)
              asm.jump_relative(:z, "rt_hblank_interrupt_flat")
              # Taken late, with the next line begun, LY is that line already, and while the display
              # is still in it the row to write is LY's own.
              asm.load_high(:a, h::STAT)
              asm.bit(1, :a)
              asm.jump_relative(:z, "rt_hblank_interrupt_in_time")
              asm.load_high(:a, h::LY)
              asm.load(:e, :a)
              asm.jump_relative("rt_hblank_interrupt_known")
              asm.label("rt_hblank_interrupt_in_time")
              asm.inc(:e)
              asm.inc(:e)
              asm.label("rt_hblank_interrupt_known")
              emit_bent_line_before_bar(asm, memory, "rt_hblank_interrupt_fast") if covers
              asm.load(:d, 0)
              asm.load(:hl, memory[BENDS])
              asm.add_hl(:de)
              asm.load(:a, [memory[BEND_BASE]])
              asm.add_a([:hl])
              asm.load_high(h::SCX, :a)
              asm.jump("rt_hblank_interrupt_look")
              # The first line's end by a short way too. LY reads nought on the frame's last line
              # as well, which the mode tells apart.
              asm.label("rt_hblank_interrupt_other")
              asm.inc(:a)
              asm.jump_relative(:nz, "rt_hblank_interrupt_rest")
              asm.load_high(:a, h::STAT)
              asm.and_a(STAT_MODE)
              asm.jump_relative(:nz, "rt_hblank_interrupt_rest")
              asm.load_high(:a, h::STAT)
              asm.and_a(STAT_HBLANK)
              asm.jump_relative(:z, "rt_hblank_interrupt_rest")
              asm.load(:e, 1)
              asm.jump("rt_hblank_interrupt_known")
              asm.label("rt_hblank_interrupt_rest")
              asm.load_high(:a, h::STAT)
              asm.and_a(STAT_HBLANK)
              asm.jump_relative(:nz, "rt_hblank_interrupt_bent")
              asm.label("rt_hblank_interrupt_flat")
              if covers
                # From the line before the bar's top to the screen's last: the sprites off, waiting
                # for that line's end where it is still being drawn.
                asm.load(:a, [memory[wakes::BAR_LINE]])
                asm.and_a(:a)
                asm.jump(:z, "rt_hblank_interrupt_wake")
                asm.dec(:a)
                asm.load(:e, :a)
                asm.load_high(:a, h::LY)
                asm.cp_a(:e)
                asm.jump(:c, "rt_hblank_interrupt_wake")
                asm.cp_a(h::SCREEN_HEIGHT)
                asm.jump(:nc, "rt_hblank_interrupt_wake")
                asm.label("rt_hblank_interrupt_wait")
                asm.load_high(:a, h::LY)
                asm.cp_a(:e)
                asm.jump_relative(:nz, "rt_hblank_interrupt_hide")
                asm.load_high(:a, h::STAT)
                asm.and_a(STAT_MODE)
                asm.jump_relative(:nz, "rt_hblank_interrupt_wait")
                asm.label("rt_hblank_interrupt_hide")
                asm.call("rt_bar_hide_sprites")
              end
              asm.jump("rt_hblank_interrupt_wake")
              asm.label("rt_hblank_interrupt_bent")
              # In the blank only its first line has a row to set, the last drawn line's interrupt
              # come late. LY reads nought on the frame's last line too, which the mode tells apart.
              # Short, because the row's scroll has to be written before the next line is drawn.
              asm.load_high(:a, h::LY)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_hblank_interrupt_nought")
              asm.cp_a(h::SCREEN_HEIGHT + 1)
              asm.jump(:nc, "rt_hblank_interrupt_blank_wake")
              asm.jump_relative("rt_hblank_interrupt_next")
              asm.label("rt_hblank_interrupt_nought")
              asm.load_high(:a, h::STAT)
              asm.and_a(STAT_MODE)
              asm.cp_a(STAT_MODE_BLANK)
              asm.jump(:z, "rt_hblank_interrupt_blank_wake")
              asm.label("rt_hblank_interrupt_next")
              emit_next_row_bent(asm, memory, "rt_hblank_interrupt")
              asm.label("rt_hblank_interrupt_look")
              asm.load(:a, [memory[wakes::LOOK_FROM]])
              asm.load(:e, :a)
              asm.load_high(:a, h::LY)
              asm.cp_a(:e)
              asm.jump(:c, "rt_hblank_interrupt_done")
              # Not from the last drawn line's end either: a check begun there is still running as
              # the blank begins, and keeps the game from the blank's copies for lines. The blank
              # asks.
              asm.cp_a(h::SCREEN_HEIGHT - 1)
              asm.jump(:nc, "rt_hblank_interrupt_done")
              asm.load(:a, [memory[wakes::BUSY]])
              asm.and_a(:a)
              asm.jump(:nz, "rt_hblank_interrupt_done")
              asm.label("rt_hblank_interrupt_wake")
              # Not inside a recording's sample, which shuts the timer's interrupt out while it
              # runs: the check would find that and leave, after most of a line spent saving
              # registers and taking what waits, and each line's interrupt doing so leaves the
              # sample too little of the processor to finish in lines.
              asm.load_high(:a, h::IE)
              asm.and_a(h::INT_TIMER)
              asm.jump(:z, "rt_hblank_interrupt_done")
              asm.call("rt_wake_check")
              asm.jump("rt_hblank_interrupt_done")
              emit_blank_wake(asm, memory)
            end

            # The line match of a wake in the blank of a bent screen. One that comes inside a
            # recording's sample is spent without the wake being asked about, and the blank has no
            # row's interrupt to ask after it, so the wake would wait a whole frame: LYC is moved
            # on a line. Where BUSY is set none of that is done: whoever holds the wakes off asks
            # once they are let on, and every interrupt more in the blank is time the copies can
            # run past it by. On the frame's last line there is no line to move LYC to, since a
            # match on line nought would hold the request up through it and lose that row's
            # interrupt (LineWakes#emit_arm), so there the drawn rows are told to ask from the
            # first on. On a drawn line the next row's interrupt asks, and none of this is run.
            def emit_blank_wake(asm, memory)
              h = Console::GBCHardware
              asm.label("rt_hblank_interrupt_blank_wake")
              asm.load_high(:a, h::IE)
              asm.and_a(h::INT_TIMER)
              asm.jump_relative(:z, "rt_hblank_interrupt_in_sample")
              asm.call("rt_wake_check")
              asm.jump("rt_hblank_interrupt_done")
              asm.label("rt_hblank_interrupt_in_sample")
              asm.load(:a, [memory[LineWakes::BUSY]])
              asm.and_a(:a)
              asm.jump(:nz, "rt_hblank_interrupt_done")
              asm.load_high(:a, h::LY)
              asm.sub_a(h::SCREEN_HEIGHT)
              asm.cp_a(LineWakes::BLANK_LINES - 1)
              asm.jump_relative(:nc, "rt_hblank_interrupt_rows_ask")
              asm.add_a(h::SCREEN_HEIGHT + 1)
              asm.load_high(h::LYC, :a)
              asm.jump("rt_hblank_interrupt_done")
              asm.label("rt_hblank_interrupt_rows_ask")
              asm.xor_a(:a)
              asm.load([memory[LineWakes::LOOK_FROM]], :a)
            end

            # In the display's interrupt on a screen with bent rows, inline: the row coming next scrolled by its
            # bend, the bar covering the sprites from its top if it does. +name+ makes the labels. Uses A, DE
            # and HL.
            def emit_next_row_bent(asm, memory, name)
              h = Console::GBCHardware
              asm.load_high(:a, h::LY)
              asm.inc(:a)
              asm.cp_a(Console::GBCHardware::SCREEN_HEIGHT)
              asm.jump_relative(:c, "#{name}_row")
              asm.xor_a(:a)
              asm.label("#{name}_row")
              asm.load(:e, :a)
              emit_bent_line_before_bar(asm, memory, name) if memory.reserved?(BAR_COVERS)
              asm.load(:d, 0)
              asm.load(:hl, memory[BENDS])
              asm.add_hl(:de)
              asm.load(:a, [memory[BEND_BASE]])
              asm.add_a([:hl])
              asm.load_high(h::SCX, :a)
            end

            # ...and on a screen with them, E the line coming next: the bar's top, on a bar covering.
            def emit_bent_line_before_bar(asm, memory, name)
              asm.load(:a, [memory[BAR_COVERS]])
              asm.and_a(:a)
              asm.jump_relative(:z, "#{name}_uncovered")
              asm.load(:a, [memory[BAR]])
              asm.cp_a(:e)
              asm.call(:z, "rt_bar_hide_sprites")
              asm.label("#{name}_uncovered")
            end

            # rt_bar_show(grid), for a bar with several maps (Reference#exec_show_map): the whole
            # bar is another map, its top left where it is. The copy waits for the blank, as a
            # bar's always does, and the cells kept for that blank go in after it (rt_upload), so a
            # cell changed after this shows over the new map. A cell changed before this in the
            # same pass is one the new map replaces: it is taken out as the grid goes in
            # (rt_bar_cells_drop).
            def emit_bar_show(asm)
              asm.label("rt_bar_show")
              asm.load_hl_sp(2)
              asm.load(:a, [:hl])
              asm.jump("rt_bar_grid_in_a")
            end

            # +label+: the cells of one grid taken out of the lists of cells still to write
            # (#emit_cells_filter), as that grid is given another. A cell changed before that in the
            # same pass is one of the grid replaced, and would land on the new one.
            # rt_picture_cells_drop is the background's, called as a grid is put up
            # (rt_picture_put_up) and as a big map is (rt_big_put_up); rt_bar_cells_drop the
            # window's, a status bar's (rt_bar_grid_in_a). The caller's registers are kept.
            def emit_cells_drop(asm, memory, label, drops:)
              asm.label(label)
              asm.push(:af)
              asm.push(:bc)
              asm.push(:de)
              asm.push(:hl)
              emit_cells_filter(asm, memory, label, drops: drops)
              asm.pop(:hl)
              asm.pop(:de)
              asm.pop(:bc)
              asm.pop(:af)
              asm.ret
            end

            # The cells of CELLS and of the far list, those of one grid taken out (+drops+: the
            # window's or the background's, told apart by where a cell goes: the window's grid is
            # the last in video memory) and the rest kept in order, as many in CELLS as it has room
            # for (rt_cells_far_to_near). Registers are used freely.
            def emit_cells_filter(asm, memory, prefix, drops:)
              h = Console::GBCHardware
              dropped = drops == :window_cells ? :nc : :c
              asm.load(:hl, memory[CELLS])
              asm.load(:a, [:hl])
              asm.and_a(~FAR_CELLS_IN_USE & 0xFF) # left clear here, set again by rt_cells_far_to_near
              asm.load([:hl], :a)
              asm.jump_relative(:z, "#{prefix}_far")
              asm.load(:b, :a)
              asm.load(:c, 0) # how many stay
              asm.xor_a(:a)
              asm.load([:hli], :a)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.label("#{prefix}_cell")
              # A cell's place is two bytes, low first.
              asm.inc(:hl)
              asm.load(:a, [:hld])
              asm.cp_a(h::TILE_MAP1 >> 8)
              asm.jump_relative(dropped, "#{prefix}_drop")
              CELL_BYTES.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.inc(:c)
              asm.jump_relative("#{prefix}_next")
              asm.label("#{prefix}_drop")
              CELL_BYTES.times { asm.inc(:hl) }
              asm.label("#{prefix}_next")
              asm.dec(:b)
              asm.jump_relative(:nz, "#{prefix}_cell")
              asm.load(:a, :c)
              asm.load([memory[CELLS]], :a)
              # The far list's the same way, and then as many of its cells as CELLS has room for
              # again moved to CELLS's end, so a cell changed after this goes after them.
              asm.label("#{prefix}_far")
              asm.call("rt_cells_far_span")
              asm.jump_relative(:z, "#{prefix}_done")
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.load(:a, FAR_CELLS_BANK)
              asm.load_high(h::SVBK, :a)
              asm.label("#{prefix}_far_cell")
              asm.inc(:hl)
              asm.load(:a, [:hld])
              asm.cp_a(h::TILE_MAP1 >> 8)
              asm.jump_relative(dropped, "#{prefix}_far_drop")
              CELL_BYTES.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.jump_relative("#{prefix}_far_next")
              asm.label("#{prefix}_far_drop")
              CELL_BYTES.times { asm.inc(:hl) }
              asm.label("#{prefix}_far_next")
              asm.load(:a, :l)
              asm.cp_a(:c)
              asm.jump_relative(:nz, "#{prefix}_far_cell")
              asm.load(:a, :h)
              asm.cp_a(:b)
              asm.jump_relative(:nz, "#{prefix}_far_cell")
              asm.load(:a, 1)
              asm.load_high(h::SVBK, :a)
              asm.load(:a, :e) # where the next cell goes: just past the last that stayed
              asm.load([memory[FAR_CELLS]], :a)
              asm.load(:a, :d)
              asm.load([memory[FAR_CELLS] + 1], :a)
              asm.call("rt_cells_far_to_near")
              asm.label("#{prefix}_done")
            end

            # Choosing by number. rt_place_of_choice(which, others) is which list of colours a
            # sprite is drawn with: 1 + which for one of its +others+, and 0 — its own — for any
            # number naming none of them (Reference#object_recolor). rt_pose_place(pose, count)
            # is which of its pictures a sprite is showing, counted back from the last for a number
            # below nought as the interpreter reads it; one naming none of them stops the game.
            def emit_choices(asm, memory)
              which = Calls.arg(memory, 0, 2)
              others = Calls.arg(memory, 1, 2)
              asm.label("rt_place_of_choice")
              asm.load_hl_sp(2)
              asm.load(:b, 8)
              asm.call("rt_take_args")
              asm.load_high(:a, which + 3)
              asm.bit(7, :a)
              asm.jump_relative(:nz, "rt_place_of_choice_own")
              # A number of a byte, which it almost always is, against +others+ (16 bits at most)
              # where the two are; any bigger one by rt_cmp32.
              asm.load(:b, :a)
              asm.load_high(:a, which + 2)
              asm.or_a(:b)
              asm.load(:b, :a)
              asm.load_high(:a, which + 1)
              asm.or_a(:b)
              asm.jump_relative(:nz, "rt_place_of_choice_wide")
              asm.load_high(:a, others + 1)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_place_of_choice_below") # 256 others or more: a byte is below
              asm.load_high(:a, others)
              asm.load(:b, :a)
              asm.load_high(:a, which)
              asm.cp_a(:b)
              asm.jump_relative(:nc, "rt_place_of_choice_own")
              asm.label("rt_place_of_choice_below")
              asm.load_high(:a, which)
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:bc, 0)
              asm.inc(:de) # which + 1
              asm.ret
              asm.label("rt_place_of_choice_wide")
              asm.load(:hl, which)
              asm.call("rt_load32")
              asm.load(:hl, others)
              asm.call("rt_cmp32")
              asm.cp_a(1)
              asm.jump_relative(:nz, "rt_place_of_choice_own")
              asm.inc(:e) # which + 1: which is below +others+, so never past 16 bits
              asm.ret(:nz)
              asm.inc(:d)
              asm.ret
              asm.label("rt_place_of_choice_own")
              asm.load(:bc, 0)
              asm.load(:de, 0)
              asm.ret

              # rt_row_drawn_with(choice, table): the first row of a sprite's pictures drawn with the
              # list +choice+ names (rt_place_of_choice's answer), and for a list that holds other
              # sets as the game runs, as many rows further as the set it holds now — counted as
              # rt_place_of_choice counts, so a number naming none of the others is the set it was
              # declared with. +table+ is eight bytes a list (Lowering::Picture#row_drawn_with): its
              # first row and where its number is kept, sixteen bits each, then how many others.
              asm.label("rt_row_drawn_with")
              asm.load_hl_sp(2)
              asm.load(:b, 8)
              asm.call("rt_take_args")
              asm.load_high(:a, which)
              asm.load(:l, :a)
              asm.load(:h, 0)
              3.times { asm.add_hl(:hl) }
              asm.load_high(:a, others)
              asm.load(:e, :a)
              asm.load_high(:a, others + 1)
              asm.load(:d, :a)
              asm.add_hl(:de)
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a) # DE = the first row
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:a, [:hli])
              asm.load(:b, :a) # BC = where the number is kept
              asm.or_a(:c)
              asm.jump_relative(:z, "rt_row_drawn_with_done")
              asm.load(:a, [:hl])
              asm.load(:h, :b)
              asm.load(:l, :c)
              asm.load(:b, :a) # B = how many others
              asm.load(:a, [:hli])
              asm.load(:c, :a) # C = the number's low byte; the rest has to be nought
              asm.load(:a, [:hli])
              asm.or_a([:hl])
              asm.inc(:hl)
              asm.or_a([:hl])
              asm.jump_relative(:nz, "rt_row_drawn_with_done")
              asm.load(:a, :c)
              asm.cp_a(:b)
              asm.jump_relative(:nc, "rt_row_drawn_with_done")
              asm.inc(:a) # one of the others: a row further than its number
              asm.add_a(:e)
              asm.load(:e, :a)
              asm.jump_relative(:nc, "rt_row_drawn_with_done")
              asm.inc(:d)
              asm.label("rt_row_drawn_with_done")
              asm.load(:bc, 0)
              asm.ret

              asm.label("rt_pose_place") # (pose, count): +which+ and +others+ again
              asm.load_hl_sp(2)
              asm.load(:b, 8)
              asm.call("rt_take_args")
              asm.load(:hl, which)
              asm.call("rt_load32")
              asm.bit(7, :b)
              asm.jump_relative(:z, "rt_pose_place_counted")
              asm.load(:hl, others)
              asm.call("rt_add32")
              asm.bit(7, :b)
              asm.jump_relative(:nz, "rt_pose_place_none")
              asm.label("rt_pose_place_counted")
              asm.load(:hl, others)
              asm.call("rt_cmp32")
              asm.cp_a(1)
              asm.ret(:z)
              asm.label("rt_pose_place_none")
              [[which, 3], [others, 7]].each do |from, to| # the pose and the count: the fault's two numbers
                asm.load(:hl, from)
                asm.load(:de, memory[Frame::FAULT] + to)
                asm.load(:b, 4)
                asm.call("rt_copy_b")
              end
              asm.load(:a, Frame::PICTURE_NOT_THERE)
              asm.jump("rt_fault")
            end

            # A sprite picture's entry in +table+ (art_pictures, art_masks): three bytes for each
            # picture, where its data is and the bank of the cartridge it is in (GBC::Art). With the
            # picture's number in HL, this leaves DE where its data is, that bank in view, and the
            # bank's number in A. With +in_bank+ the table itself is in a bank of the cartridge
            # (GBC#roomier_view), which is put in view first, and noted, since the
            # picture's own bank is noted after it the same way.
            def emit_banked_entry(asm, table, in_bank: false)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.add_hl(:hl)
              asm.add_hl(:de)
              asm.load(:de, table)
              asm.add_hl(:de)
              if in_bank
                asm.load_bank_of(:a, table)
                asm.select_rom_bank
              end
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              asm.load(:a, [:hl])
              asm.select_rom_bank
            end

            # The collision's working memory: a record for each of the two masks (width, height,
            # bytes a row, its bank, where its rows start), then the walk's own seven bytes.
            MASK_RECORD_BYTES = 6
            OVERLAP_BYTES = (2 * MASK_RECORD_BYTES) + 7

            # Pixels touching. rt_pixels_overlap(a, b, dx, dy): 1 when sprite picture +a+ and
            # sprite picture +b+, b standing dx across and dy down from a, draw a pixel in the same
            # place (Reference#pixels_overlap?). Each picture's MASK (GBC::Art) is a bit for every
            # pixel, set where it draws; only the rectangle where the two pictures meet is walked,
            # and nothing at all when they do not meet. A picture is at most 64 pixels each way, so
            # two that meet are less than 64 apart and every number here fits a byte.
            #
            # The two masks can be in different banks of the cartridge (GBC::Art#picture_section),
            # and only one bank is in view at a time, so each read of a mask puts its own bank in
            # view (rt_overlap_bit), and the game's goes back at the end.
            def emit_overlap(asm, memory, index_in_bank: false)
              at = memory[OVERLAP]
              a_mask = at # width, height, bytes a row, its bank, where its rows start
              b_mask = at + MASK_RECORD_BYTES
              dx, dy, x_first, x_past, y_now, y_past, x_now = (0...7).map { |i| at + (2 * MASK_RECORD_BYTES) + i }
              arg = ->(i) { Calls.arg(memory, i, 4) }

              asm.label("rt_pixels_overlap")
              asm.load_hl_sp(2)
              asm.load(:b, 16)
              asm.call("rt_take_args")
              [[arg.call(2), dx], [arg.call(3), dy]].each do |from, to|
                asm.load(:hl, from)
                asm.call("rt_fits_byte")
                asm.jump(:nc, "rt_overlap_no")
                asm.load([to], :a)
              end
              [[arg.call(0), a_mask], [arg.call(1), b_mask]].each do |from, to|
                asm.load(:hl, from)
                asm.load(:de, to)
                asm.call("rt_overlap_mask")
              end
              # Across, then down: where the two meet, in a's own pixels — from max(0, d) to
              # min(a's size, d + b's size) — or nothing when d is at or past a's size, or d + b's
              # size is at or before nought.
              [[dx, a_mask, b_mask, x_first, x_past], [dy, a_mask + 1, b_mask + 1, y_now, y_past]].each do |d, a_size, b_size, first, past|
                asm.load(:a, [a_size])
                asm.xor_a(0x80)
                asm.load(:b, :a)
                asm.load(:a, [d])
                asm.xor_a(0x80)
                asm.cp_a(:b) # signed: d against a's size
                asm.jump(:nc, "rt_overlap_no")
                asm.load(:a, [b_size])
                asm.load(:b, :a)
                asm.load(:a, [d])
                asm.add_a(:b)
                asm.jump(:z, "rt_overlap_no")
                asm.bit(7, :a)
                asm.jump(:nz, "rt_overlap_no")
                asm.load(:b, :a) # d + b's size, above nought: the smaller of it and a's size
                asm.load(:a, [a_size])
                asm.cp_a(:b)
                asm.jump_relative(:c, "rt_overlap_#{first}_past")
                asm.load(:a, :b)
                asm.label("rt_overlap_#{first}_past")
                asm.load([past], :a)
                asm.load(:a, [d])
                asm.bit(7, :a)
                asm.jump_relative(:z, "rt_overlap_#{first}_first")
                asm.xor_a(:a)
                asm.label("rt_overlap_#{first}_first")
                asm.load([first], :a)
              end

              asm.label("rt_overlap_row")
              asm.load(:a, [y_now])
              asm.load(:b, :a)
              asm.load(:a, [y_past])
              asm.cp_a(:b)
              asm.jump_relative(:z, "rt_overlap_no")
              asm.load(:a, [x_first])
              asm.load([x_now], :a)
              asm.label("rt_overlap_pixel")
              asm.load(:a, [x_now])
              asm.load(:b, :a)
              asm.load(:a, [x_past])
              asm.cp_a(:b)
              asm.jump_relative(:z, "rt_overlap_next_row")
              # a's pixel at (x, y)...
              asm.load(:d, :b)
              asm.load(:a, [y_now])
              asm.load(:e, :a)
              asm.load(:hl, a_mask + 2)
              asm.call("rt_overlap_bit")
              asm.jump_relative(:z, "rt_overlap_next_pixel")
              # ...and b's at (x - dx, y - dy).
              asm.load(:a, [dx])
              asm.load(:b, :a)
              asm.load(:a, [x_now])
              asm.sub_a(:b)
              asm.load(:d, :a)
              asm.load(:a, [dy])
              asm.load(:b, :a)
              asm.load(:a, [y_now])
              asm.sub_a(:b)
              asm.load(:e, :a)
              asm.load(:hl, b_mask + 2)
              asm.call("rt_overlap_bit")
              asm.jump_relative(:nz, "rt_overlap_yes")
              asm.label("rt_overlap_next_pixel")
              asm.load(:hl, x_now)
              asm.inc([:hl])
              asm.jump_relative("rt_overlap_pixel")
              asm.label("rt_overlap_next_row")
              asm.load(:hl, y_now)
              asm.inc([:hl])
              asm.jump_relative("rt_overlap_row")
              asm.label("rt_overlap_yes")
              asm.load(:bc, 0)
              asm.load(:de, 1)
              asm.jump("rt_bank_back")
              asm.label("rt_overlap_no")
              asm.load(:bc, 0)
              asm.load(:de, 0)
              asm.jump("rt_bank_back")

              # Carry set when the 32-bit number at HL fits a signed byte, which is then in A.
              asm.label("rt_fits_byte")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.rla
              asm.sbc_a(:a) # every byte above it, if it fits: nought, or all ones below nought
              asm.load(:d, :a)
              3.times do
                asm.load(:a, [:hli])
                asm.cp_a(:d)
                asm.jump_relative(:nz, "rt_fits_byte_not")
              end
              asm.load(:a, :e)
              asm.scf
              asm.ret
              asm.label("rt_fits_byte_not")
              asm.and_a(:a)
              asm.ret

              # The mask of the picture whose number is at HL, into DE: its width, height and bytes
              # a row, its bank, and where its rows start. Leaves its bank in view.
              asm.label("rt_overlap_mask")
              asm.load(:a, [:hli])
              asm.load(:h, [:hl])
              asm.load(:l, :a)
              asm.push(:de)
              emit_banked_entry(asm, "art_masks", in_bank: index_in_bank)
              asm.load(:b, :a)
              asm.load(:h, :d)
              asm.load(:l, :e) # HL = the mask
              asm.pop(:de)
              3.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.load(:a, :b)
              asm.load([:de], :a)
              asm.inc(:de)
              asm.load(:a, :l)
              asm.load([:de], :a)
              asm.inc(:de)
              asm.load(:a, :h)
              asm.load([:de], :a)
              asm.ret

              # NZ when the pixel at (D, E) of a mask is drawn; HL is the mask's bytes a row, and its
              # bank and where its rows start just after that. Leaves that bank in view.
              asm.label("rt_overlap_bit")
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:a, [:hli])
              asm.select_rom_bank
              asm.load(:a, [:hli])
              asm.load(:h, [:hl])
              asm.load(:l, :a) # HL = its rows
              asm.load(:b, 0)
              asm.load(:a, :e)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_overlap_bit_row")
              asm.label("rt_overlap_bit_down")
              asm.add_hl(:bc)
              asm.dec(:a)
              asm.jump_relative(:nz, "rt_overlap_bit_down")
              asm.label("rt_overlap_bit_row")
              asm.load(:a, :d)
              3.times { asm.srl(:a) }
              asm.load(:c, :a)
              asm.add_hl(:bc)
              asm.load(:a, :d)
              asm.and_a(7)
              asm.load(:b, :a)
              asm.load(:a, 0x80)
              asm.jump_relative(:z, "rt_overlap_bit_test")
              asm.label("rt_overlap_bit_shift")
              asm.srl(:a)
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_overlap_bit_shift")
              asm.label("rt_overlap_bit_test")
              asm.and_a([:hl])
              asm.ret
            end

            # Fades and tints. A Game Boy Color's display cannot mix colours as it draws, so a fade
            # is the colours in its lists moved — every palette's every colour, from the colours the
            # pictures are drawn in now (art_palettes, or +drawn_palettes+ for a game that draws a
            # background in others) into the copy the blank sends (SHADOW_PALETTES) — by +steps+
            # 256ths of the way toward black, white or a colour, by the interpreter's rule for a fade
            # that walks the colours (Reference::Framebuffer#walked_toward and #mixed):
            #
            #   toward black: c - c × steps / 256
            #   toward white: c + (31 - c) × steps / 256
            #   toward a colour t: (c × (256 - steps) + t × steps) / 256
            #
            # All three are one sum, (c × keep + add) / 256, with keep = 256 - steps and an add for
            # each channel that does not hang on c: 255 toward black (c less a share rounded down is
            # the share kept rounded up), 31 × steps toward white, and the tint's channel × steps
            # toward a colour. So a walk is worked out once for each of the 32 values a channel can
            # hold, into a table for each channel (WALK_TABLES, #emit_tint_tables), and each colour
            # is then three bytes read from those tables and put together (#emit_tint_colors). A sum
            # moves from one value to the next by adding keep, so the tables take no multiply; the
            # Color has none, and a walk that multiplied each channel of each colour in software took
            # longer than a frame over a screen of colours. The tables are worked out again only when
            # the walk changes, not when a list changes its colours.
            #
            # Nothing is walked at once. rt_tint(toward, color, steps) notes a change and does nothing
            # when nothing changed, which is most frames of a game that sets its fade every frame; a
            # list that changes its colours (rt_background_colors, a sprite's list lent) notes the
            # palettes it wrote owed, a bit each (TINT_COLORS_OWED), and a change of the walk notes
            # every palette in use. rt_tint_owed, as the pass ends (Frame's rt_wait_vblank), works the
            # owed palettes out once, however many changes the pass made, and the blank sends those
            # alone (Backends::PaletteWalk, #emit_palettes_sent). So one list changing under a fade
            # walks its four colours, not every colour on the screen. With no walk in force every
            # colour stays as it is, so the owed palettes are copied across as they are — a few
            # instructions a colour, which is what lets a game that fades by stepping its lists itself
            # (`draw_with` every frame) keep a pass a frame. A game that never fades or tints (+walks+
            # false) has only that copy.
            #
            # A game builds the tables of the walk it makes and no other: a share (+by_share+, a
            # percentage fade or a tint), a count of a channel's steps (+channel_fades+), or both.
            #
            # The tables and the walk of the colours run as the pass ends, not in the blank, so a
            # game too big for the part always in view keeps them in a bank (+walk_asm+) and calls
            # them there. What they read, art_palettes or the colours drawn in work memory, stays in
            # view. A pass with no colour owed does not make the call, and the copy the blank sends
            # and rt_tint stay in view.
            def emit_tint(asm, memory, drawn_palettes, palettes_in_use, walks:, channel_fades:, by_share:, walk_asm:)
              at = memory[TINT]
              owed = at + TINT_COLORS_OWED
              changed = memory[PALETTES_CHANGED]
              asm.label("rt_tint_owed")
              asm.load(:hl, owed)
              asm.load(:a, [:hli])
              asm.or_a([:hl])
              asm.ret(:z)
              # The palettes owed are the ones the blank sends.
              asm.load(:hl, changed)
              2.times do |half|
                asm.load(:a, [owed + half])
                asm.or_a([:hl])
                asm.load([:hli], :a)
              end
              shadow = memory[SHADOW_PALETTES]
              if walks
                asm.load(:hl, at + TINT_STEPS)
                asm.load(:a, [:hli])
                asm.or_a([:hl])
                asm.jump(:z, "rt_tint_copy")
                if walk_asm
                  asm.call_banked("rt_tint_walk")
                else
                  asm.label("rt_tint_walk_halves") # named, so a try can tell what moving the walk saves
                  emit_tint_walk_halves(asm, memory, at, drawn_palettes)
                end
                asm.jump("rt_tint_applied")
              end
              asm.label("rt_tint_copy")
              [0, Art::PALETTES].each_with_index do |first, half|
                emit_drawn_colors_address(asm, drawn_palettes, first)
                asm.load(:de, shadow + (first * 8))
                asm.load(:a, [owed + half])
                asm.call("rt_tint_copy_owed")
              end
              asm.label("rt_tint_applied")
              asm.xor_a(:a)
              asm.load([owed], :a)
              asm.load([owed + 1], :a)
              asm.ret
              emit_tint_copy_owed(asm)
              return unless walks

              walk = walk_asm || asm
              if walk_asm
                walk.label("rt_tint_walk")
                emit_tint_walk_halves(walk, memory, at, drawn_palettes)
                walk.ret
              end
              emit_tint_walk_owed(walk, memory[WALK_TABLES], memory[WALK_END])
              emit_tint_set(asm, memory, at, palettes_in_use)
              if by_share
                # Must be just before rt_tint_tables, whose jump to it is a short one.
                emit_tint_channel_tables(walk, at, memory[WALK_TABLES]) if channel_fades
                emit_tint_tables(walk, at, memory[WALK_TABLES], channel_fades: channel_fades)
              else
                emit_tint_channel_entry(walk, at)
                emit_tint_channel_tables(walk, at, memory[WALK_TABLES])
              end
              emit_tint_colors(walk, memory[WALK_TABLES], memory[WALK_END])
            end

            # The tables worked out if the walk has changed, then the palettes owed walked into the
            # copy the blank sends, the backgrounds' eight and the sprites' eight.
            def emit_tint_walk_halves(asm, memory, at, drawn_palettes)
              owed = at + TINT_COLORS_OWED
              asm.load(:a, [at + TINT_TABLES_OWED])
              asm.and_a(:a)
              asm.call(:nz, "rt_tint_tables")
              [0, Art::PALETTES].each_with_index do |first, half|
                emit_drawn_colors_address(asm, drawn_palettes, first)
                asm.load(:d, :h)
                asm.load(:e, :l)
                asm.load(:hl, memory[SHADOW_PALETTES] + (first * 8))
                asm.load(:a, [owed + half])
                asm.call("rt_tint_walk_owed")
              end
            end

            # HL = where palette +first+'s colours are drawn from now.
            def emit_drawn_colors_address(asm, drawn_palettes, first)
              asm.load(:hl, drawn_palettes ? drawn_palettes + (first * 8) : "art_palettes")
              return unless !drawn_palettes && first.positive?

              asm.load(:de, first * 8)
              asm.add_hl(:de)
            end

            # rt_tint_tables for a game whose walks all count a channel's steps: the tables noted
            # done, A the kind of walk, and on into rt_tint_channels, which follows.
            def emit_tint_channel_entry(asm, at)
              asm.label("rt_tint_tables")
              asm.xor_a(:a)
              asm.load([at + TINT_TABLES_OWED], :a)
              asm.load(:a, [at])
            end

            # rt_tint(toward, color, steps): the walk in force from now on. The same as before does
            # nothing, and no steps either side is the colours as they are, whatever they were walked
            # toward. A change is noted, and the tables and every palette in use (+palettes_in_use+) are owed.
            def emit_tint_set(asm, memory, at, palettes_in_use)
              backgrounds, sprites = palettes_in_use.partition { |number| number < Art::PALETTES }
              in_use = [backgrounds, sprites.map { |number| number - Art::PALETTES }].map do |numbers|
                numbers.map { |number| 1 << number }.reduce(0, :|)
              end
              arg = ->(i) { Calls.arg(memory, i, 3) }
              asm.label("rt_tint")
              asm.load_hl_sp(2)
              asm.load(:b, 12)
              asm.call("rt_take_args")
              # BC = the steps, held to 0..256 before the call (PaletteWalk::Walk#steps), so the high byte is 0 or 1.
              asm.load_high(:a, arg.call(2))
              asm.load(:c, :a)
              asm.load_high(:a, arg.call(2) + 1)
              asm.load(:b, :a)
              asm.load(:hl, at + TINT_STEPS)
              asm.load(:a, :c)
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_tint_changed")
              asm.inc(:hl)
              asm.load(:a, :b)
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_tint_changed")
              asm.or_a(:c)
              asm.ret(:z)
              asm.load_high(:a, arg.call(0))
              asm.load(:hl, at)
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_tint_changed")
              asm.load_high(:a, arg.call(1))
              asm.inc(:hl)
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_tint_changed")
              asm.load_high(:a, arg.call(1) + 1)
              asm.inc(:hl)
              asm.cp_a([:hl])
              asm.ret(:z)
              asm.label("rt_tint_changed")
              asm.load(:hl, at)
              asm.load_high(:a, arg.call(0))
              asm.load([:hli], :a)
              asm.load_high(:a, arg.call(1))
              asm.load([:hli], :a)
              asm.load_high(:a, arg.call(1) + 1)
              asm.load([:hli], :a)
              asm.load(:a, :c)
              asm.load([:hli], :a)
              asm.load(:a, :b)
              asm.load([:hli], :a)
              in_use.each do |bits| # TINT_COLORS_OWED
                asm.load(:a, bits)
                asm.load([:hli], :a)
              end
              asm.load(:a, 1)
              asm.load([:hl], :a) # TINT_TABLES_OWED
              asm.ret
            end

            # rt_tint_copy_owed: A = a bit for each of eight palettes, the lowest first; each whose bit
            # is set copied, its eight bytes from HL to DE, and each other passed over. Neighbours
            # owed together are one copy (#emit_owed_run).
            def emit_tint_copy_owed(asm)
              asm.label("rt_tint_copy_owed")
              asm.and_a(:a)
              asm.ret(:z)
              asm.srl(:a)
              asm.jump_relative(:nc, "rt_tint_copy_passed")
              emit_owed_run(asm, "rt_tint_copy_run", :c, nil)
              asm.push(:af)
              asm.load(:b, :c)
              asm.call("rt_copy_b")
              asm.jump_relative("rt_tint_copy_moved")
              asm.label("rt_tint_copy_passed")
              asm.push(:af)
              asm.label("rt_tint_copy_moved") # past the palette whose bit was clear
              asm.load(:bc, 8)
              asm.add_hl(:bc)
              emit_add_eight_to_de(asm)
              asm.pop(:af)
              asm.jump_relative("rt_tint_copy_owed")
            end

            # rt_tint_walk_owed: A = a bit for each of eight palettes, the lowest first; each whose bit
            # is set walked, its four colours from DE into the copy at HL (rt_tint_colors), and each
            # other passed over. Neighbours owed together are one walk (#emit_owed_run).
            def emit_tint_walk_owed(asm, tables, end_at)
              asm.label("rt_tint_walk_owed")
              asm.and_a(:a)
              asm.ret(:z)
              asm.srl(:a)
              asm.jump_relative(:nc, "rt_tint_walk_passed")
              emit_owed_run(asm, "rt_tint_walk_run", :c, :l)
              asm.push(:af)
              asm.load(:a, :c)
              asm.load_high(end_at, :a)
              asm.load(:b, tables >> 8)
              asm.call("rt_tint_colors")
              asm.jump_relative("rt_tint_walk_moved")
              asm.label("rt_tint_walk_passed")
              asm.push(:af)
              asm.label("rt_tint_walk_moved") # past the palette whose bit was clear
              asm.load(:bc, 8)
              asm.add_hl(:bc)
              emit_add_eight_to_de(asm)
              asm.pop(:af)
              asm.jump_relative("rt_tint_walk_owed")
            end

            # A run of neighbouring palettes whose bits are set, the first's bit just shifted out of
            # A: +count+ = +start+ (a register, or nought for nil) plus eight for each. The bit after the run, clear,
            # is shifted out too, so the caller passes over that palette once the run is done.
            def emit_owed_run(asm, label, count, start)
              asm.load(:b, :a)
              start ? asm.load(:a, start) : asm.xor_a(:a)
              asm.label(label)
              asm.add_a(8)
              asm.srl(:b)
              asm.jump_relative(:c, label)
              asm.load(count, :a)
              asm.load(:a, :b)
            end

            # DE moved on by eight. Keeps BC and HL.
            def emit_add_eight_to_de(asm)
              asm.load(:a, :e)
              asm.add_a(8)
              asm.load(:e, :a)
              asm.load(:a, :d)
              asm.adc_a(0)
              asm.load(:d, :a)
            end

            # rt_tint_tables: WALK_TABLES worked out for the walk in force, which has steps (1 to 256).
            # Each channel's sum starts at its add and goes up by keep for each of the 32 values, and
            # its top byte is the channel walked, kept as the colour's two bytes want it:
            #
            #   red    the value, the low byte's bits 0 to 4
            #   green  the value turned right by three: bits 5 to 7 are the low byte's, 0 and 1 the high byte's
            #   blue   the value shifted up by two, the high byte's bits 2 to 6
            def emit_tint_tables(asm, at, tables, channel_fades:)
              asm.label("rt_tint_tables")
              asm.xor_a(:a)
              asm.load([at + TINT_TABLES_OWED], :a)
              if channel_fades
                asm.load(:a, [at])
                asm.cp_a(PaletteWalk::TOWARD_BLACK_BY)
                asm.jump_relative(:nc, "rt_tint_channels")
              end
              # E = keep, 256 - steps: nought for steps of 256, and otherwise nought less the low byte.
              asm.load(:a, [at + TINT_STEPS + 1])
              asm.and_a(:a)
              asm.load(:a, 0)
              asm.jump_relative(:nz, "rt_tint_tables_kept")
              asm.load(:a, [at + TINT_STEPS])
              asm.load(:e, :a)
              asm.xor_a(:a)
              asm.sub_a(:e)
              asm.label("rt_tint_tables_kept")
              asm.load(:e, :a)
              asm.load(:d, 0)
              3.times do |channel|
                first = tables + (channel * WALK_TABLE_BYTES)
                asm.load(:b, channel)
                asm.call("rt_tint_add")
                asm.load(:bc, first)
                asm.label("rt_tint_tables_#{channel}")
                asm.load(:a, :h)
                3.times { asm.rrca } if channel == 1
                2.times { asm.add_a(:a) } if channel == 2
                asm.load([:bc], :a)
                asm.inc(:c)
                asm.add_hl(:de)
                asm.load(:a, :c)
                asm.cp_a((first + WALK_TABLE_BYTES) & 0xFF)
                asm.jump_relative(:nz, "rt_tint_tables_#{channel}")
              end
              asm.ret

              # rt_tint_add: HL = the add for channel B (0 red, 1 green, 2 blue). Keeps DE.
              asm.label("rt_tint_add")
              asm.load(:a, [at])
              asm.cp_a(TOWARD_BLACK)
              asm.jump_relative(:nz, "rt_tint_add_lighter")
              asm.load(:hl, 255)
              asm.ret
              # Toward white, 31 × steps; toward a colour, the tint's channel × steps: a bit of the
              # channel at a time.
              asm.label("rt_tint_add_lighter")
              asm.cp_a(TOWARD_WHITE)
              asm.load(:a, CHANNEL_MAX)
              asm.call(:nz, "rt_tint_wanted")
              asm.push(:de)
              asm.load(:e, :a)
              asm.load(:a, [at + TINT_STEPS])
              asm.load(:c, :a)
              asm.load(:a, [at + TINT_STEPS + 1])
              asm.load(:b, :a)
              asm.load(:hl, 0)
              asm.label("rt_tint_add_bit")
              asm.srl(:e)
              asm.jump_relative(:nc, "rt_tint_add_skip")
              asm.add_hl(:bc)
              asm.label("rt_tint_add_skip")
              asm.sla(:c)
              asm.rl(:b)
              asm.load(:a, :e)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_tint_add_bit")
              asm.pop(:de)
              asm.ret

              # A = channel B of the tint's colour.
              asm.label("rt_tint_wanted")
              asm.load(:a, [at + 1])
              asm.load(:l, :a)
              asm.load(:a, [at + 2])
              asm.load(:h, :a)
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_tint_wanted_shifted")
              asm.label("rt_tint_wanted_shift")
              5.times do
                asm.srl(:h)
                asm.rr(:l)
              end
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_tint_wanted_shift")
              asm.label("rt_tint_wanted_shifted")
              asm.load(:a, :l)
              asm.and_a(CHANNEL_MAX)
              asm.ret
            end

            # rt_tint_channels: WALK_TABLES for a fade that counts a channel's steps, of which
            # TINT_STEPS holds how many are faded, k (1 to 31). rt_tint_tables jumps here with A the
            # kind of walk, and that routine sits just after this one, so the jump there is a short
            # one. All four kinds are one sum held between two ends, clamp(value + offset, floor,
            # ceiling):
            #
            #   toward white by k        offset k,  floor 0, ceiling 31
            #   back from white to 31-k  offset 0,  floor k, ceiling 31
            #   toward black by k        offset -k, floor 0, ceiling 31
            #   back from black to 31-k  offset 0,  floor 0, ceiling 31 - k
            #
            # Offset, floor and ceiling are each kept 32 higher, in E, D and B, so the sum is never
            # below nought and two unsigned compares hold it. A first loop over the 32 values fills
            # red's table, and a second makes green's and blue's from it, each value moved to where
            # a colour keeps that channel, as #emit_tint_tables keeps them. Neither multiplies.
            def emit_tint_channel_tables(asm, at, tables)
              bias = 32
              red, green, blue = (0...3).map { |channel| tables + (channel * WALK_TABLE_BYTES) }
              asm.label("rt_tint_channels")
              asm.load(:hl, at + TINT_STEPS)
              asm.load(:c, [:hl]) # C = k, read through HL so that A still holds the kind
              asm.load(:e, bias)
              asm.load(:d, :e)
              asm.load(:b, bias + CHANNEL_MAX)
              # One compare tells three ways apart: the kind is toward white (zero), toward black
              # (below it, so carry) or one of the two ways back.
              asm.cp_a(PaletteWalk::TOWARD_WHITE_BY)
              asm.jump_relative(:z, "rt_tint_channels_white")
              asm.jump_relative(:c, "rt_tint_channels_black")
              asm.cp_a(PaletteWalk::TOWARD_BLACK_BACK_BY)
              asm.jump_relative(:z, "rt_tint_channels_black_back")
              asm.load(:a, :e) # back from white: floor = bias + k
              asm.add_a(:c)
              asm.load(:d, :a)
              asm.jump_relative("rt_tint_channels_fill")
              asm.label("rt_tint_channels_white") # offset = bias + k
              asm.load(:a, :e)
              asm.add_a(:c)
              asm.load(:e, :a)
              asm.jump_relative("rt_tint_channels_fill")
              asm.label("rt_tint_channels_black_back") # ceiling = bias + 31 - k
              asm.load(:a, :b)
              asm.sub_a(:c)
              asm.load(:b, :a)
              asm.jump_relative("rt_tint_channels_fill")
              asm.label("rt_tint_channels_black") # offset = bias - k
              asm.load(:a, :e)
              asm.sub_a(:c)
              asm.load(:e, :a)

              asm.label("rt_tint_channels_fill")
              asm.load(:hl, red)
              asm.load(:c, 0) # C = the value
              asm.label("rt_tint_channels_value")
              asm.load(:a, :c)
              asm.add_a(:e)
              asm.cp_a(:d)
              asm.jump_relative(:nc, "rt_tint_channels_floored")
              asm.load(:a, :d)
              asm.label("rt_tint_channels_floored")
              asm.cp_a(:b)
              asm.jump_relative(:c, "rt_tint_channels_held")
              asm.load(:a, :b)
              asm.label("rt_tint_channels_held")
              asm.sub_a(bias)
              asm.load([:hli], :a)
              asm.inc(:c)
              asm.bit(5, :c) # set once C reaches 32, the values in a table
              asm.jump_relative(:z, "rt_tint_channels_value")

              # HL is now at green's table, which follows red's in the same page.
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.load(:l, red & 0xFF)
              asm.load(:bc, blue)
              asm.label("rt_tint_channels_moved")
              asm.load(:a, [:hl])
              2.times { asm.add_a(:a) }
              asm.load([:bc], :a)
              asm.inc(:c)
              asm.load(:a, [:hli])
              3.times { asm.rrca }
              asm.load([:de], :a)
              asm.inc(:e)
              asm.load(:a, :l)
              asm.cp_a(green & 0xFF)
              asm.jump_relative(:nz, "rt_tint_channels_moved")
              asm.ret
            end

            # rt_tint_colors: the colours from DE walked into the copy at HL, until HL's low byte is
            # the one at +end_at+; B holds the tables' page, so C alone picks the byte read. A colour
            # is two bytes, low first: GGGRRRRR, then 0BBBBBGG. Its high byte is written first, blue's
            # part and then green's top two bits; then the low byte, green's low three bits and red.
            def emit_tint_colors(asm, tables, end_at)
              red, green, blue = (0...3).map { |channel| (tables + (channel * WALK_TABLE_BYTES)) & 0xFF }
              asm.label("rt_tint_colors")
              asm.inc(:de)
              asm.load(:a, [:de]) # the high byte
              2.times { asm.rrca }
              asm.and_a(CHANNEL_MAX)
              asm.add_a(blue)
              asm.load(:c, :a)
              asm.load(:a, [:bc])
              asm.inc(:hl)
              asm.load([:hl], :a)
              # Green's number: its top two bits from the high byte, its low three from the low one.
              asm.load(:a, [:de])
              asm.and_a(3)
              3.times { asm.rlca }
              asm.load(:c, :a)
              asm.dec(:de)
              asm.load(:a, [:de]) # the low byte
              asm.swap(:a)
              asm.rrca
              asm.and_a(7)
              asm.or_a(:c)
              asm.add_a(green)
              asm.load(:c, :a)
              asm.load(:a, [:bc])
              asm.load(:c, :a)
              asm.and_a(3)
              asm.or_a([:hl])
              asm.load([:hld], :a)
              asm.load(:a, :c)
              asm.and_a(0xE0)
              asm.load([:hl], :a)
              asm.load(:a, [:de])
              asm.and_a(CHANNEL_MAX)
              asm.add_a(red)
              asm.load(:c, :a)
              asm.load(:a, [:bc])
              asm.or_a([:hl])
              asm.load([:hli], :a)
              asm.inc(:hl)
              2.times { asm.inc(:de) }
              asm.load_high(:a, end_at)
              asm.cp_a(:l)
              asm.jump_relative(:nz, "rt_tint_colors")
              asm.ret
            end
          end
        end
      end
    end
  end
end
