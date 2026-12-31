# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # The picture: the backgrounds and the sprites, set up at power-on and copied to the
          # console in the vertical blank after each pass.
          #
          # What the console is told to draw. Mode 1 (BGMODE): two background layers of sixteen-colour
          # tiles (BG1 in front of BG2) and a third of four-colour tiles (BG3), and 128 sprites over
          # all of them. Video RAM, 32K words, is laid out once:
          #
          #   $0000-$3FFF  the backgrounds' tiles, 1024 of them (16 words each)
          #   $4000-$4FFF  BG1's map, up to 64×64 cells (a word each)
          #   $5000-$5FFF  BG2's map
          #   $6000-$7FFF  the sprites' tiles, 512 of them
          #
          # The third layer holds a status bar or a background held above a row shown beside two other
          # backgrounds, or a status bar beside a sprite behind a background (+third_layer+,
          # Lowering::Picture.third_layer?), and is left off in every other game. Its map
          # is the last 1K words of the backgrounds' tiles, $3C00-$3FFF, a bar's 32×32 cells, so
          # such a game has 960 tiles of sixteen colours. Its tiles are read from $0000 too, 8 words
          # each, two to one of the others' places (Art::BAR_TILE_BYTES). Retail games keep it apart:
          # Super Bomberman, whose stages show the bar there over an arena and an overlay on the
          # other two (BGMODE $39, BG3SC $5A, BG34NBA $44), has its tiles at $4000 and its map at
          # $5800, beside two maps of 32×32; ours are up to 64×64 and take that room. Its title shows
          # BG1, BG2 and the sprites alone (TM $13). The bar's cells are drawn low and BGMODE's
          # third-layer bit is left clear, so the bar is behind every sprite, as the interpreter draws
          # it; the line table below hides the other two layers on its rows.
          #
          # What the game changes is kept in work RAM and copied in the blank (rt_upload): the
          # sprite table, written whole every pass a game places its sprites (a shadow of the
          # console's 544 bytes); a map put up, copied whole from the cartridge; single cells
          # changed (a queue of them); and where each layer is scrolled to. The console takes video
          # RAM and the sprite table only while it is not drawing, so it is all copied in the blank
          # with the screen on, as much as each blank has room for (Blank): a copy too long for one
          # blank (a map of 64×64 cells is 8K, or many cells) arrives over several, with the old
          # picture still up, and the pass is marked as shown once it is all there (Runtime::Frame's
          # SHOWN). The screen is never switched off for it, so no frame is black. A map arriving
          # over several blanks shows its first pieces before the rest.
          #
          #   rt_picture_start     at power-on: the registers, the tiles and the colours
          #   rt_picture_prepare   at the end of every pass, before the wait: a painted screen's
          #                        runs of tiles to send (Paint's rt_paint_prepare), nothing else
          #   rt_upload_whole      the first pass, with the screen still off
          #   rt_upload            what the pass changed, in the blank
          #   rt_sprites_begin     ready for a pass's sprites
          #   rt_sprite_place      one sprite placed: its pieces into the sprite table
          #   rt_sprites_end       the entries the last pass wrote and this one did not, hidden
          #   rt_background_put_up   a map onto a layer, from its corner (or keeping its scroll)
          #   rt_background_scroll   where a layer's view sits
          #   rt_set_cell          one cell of a layer's map changed
          #   rt_map_place_next    a map put up goes to its layer's other place (SNES::MapPlaces)
          #   rt_bar_place         a status bar's top put at a row (a game with a status bar)
          #   rt_bends_prepare     at the end of every pass: the line tables of the backgrounds bent
          #                        row by row, from the rows the game worked out (a game with bends)
          #   rt_tile_run_copy     a run's list made into its tiles, for the next blank (a game that
          #                        paints tiles from lists)
          #
          # A status bar is one of the two layers, shown from its top row to the bottom of the screen
          # and hidden above it, while the other layer is shown above it and hidden below. Which
          # layers the console draws is TM, one register for the whole screen; but the copying
          # engine can write a register a line at a time as the picture is drawn (HDMA), from a short
          # table: so channel 1 writes TM from a table of two or three steps, each a count of lines and
          # the value for them — the field's layer and the sprites down to the bar's top, then the
          # bar's layer and the sprites (BAR_TABLE). A step counts 127 lines at most, so a top lower
          # than that takes two. The bar's layer is scrolled up by its top, so its first row is there,
          # and its rows past its map show the backdrop: tile 0 is see-through. The table is made in
          # the blank, with the scroll, so the two always agree.
          #
          # A background bent row by row (`scroll_each_row`) is the same engine writing the layer's
          # scroll across, BGnHOFS, on every line (channel 2 for BG1, 3 for BG2). The game works out
          # each row's offset at every frame boundary, for the frame after, into the layer's
          # BEND_OFFSETS (Lowering::Picture#emit_bends); as the pass ends, each row's offset and the
          # layer's scroll, as the pass left it, go into a line table (rt_bends_prepare): two steps
          # of 112 lines each, each line two bytes, the register written twice, low byte then high.
          # There are two tables for each layer, and the blank switches the channel to the one just
          # made, so a pass whose copy takes several blanks never shows a table half made.
          #
          # Tiles painted from a list (a run, Builder::TileRuns) hold their pixels as the game writes
          # them: a byte is two pixels, the left one in the low four bits, a tile eight rows of four
          # bytes. The console keeps a tile's pixels in planes (SNES::Art#tile_bytes): for each row,
          # bit 0 of each of its eight pixels in one byte and bit 1 in the next, the leftmost pixel in
          # the top bit, and the same for bits 2 and 3 sixteen bytes on. So a copy takes each pixel's
          # four bits apart into four bytes, shifting one bit into each in turn (rt_tile_run_copy),
          # into the run's place in work RAM; the blank then copies that to the run's tiles in video
          # RAM. Each run's palette has its colours at the places the game named (SNES::Art#run_palette).
          module Picture
            BG_TILES = 0x0000
            LAYER_MAPS = [0x4000, 0x5000].freeze
            THIRD_LAYER_MAP = 0x3C00
            LAYER_PLACES = 3 # The layers that can have a map
            # TM's bit for the third layer: a bar there and the sprites over it.
            THIRD_LAYER_SHOWN = 0x04
            SPRITE_TILES = 0x6000
            SPRITE_UPPER_BITS = 512 # Where the upper table starts, after 128 entries of four bytes
            # A byte of the upper table with every entry's size bit set (the larger of the two
            # sizes OBSEL names), and with every entry's ninth bit of across set.
            ALL_SIZE_BITS = 0xAA
            ALL_ACROSS_BITS = 0x55

            # The sprite table's shadow (544 bytes: 128 rows of four, then 32 bytes of each row's two
            # top bits), and the sprites the game placed in its last pass, for a reader: how many,
            # then for each, whose (SpriteNames's number), which picture, and where.
            SHADOW_OAM = "rt shadow oam"
            DRAWN = "rt drawn"
            DRAWN_END = "rt drawn end"   # Where the next sprite's record goes, in bytes
            # A record: after the count, DRAWN_BYTES a sprite. A reader reads whose, the picture and
            # the place; the rest is what a later pass compares with.
            DRAWN_BYTES = 16
            NOTE_WHOSE = 2
            NOTE_PICTURE = 4
            NOTE_X = 6
            NOTE_Y = 8
            NOTE_END = 10      # Where its call left NEXT_ENTRY_AT
            NOTE_PRIORITY = 12 # The bits flipped for its priority, in a game with sprites behind
            NOTED_FAR = 0x8000 # The picture's top bit, on a place no later call may match
            NOTES_OPEN = 0x8000 # The count's top bit, while a pass is writing its notes
            COMPARING = 0x8000 # DRAWN_END's top bit, in a comparing pass
            TALLYING = 0x4000  # Its next bit, in a writing pass that counts the sprites standing
            CURSOR_OFFSET = TALLYING - 1 # DRAWN_END without them
            WRITING_PASSES_A_TALLY = 4 # One writing pass in this many counts them: a power of two
            LEAST_STILL_TALLIES = 2 # Tallies running with sprites standing before a pass compares
            MOST_STILL_BACKOFF = 30 # The most further tallies asked after comparing did not pay
            PAID_SPELL_PASSES = 3   # Comparing passes with sprites standing that pay for a spell
            COMPARE_END = "rt compare end"     # The notes a comparing pass trusts end here
            # This pass's sprites at the place noted in a tallying pass, and away from it in a
            # comparing one, so that neither's usual call counts.
            PLACE_TALLY = "rt place tally"
            # This comparing pass's sprites written though they stand where they stood.
            REWRITTEN_TALLY = "rt rewritten tally"
            WRITING_PASSES = "rt writing passes" # Counted round, to pick the ones that tally
            STILL_PASSES = "rt still passes"   # Tallies running with at least half of them so
            STILL_BACKOFF = "rt still backoff" # Further tallies asked before comparing again
            # This spell's comparing passes with them standing, up to PAID_SPELL_PASSES; one past it
            # after a pass that wrote most of them where they stood.
            SPELL_PASSES = "rt spell passes"
            ENTRY_BITS = "rt entry bits"       # Each entry's upper bits, in a comparing pass
            MOST_SPRITES = 128
            # Where the lowest entry written starts in the table, four bytes an entry. Entries are
            # handed out counting down: the back-most sprite is placed first, in the last entry,
            # since the console draws a lower entry in front.
            NEXT_ENTRY_AT = "rt next entry" # The pass's
            LAST_ENTRY_AT = "rt last entry" # The pass before it
            # Each layer's state: where the map to copy is (three bytes and a spare), how many bytes,
            # whether a copy is waiting, its map register, its grid's columns, and its scroll.
            LAYERS = "rt layers"
            LAYER_SOURCE = 0
            LAYER_BYTES = 4
            LAYER_PENDING = 6
            LAYER_SC = 8
            LAYER_COLUMNS = 10
            LAYER_SCROLL_X = 12
            LAYER_SCROLL_Y = 14
            LAYER_STATE_BYTES = 16
            # Cells changed since the last blank: how many, then each its video RAM address and word
            # (a table, so right after the count unless the build put the tables far). Must stay in
            # that order, address then word: the blank copies the entries straight to VMADD and
            # VMDATA (#emit_cells_upload).
            CELLS = "rt cells"
            CELL_ENTRIES = "rt cell entries"
            MOST_CELLS = 256
            # The most of the queue sent on one look at the line: 64 cells, two lines of the copying
            # engine's time with its setting up, inside the lines Blank::LINES_FOR_CELLS keeps.
            CELL_PIECE_BYTES = 256
            # The most of a map copied at once: a quarter of a 64×64 map, half of what a blank holds.
            MAP_PIECE = 2048
            # The lines of the blank allowed for setting the cell copies going, besides their bytes.
            CELL_SETUP_LINES = 1
            # The console's own two tables sent in the blank: the sprite table and the colors.
            SPRITE_TABLE_BYTES = 544
            COLOR_TABLE_BYTES = 512
            # A status bar's top row, its layer, whether either changed since the last blank, and the
            # table of lines the copying engine's channel 1 writes TM from (see the top).
            BAR = "rt bar"
            BAR_TOP = 0
            BAR_LAYER = 2
            BAR_CHANGED = 4
            BAR_TABLE = 6
            BAR_BYTES = BAR_TABLE + 8
            # What BAR_CHANGED holds when the bar has left the screen, and not moved (rt_bar_gone).
            BAR_LEAVES = 2
            # In a game that tells its bar to cover sprites: whether it does. The table then leaves
            # the sprites out of TM from the bar down, so the console draws none on those lines.
            BAR_COVERS = "rt bar covers"
            # Kept in a game that holds a background above a row, whose runtime then makes the table
            # that way round (#emit_background_held_above).
            ROW_HELD = "rt row held"
            # Kept in a game that shows a background alone above its row on BG1 or BG2, or one alone
            # without sprites on any layer (Lowering::Picture.alone_flag_in_line_table?): how alone the
            # one held now is (Nodes::Background#shown_above_row), which the line table reads as it is
            # made: every layer above the row, its layer and the sprites (`alone: true`), or its layer
            # alone (`alone: :without_sprites`, SHOWN_WITHOUT_SPRITES).
            ROW_HELD_ALONE = "rt row held alone"
            SHOWN_WITHOUT_SPRITES = Nodes::Background::SHOWN_WITHOUT_SPRITES
            BAR_CHANNEL = 0x10 # Channel 1's registers, past channel 0's
            # Which layers TM shows on a tiled screen: BG1 and BG2 (a bit each) and the sprites.
            LAYERS_SHOWN = 0x13
            SPRITES_SHOWN = 0x10
            # The most lines one step of the table counts.
            MOST_STEP_LINES = 127
            SCREEN_HEIGHT = 224
            SCREEN_WIDTH = 256
            # The channels the copying engine writes registers on a line at a time, a bit each, as
            # HDMAEN takes them: the bar's, the bends' and the boxes' (BackgroundBox) share the
            # register, so it is written from here whole.
            HDMA_CHANNELS = "rt hdma channels"
            # A bent layer's rows (a word each, the screen's height of them), its two line tables, and
            # for each layer which of its two the channel reads (0 or 1).
            # The video memory address rt_set_cell works out for the cell at +column+ and +row+ of
            # +layer+'s map, for a row in its first 32 (below them the address hangs on how wide the
            # map put up is): the layer's map start, the second screen of 32×32 across for a column
            # from 32, then the row and column in that screen, a word a cell (fullsnes, "SNES PPU
            # Background", BGnSC).
            def self.cell_address(layer, column, row, third_layer:)
              raise ArgumentError, "row #{row} is past the first 32" unless (0...32).cover?(row)

              start = if layer.zero? then LAYER_MAPS[0]
                      elsif layer == 1 || !third_layer then LAYER_MAPS[1]
                      else THIRD_LAYER_MAP
                      end
              start + (row * 32) + (column & 31) + (column.anybits?(32) ? 1024 : 0)
            end

            def self.bend_offsets(layer) = "rt bend offsets #{layer}"
            def self.bend_tables(layer) = "rt bend tables #{layer}"
            BEND_SHOWN = "rt bend shown"
            # A bit for each layer a scene bends while that scene is away, in a game with such a
            # scene: the layer's rows go straight, and the next scene using it shows no bend.
            LAYERS_STRAIGHT = "rt layers straight"
            BEND_STEP_LINES = SCREEN_HEIGHT / 2
            REPEAT = 0x80 # A step's count with this bit: a new value on every line of it
            BEND_TABLE_BYTES = 1 + (BEND_STEP_LINES * 2) + 1 + (BEND_STEP_LINES * 2) + 1
            # A bend that holds one value for whole bands of rows needs no value for every line. A step
            # with no REPEAT bit writes the register once and leaves it for as many lines as it counts,
            # so such a layer's table is a step for each band, three bytes where the other is 450.
            # Its rows hold those steps in place of a word a row: each step BAND_STEP_BYTES, the lines
            # and then the offset, and lines of nought after the last.
            BAND_STEP_BYTES = 4
            MOST_BAND_STEPS = (SCREEN_HEIGHT * 2 / BAND_STEP_BYTES) - 1
            BEND_CHANNELS = [2, 3].freeze
            # Where a run's tiles are made in the console's form, and which runs are owed a copy to
            # video RAM in the next blank (a word each). The lowering's table "art tile runs" holds,
            # for each run, sixteen bytes: its list's place and its staging's (three bytes and a
            # spare each), its first tile's word in video RAM, its tiles, its bytes, and a spare.
            def self.tile_run_staging(number) = "rt tile run #{number}"
            TILE_RUNS_OWED = "rt tile runs owed"
            HELD_STRIP_BYTES = 6 # Bytes, where in video RAM, how far into the picture: a word each

            # The word that gives how far into its table the picture a held run shows starts.
            def self.tile_run_held(number) = "rt tile run #{number} held"

            RUN_ENTRY_BYTES = 16
            RUN_LIST = 0
            RUN_STAGING = 4
            RUN_PLACE = 8
            RUN_TILES = 10
            RUN_BYTES = 12
            # The direct page rt_tile_run_copy works on: the list's bytes and the staging (three bytes
            # and a spare each), the bytes the list holds, the tiles left, the staging's tile, and a
            # row's four planes.
            RunScratch = Data.define(:list, :out, :held, :tiles, :tile, :planes)

            # A sprite hidden: below the screen, where none of its eight rows shows.
            HIDDEN_Y = 224

            # Work RAM's first byte, where the work RAM port counts from.
            WORK_RAM = 0x7E0000

            # How far a piece reaches past its own place, so one test asks every piece of a game
            # about the screen: the width of its largest piece, less one.
            def self.piece_reach(squares) = (squares ? Art::SQUARE : 8) - 1

            # The bytes of one piece in a picture's table: down, across and tile, a word each, and
            # its size bit in a game with squares.
            def self.piece_bytes(squares) = squares ? 8 : 6

            module_function

            # +bar+ for a game with a status bar, +bends+ for one with a background bent row by row,
            # +tile_runs+ the bytes of each run of tiles a game paints from a list.
            # What CGADSUB (low byte) and TS (high byte) are told in the blank, in a game that turns a
            # see-through layer solid or changes its colour math as scenes take over.
            MATH = "rt see-through math"

            # What BGMODE is told in the next blank, in a game with a layer whose scenes show tiles of
            # two sizes: the console's one setting for each layer, told beside the scene's maps.
            TILE_SIZES = "rt tile sizes"
            TILED_MODE = 0x01

            # CGADSUB's bit that halves the sum.
            MATH_HALVES = 0x40

            # CGADSUB's bit that takes the sub screen away from the main screen instead of adding it.
            MATH_SUBTRACTS = 0x80

            # A scene's own sprite tiles, in a game whose sprites do not fit video memory all at once,
            # waiting for the next blank to go in: where they are on the cartridge (three bytes and
            # a spare), how many bytes are left, where the next goes in video memory, and the byte
            # the sprite table is filled with while they go in. A scene whose sprites the frame of
            # its first pass does not show yet has them HELD for that pass's blank: they go in with
            # the next (Lowering::Picture#emit_scene_sprite_tiles).
            SCENE_TILES = "rt scene sprite tiles"
            SCENE_TILES_FROM = 0
            SCENE_TILES_LEFT = 4
            SCENE_TILES_PLACE = 6
            SCENE_TILES_FILL = 8
            SCENE_TILES_HELD = 10
            SCENE_TILES_BYTES = 12

            # The same for its background tiles, where they go, how many bytes and from where.
            SCENE_BACKGROUND_TILES = "rt scene background tiles"

            # INIDISP's bit that turns the picture off, which is also what lets video memory be written
            # on any line.
            DISPLAY_FORCED_OFF = 0x80

            # A row of the sprite table filled with this has every sprite below the bottom of the
            # screen, whatever its size.
            NO_SPRITE_FILL = 0xF0F0

            # The copying engine's mode bit that reads one place over and over.
            DMA_ONE_SOURCE = 0x08

            # In a game with a layer whose map has a second place (SNES::MapPlaces), an entry for
            # each layer: where in video memory the next map goes and its cells are written, where
            # the layer is shown from, and how many words one of its maps takes. The first two
            # differ from a map's being put up until the blank that points the layer at it. An entry
            # is as long as the layer's state (LAYER_STATE_BYTES), so one index finds both.
            MAP_PLACES = "rt map places"
            MAP_PLACE_BYTES = 16
            MAP_PLACE_SHOWN = 2
            MAP_PLACE_WORDS = 4

            # The word +layer+'s own place starts at.
            def layer_map_start(layer) = layer_maps(true).fetch(layer)

            def next_map_place(memory, layer) = memory[MAP_PLACES] + (layer * MAP_PLACE_BYTES)
            def shown_map_place(memory, layer) = next_map_place(memory, layer) + MAP_PLACE_SHOWN

            # A map put up on the layer in R0 goes to the place the layer is not showing.
            def emit_call_next_map_place(asm, placing)
              return if placing.seconds.empty?

              asm.lda(asm.direct(Memory.register(0)))
              asm.jsr(asm.abs("rt_map_place_next"))
            end

            # rt_map_place_next(A = layer), with X kept: the layer's next map goes to the place it
            # is not showing. The cells queued for the place it had go with it, so a cell changed
            # before the map was put up still changes it, as one changed after does. R3 is where
            # the queue ends, R4 the new place, R5 the old one and R6 the words a map there takes.
            def emit_map_place_next(asm, memory, placing)
              r = ->(n) { asm.direct(Memory.register(n)) }
              entry = ->(field) { asm.abs_x(memory[MAP_PLACES] + field) }
              asm.label("rt_map_place_next")
              asm.phx
              placing.seconds.each do |layer, second|
                other = "rt_map_place_next_not_#{layer}"
                asm.cmp(layer)
                asm.bne(other)
                asm.ldx(layer * MAP_PLACE_BYTES)
                asm.lda(layer_map_start(layer) + second) # less the one shown, the other one
                asm.bra("rt_map_place_next_found")
                asm.label(other)
              end
              asm.bra("rt_map_place_next_done")
              asm.label("rt_map_place_next_found")
              asm.sec
              asm.sbc(entry.call(MAP_PLACE_SHOWN))
              asm.cmp(entry.call(0))
              asm.beq("rt_map_place_next_done") # put up twice in one pass
              asm.sta(r.call(4))
              asm.lda(entry.call(0))
              asm.sta(r.call(5))
              asm.lda(r.call(4))
              asm.sta(entry.call(0))
              asm.lda(entry.call(MAP_PLACE_WORDS))
              asm.sta(r.call(6))
              asm.lda(asm.abs(memory[CELLS]))
              asm.beq("rt_map_place_next_done")
              asm.asl # four bytes a cell
              asm.asl
              asm.sta(r.call(3))
              asm.ldx(0)
              asm.label("rt_map_place_next_cell")
              asm.lda(memory.indexed(asm, CELL_ENTRIES))
              asm.sec
              asm.sbc(r.call(5))
              asm.cmp(r.call(6))
              asm.bcs("rt_map_place_next_other_cell")
              asm.adc(r.call(4)) # carry clear, since the branch passed
              asm.sta(memory.indexed(asm, CELL_ENTRIES))
              asm.label("rt_map_place_next_other_cell")
              4.times { asm.inx }
              asm.cpx(r.call(3))
              asm.bcc("rt_map_place_next_cell")
              asm.label("rt_map_place_next_done")
              asm.plx
              asm.rts
            end

            # The maps of the layers a game uses: the third's too in a game with a bar there.
            def layer_maps(third_layer) = third_layer ? [*LAYER_MAPS, THIRD_LAYER_MAP] : LAYER_MAPS

            def reserve(memory, bar: false, row_held: false, alone_flag_in_line_table: false, bends: false, scene_bends: false, tile_runs: [], math_turns: false, bar_covers: false,
                        tile_sizes: false, scene_tiles: false, scene_background_tiles: false, held_runs: {}, third_layer: false,
                        boxes: false, sprites: MOST_SPRITES, map_places_read: false)
              memory.reserve(MAP_PLACES, LAYER_PLACES * MAP_PLACE_BYTES) if map_places_read
              memory.reserve(ROW_HELD, 2) if row_held
              memory.reserve(ROW_HELD_ALONE, 2) if alone_flag_in_line_table
              memory.reserve(SCENE_TILES, SCENE_TILES_BYTES) if scene_tiles
              memory.reserve(SCENE_BACKGROUND_TILES, SCENE_TILES_BYTES) if scene_background_tiles
              memory.reserve(TILE_SIZES, 2) if tile_sizes
              memory.reserve(LAYERS_STRAIGHT, 2) if scene_bends
              memory.reserve(BAR_COVERS, 2) if bar_covers
              memory.reserve(MATH, 2) if math_turns
              memory.reserve(TILE_RUNS_OWED, tile_runs.length * 2) unless tile_runs.empty?
              tile_runs.each_with_index { |bytes, number| memory.reserve_far(tile_run_staging(number), bytes) }
              held_runs.each_key { |number| memory.reserve(tile_run_held(number), 2) }
              memory.reserve(BAR, BAR_BYTES) if bar
              memory.reserve(HDMA_CHANNELS, 2) if bar || bends || boxes
              if bends
                memory.reserve(BEND_SHOWN, LAYER_MAPS.length * 2)
                LAYER_MAPS.each_index do |layer|
                  memory.reserve_far(bend_offsets(layer), SCREEN_HEIGHT * 2)
                  memory.reserve_far(bend_tables(layer), BEND_TABLE_BYTES * 2)
                end
              end
              memory.reserve_far(SHADOW_OAM, 545) # a byte past the table, for the word read at its last
              memory.reserve_far(DRAWN, 2 + (sprites * DRAWN_BYTES))
              memory.reserve(NEXT_ENTRY_AT, 2)
              memory.reserve(LAST_ENTRY_AT, 2)
              memory.reserve(DRAWN_END, 2)
              reserve_left_standing(memory) if sprites.positive?
              memory.reserve(LAYERS, layer_maps(third_layer).length * LAYER_STATE_BYTES)
              memory.reserve(CELLS, 2)
              memory.reserve_table(CELL_ENTRIES, MOST_CELLS * 4)
            end

            # What leaving a sprite that has not changed works with (#emit_sprites).
            def reserve_left_standing(memory)
              tallies = [PLACE_TALLY, REWRITTEN_TALLY]
              spells = [WRITING_PASSES, STILL_PASSES, STILL_BACKOFF, SPELL_PASSES]
              [COMPARE_END, *tallies, *spells].each do |name|
                memory.reserve(name, 2)
              end
              memory.reserve_far(ENTRY_BITS, MOST_SPRITES * 4) # by the entry's offset in the table
            end

            # +work+ is four words of the direct page the routines use. +bar+ for a game with a
            # status bar; +bent+ the layers bent row by row, for a game with bends; +tile_runs+ how
            # many runs of tiles a game paints from lists, and +run_scratch+ RunScratch's places.
            # +see_through+ is the colour math a see-through layer needs, [the layers it mixes, the
            # layers behind them] a bit each, or nil (Lowering::Picture#refuse_unmade_see_through!).
            # +sprite_depths+ for a game with a sprite behind a background: rt_sprite_place takes a
            # sixth number then (Lowering::Picture#sprite_depths). +big_tiles+ is BGMODE's size bits for the
            # layers drawn from 16×16 tiles (Lowering::Picture#big_tile_layers). +sprite_squares+ for a
            # game with sprites' squares of 16×16: each piece carries its size then (Art::Piece#big).
            # +banded+ means the game's bends are kept as steps (Lowering::Picture#bends_by_bands?).
            # +held_hides_sprites+ for a game with a background shown alone without sprites
            # (Lowering::Picture.held_hides_sprites?): the line table can leave the sprites out then.
            # +sprites_over_picture+ for a painted screen with sprites over it (Paint).
            def emit(asm, memory, work:, painted: false, bar: false, bent: [], banded: false, tile_runs: 0, run_scratch: nil, straight_tile_runs: false,
                     see_through: nil, sprite_depths: false, big_tiles: 0, sprite_squares: false, mostly_square: false,
                     changing_colors: false,
                     math_turns: false, scene_bars: false, held_runs: {}, third_layer: false, held_hides_sprites: false,
                     sprites_over_picture: false, cells_dropped: false, sprites: MOST_SPRITES, big_maps: false, map_placing: nil)
              emit_start(asm, memory, painted, see_through, big_tiles, changing_colors, math_turns, third_layer,
                         sprites_over_picture: sprites_over_picture, map_placing: map_placing)
              emit_see_through_math(asm, memory) if math_turns
              emit_scene_tiles_noted(asm, memory) if memory.reserved?(SCENE_TILES)
              emit_scene_background_tiles_noted(asm, memory) if memory.reserved?(SCENE_BACKGROUND_TILES)
              emit_sprites(asm, memory, work, sprites: sprites, depths: sprite_depths, squares: sprite_squares,
                                              mostly_square: mostly_square)
              emit_backgrounds(asm, memory, work, third_layer, cells_dropped, big_maps: big_maps, map_placing: map_placing)
              emit_bar(asm, memory, scene_bars: scene_bars) if bar
              emit_bends_prepare(asm, memory, work, bent, banded) unless bent.empty?
              emit_tile_run_copy(asm, memory, run_scratch) if tile_runs.positive?
              emit_tile_run_straight(asm, memory, run_scratch) if straight_tile_runs
              emit_upload(asm, memory, work, painted, bar, bent, tile_runs, math_turns, scene_bars, held_runs, third_layer,
                          held_hides_sprites, big_maps: big_maps, map_placing: map_placing)
              asm.label("rt_picture_prepare")
              asm.jsr(asm.abs("rt_stream_prepare")) if big_maps
              if painted
                asm.jml(asm.long("rt_paint_prepare"))
              elsif !bent.empty?
                asm.jml(asm.long("rt_bends_prepare"))
              else
                asm.rtl
              end
            end

            # The registers, then the tiles and the colours copied in while the screen is off — or,
            # for a +painted+ screen, Runtime::Paint's, and with +sprites_over_picture+ the sprites'.
            def emit_start(asm, memory, painted, see_through = nil, big_tiles = 0, changing_colors = false, math_turns = false,
                           third_layer = false, sprites_over_picture: false, map_placing: nil)
              h = Console::SNESHardware
              asm.label("rt_picture_start")
              # WRIO's top bit lets a read of SLHV latch the line the picture is on, which the copy
              # in the blank reads to know how much of the blank is left (Blank). It is the bit's
              # power-on value, which Boot clears.
              asm.sep(0x20)
              asm.lda(0x80)
              asm.sta(asm.abs(h::WRIO))
              asm.rep(0x20)
              if painted
                asm.jsl(asm.long("rt_paint_start"))
                emit_sprites_over_picture_start(asm) if sprites_over_picture
                asm.jsl(asm.long("rt_sprites_begin"))
                asm.jml(asm.long("rt_sprites_end"))
                return
              end

              asm.sep(0x20)
              asm.lda(TILED_MODE | big_tiles) # mode 1, every tile 8×8 but on the layers of +big_tiles+
              asm.sta(asm.abs(h::BGMODE))
              asm.sta(asm.abs(memory[TILE_SIZES])) if memory.reserved?(TILE_SIZES)
              asm.stz(asm.abs(h::BG12NBA)) # both layers' tiles at $0000
              asm.stz(asm.abs(h::BG34NBA)) if third_layer # and the third's
              asm.lda(SPRITE_TILES >> 13) # sprites' tiles at $6000, the next 256 straight after; 8×8 and 16×16
              asm.sta(asm.abs(h::OBSEL))
              layer_maps(third_layer).each_with_index do |at, layer|
                asm.lda((at >> 10) << 2)
                asm.sta(asm.abs(h::BG1SC + layer))
              end
              if map_placing&.read?
                asm.rep(0x20)
                layer_maps(third_layer).each_with_index do |at, layer|
                  asm.lda(at)
                  asm.sta(asm.abs(next_map_place(memory, layer)))
                  asm.sta(asm.abs(shown_map_place(memory, layer)))
                  asm.lda(map_placing.words.fetch(layer))
                  asm.sta(asm.abs(next_map_place(memory, layer) + MAP_PLACE_WORDS))
                end
                asm.sep(0x20)
              end
              asm.lda(0x13) # BG1, BG2 and the sprites on the main screen
              asm.sta(asm.abs(h::TM))
              emit_see_through(asm, memory, see_through, math_turns) if see_through
              asm.rep(0x20)
              emit_dma_to_vram(asm, BG_TILES, "art background tiles", "art background tiles bytes")
              emit_dma_to_vram(asm, SPRITE_TILES, "art sprite tiles", "art sprite tiles bytes")
              # The colours: 256 of them, from colour 0.
              asm.sep(0x20)
              asm.stz(asm.abs(h::CGADD))
              asm.rep(0x20)
              emit_dma(asm, h::DMA_TO_ONE_PORT, h::CGDATA, asm.imm("art colors"), asm.bank_of("art colors"), 512)
              asm.jsl(asm.long("rt_colors_start")) if changing_colors
              asm.jsl(asm.long("rt_sprites_begin"))
              asm.jsl(asm.long("rt_sprites_end"))
              asm.rtl
            end

            # Sprites over a painted picture (Paint, "sprites over the picture"): their tiles from
            # OBSEL's base at $6000 with the second 256 straight after, 8×8 and 16×16 as on a tiled
            # screen; the painted layer and the sprites on the main screen; and the sprites' tiles
            # copied to the last of video RAM. With the screen off, before the first pass is shown.
            def emit_sprites_over_picture_start(asm)
              h = Console::SNESHardware
              asm.sep(0x20)
              asm.lda(SPRITE_TILES >> 13)
              asm.sta(asm.abs(h::OBSEL))
              asm.lda(0x01 | SPRITES_SHOWN)
              asm.sta(asm.abs(h::TM))
              asm.rep(0x20)
              emit_dma_to_vram(asm, Paint::SPRITE_TILES_AT, "art sprite tiles", "art sprite tiles bytes")
            end

            # A layer half see-through (8-bit A): the layers behind it on the sub screen as well (TS);
            # colour math adding the sub screen rather than the fixed colour (CGWSEL bit 1); and, on
            # the see-through layer's own pixels alone, adding and halving the sum (CGADSUB: bit 6
            # halves, the low bits name the layers, bit 7 left clear adds). The sprites are not named,
            # so a sprite in front stays solid. Where the sub screen shows nothing the console adds
            # the fixed colour unhalved, which is why the build wants a background covering the
            # screen behind the layer.
            #
            # A layer added to what is behind it is the same with bit 6 clear, and one that takes what is
            # behind away (`subtract: true`) sets bit 7, halved or not: the sub screen is taken from the
            # main screen a channel at a time, and a channel stops at nothing. A game can turn that
            # off and on again: CGADSUB takes the number it was last told, from the blank, so the
            # layer turns solid between two pictures (+math_turns+, rt_see_through_math). TS is told
            # again from the same place, so a game with a see-through layer on each of several
            # screens has each screen's layers mixed and behind as that screen arrives.
            def emit_see_through(asm, memory, see_through, math_turns)
              h = Console::SNESHardware
              mixed, behind = see_through
              asm.lda(behind)
              asm.sta(asm.abs(h::TS))
              asm.sta(asm.abs(memory[MATH] + 1)) if math_turns
              asm.lda(0x02)
              asm.sta(asm.abs(h::CGWSEL))
              asm.lda(mixed)
              asm.sta(asm.abs(h::CGADSUB))
              asm.sta(asm.abs(memory[MATH])) if math_turns
            end

            # rt_see_through_math(math): what CGADSUB (the low byte) and TS (the high byte) are told
            # in the next blank.
            def emit_see_through_math(asm, memory)
              asm.label("rt_see_through_math")
              asm.lda(asm.direct(Memory.register(0)))
              asm.sta(asm.abs(memory[MATH]))
              asm.rtl
            end

            # rt_scene_sprite_tiles(tiles, bytes, place): the tiles a scene taking over keeps to itself,
            # for the next blank (#emit_scene_tiles_upload).
            def emit_scene_tiles_noted(asm, memory)
              at = memory[SCENE_TILES]
              asm.label("rt_scene_sprite_tiles")
              asm.lda(asm.direct(Memory.register(0)))
              asm.sta(asm.abs(at + SCENE_TILES_FROM))
              asm.lda(asm.direct(Memory.register(0) + 2))
              asm.sta(asm.abs(at + SCENE_TILES_FROM + 2))
              asm.lda(asm.direct(Memory.register(1)))
              asm.sta(asm.abs(at + SCENE_TILES_LEFT))
              asm.lda(asm.direct(Memory.register(2)))
              asm.sta(asm.abs(at + SCENE_TILES_PLACE))
              asm.lda(NO_SPRITE_FILL)
              asm.sta(asm.abs(at + SCENE_TILES_FILL))
              asm.stz(asm.abs(at + SCENE_TILES_HELD))
              asm.rtl
            end

            # In the blank after a scene takes over: its own tiles over the last scene's, a piece of
            # MAP_PIECE bytes at a time, however many blanks that takes (rt_blank_room waits for the
            # next), which is a pass that runs late. The sprites shown meanwhile would be drawn from
            # tiles that are changing under them, so the sprite table goes empty first, and the
            # table the pass made goes in with the rest of its picture as the last piece is in. Held
            # tiles wait for the next blank, the leaving scene's sprites shown from the tiles still in.
            def emit_scene_tiles_upload(asm, memory, work)
              h = Console::SNESHardware
              at = memory[SCENE_TILES]
              asm.lda(asm.abs(at + SCENE_TILES_LEFT))
              asm.branch_long(:beq, "rt_upload_scene_tiles_done")
              asm.lda(asm.abs(at + SCENE_TILES_HELD))
              asm.beq("rt_upload_scene_tiles_go")
              asm.stz(asm.abs(at + SCENE_TILES_HELD))
              asm.brl("rt_upload_scene_tiles_done")
              asm.label("rt_upload_scene_tiles_go")
              asm.lda(544)
              asm.jsr(asm.abs("rt_blank_room"))
              asm.stz(asm.abs(h::OAMADDL))
              fill = memory[SCENE_TILES] + SCENE_TILES_FILL
              emit_dma(asm, h::DMA_TO_ONE_PORT | DMA_ONE_SOURCE, h::OAMDATA, asm.imm(fill & 0xFFFF), fill >> 16, 544)
              emit_scene_tile_pieces(asm, at, work, "rt_upload_scene_tiles")
              asm.label("rt_upload_scene_tiles_done")
            end

            # rt_scene_background_tiles(table): the tiles a scene taking over keeps to itself, for the
            # next blank. The table holds where they are on the cartridge, how many bytes and where they
            # go in video memory, since a scene's list is not finished as its arrival is written.
            def emit_scene_background_tiles_noted(asm, memory)
              at = memory[SCENE_BACKGROUND_TILES]
              asm.label("rt_scene_background_tiles")
              [SCENE_TILES_FROM, SCENE_TILES_FROM + 2, SCENE_TILES_LEFT, SCENE_TILES_PLACE].each do |field|
                asm.ldy(field)
                asm.lda(asm.ind_long_y(Memory.register(0)))
                asm.sta(asm.abs(at + field))
              end
              asm.rtl
            end

            # First of all in the blank after a scene takes over: its own background tiles over the
            # last scene's. The maps on the screen are drawn from those tiles, so the picture goes
            # off, as a Super Nintendo's own games turn it off to load a screen, and stays off until
            # the pass's whole picture has gone in (Frame's rt_show_pass turns it on). With it off
            # video memory takes writes on any line, so the copy need not wait for a blank, which
            # Blank's routines are told by the display being off.
            def emit_scene_background_tiles_upload(asm, memory, work)
              h = Console::SNESHardware
              at = memory[SCENE_BACKGROUND_TILES]
              asm.lda(asm.abs(at + SCENE_TILES_LEFT))
              asm.branch_long(:beq, "rt_upload_scene_background_tiles_done")
              asm.sep(0x20)
              asm.lda(DISPLAY_FORCED_OFF)
              asm.sta(asm.abs(h::INIDISP))
              asm.rep(0x20)
              asm.lda(asm.abs(memory[Frame::DISPLAY_ON]))
              asm.pha
              asm.stz(asm.abs(memory[Frame::DISPLAY_ON]))
              emit_scene_tile_pieces(asm, at, work, "rt_upload_scene_background_tiles_pieces")
              asm.label("rt_upload_scene_background_tiles_pieces_done")
              asm.pla
              asm.sta(asm.abs(memory[Frame::DISPLAY_ON]))
              asm.label("rt_upload_scene_background_tiles_done")
            end

            # What is left at +at+ (a SCENE_TILES record), a piece of MAP_PIECE bytes at a time, as the
            # blanks have room. +name+ the labels' start; it leaves by #{name}_done.
            def emit_scene_tile_pieces(asm, at, work, name)
              h = Console::SNESHardware
              asm.label("#{name}_piece")
              asm.lda(asm.abs(at + SCENE_TILES_LEFT))
              asm.branch_long(:beq, "#{name}_done")
              asm.cmp(MAP_PIECE)
              asm.bcc("#{name}_bytes")
              asm.lda(MAP_PIECE)
              asm.label("#{name}_bytes")
              asm.sta(asm.direct(work))
              asm.jsr(asm.abs("rt_blank_room"))
              asm.lda(asm.direct(work))
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.lda(asm.abs(at + SCENE_TILES_PLACE))
              asm.sta(asm.abs(h::VMADDL))
              asm.lda(asm.abs(at + SCENE_TILES_FROM))
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.sep(0x20)
              asm.lda(asm.abs(at + SCENE_TILES_FROM + 2))
              asm.sta(asm.abs(h::DMA_BASE + h::A1B))
              asm.lda(h::DMA_TO_TWO_PORTS)
              asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
              asm.lda(h::VMDATAL & 0xFF)
              asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
              asm.lda(asm.abs(at + SCENE_TILES_FROM))
              asm.clc
              asm.adc(asm.direct(work))
              asm.sta(asm.abs(at + SCENE_TILES_FROM))
              asm.lda(asm.direct(work))
              asm.lsr # a word of video RAM for every two bytes
              asm.clc
              asm.adc(asm.abs(at + SCENE_TILES_PLACE))
              asm.sta(asm.abs(at + SCENE_TILES_PLACE))
              asm.lda(asm.abs(at + SCENE_TILES_LEFT))
              asm.sec
              asm.sbc(asm.direct(work))
              asm.sta(asm.abs(at + SCENE_TILES_LEFT))
              asm.jmp(asm.abs("#{name}_piece"))
            end

            # A scroll register written with the 16-bit number in A: its low byte, then its high.
            def emit_scroll_register(asm, register)
              asm.sep(0x20)
              asm.sta(asm.abs(register))
              asm.xba
              asm.sta(asm.abs(register))
              asm.rep(0x20)
            end

            # Channel 0 copying from the cartridge to video RAM at +word_address+: +label+'s bytes,
            # as many as the word at +count_label+ holds (none for nought).
            def emit_dma_to_vram(asm, word_address, label, count_label)
              h = Console::SNESHardware
              skip = "#{label} none"
              asm.lda(asm.long(count_label))
              asm.beq(skip)
              asm.tax
              asm.lda(word_address)
              asm.sta(asm.abs(h::VMADDL))
              asm.txa
              emit_dma(asm, h::DMA_TO_TWO_PORTS, h::VMDATAL, asm.imm(label), asm.bank_of(label), nil)
              asm.label(skip)
            end

            # Channel 0 copying to the picture chip's port +port+ in +mode+, from +source+ (an
            # immediate operand for the low 16 bits) in bank +bank+ (an immediate operand), +count+
            # bytes — or as many as A holds, for nil.
            def emit_dma(asm, mode, port, source, bank, count)
              h = Console::SNESHardware
              asm.sta(asm.abs(h::DMA_BASE + h::DASL)) if count.nil?
              unless count.nil?
                asm.lda(count)
                asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              end
              asm.lda(source)
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.sep(0x20)
              asm.lda(bank)
              asm.sta(asm.abs(h::DMA_BASE + h::A1B))
              asm.lda(mode)
              asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
              asm.lda(port & 0xFF)
              asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
            end

            # +bytes+ of work RAM from +address+ (24 bits) all the byte at +label+, by the copying
            # engine's channel 0 sending that one byte (DMA_FIXED_SOURCE) to the work RAM port,
            # which moves on by itself. The port counts work RAM's 128K from nought, $7E:0000, in 17
            # bits. The engine moves a byte in one of the processor's slow cycles, where a loop of
            # 16-bit stores takes eight of them a byte. Painting clears its maps this way, and a list
            # declared full of nought its slots (Lowering#emit_list_new).
            def emit_fill_work_ram(asm, address, bytes, label)
              h = Console::SNESHardware
              offset = address - WORK_RAM
              asm.lda(offset & 0xFFFF)
              asm.sta(asm.abs(h::WMADDL))
              asm.sep(0x20)
              asm.lda(offset >> 16)
              asm.sta(asm.abs(h::WMADDL + 2))
              asm.rep(0x20)
              emit_dma(asm, h::DMA_TO_ONE_PORT | h::DMA_FIXED_SOURCE, h::WMDATA, asm.imm(label), asm.bank_of(label), bytes)
            end

            # SPRITES. A pass calls rt_sprites_begin, rt_sprite_place for each sprite it shows, the
            # back-most first, and rt_sprites_end. rt_sprite_place(poses, pose, x, y, whose) places
            # one: +poses+ is the 24-bit place of the sprite's table of pictures (how many, then
            # each picture's number), +pose+ which of them it shows — none for a number outside the
            # table — and +whose+ the sprite's number for a reader (SpriteNames); in a game with
            # sprites among the backgrounds, a sixth number flips each piece's priority bits. Each
            # piece of the picture is an entry of the table, at the sprite's place plus the piece's
            # own; a piece wholly off the screen is not written, and nor is any piece once the
            # table's 128 entries are used.
            #
            # ### Where a piece is on the screen
            #
            # An entry's place is nine bits across and eight down, and both come round: a piece at
            # -3 across is kept as 509, which the console draws three columns off the left edge, and
            # one at -3 down as 253, which it draws with its top three rows above the screen. So a
            # piece that reaches the screen is written as its place's low bits, and one that does
            # not is not written at all, where coming round would show it somewhere else.
            #
            # A square of 16×16 reaches eight pixels further, so with +squares+ every piece is asked
            # about that reach. A small piece just off an edge then takes an entry and draws
            # nothing, which is a few entries at worst for what the squares save.
            #
            # ### An entry's two bits in the upper table
            #
            # They are its size and across's ninth bit, four entries to a byte, and reading,
            # changing and writing that byte for each entry is most of a second piece's work. So a
            # pass starts with every byte as most entries will want it, sizes all square with
            # +mostly_square+ and all small without, and only an entry that differs changes its own,
            # flipping the bits it differs in. A piece's size in its picture's table is those bits,
            # in all four places of a byte, and a table in the cartridge picks the entry's own place
            # out of them with nothing shifted.
            #
            # +sprites+ is the most a pass can place (Carries#sprites), which the notes hold.
            #
            # ### Leaving a sprite that has not changed
            #
            # A sprite that stands still is in the table already, so writing it again is work for
            # nothing. What a pass notes of each call for a reader — whose, which picture, where —
            # is also what a later pass can compare with. A call whose picture, place and priority
            # are those of the same call a pass ago, with the table standing where that call found
            # it, would write the very entries that are there: nothing is written, and the next
            # entry becomes the one where that call ended. So each note holds where its call ended,
            # and once a call ends somewhere else, every call after it writes as usual.
            #
            # Comparing is work of its own, which a pass whose sprites all move would pay for
            # nothing. So a pass compares only once the sprites have stood for a while, and a
            # writing pass costs about what it would with no comparing at all: one in
            # WRITING_PASSES_A_TALLY is a tallying pass, which counts the sprites at the place noted
            # by the pass before, and the rest only note. After LEAST_STILL_TALLIES tallies running
            # with at least half of the sprites standing, passes compare, until one finds fewer.
            #
            # A sprite can stand and be written all the same: it shows another picture, a call
            # before it ended somewhere else, or it is left of the screen, where no place is left
            # alone. A comparing pass counts those too (REWRITTEN_TALLY), and one that wrote at
            # least half of its sprites saved too little. A spell that had not paid ends there, as
            # for sprites that moved. One that had goes on through one such pass, and ends at a
            # second running: pictures that all change together now and then cost that one pass.
            #
            # Sprites that all step together every few passes would set comparing off again and
            # again, for too few passes to make up for the dear ones at each end. So a spell of
            # comparing shorter than PAID_SPELL_PASSES asks for more tallies before the next, twice
            # as many each time, to a limit; a longer one asks for the first number again. The
            # cursor in the notes (DRAWN_END) has its top bit set in a comparing pass and the next
            # in a tallying one. Either is past the notes' end as a number with no sign, so the one
            # test a call makes for room in them also sends it to its own code, and a writing pass
            # that only notes pays nothing.
            #
            # A comparing pass cannot start the upper table over, since it leaves entries as they
            # are. So it keeps each entry's two bits apart too (ENTRY_BITS), and an entry whose
            # bits differ flips the difference in the table. The first comparing pass after a
            # writing one starts both over, and writes every sprite, having no note it can trust.
            #
            # ### Which entries are hidden
            #
            # Entries are handed out counting down from the last, so a pass writes the ones from
            # where NEXT_ENTRY_AT stops to the end. Every entry below the last pass's stop is hidden
            # already, so a pass hides only what the last one wrote and it did not: nothing where
            # the same sprites stay. At power-on work RAM is clear (Boot), so the first pass hides
            # every entry it does not write.
            def emit_sprites(asm, memory, work, sprites:, depths: false, squares: false, mostly_square: false)
              return emit_no_sprites(asm, memory, work) if sprites.zero?

              emit_sprites_begin(asm, memory, mostly_square)
              emit_sprites_end(asm, memory, work)
              emit_sprite_place(asm, memory, work, sprites, depths, squares)
            end

            # A game that shows no sprite: every entry of the table hidden once, at the start.
            def emit_no_sprites(asm, memory, work)
              asm.label("rt_sprites_begin")
              emit_upper_started(asm, memory, false)
              asm.lda(MOST_SPRITES * 4)
              asm.sta(asm.abs(memory[NEXT_ENTRY_AT]))
              asm.rtl
              asm.label("rt_sprites_end")
              emit_hide_unwritten(asm, memory, work)
            end

            def emit_sprites_begin(asm, memory, mostly_square)
              count = memory[DRAWN]
              cursor = memory[DRAWN_END]
              bits = memory[ENTRY_BITS]

              asm.label("rt_sprites_begin")
              asm.lda(asm.abs(memory[STILL_PASSES]))
              asm.sec
              asm.sbc(LEAST_STILL_TALLIES)
              asm.bcc("rt_sprites_begin_written")
              asm.cmp(asm.abs(memory[STILL_BACKOFF]))
              asm.bcs("rt_sprites_begin_compared")
              asm.label("rt_sprites_begin_written")
              emit_upper_started(asm, memory, mostly_square)
              asm.stz(asm.abs(cursor))
              asm.lda(asm.abs(memory[WRITING_PASSES]))
              asm.inc
              asm.and_a(WRITING_PASSES_A_TALLY - 1)
              asm.sta(asm.abs(memory[WRITING_PASSES]))
              asm.bne("rt_sprites_begin_ready")
              asm.lda(TALLYING)
              asm.sta(asm.abs(cursor))
              asm.bra("rt_sprites_begin_ready")
              asm.label("rt_sprites_begin_compared")
              # Notes are trusted as far as the last pass's cursor, when that pass compared too.
              asm.lda(asm.abs(cursor))
              asm.bmi("rt_sprites_begin_trusted")
              emit_upper_started(asm, memory, mostly_square)
              asm.lda(0)
              asm.ldx((MOST_SPRITES * 4) - 4)
              asm.label("rt_sprites_begin_bits")
              asm.sta(asm.long_x(bits))
              4.times { asm.dex }
              asm.bpl("rt_sprites_begin_bits")
              asm.label("rt_sprites_begin_trusted")
              asm.sta(asm.abs(memory[COMPARE_END]))
              asm.stz(asm.abs(memory[REWRITTEN_TALLY]))
              asm.lda(COMPARING)
              asm.sta(asm.abs(cursor))
              asm.label("rt_sprites_begin_ready")
              # A frame can end while the notes are part this pass's and part the last's: a reader
              # is told, and reads as far as this pass has got (PictureRows).
              asm.lda(asm.long(count))
              asm.ora(NOTES_OPEN)
              asm.sta(asm.long(count))
              asm.stz(asm.abs(memory[PLACE_TALLY]))
              asm.lda(MOST_SPRITES * 4)
              asm.sta(asm.abs(memory[NEXT_ENTRY_AT]))
              asm.rtl
            end

            # Every byte of the upper table as most entries will want it.
            def emit_upper_started(asm, memory, mostly_square)
              oam = memory[SHADOW_OAM]
              asm.lda(mostly_square ? ALL_SIZE_BITS * 0x101 : 0)
              16.times { |word| asm.sta(asm.long(oam + SPRITE_UPPER_BITS + (word * 2))) }
            end

            # The count of sprites noted for a reader, whether the next pass compares, and the
            # entries hidden that the last pass wrote and this one did not.
            def emit_sprites_end(asm, memory, work)
              count = memory[DRAWN]

              asm.label("rt_sprites_end")
              asm.lda(asm.abs(memory[DRAWN_END]))
              asm.tax
              asm.and_a(CURSOR_OFFSET)
              4.times { asm.lsr } # sixteen bytes a sprite
              asm.sta(asm.long(count))
              asm.cpx(TALLYING)
              asm.bcc("rt_sprites_end_counted") # a writing pass that counted nothing
              emit_stillness_counted(asm, memory)
              asm.label("rt_sprites_end_counted")
              emit_hide_unwritten(asm, memory, work)
            end

            # After a tallying or a comparing pass, its cursor in X: at least as many sprites still
            # as not count toward comparing, and fewer put it off, further where the comparing that
            # ends here did not pay.
            def emit_stillness_counted(asm, memory)
              count = memory[DRAWN]
              still = memory[STILL_PASSES]
              backoff = memory[STILL_BACKOFF]
              spell = memory[SPELL_PASSES]

              asm.lda(asm.abs(memory[PLACE_TALLY]))
              asm.asl
              asm.cpx(COMPARING)
              asm.bcs("rt_sprites_end_compared")
              asm.cmp(asm.long(count))
              asm.bcc("rt_sprites_end_moved")
              asm.inc(asm.abs(still))
              asm.bra("rt_sprites_end_counted")
              asm.label("rt_sprites_end_compared") # the tally is of the moved
              asm.cmp(asm.long(count))
              asm.beq("rt_sprites_end_few_moved")
              asm.bcs("rt_sprites_end_spell_over")
              asm.label("rt_sprites_end_few_moved")
              asm.lda(asm.abs(memory[REWRITTEN_TALLY]))
              asm.beq("rt_sprites_end_stood")
              asm.clc
              asm.adc(asm.abs(memory[PLACE_TALLY]))
              asm.asl
              asm.cmp(asm.long(count))
              asm.beq("rt_sprites_end_stood")
              asm.bcc("rt_sprites_end_stood")
              # Most were written, moved or not: a spell that has just paid goes through one such
              # pass, marked a count past paid. Any other ends here: unpaid, or the second running.
              asm.lda(asm.abs(spell))
              asm.cmp(PAID_SPELL_PASSES)
              asm.bne("rt_sprites_end_spell_over")
              asm.inc(asm.abs(spell))
              asm.bra("rt_sprites_end_counted")
              asm.label("rt_sprites_end_stood")
              asm.lda(asm.abs(spell))
              asm.cmp(PAID_SPELL_PASSES)
              asm.bcc("rt_sprites_end_paying")
              asm.lda(PAID_SPELL_PASSES - 1) # paid, with no mark
              asm.label("rt_sprites_end_paying")
              asm.inc
              asm.sta(asm.abs(spell))
              asm.bra("rt_sprites_end_counted")
              asm.label("rt_sprites_end_spell_over")
              asm.lda(asm.abs(spell))
              asm.cmp(PAID_SPELL_PASSES)
              asm.bcs("rt_sprites_end_paid")
              asm.lda(asm.abs(backoff))
              asm.asl
              asm.adc(LEAST_STILL_TALLIES) # the carry is clear: the number is small
              asm.cmp(MOST_STILL_BACKOFF + 1)
              asm.bcc("rt_sprites_end_put_off")
              asm.lda(MOST_STILL_BACKOFF)
              asm.label("rt_sprites_end_put_off")
              asm.sta(asm.abs(backoff))
              asm.bra("rt_sprites_end_moved")
              asm.label("rt_sprites_end_paid")
              asm.stz(asm.abs(backoff))
              asm.label("rt_sprites_end_moved")
              asm.stz(asm.abs(still))
              asm.stz(asm.abs(spell))
            end

            # Every entry from where the last pass stopped to where this one did, hidden.
            def emit_hide_unwritten(asm, memory, work)
              oam = memory[SHADOW_OAM]
              stop = work

              asm.lda(asm.abs(memory[NEXT_ENTRY_AT]))
              asm.sta(asm.direct(stop))
              asm.ldx(asm.abs(memory[LAST_ENTRY_AT]))
              asm.bra("rt_sprites_end_more")
              asm.label("rt_sprites_end_hide")
              asm.lda(HIDDEN_Y << 8)
              asm.sta(asm.long_x(oam)) # x 0, y below the screen
              4.times { asm.inx }
              asm.label("rt_sprites_end_more")
              asm.cpx(asm.direct(stop))
              asm.bcc("rt_sprites_end_hide")
              asm.lda(asm.abs(memory[NEXT_ENTRY_AT]))
              asm.sta(asm.abs(memory[LAST_ENTRY_AT]))
              asm.rtl
            end

            # The direct page rt_sprite_place works in, +work+'s four words: the picture's pieces
            # (three bytes and a spare), a word for the upper table's flip, and a piece's down.
            PlaceScratch = Data.define(:pointer, :spare, :piece_y)

            def emit_sprite_place(asm, memory, work, sprites, depths, squares)
              scratch = PlaceScratch.new(pointer: work, spare: work + 4, piece_y: work + 6)
              r = ->(n) { Memory.register(n) }
              cursor = memory[DRAWN_END]
              drawn = memory[DRAWN]

              asm.label("rt_sprite_place")
              # The pose: in the table, or no sprite.
              asm.lda(asm.direct(r.call(1) + 2))
              asm.bne("rt_sprite_place_none")
              asm.lda(asm.direct(r.call(1)))
              asm.cmp(asm.ind_long(r.call(0)))
              asm.bcc("rt_sprite_place_posed")
              asm.label("rt_sprite_place_none")
              asm.rtl
              asm.label("rt_sprite_place_posed")
              asm.inc
              asm.asl
              asm.tay
              asm.lda(asm.ind_long_y(r.call(0))) # the picture's number
              asm.sta(asm.direct(r.call(1)))
              # From here A and R1 are a picture's number (PoseRooms comes in with its own).
              asm.label("rt_sprite_place_numbered")
              # What a reader is told: whose, which picture, where.
              asm.ldx(asm.abs(cursor))
              asm.cpx(sprites * DRAWN_BYTES)
              asm.branch_long(:bcs, "rt_sprite_place_other")
              asm.sta(asm.long_x(drawn, NOTE_PICTURE))
              [[4, NOTE_WHOSE], [2, NOTE_X], [3, NOTE_Y]].each do |number, at|
                asm.lda(asm.direct(r.call(number)))
                asm.sta(asm.long_x(drawn, at))
              end
              asm.txa
              asm.adc(DRAWN_BYTES) # the carry is clear, from the bound
              asm.sta(asm.abs(cursor))
              asm.label("rt_sprite_place_noted")
              emit_far_place_test(asm, "rt_sprite_place")
              emit_sprite_pieces(asm, memory, scratch, sprites, depths, squares, comparing: false)

              emit_tallied_note(asm, memory, sprites)
              emit_compared_note(asm, memory, depths, sprites)
              emit_sprite_pieces(asm, memory, scratch, sprites, depths, squares, comparing: true)
              emit_trust_ended(asm, memory)

              # For each entry, by its place in the table: its two bits' place in its byte of the
              # upper table, and which byte that is.
              asm.label("rt_sprite_upper")
              asm.data_words(*(0...MOST_SPRITES).flat_map { |entry| [3 << ((entry & 3) * 2), entry >> 2] })
              return if squares

              asm.label("rt_sprite_row_bits")
              4.times { |row| asm.data_bytes(*(0..3).map { |bits| bits << (row * 2) }) }
            end

            # A call whose cursor, in X, is not in the notes: a comparing pass's, a tallying one's,
            # or one past what the notes hold. A tallying pass notes its call as any writing pass
            # does, its notes indexed from TALLYING bytes before where they start, and counts a
            # place noted there already.
            def emit_tallied_note(asm, memory, sprites)
              r = ->(n) { Memory.register(n) }
              drawn = memory[DRAWN] - TALLYING

              asm.label("rt_sprite_place_other")
              asm.cpx(COMPARING)
              asm.branch_long(:bcs, "rt_sprite_place_compared")
              asm.cpx(TALLYING)
              asm.branch_long(:bcc, "rt_sprite_place_noted")
              asm.cpx(TALLYING + (sprites * DRAWN_BYTES))
              asm.branch_long(:bcs, "rt_sprite_place_noted")
              asm.sta(asm.long_x(drawn, NOTE_PICTURE))
              asm.lda(asm.direct(r.call(4)))
              asm.sta(asm.long_x(drawn, NOTE_WHOSE))
              emit_place_noted(asm, memory, drawn, "rt_sprite_place_tallied")
              asm.txa
              asm.clc
              asm.adc(DRAWN_BYTES)
              asm.sta(asm.abs(memory[DRAWN_END]))
              asm.brl("rt_sprite_place_noted")
            end

            # A sprite's place noted at X in +drawn+, and counted where it is the place noted there
            # already: then it falls through with A equal to what was compared, and the carry set.
            def emit_place_noted(asm, memory, drawn, name)
              r = ->(n) { Memory.register(n) }
              asm.lda(asm.direct(r.call(2)))
              asm.cmp(asm.long_x(drawn, NOTE_X))
              asm.bne("#{name}_moved_across")
              asm.lda(asm.direct(r.call(3)))
              asm.cmp(asm.long_x(drawn, NOTE_Y))
              asm.bne("#{name}_moved_down")
              asm.inc(asm.abs(memory[PLACE_TALLY]))
              asm.bra("#{name}_placed_as_noted")
              asm.label("#{name}_moved_across")
              asm.sta(asm.long_x(drawn, NOTE_X))
              asm.lda(asm.direct(r.call(3)))
              asm.label("#{name}_moved_down")
              asm.sta(asm.long_x(drawn, NOTE_Y))
              asm.label("#{name}_placed_as_noted")
            end

            # A place from 0 to 32767 each way falls through; any other goes to +name+'s far test,
            # to be looked at whole.
            def emit_far_place_test(asm, name)
              r = ->(n) { Memory.register(n) }
              asm.lda(asm.direct(r.call(2)))
              asm.ora(asm.direct(r.call(3)))
              asm.branch_long(:bmi, "#{name}_far")
              asm.lda(asm.direct(r.call(2) + 2))
              asm.ora(asm.direct(r.call(3) + 2))
              asm.branch_long(:bne, "#{name}_far")
            end

            # A comparing pass's note, at the cursor X, whose top bit is set — so the notes are
            # indexed from COMPARING bytes before where they start. A call that is as noted, up to
            # where the notes are trusted, ends here; any other goes on to write its pieces.
            #
            # A place left of the screen, above it or past sixteen bits is noted with its picture
            # marked, which no call compares as. So a call whose place matches a note with its
            # picture is one from 0 to 32767 each way, and needs no test of that beyond the top
            # halves.
            def emit_compared_note(asm, memory, depths, sprites)
              r = ->(n) { Memory.register(n) }
              drawn = memory[DRAWN] - COMPARING
              name = "rt_sprite_place_compared"

              asm.label(name)
              asm.cpx(COMPARING | (sprites * DRAWN_BYTES))
              asm.branch_long(:bcs, "#{name}_unnoted_place")
              asm.lda(asm.direct(r.call(4)))
              asm.sta(asm.long_x(drawn, NOTE_WHOSE))
              asm.lda(asm.direct(r.call(2) + 2))
              asm.ora(asm.direct(r.call(3) + 2))
              asm.bne("#{name}_wide")
              asm.lda(asm.direct(r.call(2)))
              asm.cmp(asm.long_x(drawn, NOTE_X))
              asm.bne("#{name}_moved_across")
              asm.lda(asm.direct(r.call(3)))
              asm.cmp(asm.long_x(drawn, NOTE_Y))
              asm.bne("#{name}_moved_down")
              asm.cpx(asm.abs(memory[COMPARE_END]))
              asm.bcs("#{name}_changed")
              asm.lda(asm.direct(r.call(1)))
              asm.cmp(asm.long_x(drawn, NOTE_PICTURE))
              asm.bne("#{name}_rewritten")
              if depths
                asm.lda(asm.direct(r.call(5)))
                asm.cmp(asm.long_x(drawn, NOTE_PRIORITY))
                asm.bne("#{name}_rewritten")
              end
              # As noted: its entries are in the table.
              asm.lda(asm.long_x(drawn, NOTE_END))
              asm.sta(asm.abs(memory[NEXT_ENTRY_AT]))
              asm.txa
              asm.adc(DRAWN_BYTES - 1) # and the carry, set by the last that matched
              asm.sta(asm.abs(memory[DRAWN_END]))
              asm.rtl
              # A top half that is not nought: left of the screen, above it, or far off it.
              asm.label("#{name}_wide")
              asm.lda(asm.direct(r.call(2)))
              asm.cmp(asm.long_x(drawn, NOTE_X))
              asm.bne("#{name}_moved_across")
              asm.lda(asm.direct(r.call(3)))
              asm.cmp(asm.long_x(drawn, NOTE_Y))
              asm.bne("#{name}_moved_down")
              # Written though it stands where it stood.
              asm.label("#{name}_rewritten")
              asm.inc(asm.abs(memory[REWRITTEN_TALLY]))
              asm.bra("#{name}_changed")
              asm.label("#{name}_moved_across")
              asm.sta(asm.long_x(drawn, NOTE_X))
              asm.lda(asm.direct(r.call(3)))
              asm.label("#{name}_moved_down")
              asm.sta(asm.long_x(drawn, NOTE_Y))
              asm.inc(asm.abs(memory[PLACE_TALLY]))
              asm.label("#{name}_changed")
              if depths
                asm.lda(asm.direct(r.call(5)))
                asm.sta(asm.long_x(drawn, NOTE_PRIORITY))
              end
              asm.lda(asm.direct(r.call(2)))
              asm.ora(asm.direct(r.call(3)))
              asm.bmi("#{name}_marked")
              asm.lda(asm.direct(r.call(2) + 2))
              asm.ora(asm.direct(r.call(3) + 2))
              asm.bne("#{name}_marked")
              asm.lda(asm.direct(r.call(1)))
              asm.sta(asm.long_x(drawn, NOTE_PICTURE))
              asm.brl("#{name}_near")
              asm.label("#{name}_marked")
              asm.lda(asm.direct(r.call(1)))
              asm.ora(NOTED_FAR)
              asm.sta(asm.long_x(drawn, NOTE_PICTURE))
              asm.label("#{name}_unnoted_place")
              emit_far_place_test(asm, name)
              asm.brl("#{name}_near")
            end

            # A picture's pieces written from the entry after NEXT_ENTRY_AT down, then where they
            # ended. +comparing+ for a comparing pass's copy, which keeps each entry's upper bits
            # apart and notes where it ended.
            def emit_sprite_pieces(asm, memory, scratch, sprites, depths, squares, comparing:)
              reach = piece_reach(squares)
              r = ->(n) { Memory.register(n) }
              name = comparing ? "rt_sprite_place_compared" : "rt_sprite_place"
              # Where the picture's pieces end: R5, or R6 where R5 is the sixth number, the priority
              # bits flipped in each piece's attributes (in front of every background, 3, made 2 or
              # 1).
              stop = depths ? r.call(6) : r.call(5)
              oam = memory[SHADOW_OAM]
              pointer = scratch.pointer

              asm.label("#{name}_near")
              asm.lda(asm.direct(r.call(1)))
              asm.asl
              asm.adc(asm.direct(r.call(1))) # × 3: a 24-bit place each
              asm.tax
              asm.lda(asm.long_x("art sprite pictures"))
              asm.sta(asm.direct(pointer))
              asm.lda(asm.long_x("art sprite pictures", 1))
              asm.sta(asm.direct(pointer + 1))
              asm.lda(asm.ind_long(pointer)) # where its pieces end
              asm.cmp(2)
              asm.branch_long(:beq, "#{name}_off")
              asm.sta(asm.direct(stop))
              asm.ldx(asm.abs(memory[NEXT_ENTRY_AT])) # where the last entry written starts
              asm.ldy(2)
              # Down. A piece's places come with the reach added, so one test with no sign tells
              # that it is on the screen: from its reach above to 223.
              asm.label("#{name}_piece")
              asm.lda(asm.ind_long_y(pointer))
              asm.clc
              asm.adc(asm.direct(r.call(3)))
              asm.cmp(SCREEN_HEIGHT + reach)
              # The comparing copy's loop is longer, past what a short branch reaches.
              comparing ? asm.branch_long(:bcs, "#{name}_off_down") : asm.bcs("#{name}_off_down")
              asm.sbc(reach - 1) # with the borrow of the clear carry, less the reach
              asm.sta(asm.direct(scratch.piece_y))
              # Across: from the piece's reach left of the screen to 255.
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(pointer))
              asm.clc
              asm.adc(asm.direct(r.call(2)))
              asm.cmp(SCREEN_WIDTH + reach)
              comparing ? asm.branch_long(:bcs, "#{name}_off_across") : asm.bcs("#{name}_off_across")
              # The entry: the next free, counting down, or none with the table full.
              4.times { asm.dex }
              comparing ? asm.branch_long(:bmi, "#{name}_full") : asm.bmi("#{name}_full")
              asm.sbc(reach - 1)
              # Across's ninth bit set, in the upper table.
              comparing ? asm.branch_long(:bmi, "#{name}_left") : asm.bmi("#{name}_left")
              emit_sprite_entry(asm, oam, pointer, scratch.piece_y, r.call(5), depths)
              if squares
                asm.iny
                asm.iny
              end
              if comparing
                emit_upper_difference(asm, memory, scratch, squares, left: false, name: name)
              elsif squares
                asm.lda(asm.ind_long_y(pointer)) # the size bits it differs in
                asm.branch_long(:bne, "#{name}_upper")
              end
              asm.label("#{name}_next")
              asm.iny
              asm.iny
              asm.cpy(asm.direct(stop))
              asm.branch_long(:bne, "#{name}_piece")
              asm.label("#{name}_done")
              asm.stx(asm.abs(memory[NEXT_ENTRY_AT]))
              comparing ? emit_compared_end(asm, memory, name, sprites) : asm.rtl
              # A place that does not fit sixteen bits is off the screen whatever the piece: its top
              # half is then more than the sign of its low half.
              asm.label("#{name}_far")
              [r.call(2), r.call(3)].each do |at|
                asm.lda(asm.direct(at))
                asm.asl
                asm.lda(asm.direct(at + 2))
                asm.adc(0)
                asm.branch_long(:bne, "#{name}_off")
              end
              asm.brl("#{name}_near")
              asm.label("#{name}_off")
              if comparing
                asm.ldx(asm.abs(memory[NEXT_ENTRY_AT]))
                asm.brl("#{name}_done")
              else
                asm.rtl
              end
              asm.label("#{name}_off_down")
              asm.iny
              asm.iny
              asm.label("#{name}_off_across")
              (squares ? 2 : 1).times do
                asm.iny
                asm.iny
              end
              asm.brl("#{name}_next")
              asm.label("#{name}_full")
              asm.ldx(0)
              asm.brl("#{name}_done")
              asm.label("#{name}_left")
              emit_sprite_entry(asm, oam, pointer, scratch.piece_y, r.call(5), depths)
              if squares
                asm.iny
                asm.iny
              end
              if comparing
                emit_upper_difference(asm, memory, scratch, squares, left: true, name: name)
                asm.brl("#{name}_next")
                emit_difference_flipped(asm, memory, scratch, name)
              else
                if squares
                  asm.lda(asm.ind_long_y(pointer))
                  asm.ora(ALL_ACROSS_BITS)
                else
                  asm.lda(1)
                end
                asm.label("#{name}_upper")
                if squares
                  emit_sprite_upper_flip(asm, oam, scratch.spare)
                else
                  emit_sprite_upper_bits(asm, oam, scratch.spare)
                end
                asm.brl("#{name}_next")
              end
            end

            # A comparing pass's entry at X given its two bits: where they differ from what it has,
            # to +name+'s flip with the difference in A. +left+ for an entry with across's ninth bit
            # set. With +squares+, Y is at the piece's size.
            def emit_upper_difference(asm, memory, scratch, squares, left:, name:)
              bits = memory[ENTRY_BITS]
              if squares
                asm.lda(asm.ind_long_y(scratch.pointer))
                asm.ora(ALL_ACROSS_BITS) if left
              elsif left
                asm.lda(ALL_ACROSS_BITS)
              end
              if squares || left
                asm.and_a(asm.long_x("rt_sprite_upper"))
                asm.eor(asm.long_x(bits))
              else
                asm.lda(asm.long_x(bits)) # a small piece wants neither
              end
              asm.branch_long(:bne, "#{name}_flip")
            end

            # The difference in A flipped into the entry at X, in ENTRY_BITS and the upper table.
            def emit_difference_flipped(asm, memory, scratch, name)
              bits = memory[ENTRY_BITS]
              asm.label("#{name}_flip")
              asm.sta(asm.direct(scratch.piece_y))
              asm.eor(asm.long_x(bits))
              asm.sta(asm.long_x(bits))
              asm.lda(asm.direct(scratch.piece_y))
              emit_sprite_upper_flip(asm, memory[SHADOW_OAM], scratch.spare)
              asm.brl("#{name}_next")
            end

            # Where a comparing pass's call ended, noted beside it: where that is not where it
            # ended before, every call after writes.
            def emit_compared_end(asm, memory, name, sprites)
              drawn = memory[DRAWN] - COMPARING
              asm.txa
              asm.ldx(asm.abs(memory[DRAWN_END]))
              asm.cpx(COMPARING | (sprites * DRAWN_BYTES))
              asm.bcs("#{name}_unnoted")
              asm.cmp(asm.long_x(drawn, NOTE_END))
              asm.beq("#{name}_ended_as_before")
              asm.sta(asm.long_x(drawn, NOTE_END))
              asm.jsr(asm.abs("rt_sprite_place_trust_ended"))
              asm.label("#{name}_ended_as_before")
              asm.txa
              asm.clc
              asm.adc(DRAWN_BYTES)
              asm.sta(asm.abs(memory[DRAWN_END]))
              asm.label("#{name}_unnoted")
              asm.rtl
            end

            # No call after this one trusts its note, and the ones that would have are written, so
            # they are counted. The cursor is this call's still. Out of line: in line, it would push
            # the comparing piece loop's branches over it out of a short branch's reach.
            def emit_trust_ended(asm, memory)
              asm.label("rt_sprite_place_trust_ended")
              asm.lda(asm.abs(memory[COMPARE_END]))
              asm.stz(asm.abs(memory[COMPARE_END]))
              asm.sec
              asm.sbc(asm.abs(memory[DRAWN_END]))
              asm.bcc("rt_sprite_place_trust_ended_done") # none was: this call is past them already
              asm.beq("rt_sprite_place_trust_ended_done")
              4.times { asm.lsr } # sixteen bytes a sprite, this call's among them
              asm.dec
              asm.clc
              asm.adc(asm.abs(memory[REWRITTEN_TALLY]))
              asm.sta(asm.abs(memory[REWRITTEN_TALLY]))
              asm.label("rt_sprite_place_trust_ended_done")
              asm.rts
            end

            # A piece's entry at X: across, whose sixteen bits put a byte over down's place, then
            # down, over the tile's, then the tile and its attributes. A holds across; Y ends at the
            # tile.
            def emit_sprite_entry(asm, oam, pointer, piece_y, priority, depths)
              asm.sta(asm.long_x(oam))
              asm.lda(asm.direct(piece_y))
              asm.sta(asm.long_x(oam, 1))
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(pointer))
              asm.eor(asm.direct(priority)) if depths
              asm.sta(asm.long_x(oam, 2))
            end

            # An entry's two bits in the upper table flipped where they differ from what the pass
            # began with: +A+ holds the bits to flip, in all four places of a byte, and X the
            # entry's place in the table, which is kept.
            def emit_sprite_upper_flip(asm, oam, spare)
              asm.and_a(asm.long_x("rt_sprite_upper"))
              asm.sta(asm.direct(spare + 2))
              asm.stx(asm.direct(spare))
              asm.lda(asm.long_x("rt_sprite_upper", 2))
              asm.tax
              # A word, whose high byte is the next four entries', flipped by nought.
              asm.lda(asm.long_x(oam + SPRITE_UPPER_BITS))
              asm.eor(asm.direct(spare + 2))
              asm.sta(asm.long_x(oam + SPRITE_UPPER_BITS))
              asm.ldx(asm.direct(spare))
            end

            # An entry's two bits in the upper table, in a game with no squares: +A+ holds them,
            # across's ninth alone. X is the entry's offset and is kept. The bits are or'ed in, over
            # the nought the pass began with.
            def emit_sprite_upper_bits(asm, oam, spare)
              asm.stx(asm.direct(spare))
              asm.sta(asm.direct(spare + 2))
              asm.txa
              asm.and_a(0x000C) # which of the four entries that share a byte
              asm.ora(asm.direct(spare + 2))
              asm.tax
              asm.lda(asm.long_x("rt_sprite_row_bits"))
              asm.and_a(0x00FF)
              asm.sta(asm.direct(spare + 2))
              asm.lda(asm.direct(spare))
              4.times { asm.lsr } # four bytes an entry, four entries a byte
              asm.tax
              # A word, whose high byte is the next four entries', or'ed with nought.
              asm.lda(asm.long_x(oam + SPRITE_UPPER_BITS))
              asm.ora(asm.direct(spare + 2))
              asm.sta(asm.long_x(oam + SPRITE_UPPER_BITS))
              asm.ldx(asm.direct(spare))
            end

            # A map put up whole takes its layer back from a big map (BigMaps). R0 is the layer, as
            # rt_background_put_up is handed it.
            def emit_big_map_off(asm, memory)
              states = memory[BigMaps::STATES]
              asm.lda(asm.direct(Memory.register(0)))
              asm.cmp(BigMaps::LAYERS)
              asm.bcs("rt_background_put_up_no_big_map")
              asm.ldx(0)
              asm.cmp(0)
              asm.beq("rt_background_put_up_big_map")
              asm.ldx(BigMaps::STATE_BYTES)
              asm.label("rt_background_put_up_big_map")
              asm.stz(asm.abs_x(states + BigMaps::ON))
              asm.stz(asm.abs_x(states + BigMaps::PLAN))
              asm.label("rt_background_put_up_no_big_map")
            end

            # A big map's view is followed past 16 bits of scroll, so the high halves are kept too:
            # those of rt_background_scroll(layer, x, y), and nought for a map put up at its corner.
            def emit_scroll_high_kept(asm, memory)
              high = memory[BigMaps::SCROLL_HIGH]
              emit_scroll_high_index(asm)
              [1, 2].each do |register|
                asm.lda(asm.direct(Memory.register(register) + 2))
                asm.sta(asm.abs_x(high + ((register - 1) * 2)))
              end
            end

            def emit_scroll_high_zeroed(asm, memory)
              high = memory[BigMaps::SCROLL_HIGH]
              emit_scroll_high_index(asm)
              asm.stz(asm.abs_x(high))
              asm.stz(asm.abs_x(high + 2))
            end

            # X = where layer R0's high halves are along theirs.
            def emit_scroll_high_index(asm)
              asm.lda(asm.direct(Memory.register(0)))
              asm.asl
              asm.asl
              asm.tax
            end

            # BACKGROUNDS. rt_background_put_up(layer, grid, from_corner): the grid numbered +grid+
            # (the table "art grids") copied onto +layer+ in the next blank, and with +from_corner+
            # its view at the corner. rt_background_scroll(layer, x, y). rt_set_cell(layer, column,
            # row, word): one cell of the layer's map, in the next blank.
            def emit_backgrounds(asm, memory, work, third_layer = false, cells_dropped = false, big_maps: false, map_placing: nil)
              r = ->(n) { Memory.register(n) }
              layers = memory[LAYERS]

              asm.label("rt_layer_state") # X = where layer R0's state starts
              asm.lda(asm.direct(r.call(0)))
              4.times { asm.asl }
              asm.tax
              asm.rts

              asm.label("rt_background_put_up")
              emit_big_map_off(asm, memory) if big_maps
              asm.jsr(asm.abs("rt_layer_state"))
              asm.lda(asm.direct(r.call(1)))
              asm.asl
              asm.sta(asm.direct(work))
              asm.asl
              asm.asl
              asm.adc(asm.direct(work)) # × 10: an entry of the grids' table
              asm.tay
              [[0, LAYER_SOURCE], [2, LAYER_SOURCE + 2], [4, LAYER_BYTES], [6, LAYER_SC], [8, LAYER_COLUMNS]].each do |from, to|
                asm.tya
                asm.phx
                asm.tax
                asm.lda(asm.long_x("art grids", from))
                asm.plx
                asm.sta(asm.abs_x(layers + to))
              end
              asm.lda(1)
              asm.sta(asm.abs_x(layers + LAYER_PENDING))
              emit_call_next_map_place(asm, map_placing) if map_placing
              asm.lda(asm.direct(r.call(2)))
              asm.beq("rt_background_put_up_done")
              asm.stz(asm.abs_x(layers + LAYER_SCROLL_X))
              asm.stz(asm.abs_x(layers + LAYER_SCROLL_Y))
              emit_scroll_high_zeroed(asm, memory) if big_maps
              asm.label("rt_background_put_up_done")
              asm.rtl

              emit_cells_drop(asm, memory, r, third_layer, placed: map_placing&.read?) if cells_dropped
              emit_map_place_next(asm, memory, map_placing) if map_placing && !map_placing.seconds.empty?

              asm.label("rt_background_scroll")
              asm.jsr(asm.abs("rt_layer_state"))
              asm.lda(asm.direct(r.call(1)))
              asm.sta(asm.abs_x(layers + LAYER_SCROLL_X))
              asm.lda(asm.direct(r.call(2)))
              asm.sta(asm.abs_x(layers + LAYER_SCROLL_Y))
              emit_scroll_high_kept(asm, memory) if big_maps
              asm.rtl

              # The cell's address: the map's start, the screen of 32×32 it is in (the second across,
              # and below them the third and fourth — or the second, for a map one screen wide), and
              # its row and column in that screen.
              asm.label("rt_set_cell")
              asm.jsr(asm.abs("rt_layer_state"))
              asm.lda(asm.direct(r.call(2)))
              asm.and_a(31)
              5.times { asm.asl }
              asm.sta(asm.direct(work))
              asm.lda(asm.direct(r.call(1)))
              asm.and_a(31)
              asm.ora(asm.direct(work))
              asm.sta(asm.direct(work))
              asm.lda(asm.direct(r.call(1)))
              asm.and_a(32)
              asm.beq("rt_set_cell_left")
              asm.lda(asm.direct(work))
              asm.clc
              asm.adc(1024)
              asm.sta(asm.direct(work))
              asm.label("rt_set_cell_left")
              asm.lda(asm.direct(r.call(2)))
              asm.and_a(32)
              asm.beq("rt_set_cell_top")
              asm.lda(asm.abs_x(layers + LAYER_COLUMNS))
              asm.cmp(64)
              asm.lda(asm.direct(work))
              asm.bcc("rt_set_cell_narrow")
              asm.adc(2048 - 1) # the carry is set
              asm.bra("rt_set_cell_below")
              asm.label("rt_set_cell_narrow")
              asm.adc(1024)
              asm.label("rt_set_cell_below")
              asm.sta(asm.direct(work))
              asm.label("rt_set_cell_top")
              emit_set_cell_map_start(asm, memory, third_layer, placed: map_placing&.read?)
              asm.adc(asm.direct(work))
              asm.sta(asm.direct(work))
              asm.label("rt_cell_queue") # also a big map's (BigMaps): the address in +work+
              # Into the queue. A full queue stops the game, saying so (Frame::CELLS_FULL): the cell
              # would otherwise never reach the screen.
              asm.lda(asm.abs(memory[CELLS]))
              asm.cmp(MOST_CELLS)
              asm.bcc("rt_set_cell_room")
              asm.label("rt_cells_full") # also the lowering's, for a cell queued where it is written
              asm.lda(Frame::CELLS_FULL)
              asm.jml(asm.long("rt_fault"))
              asm.label("rt_set_cell_room")
              asm.asl
              asm.asl
              asm.tax
              asm.lda(asm.direct(work))
              asm.sta(memory.indexed(asm, CELL_ENTRIES))
              asm.lda(asm.direct(r.call(3)))
              asm.sta(memory.indexed(asm, CELL_ENTRIES, 2))
              asm.inc(asm.abs(memory[CELLS]))
              asm.rtl
            end

            # A, and the carry clear: the word the map of the layer in R0 starts at, for
            # rt_set_cell to add the cell's place in the map to.
            def emit_set_cell_map_start(asm, memory, third_layer, placed:)
              # Where a map can be in either of two places, it is where MAP_PLACES has it, at the
              # entry X already finds the layer's state by.
              if placed
                asm.lda(asm.abs_x(memory[MAP_PLACES]))
                asm.clc
                return
              end

              # Layer 0's, or layer 1's (or the third's, in a game with it).
              asm.lda(asm.direct(Memory.register(0)))
              asm.beq("rt_set_cell_first")
              if third_layer
                asm.cmp(1)
                asm.beq("rt_set_cell_second")
                asm.lda(THIRD_LAYER_MAP)
                asm.clc
                asm.bra("rt_set_cell_map_start")
                asm.label("rt_set_cell_second")
              end
              asm.lda(LAYER_MAPS[1] - LAYER_MAPS[0])
              asm.label("rt_set_cell_first")
              asm.clc
              asm.adc(LAYER_MAPS[0])
              asm.label("rt_set_cell_map_start") if third_layer
            end

            # rt_cells_drop(map_start): every cell of the layer whose map starts at video RAM word
            # +map_start+ taken out of the queue, the rest kept in their order. A map handed to a
            # background replaces the cells the pass changed on it (Reference#exec_show_map), and the
            # blank copies the queue after the map. A map of the first two layers is at most 0x1000
            # words; the third layer's is one screen, 0x400, and the first layer's map starts right
            # after it, so its cells are told apart by that smaller size. Where +placed+, R0 is the
            # layer's entry in MAP_PLACES, which says where its map is and how many words it takes:
            # the rest of a layer's own place may be another layer's second.
            def emit_cells_drop(asm, memory, r, third_layer, placed: false)
              asm.label("rt_cells_drop")
              if placed
                asm.ldx(asm.direct(r.call(0)))
                asm.lda(asm.abs_x(memory[MAP_PLACES]))
                asm.sta(asm.direct(r.call(0)))
                asm.lda(asm.abs_x(memory[MAP_PLACES] + MAP_PLACE_WORDS))
                asm.sta(asm.direct(r.call(4)))
              elsif third_layer
                asm.lda(0x1000)
                asm.sta(asm.direct(r.call(4))) # how many words of video RAM the map holds
                asm.lda(asm.direct(r.call(0)))
                asm.cmp(THIRD_LAYER_MAP)
                asm.bne("rt_cells_drop_sized")
                asm.lda(LAYER_MAPS[0] - THIRD_LAYER_MAP)
                asm.sta(asm.direct(r.call(4)))
                asm.label("rt_cells_drop_sized")
              end
              asm.lda(asm.abs(memory[CELLS]))
              asm.asl
              asm.asl
              asm.sta(asm.direct(r.call(3))) # the end of the queue, in bytes
              asm.stz(asm.direct(r.call(1))) # where the entry looked at is
              asm.stz(asm.direct(r.call(2))) # where the next entry kept goes
              asm.label("rt_cells_drop_next")
              asm.lda(asm.direct(r.call(1)))
              asm.cmp(asm.direct(r.call(3)))
              asm.bcs("rt_cells_drop_done")
              asm.tax
              asm.lda(memory.indexed(asm, CELL_ENTRIES))
              asm.sec
              asm.sbc(asm.direct(r.call(0)))
              asm.cmp(placed || third_layer ? asm.direct(r.call(4)) : 0x1000)
              asm.bcc("rt_cells_drop_past") # in the layer's map
              asm.lda(memory.indexed(asm, CELL_ENTRIES))
              asm.pha
              asm.lda(memory.indexed(asm, CELL_ENTRIES, 2))
              asm.pha
              asm.lda(asm.direct(r.call(2)))
              asm.tax
              asm.pla
              asm.sta(memory.indexed(asm, CELL_ENTRIES, 2))
              asm.pla
              asm.sta(memory.indexed(asm, CELL_ENTRIES))
              asm.lda(asm.direct(r.call(2)))
              asm.clc
              asm.adc(4)
              asm.sta(asm.direct(r.call(2)))
              asm.label("rt_cells_drop_past")
              asm.lda(asm.direct(r.call(1)))
              asm.clc
              asm.adc(4)
              asm.sta(asm.direct(r.call(1)))
              asm.bra("rt_cells_drop_next")
              asm.label("rt_cells_drop_done")
              asm.lda(asm.direct(r.call(2)))
              asm.lsr
              asm.lsr
              asm.sta(asm.abs(memory[CELLS]))
              asm.rtl
            end

            # Status bar. rt_bar_place(layer, top): the bar on +layer+ shown from row +top+, held to
            # the screen (0 to its height, where none of it shows), from the next blank on.
            def emit_bar(asm, memory, scene_bars: false)
              r = ->(n) { Memory.register(n) }
              bar = memory[BAR]
              layers = memory[LAYERS]
              asm.label("rt_bar_place")
              asm.lda(asm.direct(r.call(1) + 2))
              asm.bmi("rt_bar_place_none")
              asm.bne("rt_bar_place_past")
              asm.lda(asm.direct(r.call(1)))
              asm.cmp(SCREEN_HEIGHT + 1)
              asm.bcc("rt_bar_place_top")
              asm.label("rt_bar_place_past")
              asm.lda(SCREEN_HEIGHT)
              asm.bra("rt_bar_place_top")
              asm.label("rt_bar_place_none")
              asm.lda(0)
              asm.label("rt_bar_place_top")
              asm.sta(asm.abs(bar + BAR_TOP))
              asm.lda(asm.direct(r.call(0)))
              asm.sta(asm.abs(bar + BAR_LAYER))
              # The layer scrolled up by the top: its first row there, and never across.
              asm.jsr(asm.abs("rt_layer_state"))
              asm.stz(asm.abs_x(layers + LAYER_SCROLL_X))
              asm.lda(asm.abs(bar + BAR_TOP))
              asm.eor(0xFFFF)
              asm.inc
              asm.sta(asm.abs_x(layers + LAYER_SCROLL_Y))
              asm.lda(1)
              asm.sta(asm.abs(bar + BAR_CHANGED))
              asm.rtl
              emit_background_held_above(asm, memory, r, bar) if memory.reserved?(ROW_HELD)
              if scene_bars
                # rt_bar_gone(): a scene with no bar has taken over, so from the next blank the
                # line table stops and both layers and the sprites show on every line.
                asm.label("rt_bar_gone")
                asm.lda(BAR_LEAVES)
                asm.sta(asm.abs(bar + BAR_CHANGED))
                asm.rtl
              end
              return unless memory.reserved?(BAR_COVERS)

              # rt_bar_covers(covers): whether the sprites show from the bar's top down.
              asm.label("rt_bar_covers")
              asm.lda(asm.direct(r.call(0)))
              asm.sta(asm.abs(memory[BAR_COVERS]))
              asm.lda(1)
              asm.sta(asm.abs(bar + BAR_CHANGED))
              asm.rtl
            end

            # A background held above a row (`above_row:`) is the bar's line table turned over: every
            # layer shows above the row, and from it down that one layer is switched off, so what is
            # under it shows and nothing the layer's scroll does can reach those rows. No processor
            # time goes on it once the table is made. rt_background_held_above(layer, row), and in a
            # game that keeps ROW_HELD_ALONE, rt_background_held_above(layer, row, alone).
            def emit_background_held_above(asm, memory, r, bar)
              asm.label("rt_background_held_above")
              asm.lda(asm.direct(r.call(1)))
              asm.sta(asm.abs(bar + BAR_TOP))
              asm.lda(asm.direct(r.call(0)))
              asm.sta(asm.abs(bar + BAR_LAYER))
              if memory.reserved?(ROW_HELD_ALONE)
                asm.lda(asm.direct(r.call(2)))
                asm.sta(asm.abs(memory[ROW_HELD_ALONE]))
              end
              asm.lda(1)
              asm.sta(asm.abs(bar + BAR_CHANGED))
              asm.rtl
            end

            # In the blank, if the bar moved: its table of lines made again, and channel 1 set to
            # write TM from it on every frame from the next. +work+'s words: the bar's layer's bit,
            # TM above the bar, TM from it down.
            #
            # With the bar on the third layer (+third_layer+), above it are the two layers TM shows
            # in any other game, and from it down the third alone, so the bar's own layer bit is
            # known while the game is built.
            def emit_bar_table(asm, memory, work, scene_bars: false, third_layer: false, held_hides_sprites: false)
              h = Console::SNESHardware
              bar = memory[BAR]
              table = bar + BAR_TABLE
              channel = h::DMA_BASE + BAR_CHANNEL
              asm.lda(asm.abs(bar + BAR_CHANGED))
              if memory.reserved?(BAR_COVERS) || memory.reserved?(ROW_HELD) || scene_bars # the table's code is past a short branch's reach then
                asm.bne("rt_bar_table_changed")
                asm.brl("rt_bar_table_kept")
                asm.label("rt_bar_table_changed")
              else
                asm.beq("rt_bar_table_kept")
              end
              asm.stz(asm.abs(bar + BAR_CHANGED))
              if scene_bars
                asm.cmp(BAR_LEAVES)
                asm.bne("rt_bar_table_stays")
                asm.lda(asm.abs(memory[HDMA_CHANNELS]))
                asm.and_a(~(1 << (BAR_CHANNEL >> 4)) & 0xFFFF)
                asm.sta(asm.abs(memory[HDMA_CHANNELS]))
                asm.sep(0x20)
                asm.lda(LAYERS_SHOWN)
                asm.sta(asm.abs(h::TM))
                asm.rep(0x20)
                asm.brl("rt_bar_table_kept")
                asm.label("rt_bar_table_stays")
              end
              if third_layer
                asm.lda(THIRD_LAYER_SHOWN)
                asm.sta(asm.direct(work))
                asm.lda(LAYERS_SHOWN)
              else
                asm.lda(asm.abs(bar + BAR_LAYER))
                asm.inc # BG1's bit is 1, BG2's 2
                asm.sta(asm.direct(work))
                asm.lda(LAYERS_SHOWN)
                asm.eor(asm.direct(work))
              end
              asm.sta(asm.direct(work + 2))
              asm.lda(asm.direct(work))
              asm.ora(SPRITES_SHOWN)
              asm.sta(asm.direct(work + 4))
              if memory.reserved?(BAR_COVERS)
                asm.lda(asm.abs(memory[BAR_COVERS]))
                asm.beq("rt_bar_table_sprites_kept")
                asm.lda(asm.direct(work))
                asm.sta(asm.direct(work + 4))
                asm.label("rt_bar_table_sprites_kept")
              end
              if memory.reserved?(ROW_HELD)
                asm.lda(asm.direct(work + 2))
                asm.sta(asm.direct(work + 4))
                # Above the row, every layer; but a background held above a row on the third layer
                # shows alone there, with the sprites, as a Super Nintendo game's bar does
                # (Lowering::Picture#refuse_held_see_through! explains why it is alone).
                asm.lda(third_layer ? THIRD_LAYER_SHOWN | SPRITES_SHOWN : LAYERS_SHOWN)
                asm.sta(asm.direct(work + 2))
                # ...and one on BG1 or BG2 the game shows alone (`alone: true`) shows alone there too,
                # its layer and the sprites, so its see-through pixels show the backdrop; one shown
                # alone without sprites (`alone: :without_sprites`), on any layer, shows its layer
                # and nothing else. +work+ is the held layer's bit on both. (LDA leaves the carry the
                # compare set.) The compare is only in a game with such a background, so a game with
                # `alone: true` alone builds what it did before.
                if memory.reserved?(ROW_HELD_ALONE)
                  asm.lda(asm.abs(memory[ROW_HELD_ALONE]))
                  asm.beq("rt_bar_table_not_alone")
                  if held_hides_sprites
                    asm.cmp(SHOWN_WITHOUT_SPRITES)
                    asm.lda(asm.direct(work))
                    asm.bcs("rt_bar_table_without_sprites")
                    asm.ora(SPRITES_SHOWN)
                    asm.label("rt_bar_table_without_sprites")
                  else
                    asm.lda(asm.direct(work))
                    asm.ora(SPRITES_SHOWN)
                  end
                  asm.sta(asm.direct(work + 2))
                  asm.label("rt_bar_table_not_alone")
                end
              end
              # The lines above the bar, in one step or two; none for a bar at the top.
              asm.ldx(0)
              asm.lda(asm.abs(bar + BAR_TOP))
              asm.beq("rt_bar_table_below")
              asm.cmp(MOST_STEP_LINES + 1)
              asm.bcc("rt_bar_table_one_step")
              asm.sec
              asm.sbc(MOST_STEP_LINES)
              asm.sep(0x20)
              asm.sta(asm.abs(table + 2))
              asm.lda(MOST_STEP_LINES)
              asm.sta(asm.abs(table))
              asm.lda(asm.direct(work + 2))
              asm.sta(asm.abs(table + 1))
              asm.sta(asm.abs(table + 3))
              asm.rep(0x20)
              asm.ldx(4)
              asm.bra("rt_bar_table_below")
              asm.label("rt_bar_table_one_step")
              asm.sep(0x20)
              asm.sta(asm.abs(table))
              asm.lda(asm.direct(work + 2))
              asm.sta(asm.abs(table + 1))
              asm.rep(0x20)
              asm.ldx(2)
              # From the bar down: a step of one line, then the end of the table, which holds the
              # value to the bottom of the screen.
              asm.label("rt_bar_table_below")
              asm.sep(0x20)
              asm.lda(1)
              asm.sta(asm.abs_x(table))
              asm.lda(asm.direct(work + 4))
              asm.sta(asm.abs_x(table + 1))
              asm.stz(asm.abs_x(table + 2))
              asm.stz(asm.abs(channel + h::DMAP)) # a byte a line, to one port, from the table itself
              asm.lda(h::TM & 0xFF)
              asm.sta(asm.abs(channel + h::BBAD))
              asm.lda(table >> 16)
              asm.sta(asm.abs(channel + h::A1B))
              asm.rep(0x20)
              asm.lda(table & 0xFFFF)
              asm.sta(asm.abs(channel + h::A1TL))
              asm.lda(asm.abs(memory[HDMA_CHANNELS]))
              asm.ora(1 << (BAR_CHANNEL >> 4))
              asm.sta(asm.abs(memory[HDMA_CHANNELS]))
              asm.label("rt_bar_table_kept")
            end

            # BENDS. rt_bends_prepare (JSL, as a pass ends): for each layer in +bent+, the line table
            # the channel is not reading made from the layer's rows and its scroll across: +work+ is
            # the table's place (three bytes and a spare) and the lines left of a step.
            def emit_bends_prepare(asm, memory, work, bent, banded)
              layers = memory[LAYERS]
              asm.label("rt_bends_prepare")
              bent.each do |layer|
                tables = memory[bend_tables(layer)]
                offsets = memory[bend_offsets(layer)]
                tag = "rt_bends_prepare_#{layer}"
                emit_skip_straight_layer(asm, memory, layer, "#{tag}_done")
                # The table not shown: the second, past the first, while the first is shown.
                asm.lda(asm.abs(memory[BEND_SHOWN] + (layer * 2)))
                asm.beq("#{tag}_second")
                asm.lda(0)
                asm.bra("#{tag}_chosen")
                asm.label("#{tag}_second")
                asm.lda(BEND_TABLE_BYTES)
                asm.label("#{tag}_chosen")
                asm.clc
                asm.adc(tables & 0xFFFF) # the tables are in one bank (Memory#reserve_far), so this never carries
                asm.sta(asm.direct(work))
                asm.lda(tables >> 16)
                asm.sta(asm.direct(work + 2))
                asm.ldy(0)
                asm.ldx(0)
                scroll = asm.abs(layers + (layer * LAYER_STATE_BYTES) + LAYER_SCROLL_X)
                if banded
                  emit_band_steps(asm, work, offsets, scroll, tag)
                else
                  emit_line_steps(asm, work, offsets, scroll, tag)
                end
                asm.sep(0x20)
                asm.lda(0) # the end of the table
                asm.sta(asm.ind_long_y(work))
                asm.rep(0x20)
                asm.label("#{tag}_done")
              end
              asm.rtl
            end

            # A value for every line, two steps of them, from a word a row.
            def emit_line_steps(asm, work, offsets, scroll, tag)
              2.times do |step|
                asm.sep(0x20)
                asm.lda(REPEAT | BEND_STEP_LINES)
                asm.sta(asm.ind_long_y(work))
                asm.rep(0x20)
                asm.iny
                asm.lda(BEND_STEP_LINES)
                asm.sta(asm.direct(work + 4))
                asm.label("#{tag}_line_#{step}")
                asm.lda(asm.long_x(offsets))
                asm.clc
                asm.adc(scroll)
                asm.sta(asm.ind_long_y(work))
                asm.iny
                asm.iny
                asm.inx
                asm.inx
                asm.dec(asm.direct(work + 4))
                asm.bne("#{tag}_line_#{step}")
              end
            end

            # A step for each band, from the steps the game kept.
            def emit_band_steps(asm, work, offsets, scroll, tag)
              asm.label("#{tag}_band")
              asm.lda(asm.long_x(offsets))
              asm.beq("#{tag}_bands_done")
              asm.sep(0x20)
              asm.sta(asm.ind_long_y(work))
              asm.rep(0x20)
              asm.iny
              asm.lda(asm.long_x(offsets + 2))
              asm.clc
              asm.adc(scroll)
              asm.sta(asm.ind_long_y(work))
              asm.iny
              asm.iny
              BAND_STEP_BYTES.times { asm.inx }
              asm.bra("#{tag}_band")
              asm.label("#{tag}_bands_done")
            end

            # On to +past+ while +layer+'s rows are straight (LAYERS_STRAIGHT), in a game that has
            # any that can be: a scene that bends it is away. The block's code runs just before.
            def emit_skip_straight_layer(asm, memory, layer, past)
              return unless memory.reserved?(LAYERS_STRAIGHT)

              bent_now = "#{past}_bent_now"
              asm.lda(asm.abs(memory[LAYERS_STRAIGHT]))
              asm.and_a(1 << layer)
              asm.beq(bent_now)
              yield if block_given?
              asm.brl(past)
              asm.label(bent_now)
            end

            # In the blank: each bent layer's channel switched to the table just made, writing the
            # layer's BGnHOFS twice a line (low byte, then high). A layer whose rows are straight has
            # its channel left off, so the scroll written once in the blank holds for every line.
            def emit_bends_shown(asm, memory, bent)
              h = Console::SNESHardware
              bent.each do |layer|
                tables = memory[bend_tables(layer)]
                channel = h::DMA_BASE + (BEND_CHANNELS.fetch(layer) << 4)
                shown = memory[BEND_SHOWN] + (layer * 2)
                tag = "rt_bends_shown_#{layer}"
                emit_skip_straight_layer(asm, memory, layer, "#{tag}_done") do
                  asm.lda(asm.abs(memory[HDMA_CHANNELS]))
                  asm.and_a(0xFFFF ^ (1 << BEND_CHANNELS.fetch(layer)))
                  asm.sta(asm.abs(memory[HDMA_CHANNELS]))
                end
                asm.lda(asm.abs(shown))
                asm.eor(1)
                asm.sta(asm.abs(shown))
                asm.beq("#{tag}_first")
                asm.lda(BEND_TABLE_BYTES)
                asm.label("#{tag}_first") # A is nought here for the first
                asm.clc
                asm.adc(tables & 0xFFFF)
                asm.sta(asm.abs(channel + h::A1TL))
                asm.sep(0x20)
                asm.lda(tables >> 16)
                asm.sta(asm.abs(channel + h::A1B))
                asm.lda(h::DMA_TO_ONE_PORT_TWICE)
                asm.sta(asm.abs(channel + h::DMAP))
                asm.lda((h::BG1HOFS + (layer * 2)) & 0xFF)
                asm.sta(asm.abs(channel + h::BBAD))
                asm.rep(0x20)
                asm.lda(asm.abs(memory[HDMA_CHANNELS]))
                asm.ora(1 << BEND_CHANNELS.fetch(layer))
                asm.sta(asm.abs(memory[HDMA_CHANNELS]))
                asm.label("#{tag}_done")
              end
            end

            # In the blank: the channels that write a register a line at a time switched on.
            def emit_hdma_on(asm, memory)
              asm.sep(0x20)
              asm.lda(asm.abs(memory[HDMA_CHANNELS]))
              asm.sta(asm.abs(Console::SNESHardware::HDMAEN))
              asm.rep(0x20)
            end

            # A run's scratch on the direct page.
            def run_scratch(memory)
              RunScratch.new(list: memory.scratch(4), out: memory.scratch(4), held: memory.scratch(2),
                             tiles: memory.scratch(2), tile: memory.scratch(2), planes: memory.scratch(4))
            end

            # Tiles painted from a list. rt_tile_run_copy(run): run number +run+'s list made into its
            # tiles in the console's form, at its staging, and owed to video RAM in the next blank.
            # Bytes past what the list holds are nought, see-through, as the interpreter reads them.
            def emit_tile_run_copy(asm, memory, s)
              asm.label("rt_tile_run_copy")
              emit_tile_run_opening(asm, memory, s, "rt_tile_run_copy")
              asm.label("rt_tile_run_copy_tile")
              asm.ldx(0) # the row, two bytes a row
              asm.label("rt_tile_run_copy_row")
              asm.sep(0x20)
              4.times do |byte|
                read = "rt_tile_run_copy_byte_#{byte}"
                asm.cpy(asm.direct(s.held))
                asm.bcs("#{read}_past")
                asm.lda(asm.ind_long_y(s.list))
                asm.bra(read)
                asm.label("#{read}_past")
                asm.lda(0)
                asm.label(read)
                asm.iny
                # Two pixels, the left one first: each of its four bits into its plane in turn.
                8.times do |bit|
                  asm.lsr
                  asm.rol(asm.direct(s.planes + (bit % 4)))
                end
              end
              asm.rep(0x20)
              # Planes 0 and 1 at the row's two bytes of the tile, planes 2 and 3 sixteen on.
              asm.phy
              asm.txa
              asm.clc
              asm.adc(asm.direct(s.tile))
              asm.tay
              asm.lda(asm.direct(s.planes))
              asm.sta(asm.ind_long_y(s.out))
              asm.tya
              asm.clc
              asm.adc(16)
              asm.tay
              asm.lda(asm.direct(s.planes + 2))
              asm.sta(asm.ind_long_y(s.out))
              asm.ply
              asm.inx
              asm.inx
              asm.cpx(16)
              asm.branch_long(:bne, "rt_tile_run_copy_row")
              asm.lda(asm.direct(s.tile))
              asm.clc
              asm.adc(32)
              asm.sta(asm.direct(s.tile))
              asm.dec(asm.direct(s.tiles))
              asm.branch_long(:bne, "rt_tile_run_copy_tile")
              asm.rtl
            end

            # rt_tile_run_straight(run): a list already in the console's own form
            # (`console_format: true`), byte for byte into the run's staging, a byte past the
            # list's length reading nought as it does above. A game has this only if it asks for it.
            def emit_tile_run_straight(asm, memory, s)
              asm.label("rt_tile_run_straight")
              emit_tile_run_opening(asm, memory, s, "rt_tile_run_straight")
              asm.lda(asm.direct(s.tiles))
              5.times { asm.asl } # 32 bytes a tile
              asm.sta(asm.direct(s.tile))
              asm.sep(0x20)
              asm.label("rt_tile_run_straight_byte")
              asm.cpy(asm.direct(s.held))
              asm.bcs("rt_tile_run_straight_past")
              asm.lda(asm.ind_long_y(s.list))
              asm.bra("rt_tile_run_straight_read")
              asm.label("rt_tile_run_straight_past")
              asm.lda(0)
              asm.label("rt_tile_run_straight_read")
              asm.sta(asm.ind_long_y(s.out))
              asm.iny
              asm.cpy(asm.direct(s.tile))
              asm.bne("rt_tile_run_straight_byte")
              asm.rep(0x20)
              asm.rtl
            end

            # What both copies start with: the run noted as owed, and its list, staging, tiles and
            # the bytes its list holds read out of its entry in "art tile runs". Leaves Y nought.
            def emit_tile_run_opening(asm, memory, s, name)
              r = ->(n) { Memory.register(n) }
              asm.lda(asm.direct(r.call(0)))
              asm.asl
              asm.tax
              asm.lda(1)
              asm.sta(asm.abs_x(memory[TILE_RUNS_OWED]))
              asm.txa
              3.times { asm.asl } # an entry of the table
              asm.tax
              [[RUN_LIST, s.list], [RUN_STAGING, s.out]].each do |at, to|
                asm.lda(asm.long_x("art tile runs", at))
                asm.sta(asm.direct(to))
                asm.lda(asm.long_x("art tile runs", at + 2))
                asm.sta(asm.direct(to + 2))
              end
              asm.lda(asm.long_x("art tile runs", RUN_TILES))
              asm.sta(asm.direct(s.tiles))
              # The bytes the list holds, its run's bytes at most; then from its first byte, past the
              # header (a list never straddles a bank, Memory#reserve_far).
              asm.ldy(Lists::LENGTH)
              asm.lda(asm.ind_long_y(s.list))
              asm.cmp(asm.long_x("art tile runs", RUN_BYTES))
              asm.bcc("#{name}_held")
              asm.lda(asm.long_x("art tile runs", RUN_BYTES))
              asm.label("#{name}_held")
              asm.sta(asm.direct(s.held))
              asm.lda(asm.direct(s.list))
              asm.clc
              asm.adc(Lists::HEADER)
              asm.sta(asm.direct(s.list))
              asm.stz(asm.direct(s.tile))
              asm.ldy(0) # the list's byte
            end

            # In the blank: each run owed a copy, its staging to its tiles in video RAM, a piece of
            # MAP_PIECE bytes at a time as the blanks have room. +work+: the piece's bytes, and the
            # run's entry of the table.
            def emit_tile_run_upload(asm, memory, work, tile_runs, held_runs = {})
              h = Console::SNESHardware
              emit_held_run_upload(asm, memory, work, held_runs) unless held_runs.empty?
              (0...tile_runs).reject { |number| held_runs.key?(number) }.each do |number|
                done = "rt_upload_run#{number}_copied"
                piece = "rt_upload_run#{number}_piece"
                entry = number * RUN_ENTRY_BYTES
                owed = memory[TILE_RUNS_OWED] + (number * 2)
                asm.lda(asm.abs(owed))
                asm.branch_long(:beq, done)
                asm.stz(asm.abs(owed))
                asm.ldx(0)
                asm.label(piece)
                asm.txa
                asm.cmp(asm.long("art tile runs", entry + RUN_BYTES))
                asm.branch_long(:bcs, done)
                asm.stx(asm.direct(work))
                asm.lda(asm.long("art tile runs", entry + RUN_BYTES))
                asm.sec
                asm.sbc(asm.direct(work))
                asm.cmp(MAP_PIECE)
                asm.bcc("#{piece}_bytes")
                asm.lda(MAP_PIECE)
                asm.label("#{piece}_bytes")
                asm.sta(asm.direct(work))
                asm.jsr(asm.abs("rt_blank_room"))
                asm.lda(asm.direct(work))
                asm.sta(asm.abs(h::DMA_BASE + h::DASL))
                asm.txa
                asm.lsr # a word of video RAM for every two bytes
                asm.clc
                asm.adc(asm.long("art tile runs", entry + RUN_PLACE))
                asm.sta(asm.abs(h::VMADDL))
                asm.txa
                asm.clc
                asm.adc(asm.long("art tile runs", entry + RUN_STAGING)) # the staging is in one bank
                asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
                asm.sep(0x20)
                asm.lda(asm.long("art tile runs", entry + RUN_STAGING + 2))
                asm.sta(asm.abs(h::DMA_BASE + h::A1B))
                asm.lda(h::DMA_TO_TWO_PORTS)
                asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
                asm.lda(h::VMDATAL & 0xFF)
                asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
                asm.lda(1)
                asm.sta(asm.abs(h::MDMAEN))
                asm.rep(0x20)
                asm.txa
                asm.clc
                asm.adc(asm.direct(work))
                asm.tax
                asm.brl(piece)
                asm.label(done)
              end
            end

            # In the blank: each run held in the cartridge and owed a copy, straight from the picture it
            # shows to its tiles in video RAM, a strip at a time ("art held strips", in the order
            # Lowering::Picture.held_runs counts them). +held_runs+: each run's number and its strips.
            def emit_held_run_upload(asm, memory, work, held_runs)
              h = Console::SNESHardware
              strip = 0
              held_runs.each do |number, strips|
                done = "rt_upload_held#{number}_copied"
                entry = number * RUN_ENTRY_BYTES
                owed = memory[TILE_RUNS_OWED] + (number * 2)
                asm.lda(asm.abs(owed))
                asm.branch_long(:beq, done)
                asm.stz(asm.abs(owed))
                strips.times do
                  row = strip * HELD_STRIP_BYTES
                  strip += 1
                  asm.lda(asm.long("art held strips", row))
                  asm.jsr(asm.abs("rt_blank_room"))
                  asm.lda(asm.long("art held strips", row))
                  asm.sta(asm.abs(h::DMA_BASE + h::DASL))
                  asm.lda(asm.long("art held strips", row + 2))
                  asm.sta(asm.abs(h::VMADDL))
                  asm.lda(asm.abs(memory[tile_run_held(number)]))
                  asm.clc
                  asm.adc(asm.long("art held strips", row + 4))
                  asm.clc
                  asm.adc(asm.long("art tile runs", entry + RUN_STAGING))
                  asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
                  asm.sep(0x20)
                  asm.lda(asm.long("art tile runs", entry + RUN_STAGING + 2))
                  asm.sta(asm.abs(h::DMA_BASE + h::A1B))
                  asm.lda(h::DMA_TO_TWO_PORTS)
                  asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
                  asm.lda(h::VMDATAL & 0xFF)
                  asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
                  asm.lda(1)
                  asm.sta(asm.abs(h::MDMAEN))
                  asm.rep(0x20)
                end
                asm.label(done)
              end
            end

            # The cells changed, sent by the copying engine. Each entry of the queue is a cell's
            # address in video memory and then its word, four bytes laid out as the four ports
            # VMADDL, VMADDH, VMDATAL and VMDATAH are, so the engine told to write four ports one
            # after another (DMAP's transfer mode 4, DMA_TO_FOUR_PORTS) sets the address and writes
            # the word for every cell of the queue in one copy (fullsnes, "SNES DMA and HDMA",
            # transfer modes, and "SNES PPU Video Memory"). A cell costs the engine four bytes at
            # eight clocks each, and the processor's work is the setting up of each piece's copy,
            # the same however many cells the piece holds.
            #
            # Behind a map put up first, the cells can find the blank too short and wait for the
            # next, so they go before the colours: a frame between shows some of the cells in the old
            # colours, which is the pass's change arriving, and never the new colours over an old
            # cell. They go CELL_PIECE_BYTES at a time, each when
            # the blank has the lines left for it (Blank's rt_blank_time_for_cells). +work+'s first
            # word holds the bytes still to send, its second this piece's.
            def emit_cells_upload(asm, memory, work)
              h = Console::SNESHardware
              left = asm.direct(work)
              piece = asm.direct(work + 2)
              asm.lda(asm.abs(memory[CELLS]))
              asm.beq("rt_upload_cells_done")
              asm.asl # four bytes a cell
              asm.asl
              asm.sta(left)
              asm.ldx(0)
              asm.label("rt_upload_cell_piece")
              asm.jsr(asm.abs("rt_blank_time_for_cells"))
              asm.lda(left)
              asm.cmp(CELL_PIECE_BYTES)
              asm.bcc("rt_upload_cell_piece_bytes")
              asm.lda(CELL_PIECE_BYTES)
              asm.label("rt_upload_cell_piece_bytes")
              asm.sta(piece)
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.txa
              asm.clc
              asm.adc(memory[CELL_ENTRIES] & 0xFFFF) # the table is whole in one bank, so this never carries
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.sep(0x20)
              asm.lda(memory[CELL_ENTRIES] >> 16)
              asm.sta(asm.abs(h::DMA_BASE + h::A1B))
              asm.lda(h::DMA_TO_FOUR_PORTS)
              asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
              asm.lda(h::VMADDL & 0xFF)
              asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
              asm.txa
              asm.clc
              asm.adc(piece)
              asm.tax
              asm.lda(left)
              asm.sec
              asm.sbc(piece)
              asm.sta(left)
              asm.bne("rt_upload_cell_piece")
              asm.stz(asm.abs(memory[CELLS]))
              asm.label("rt_upload_cells_done")
            end

            # The blank's copies of a game with a big map: its strips and whole views first, which
            # go into cells the screen does not show, then the cells the pass changed, in the blank
            # that sends the sprite table and the scroll. So a changed cell never shows on the old
            # view a frame before its own comes. Room is asked for the cells and what follows them
            # at once, and what follows does not ask again (rt_upload_together_reserved). The cells
            # are counted a quarter over, and CELL_SETUP_LINES more, for setting their copies going.
            def emit_big_map_and_cells_upload(asm, memory, work)
              asm.jsr(asm.abs("rt_stream_upload"))
              bytes = asm.direct(work)
              asm.lda(asm.abs(memory[CELLS]))
              asm.bne("rt_upload_big_map_cells")
              asm.jump("rt_upload_big_map_no_cells")
              asm.label("rt_upload_big_map_cells")
              asm.sta(bytes)
              2.times { asm.asl } # four bytes a cell
              asm.clc
              asm.adc(bytes) # and the quarter over
              asm.clc
              asm.adc(SPRITE_TABLE_BYTES + (CELL_SETUP_LINES * Blank::BYTES_A_LINE))
              asm.sta(bytes)
              if memory.reserved?(PoseRooms::QUEUE)
                asm.lda(bytes)
                asm.clc
                asm.adc(asm.abs(memory[PoseRooms::COST]))
                asm.sta(bytes)
              end
              asm.lda(asm.abs(memory[Tint::STATE] + Tint::CHANGED))
              asm.beq("rt_upload_big_map_room")
              asm.lda(bytes)
              asm.clc
              asm.adc(COLOR_TABLE_BYTES)
              asm.sta(bytes)
              asm.label("rt_upload_big_map_room")
              asm.lda(bytes)
              asm.jsr(asm.abs("rt_blank_room_with_registers"))
              emit_cells_upload(asm, memory, work)
              asm.jump("rt_upload_together_reserved")
              asm.label("rt_upload_big_map_no_cells")
            end

            # The copy in the blank, with the screen on (Blank says how). A map put up goes first, a
            # piece of MAP_PIECE bytes at a time as the blanks have room, with the old picture still
            # up; then the cells changed (#emit_cells_upload); then, together in one blank, the sprite
            # table, the colours, each layer's map register and its scroll. A painted screen's copy
            # is Paint's rt_paint_upload. With the screen still off, before the first pass is shown,
            # everything goes at once.
            def emit_upload(asm, memory, work, painted, bar, bent, tile_runs, math_turns = false, scene_bars = false, held_runs = {},
                            third_layer = false, held_hides_sprites = false, big_maps: false, map_placing: nil)
              seconds = map_placing ? map_placing.seconds : {}
              h = Console::SNESHardware
              layers = memory[LAYERS]
              # The first pass's, with the screen off (Frame switches it on), and every other's.
              asm.label("rt_upload_whole")
              asm.label("rt_upload")
              asm.jsr(asm.abs("rt_upload_copy"))
              asm.rtl

              asm.label("rt_upload_copy")
              if painted
                asm.jmp(asm.abs("rt_paint_upload"))
                return
              end

              emit_scene_background_tiles_upload(asm, memory, work) if memory.reserved?(SCENE_BACKGROUND_TILES)

              # Each layer's map, if one is waiting, a piece at a time: X is how far it has got.
              layer_maps(third_layer).each_with_index do |at, layer|
                state = layers + (layer * LAYER_STATE_BYTES)
                done = "rt_upload_layer#{layer}_copied"
                piece = "rt_upload_layer#{layer}_piece"
                asm.lda(asm.abs(state + LAYER_PENDING))
                asm.beq(done)
                asm.ldx(0)
                asm.label(piece)
                asm.txa
                asm.cmp(asm.abs(state + LAYER_BYTES))
                asm.bcs(done)
                asm.lda(asm.abs(state + LAYER_BYTES)) # the bytes left, MAP_PIECE at most
                asm.stx(asm.direct(work))
                asm.sec
                asm.sbc(asm.direct(work))
                asm.cmp(MAP_PIECE)
                asm.bcc("#{piece}_bytes")
                asm.lda(MAP_PIECE)
                asm.label("#{piece}_bytes")
                asm.sta(asm.direct(work))
                asm.jsr(asm.abs("rt_blank_room"))
                asm.lda(asm.direct(work))
                asm.sta(asm.abs(h::DMA_BASE + h::DASL))
                asm.txa
                asm.lsr # a word of video RAM for every two bytes
                asm.clc
                asm.adc(seconds.key?(layer) ? asm.abs(next_map_place(memory, layer)) : at)
                asm.sta(asm.abs(h::VMADDL))
                asm.txa
                asm.clc
                asm.adc(asm.abs(state + LAYER_SOURCE)) # a map is whole in one bank, so this never carries
                asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
                asm.sep(0x20)
                asm.lda(asm.abs(state + LAYER_SOURCE + 2))
                asm.sta(asm.abs(h::DMA_BASE + h::A1B))
                asm.lda(h::DMA_TO_TWO_PORTS)
                asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
                asm.lda(h::VMDATAL & 0xFF)
                asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
                asm.lda(1)
                asm.sta(asm.abs(h::MDMAEN))
                asm.rep(0x20)
                asm.txa
                asm.clc
                asm.adc(asm.direct(work))
                asm.tax
                asm.bra(piece)
                asm.label(done)
              end

              emit_scene_tiles_upload(asm, memory, work) if memory.reserved?(SCENE_TILES)
              emit_tile_run_upload(asm, memory, work, tile_runs, held_runs)

              asm.jsr(asm.abs("rt_pose_fills")) if memory.reserved?(PoseRooms::QUEUE)

              if big_maps
                emit_big_map_and_cells_upload(asm, memory, work)
              else
                emit_cells_upload(asm, memory, work)
              end

              # Together: the rooms' new poses (PoseRooms), the sprite table whole, the colours if a
              # fade or a tint moved them, and each layer's map register, for a map just put up,
              # and scroll.
              rooms = memory.reserved?(PoseRooms::QUEUE)
              tint_changed = memory[Tint::STATE] + Tint::CHANGED
              asm.lda(asm.abs(tint_changed))
              asm.beq("rt_upload_together_bytes")
              asm.lda(COLOR_TABLE_BYTES)
              asm.label("rt_upload_together_bytes")
              asm.clc
              asm.adc(SPRITE_TABLE_BYTES)
              if rooms
                asm.clc
                asm.adc(asm.abs(memory[PoseRooms::COST]))
              end
              asm.jsr(asm.abs("rt_blank_room_with_registers"))
              asm.label("rt_upload_together_reserved") if big_maps
              if rooms
                asm.lda(asm.abs(memory[PoseRooms::QUEUED]))
                asm.beq("rt_upload_poses_copied")
                asm.jsr(asm.abs("rt_pose_copies"))
                asm.label("rt_upload_poses_copied")
              end
              asm.stz(asm.abs(h::OAMADDL))
              emit_dma(asm, h::DMA_TO_ONE_PORT, h::OAMDATA, asm.imm(memory[SHADOW_OAM] & 0xFFFF),
                       memory[SHADOW_OAM] >> 16, 544)
              asm.jsr(asm.abs("rt_tint_upload"))
              if math_turns
                asm.sep(0x20)
                asm.lda(asm.abs(memory[MATH]))
                asm.sta(asm.abs(h::CGADSUB))
                asm.lda(asm.abs(memory[MATH] + 1))
                asm.sta(asm.abs(h::TS))
                asm.rep(0x20)
              end
              if memory.reserved?(TILE_SIZES)
                asm.sep(0x20)
                asm.lda(asm.abs(memory[TILE_SIZES]))
                asm.sta(asm.abs(h::BGMODE))
                asm.rep(0x20)
              end
              layer_maps(third_layer).each_with_index do |at, layer|
                state = layers + (layer * LAYER_STATE_BYTES)
                kept = "rt_upload_layer#{layer}_register_kept"
                asm.lda(asm.abs(state + LAYER_PENDING))
                asm.beq(kept)
                asm.stz(asm.abs(state + LAYER_PENDING))
                asm.sep(0x20)
                if seconds.key?(layer)
                  # BGnSC holds the map's word in its top six bits, which are the high byte of a
                  # place a map can start on.
                  asm.lda(asm.abs(next_map_place(memory, layer) + 1))
                  asm.clc
                  asm.adc(asm.abs(state + LAYER_SC))
                else
                  asm.lda(asm.abs(state + LAYER_SC))
                  asm.ora((at >> 10) << 2)
                end
                asm.sta(asm.abs(h::BG1SC + layer))
                asm.rep(0x20)
                if seconds.key?(layer)
                  asm.lda(asm.abs(next_map_place(memory, layer)))
                  asm.sta(asm.abs(shown_map_place(memory, layer)))
                end
                asm.label(kept)
                # The scroll, each register written twice, its low byte and then its high. The
                # screen's first row is the console's line 1, not line 0, so a layer shows the map
                # row one past its vertical scroll there: the scroll written is one less than the
                # game's, which puts the map's row where the game set it.
                asm.lda(asm.abs(state + LAYER_SCROLL_X))
                emit_scroll_register(asm, h::BG1HOFS + (layer * 2))
                asm.lda(asm.abs(state + LAYER_SCROLL_Y))
                asm.dec
                emit_scroll_register(asm, h::BG1VOFS + (layer * 2))
              end
              emit_bar_table(asm, memory, work, scene_bars: scene_bars, third_layer: third_layer,
                                                held_hides_sprites: held_hides_sprites) if bar
              emit_bends_shown(asm, memory, bent)
              boxes = BackgroundBox.kept?(memory)
              asm.jsr(asm.abs("rt_background_box_upload")) if boxes
              emit_hdma_on(asm, memory) if bar || !bent.empty? || boxes
              asm.rts
            end
          end
        end
      end
    end
  end
end
