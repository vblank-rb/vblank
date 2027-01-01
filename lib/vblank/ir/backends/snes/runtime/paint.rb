# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # A painted screen on a console that only draws tiles.
          #
          # The Advance has screens that are a picture in memory, a colour for every pixel, which a
          # game paints into (`screen :bitmap`). A Super Nintendo has no such thing: everything it
          # shows is tiles. So a painted screen here is one background of 896 tiles, 32 across and 28
          # down, each shown once, so that together they are the screen: a pixel of the picture is a
          # pixel of one of them. Mode 3 (BGMODE) gives its first layer tiles of eight bits a pixel,
          # so every pixel is any of the 256 colours of the colour memory (SNES::PaintedArt picks
          # them while the game is built). Each tile is 64 bytes, so the 896 of them take 56K of the
          # console's 64K of video RAM (word addresses, as the console counts them):
          #
          #   $0000-$6FFF  the screen's tiles, in the order they are shown, row by row
          #   $7000-$77FF  the layer's map, 32 cells across and 64 down: which tile each cell shows
          #   $7860-$787F  the CLEAR TILE, every pixel the colour the screen was last cleared to
          #   $7880-$78BF  the SEE-THROUGH TILE, every pixel nought, never written (Boot leaves it so)
          #
          # A game with text at places known when it is built shows that text on a second layer
          # instead (TextLayer), whose map takes the rows of this map past the 32nd and whose tiles
          # the rest of video RAM past the see-through tile; such a game has no camera.
          #
          # Sprites over the picture (`sprite ..., over_picture: true`) are the console's own, drawn
          # over the layer, and their tiles take the rest of video RAM instead, so such a game paints
          # its text. A sprite's tile is four bits a pixel, 16 words, and OBSEL names where they are:
          # 256 from a base at a multiple of $2000 words, and 256 more from $1000 words after it
          # (fullsnes, "SNES PPU Sprites (OBJs)"). With the base at $6000 the first 256 are the
          # screen's own tiles from $6000 and the next 256 its map from $7000, so a sprite's tile is
          # one of the last 128, from $7800 (SPRITE_TILES_AT), less the clear and see-through tiles
          # among them (SPRITE_TILES_TAKEN): Art places the sprites' tiles there. Their colours are
          # the second half of the colour memory, which a sprite reads in lists of sixteen, so
          # SNES::PaintedArt keeps each list a sprite uses from the painting. The blank sends the
          # sprite table with the map (rt_paint_upload, SPRITE_TABLE_BYTES), so the sprites move in
          # the frame the picture changes.
          #
          # The map's rows past the picture's 28 show the see-through tile, so a view moved down or
          # up past the picture (`camera`) shows the backdrop there, colour 0 of the colour memory,
          # which is black and fades with the picture (Tint) as the interpreter's backdrop does. The
          # map is 32 cells across, as wide as the screen, so a view moved across wraps round; the
          # console's first window hides the layer outside the columns where the picture is
          # (rt_paint_camera), and the backdrop shows there.
          #
          # The game paints into a COPY in work RAM — $7F:0000 to $7F:DFFF of its upper bank, laid out
          # the same way — and the tiles it changed go to video RAM after the pass (rt_paint_upload).
          # On a cartridge with a Super FX the copy is the chip's RAM instead (ChipPaint).
          #
          # A clear writes nothing. Copying the whole screen is 57344 bytes, fourteen blanks' worth,
          # and a game that clears every pass would pay that every pass. Instead the clear moves the
          # screen on a GENERATION, and a tile last painted in an older generation is the clear
          # colour throughout, whatever the copy holds there (the Game Boy Color's painted screen does
          # the same). Such a tile is shown by pointing its cell of the map at the clear tile, two
          # bytes instead of 64. The first paint of a tile in a generation fills it with the clear
          # colour first and points its cell back at its own tile (rt_paint_ready). So each tile
          # keeps the generation it was last made ready in (GENERATIONS, a byte a tile), and work RAM
          # keeps the whole map as it is to be once the pass is shown (MAP_COPY).
          #
          # What a pass sends. The tiles painted in the pass, where they are in this generation: for
          # each row of tiles the copy keeps the leftmost and rightmost tile painted since the last
          # blank (DIRTY), and as the pass ends (rt_paint_prepare) each row's tiles of this generation
          # between them are put on a list of RUNS, side by side in video RAM and in the copy, a copy
          # each. Then, if they changed, the clear tile, the map and the colours of a fade or tint.
          #
          # On a plain cartridge a pass that clears paints only what changed (PaintLog): its paintings
          # are written down as it asks for them, and as it ends only the tiles that come out
          # different from what the copy holds are painted and sent, and only the cells of the map
          # that changed. A pass that draws what the last one drew sends nothing. A pass that has
          # not cleared paints at once, as here. On a Super FX cartridge, whose chip paints, only a
          # pass the same as the last is passed over (RepeatLog); any other paints at once.
          #
          # The copy to video RAM is spread over blanks, with the screen on (Blank says how): the
          # runs go one at a time, each when the blank has room and time for it. The map, the clear
          # tile and the colours go last, all in one blank: until then a tile that was the clear
          # colour still shows the clear tile, so a tile sent early is not seen early, and the
          # colours never show with the last pass's tiles. A tile painted in both passes shows as it
          # arrives; a pass that changes more than a blank holds of such tiles still shows them
          # coming in down the screen. On a plain cartridge a change bigger than a few blanks hold
          # goes with the screen off instead, in one go (LOAD_SCREEN_OFF).
          #
          # On a super FX cartridge the screen is off where the picture's top and bottom are black
          # (Letterbox), and the copy has those lines as well as the blank's: a first-person view in
          # the middle of the screen arrives in one frame's worth of them.
          #
          # A tile keeps its pixels in planes. A pixel's colour is a place in the colour memory, eight
          # bits; a tile keeps the first bit of each of its 64 pixels together, a row of eight pixels
          # to a byte, leftmost pixel in the top bit, then the second bit of each, and so on. Its 64
          # bytes are the rows' planes 0 and 1 side by side (row 0's plane 0, row 0's plane 1, row
          # 1's...), then planes 2 and 3, then 4 and 5, then 6 and 7. So painting one pixel touches
          # eight bytes, but painting eight pixels of a row of one tile touches the same eight bytes:
          # everything here paints a row of a tile at a time, a MASK of which of its eight pixels.
          #
          #   rt_paint_start    at power-on: Mode 3, the map, the colours, the whole screen to paint in
          #   rt_paint_area     what follows paints only inside a rectangle (`inside`)
          #   rt_paint_camera   the view moved over the picture (`camera`)
          #   rt_paint_clear    the screen, or the rectangle, in one colour
          #   rt_paint_fill     a rectangle in one colour
          #   rt_paint_blit     a picture (SNES::PaintedArt's) at a place
          #   rt_paint_blit_one_of  one of a list of pictures, by number
          #   rt_paint_blit_inked   text whose colour is picked as the game runs, in an ink whose
          #                         colour changes rather than its tiles
          #   rt_paint_save     the patch of the screen under a sprite, kept
          #   rt_paint_restore  the patch put back
          #   rt_paint_prepare  as a pass ends: the runs of tiles to send
          #   rt_paint_upload   in the blank: the runs, then the map, the clear tile and the colours
          module Paint
            COLUMNS = 32
            ROWS = 28
            TILES = COLUMNS * ROWS
            TILE_BYTES = 64
            WIDTH = COLUMNS * 8
            HEIGHT = ROWS * 8
            COPY = 0x7F0000
            COPY_BYTES = TILES * TILE_BYTES
            MAP = 0x7000
            MAP_BYTES = TILES * 2

            # The clear tile is tile 963, at $7860, past the map, where no tile of the screen is. A
            # cell of the map is a word: the tile's number in its low ten bits, and above them its
            # colours' group, its priority and whether it is drawn flipped across or down. The cell
            # that shows the clear tile is drawn flipped both ways, which a tile of one colour does
            # not show, so that both of its bytes are $C3 — and so the whole map can be pointed at
            # it by the copying engine sending one byte over and over (DMA_FIXED_SOURCE).
            CLEAR_TILE = 963
            CLEAR_TILE_AT = CLEAR_TILE * TILE_BYTES / 2
            CLEAR_CELL = 0xC3C3
            # The cell that shows the see-through tile, the tile after the clear tile.
            SEE_THROUGH_CELL = CLEAR_TILE + 1
            # Sprites over the picture (see the top): where their tiles start in video RAM, the
            # first of them as a sprite numbers its tiles from OBSEL's base, and the ones the clear
            # and see-through tiles take among them. A sprite's tile is 16 words.
            SPRITE_TILE_WORDS = 16
            SPRITE_TILES_AT = 0x7800
            FIRST_SPRITE_TILE = (SPRITE_TILES_AT - Picture::SPRITE_TILES) / SPRITE_TILE_WORDS
            SPRITE_TILES_TAKEN = ((CLEAR_TILE_AT - Picture::SPRITE_TILES) / SPRITE_TILE_WORDS...
                                  (((SEE_THROUGH_CELL + 1) * TILE_BYTES / 2) - Picture::SPRITE_TILES) / SPRITE_TILE_WORDS).to_a.freeze
            # The sprite table, sent whole with the map in the blank: 128 rows of four bytes, then
            # 32 bytes of each row's two top bits.
            SPRITE_TABLE_BYTES = 544
            # The map's rows: the picture's, then the see-through ones to its foot.
            MAP_ROWS = 64
            # BG1SC's size bits for a map 32 cells across and 64 down.
            MAP_32_BY_64 = 0x02
            # Where the camera puts the view: how far it is scrolled across, how far down (one less,
            # for the screen's first row, see rt_paint_start), the window's left and right columns
            # as WH0 and WH1 take them (a byte each, the left lowest), whether they changed since
            # the last blank sent them, and the place the game gave, 32 bits each way, for a reader
            # of the run (SNES::HeadlessRun).
            CAMERA = "rt paint camera"
            CAMERA_ACROSS = 0
            CAMERA_DOWN = 2
            CAMERA_WINDOW = 4
            CAMERA_CHANGED = 6
            CAMERA_X = 8
            CAMERA_Y = 12
            CAMERA_BYTES = 16
            # The window when the picture shows across the whole screen, and when none of it does
            # (its left past its right: no columns).
            WHOLE_WINDOW = 0xFF00
            NO_WINDOW = 0x00FF

            # Where painting is held to (`inside`): its left, top, right and bottom, right and bottom
            # just past it; then AREA_PART, nought when that is the whole screen, as it nearly
            # always is, so a painting compared with the last pass's (PaintLog) compares one word
            # for its area and not four. Kept and given back as AREA_WORDS words.
            AREA = "rt paint area"
            AREA_PART = 8
            AREA_WORDS = 5
            # AREA_PART when the area is less than the whole screen: a bit above any kind of
            # painting, so it goes in with the kind (PaintLog).
            PART_OF_SCREEN = 0x100
            # For each row of tiles, the leftmost and rightmost tile changed since the last blank: a
            # word each. A row with none has its leftmost past its rightmost (NONE_LEFT, 0).
            DIRTY = "rt paint dirty"
            NONE_LEFT = COLUMNS
            # For each tile column, which of its pixels the painting at hand may touch: worked out
            # once a picture or a patch (rt_paint_column_masks), not for every row of it.
            COLUMN_MASKS = "rt paint column masks"
            # The screen's generation, from 0 to one short of NO_GENERATION, and each tile's, a byte
            # each: the generation the tile was made ready in. Coming round, every tile is put in
            # NO_GENERATION, which the screen is never in, so no tile is taken for the new one.
            GENERATION = "rt paint generation"
            GENERATIONS = "rt paint generations"
            NO_GENERATION = 0xFF
            # The colour the screen was last cleared to (its place), its four words of planes as a
            # tile's row keeps them (rt_paint_planes), and the clear tile made of them, in work RAM.
            CLEAR_PLACE = "rt paint clear place"
            CLEAR_PLANES = "rt paint clear planes"
            CLEAR_TILE_COPY = "rt paint clear tile"
            # The map as the pass leaves it: a word for each of the screen's cells.
            MAP_COPY = "rt paint map"
            # A tile's rows of one plane pair take sixteen bytes; past the eighth row, a row further
            # down is at the start of the tile a row of tiles (32 tiles of 64 bytes) on.
            TILE_ROWS_BYTES = 16
            TILE_ROW_STEP = (32 * 64) - TILE_ROWS_BYTES
            # What a patch holds before its rows: a word, nought where nothing was saved, and the
            # place it was saved from, kept only where part of it was off the screen, which the
            # word then says (PATCH_CLIPPED, its top bit).
            PATCH_HEADER_BYTES = 6
            PATCH_CLIPPED = 0x8001
            # 1 while the picture is what a repaint of every sprite on it would leave.
            SPRITES_AS_DRAWN = "rt paint sprites as drawn"
            # Whether the map, or the clear tile, changed since the last blank sent them.
            MAP_CHANGED = "rt paint map changed"
            CLEAR_CHANGED = "rt paint clear changed"
            # The runs of tiles to send, each its first tile and how many, a word each: from the
            # start, the runs of tiles not on the screen now, to RUNS_END; and from the end back to
            # IN_PLACE_START, the runs of tiles that are (see SHOWN_IN). A run is a tile or more,
            # so there are never more runs than tiles.
            RUNS = "rt paint runs"
            RUNS_END = "rt paint runs end"
            IN_PLACE_START = "rt paint in place start"
            MOST_RUNS = TILES
            # Which tiles are on the screen now: for each tile, the generation it was last sent in
            # (written as a pass is prepared), and the generation the screen shows (SHOWN_GENERATION,
            # a word: nothing, past any byte, at power-on). A tile whose two match has its cell
            # pointing at its own slot of video RAM in the map on the screen, so whatever is copied
            # into that slot is seen as it arrives; such tiles go last, with the map. Each pass is
            # shown before the next is prepared, so the generation shown is the one the last pass
            # was prepared in. Readying and clearing leave these alone, so a pass that clears twice,
            # or as the generations come round, still knows. When a byte's generations come round
            # to one a tile was last sent in long ago, that tile is taken to be on the screen when
            # it is not: it goes last when it need not, which is only later.
            SHOWN_IN = "rt paint shown in"
            SHOWN_GENERATION = "rt paint shown generation"
            NOTHING_SHOWN = 0xFFFF

            # The most inks a game paints text in (rt_paint_blit_inked), and for each the generation it
            # was last set in, a word.
            MOST_INKS = 64
            INK_GENERATIONS = "rt paint ink generations"
            # How many times the whole screen has been cleared, a word that comes round: what an
            # ink's generation counts. Not the tiles' generation, which a deferred clear (PaintLog)
            # leaves as it was while the screen still shows the last pass.
            CLEARS = "rt paint clears"

            # A big change is loaded with the screen off, on a plain cartridge (PaintLog): a pass
            # whose tiles to send are more than SCREEN_OFF_BLANKS blanks hold would take a frame for
            # each with the screen on. The console's own games load a screen that size with the
            # screen switched off (INIDISP's forced blank), when video RAM takes writes on every
            # line, so here it goes in one go: the screen off as the blank starts, everything sent,
            # and the screen on again in the blank the load ends in or the next. The frames between
            # are black, a frame for a load of half the screen, and the frame after shows the pass's
            # whole picture.
            #
            # A black frame is a frame the screen does not show: the interpreter has no frame
            # between two passes, and the checked run holds each pass's picture as it is shown, so
            # what it holds is the same either way. What a player sees is a frame of nothing in the
            # place of many frames of the last picture, as at a retail game's change of screen.
            #
            # Only the first BIG_PASSES_SCREEN_OFF of a stretch of big passes are loaded so: two, so
            # that two pictures taking turns (PaintTurns) each arrive so the first time they show.
            # A third big pass running means the game changes most of the screen on every pass, and
            # loaded with the screen off it would show a black frame between every two pictures, a
            # flicker the console's own games never show: it is sent with the screen on, over the
            # blanks it takes. (LOAD_SCREEN_OFF: this pass's change goes with the screen off;
            # BIG_PASSES: how many big passes have run up to the last one, held at the most.)
            SCREEN_OFF_BLANKS = 3
            SCREEN_OFF_TILES = SCREEN_OFF_BLANKS * Blank::BLANK_BYTES / TILE_BYTES
            BIG_PASSES_SCREEN_OFF = 2
            LOAD_SCREEN_OFF = "rt paint load screen off"
            BIG_PASSES = "rt paint big passes"

            # The direct page the routines work on.
            Scratch = Data.define(:left, :right, :top, :bottom, :area, :y, :row, :count, :chunk, :last,
                                  :shift, :mask, :not_mask, :planes, :left_planes, :right_planes,
                                  :pointer, :height, :across, :first_x, :temp, :column, :tile, :mark_row,
                                  :mark_count, :run) do
              def area_left = area
              def area_top = area + 2
              def area_right = area + 4
              def area_bottom = area + 6
            end

            R = Ractor.make_shareable(->(n) { Memory.register(n) })

            module_function

            # On a cartridge with a Super FX (+chip+) the copy is the chip's RAM, so work RAM keeps
            # none, and what the painted screen keeps beside it goes with the rest of work RAM's far
            # places; on a plain one it goes in the last bank, after the copy.
            # +turns+ keeps room for a second picture to swap with (PaintTurns).
            def reserve(memory, chip: false, text_layer: false, turns: false, watched: false)
              memory.reserve(SPRITES_AS_DRAWN, 2) if watched
              memory.reserve_last_bank("rt paint copy", COPY_BYTES) unless chip
              # Far from the chip's own memory when the chip paints, else in the last bank.
              far = ->(name, bytes) { chip ? memory.reserve_far(name, bytes) : memory.reserve_last_bank(name, bytes) }
              chip ? memory.name_place(GENERATIONS, ChipPaint::GENERATIONS) : far.call(GENERATIONS, TILES)
              far.call(MAP_COPY, MAP_BYTES)
              far.call(CLEAR_TILE_COPY, TILE_BYTES)
              far.call(RUNS, MOST_RUNS * 4)
              far.call(SHOWN_IN, TILES)
              memory.reserve_far(INK_GENERATIONS, MOST_INKS * 2)
              memory.reserve(AREA, AREA_WORDS * 2)
              memory.reserve(DIRTY, ROWS * 4)
              memory.reserve(COLUMN_MASKS, COLUMNS * 2)
              memory.reserve(GENERATION, 2)
              memory.reserve(CLEARS, 2)
              memory.reserve(CLEAR_PLACE, 2)
              memory.reserve(CLEAR_PLANES, 8)
              memory.reserve(MAP_CHANGED, 2)
              memory.reserve(CLEAR_CHANGED, 2)
              memory.reserve(RUNS_END, 2)
              memory.reserve(IN_PLACE_START, 2)
              memory.reserve(SHOWN_GENERATION, 2)
              memory.reserve(CAMERA, CAMERA_BYTES)
              unless chip
                memory.reserve(LOAD_SCREEN_OFF, 2)
                memory.reserve(BIG_PASSES, 2)
              end
              chip ? RepeatLog.reserve(memory) : PaintLog.reserve(memory, turns: turns)
              TextLayer.reserve(memory) if text_layer && !chip
            end

            def scratch(memory)
              Scratch.new(left: memory.scratch(2), right: memory.scratch(2), top: memory.scratch(2),
                          bottom: memory.scratch(2), area: memory.scratch(8), y: memory.scratch(2),
                          row: memory.scratch(2), count: memory.scratch(2), chunk: memory.scratch(2),
                          last: memory.scratch(2), shift: memory.scratch(2), mask: memory.scratch(2),
                          not_mask: memory.scratch(2), planes: memory.scratch(8), left_planes: memory.scratch(10),
                          right_planes: memory.scratch(10), pointer: memory.scratch(4), height: memory.scratch(2),
                          across: memory.scratch(2), first_x: memory.scratch(2), temp: memory.scratch(4),
                          column: memory.scratch(2), tile: memory.scratch(2), mark_row: memory.scratch(2),
                          mark_count: memory.scratch(2), run: memory.scratch(2))
            end

            # +chip+ for a cartridge with a Super FX: see ChipPaint, which says what changes there.
            # +sprites+ for a game with sprites over the picture, whose table the blank sends.
            def emit(asm, memory, s, chip: false, columns: false, sprites: false)
              bank = chip ? ChipPaint::COPY >> 16 : COPY >> 16
              logged = !chip
              emit_start(asm, memory, logged)
              emit_area(asm, memory, s)
              emit_camera(asm, memory, s)
              emit_helpers(asm, memory, s, bank, logged)
              PaintLog.emit(asm, memory, s, bank) if logged
              RepeatLog.emit(asm, memory) if RepeatLog.kept?(memory)
              emit_clear(asm, memory, s, logged)
              chip ? ChipFill.emit_console(asm, memory, s) : emit_fill(asm, memory, s, bank, logged)
              emit_column(asm, memory) if columns
              emit_blit(asm, memory, s, bank, logged, chip: chip)
              emit_patches(asm, memory, s, bank, logged)
              emit_prepare(asm, memory, s, logged)
              emit_upload(asm, memory, s, bank, logged, sprites: sprites)
              emit_send_run(asm, memory, bank)
              emit_send_runs(asm, memory, s)
              emit_tables(asm)
            end

            # --- power-on ---

            def emit_start(asm, memory, logged)
              h = Console::SNESHardware
              # A game with a text layer has no camera, and its map's rows past the picture's are
              # the text layer's map (TextLayer).
              layer = TextLayer.kept?(memory)
              asm.label("rt_paint_start")
              asm.sep(0x20)
              asm.lda(0x03) # mode 3: the first layer's tiles eight bits a pixel
              asm.sta(asm.abs(h::BGMODE))
              asm.stz(asm.abs(h::BG12NBA)) # its tiles from $0000
              asm.lda(((MAP >> 10) << 2) | (layer ? 0 : MAP_32_BY_64)) # its map at $7000, 32 cells across and 64 down (32)
              asm.sta(asm.abs(h::BG1SC))
              # The first window hides the layer outside its columns (W12SEL: the window on, its
              # outside the part hidden; TMW: on the main screen), every column at power-on.
              asm.stz(asm.abs(h::WH0))
              asm.lda(0xFF)
              asm.sta(asm.abs(h::WH1))
              asm.lda(0x03)
              asm.sta(asm.abs(h::W12SEL))
              asm.lda(0x01)
              asm.sta(asm.abs(h::TMW))
              asm.lda(layer ? 0x03 : 0x01) # the first layer alone on the main screen, or with the text layer
              asm.sta(asm.abs(h::TM))
              # The screen's first row is the console's line 1 (see Runtime::Picture's scroll), so the
              # layer is scrolled up one: -1 is $3FF in the register's ten bits.
              asm.lda(0xFF)
              asm.sta(asm.abs(h::BG1VOFS))
              asm.lda(0x03)
              asm.sta(asm.abs(h::BG1VOFS))
              asm.rep(0x20)
              # The map: every cell of the picture shows the clear tile, black at power-on, as the
              # screen starts, and every cell past it the see-through tile.
              asm.lda(MAP)
              asm.sta(asm.abs(h::VMADDL))
              asm.ldx(0)
              asm.label("rt_paint_start_cell")
              asm.lda(CLEAR_CELL)
              asm.cpx(TILES)
              asm.bcc("rt_paint_start_cell_shown")
              asm.lda(SEE_THROUGH_CELL)
              asm.label("rt_paint_start_cell_shown")
              asm.sta(asm.abs(h::VMDATAL))
              asm.inx
              asm.cpx(COLUMNS * (layer ? COLUMNS : MAP_ROWS))
              asm.bne("rt_paint_start_cell")
              asm.jsr(asm.abs("rt_paint_layer_start")) if layer
              # The colours, all 256.
              asm.sep(0x20)
              asm.stz(asm.abs(h::CGADD))
              asm.rep(0x20)
              Picture.emit_dma(asm, h::DMA_TO_ONE_PORT, h::CGDATA, asm.imm("art colors"), asm.bank_of("art colors"), 512)
              # ...and where they change as the game runs (an ink's, rt_paint_blit_inked), there too.
              asm.jsl(asm.long("rt_colors_start")) if memory.reserved?(Tint::COLORS_NOW)
              # Paint anywhere, and nothing changed yet. The screen starts cleared to place 0, black,
              # in generation 0, which no tile is in yet; the copy, the clear tile in video RAM and the
              # clear colour's planes start all nought, as Boot leaves them.
              asm.jsl(asm.long("rt_paint_anywhere"))
              emit_no_generation_everywhere(asm, memory, "rt_paint_start")
              Picture.emit_fill_work_ram(asm, memory[SHOWN_IN], TILES, "rt_paint_no_generation")
              Picture.emit_fill_work_ram(asm, memory[MAP_COPY], MAP_BYTES, "rt_paint_clear_cell")
              cleared = [GENERATION, CLEARS, CLEAR_PLACE, MAP_CHANGED, CLEAR_CHANGED, RUNS_END]
              cleared += [LOAD_SCREEN_OFF, BIG_PASSES] if logged
              cleared.each do |name|
                asm.stz(asm.abs(memory[name]))
              end
              asm.lda(NOTHING_SHOWN)
              asm.sta(asm.abs(memory[SHOWN_GENERATION]))
              asm.lda(MOST_RUNS * 4)
              asm.sta(asm.abs(memory[IN_PLACE_START]))
              asm.stz(asm.abs(memory[CAMERA] + CAMERA_ACROSS))
              asm.lda(0x03FF)
              asm.sta(asm.abs(memory[CAMERA] + CAMERA_DOWN))
              asm.lda(WHOLE_WINDOW)
              asm.sta(asm.abs(memory[CAMERA] + CAMERA_WINDOW))
              [CAMERA_CHANGED, CAMERA_X, CAMERA_X + 2, CAMERA_Y, CAMERA_Y + 2].each do |at|
                asm.stz(asm.abs(memory[CAMERA] + at))
              end
              asm.ldx(0)
              asm.label("rt_paint_start_row")
              asm.lda(NONE_LEFT)
              asm.sta(asm.abs_x(memory[DIRTY]))
              asm.stz(asm.abs_x(memory[DIRTY] + 2))
              asm.inx
              asm.inx
              asm.inx
              asm.inx
              asm.cpx(ROWS * 4)
              asm.bne("rt_paint_start_row")
              PaintLog.emit_start(asm, memory) if logged
              RepeatLog.emit_start(asm, memory) if RepeatLog.kept?(memory)
              Letterbox.emit_start(asm, memory) if Letterbox.kept?(memory)
              asm.rtl
            end

            # Every tile put in NO_GENERATION. In work RAM the copying engine does it
            # (Picture.emit_fill_work_ram); in a Super FX's RAM (ChipPaint), which the engine's work RAM port
            # cannot reach, a loop of 16-bit stores does, two tiles a store. +prefix+ makes its labels
            # its own. A changes; X is left at the end.
            def emit_no_generation_everywhere(asm, memory, prefix)
              address = memory[GENERATIONS]
              return Picture.emit_fill_work_ram(asm, address, TILES, "rt_paint_no_generation") if address >= Picture::WORK_RAM

              asm.ldx(0)
              asm.lda((NO_GENERATION << 8) | NO_GENERATION)
              asm.label("#{prefix}_no_generation")
              asm.sta(asm.long_x(address))
              asm.inx
              asm.inx
              asm.cpx(TILES)
              asm.bne("#{prefix}_no_generation")
            end

            # --- the area ---

            # rt_paint_area(x, y, w, h): painting held to the rectangle, as far as it is on the
            # screen. rt_paint_anywhere: the whole screen. The lowering keeps the area there was
            # before an `inside` on the stack and puts it back after (Lowering::Paint). +width+ and
            # +height+ are the screen's, in the game's pixels (PaintDoubled's are smaller), and +top+
            # the first row painted (PaintDoubled paints only the rows shown, +top+ to +height+).
            def emit_area(asm, memory, s, width: WIDTH, height: HEIGHT, top: 0)
              area = memory[AREA]
              asm.label("rt_paint_area")
              # The right and bottom: the left and top plus the width and height.
              [[R.call(0), R.call(2), R.call(4)], [R.call(1), R.call(3), R.call(5)]].each do |at, size, out|
                asm.clc
                asm.lda(asm.direct(at))
                asm.adc(asm.direct(size))
                asm.sta(asm.direct(out))
                asm.lda(asm.direct(at + 2))
                asm.adc(asm.direct(size + 2))
                emit_far_edge(asm, "area", out)
              end
              asm.stz(asm.direct(s.temp))
              asm.lda(width)
              asm.sta(asm.direct(s.temp + 2))
              emit_clamp(asm, "area", R.call(0), s.temp, s.temp + 2, s.left)
              emit_clamp(asm, "area", R.call(4), s.temp, s.temp + 2, s.right)
              if top.positive?
                asm.lda(top)
                asm.sta(asm.direct(s.temp))
              end
              asm.lda(height)
              asm.sta(asm.direct(s.temp + 2))
              emit_clamp(asm, "area", R.call(1), s.temp, s.temp + 2, s.top)
              emit_clamp(asm, "area", R.call(5), s.temp, s.temp + 2, s.bottom)
              [s.left, s.top, s.right, s.bottom].each_with_index do |from, i|
                asm.lda(asm.direct(from))
                asm.sta(asm.abs(area + (i * 2)))
              end
              asm.lda(PART_OF_SCREEN)
              asm.sta(asm.abs(area + AREA_PART))
              [[s.left, 0], [s.top, top], [s.right, width], [s.bottom, height]].each do |at, whole|
                asm.lda(asm.direct(at))
                asm.cmp(whole)
                asm.bne("rt_paint_area_part")
              end
              asm.stz(asm.abs(area + AREA_PART))
              asm.label("rt_paint_area_part")
              asm.rtl

              asm.label("rt_paint_anywhere")
              asm.stz(asm.abs(area + AREA_PART))
              asm.stz(asm.abs(area))
              if top.positive?
                asm.lda(top)
                asm.sta(asm.abs(area + 2))
              else
                asm.stz(asm.abs(area + 2))
              end
              asm.lda(width)
              asm.sta(asm.abs(area + 4))
              asm.lda(height)
              asm.sta(asm.abs(area + 6))
              asm.rtl
            end

            # The high half of a right or bottom edge, in A straight from its sum, stored at +out+.
            # A sum that does not fit in 32 bits comes out on the other side of nought, so the edge
            # is made the far end of the numbers the true sum is on, which emit_clamp holds to the
            # bounds. A sum that fits costs one branch.
            def emit_far_edge(asm, routine, out)
              tag = "rt paint far edge #{routine} #{out}"
              asm.bvc("#{tag} fits")
              asm.bmi("#{tag} above")
              asm.lda(0x8000)
              asm.bra("#{tag} fits")
              asm.label("#{tag} above")
              asm.lda(0x7FFF)
              asm.label("#{tag} fits")
              asm.sta(asm.direct(out + 2))
            end

            # +out+ = the 32-bit number at +at+ held between the words at +low+ and +high+ (two small
            # numbers, nought or more).
            def emit_clamp(asm, routine, at, low, high, out)
              tag = "rt paint clamp #{routine} #{out}"
              asm.lda(asm.direct(at + 2))
              asm.bmi("#{tag} low")
              asm.bne("#{tag} high")
              asm.lda(asm.direct(at))
              asm.cmp(asm.direct(low))
              asm.bcc("#{tag} low")
              asm.cmp(asm.direct(high))
              asm.bcs("#{tag} high")
              asm.bra("#{tag} keep")
              asm.label("#{tag} low")
              asm.lda(asm.direct(low))
              asm.bra("#{tag} keep")
              asm.label("#{tag} high")
              asm.lda(asm.direct(high))
              asm.label("#{tag} keep")
              asm.sta(asm.direct(out))
            end

            # --- the camera ---

            # rt_paint_camera(x, y): screen (0, 0) shows what was painted at (x, y) from the next
            # blank on, and the backdrop past the picture's edges. A view the picture's width or
            # more across, or its height or more down, shows nothing of it, so the place is held to
            # those first and the rest is worked in 16 bits:
            #
            #   across: the layer scrolled across by x; the window keeps the columns from -x (or 0)
            #           to 255 - x (or 255), the ones the picture is in, and hides the rest — all of
            #           them when x is 256 or -256, the window's left then past its right
            #   down:   the layer scrolled down by y, one less for the screen's first row; the map's
            #           rows past the picture show the see-through tile, 288 rows of them, enough for
            #           a view from 224 above the picture to 224 below it
            def emit_camera(asm, memory, s)
              camera = memory[CAMERA]
              asm.label("rt_paint_camera")
              [[R.call(0), CAMERA_X], [R.call(1), CAMERA_Y]].each do |from, to|
                asm.lda(asm.direct(from))
                asm.sta(asm.abs(camera + to))
                asm.lda(asm.direct(from + 2))
                asm.sta(asm.abs(camera + to + 2))
              end
              emit_clamp_signed(asm, R.call(0), WIDTH, s.left)
              emit_clamp_signed(asm, R.call(1), HEIGHT, s.top)
              asm.lda(asm.direct(s.left))
              asm.sta(asm.abs(camera + CAMERA_ACROSS))
              asm.lda(asm.direct(s.top))
              asm.dec
              asm.sta(asm.abs(camera + CAMERA_DOWN))
              # The window's left: -x for a view moved left, else the first column.
              asm.lda(asm.direct(s.left))
              asm.bpl("rt_paint_camera_from_first")
              asm.eor(0xFFFF)
              asm.inc
              asm.bra("rt_paint_camera_left")
              asm.label("rt_paint_camera_from_first")
              asm.lda(0)
              asm.label("rt_paint_camera_left")
              asm.cmp(WIDTH)
              asm.bcs("rt_paint_camera_none")
              asm.sta(asm.direct(s.temp))
              # ...and its right: 255 - x for a view moved right, else the last column.
              asm.lda(WIDTH - 1)
              asm.sec
              asm.sbc(asm.direct(s.left))
              asm.bit(asm.direct(s.left))
              asm.bpl("rt_paint_camera_right")
              asm.lda(WIDTH - 1)
              asm.label("rt_paint_camera_right")
              asm.cmp(0)
              asm.bmi("rt_paint_camera_none")
              asm.xba
              asm.ora(asm.direct(s.temp))
              asm.bra("rt_paint_camera_window")
              asm.label("rt_paint_camera_none")
              asm.lda(NO_WINDOW)
              asm.label("rt_paint_camera_window")
              asm.sta(asm.abs(camera + CAMERA_WINDOW))
              asm.lda(1)
              asm.sta(asm.abs(camera + CAMERA_CHANGED))
              asm.rtl
            end

            # +out+ = the 32-bit number at +at+ held between -+limit+ and +limit+, as 16 bits.
            def emit_clamp_signed(asm, at, limit, out)
              tag = "rt paint clamp signed #{at}"
              asm.lda(asm.direct(at + 2))
              asm.bmi("#{tag} below")
              asm.bne("#{tag} high")
              asm.lda(asm.direct(at))
              asm.cmp(limit + 1)
              asm.bcc("#{tag} keep")
              asm.label("#{tag} high")
              asm.lda(limit)
              asm.bra("#{tag} keep")
              asm.label("#{tag} below")
              asm.cmp(0xFFFF)
              asm.bne("#{tag} low")
              asm.lda(asm.direct(at))
              asm.cmp(0x10000 - limit)
              asm.bcs("#{tag} keep")
              asm.label("#{tag} low")
              asm.lda(0x10000 - limit)
              asm.label("#{tag} keep")
              asm.sta(asm.direct(out))
            end

            # --- what several routines share ---

            def emit_helpers(asm, memory, s, bank, logged)
              area = memory[AREA]

              # rt_paint_take_area (JSR): the area onto the direct page.
              asm.label("rt_paint_take_area")
              4.times do |i|
                asm.lda(asm.abs(area + (i * 2)))
                asm.sta(asm.direct(s.area + (i * 2)))
              end
              asm.rts

              emit_mark_now(asm, memory, s, bank) unless logged
              emit_planes(asm, s)
              emit_row_start(asm, s)
              emit_column_mask_helpers(asm, memory, s)
            end

            # On a Super FX cartridge each painting is done as it is asked for (PaintLog keeps a
            # plain cartridge's): rt_paint_mark makes its tiles ready first, and rt_paint_ready is
            # what the chip's own painting (ChipColumns) does too.
            def emit_mark_now(asm, memory, s, bank)
              dirty = memory[DIRTY]

              # rt_paint_mark (JSR): rows of pixels +top+ up to +bottom+, tiles +chunk+ to +last+
              # across, marked changed, and each of those tiles made ready to paint in this generation.
              asm.label("rt_paint_mark")
              asm.lda(asm.direct(s.bottom))
              asm.dec
              3.times { asm.lsr }
              asm.sta(asm.direct(s.temp))
              asm.lda(asm.direct(s.top))
              3.times { asm.lsr }
              asm.sta(asm.direct(s.mark_row))
              asm.label("rt_paint_mark_row")
              asm.asl
              asm.asl
              asm.tax
              asm.lda(asm.direct(s.chunk))
              asm.cmp(asm.abs_x(dirty))
              asm.bcs("rt_paint_mark_left_kept")
              asm.sta(asm.abs_x(dirty))
              asm.label("rt_paint_mark_left_kept")
              asm.lda(asm.direct(s.last))
              asm.cmp(asm.abs_x(dirty + 2))
              asm.bcc("rt_paint_mark_right_kept")
              asm.sta(asm.abs_x(dirty + 2))
              asm.label("rt_paint_mark_right_kept")
              # The row's tiles, each of an older generation made ready.
              asm.lda(asm.direct(s.mark_row))
              5.times { asm.asl }
              asm.clc
              asm.adc(asm.direct(s.chunk))
              asm.sta(asm.direct(s.tile))
              asm.lda(asm.direct(s.last))
              asm.sec
              asm.sbc(asm.direct(s.chunk))
              asm.inc
              asm.sta(asm.direct(s.mark_count))
              asm.label("rt_paint_mark_tile")
              asm.ldx(asm.direct(s.tile))
              asm.lda(asm.long_x(memory[GENERATIONS]))
              asm.and_a(0x00FF)
              asm.cmp(asm.abs(memory[GENERATION]))
              asm.beq("rt_paint_mark_ready")
              asm.jsr(asm.abs("rt_paint_ready"))
              asm.label("rt_paint_mark_ready")
              asm.inc(asm.direct(s.tile))
              asm.dec(asm.direct(s.mark_count))
              asm.bne("rt_paint_mark_tile")
              asm.lda(asm.direct(s.mark_row))
              asm.cmp(asm.direct(s.temp))
              asm.beq("rt_paint_mark_done")
              asm.inc
              asm.sta(asm.direct(s.mark_row))
              asm.bra("rt_paint_mark_row")
              asm.label("rt_paint_mark_done")
              asm.rts

              # rt_paint_ready (JSR): tile +tile+, of an older generation and so the clear colour
              # throughout, made so in the copy — eight rows of the clear colour's four words of
              # planes — and put in this generation, its cell of the map pointed back at it.
              asm.label("rt_paint_ready")
              asm.ldx(asm.direct(s.tile))
              asm.sep(0x20)
              asm.lda(asm.abs(memory[GENERATION]))
              asm.sta(asm.long_x(memory[GENERATIONS]))
              asm.rep(0x20)
              asm.txa
              asm.asl
              asm.tax
              asm.lda(asm.direct(s.tile))
              asm.sta(asm.long_x(memory[MAP_COPY]))
              6.times { asm.asl }
              asm.tax
              4.times do |pair|
                asm.lda(asm.abs(memory[CLEAR_PLANES] + (pair * 2)))
                8.times { |row| asm.sta(asm.long_x((bank << 16) + (pair * 16) + (row * 2))) }
              end
              asm.lda(1)
              asm.sta(asm.abs(memory[MAP_CHANGED]))
              asm.rts
            end

            # rt_paint_planes (JSR): the colour at the place in A as four words, a pair of planes
            # each, into +planes+: $FF in a byte for a bit set.
            def emit_planes(asm, s)
              asm.label("rt_paint_planes")
              asm.sta(asm.direct(s.column))
              4.times do |pair|
                asm.stz(asm.direct(s.planes + (pair * 2)))
                2.times do |half|
                  skip = "rt_paint_planes_#{pair}_#{half}"
                  asm.lda(asm.direct(s.column))
                  asm.and_a(1 << ((pair * 2) + half))
                  asm.beq(skip)
                  asm.lda(half.zero? ? 0x00FF : 0xFF00)
                  asm.tsb(asm.direct(s.planes + (pair * 2)))
                  asm.label(skip)
                end
              end
              asm.rts
            end

            # Something is about to paint into the picture, or to keep or put back a patch of it,
            # so a repaint of the sprites may no longer leave it as it is (IR::Nodes::If#sprite_repaint):
            # noted where that repaint can be left out. A patch counts even where nothing is painted
            # with it: one kept or put back while painting is held to part of the screen leaves the
            # rest of the sprite as it was.
            def emit_picture_changed(asm, memory)
              asm.stz(asm.abs(memory[SPRITES_AS_DRAWN])) if memory.reserved?(SPRITES_AS_DRAWN)
            end

            # rt_paint_row_start (JSR): A = where row +y+ of pixels starts in the copy, in its first
            # row of tiles: its row of tiles × 2048, and two bytes for each row of pixels down it.
            def emit_row_start(asm, s)
              asm.label("rt_paint_row_start")
              asm.lda(asm.direct(s.y))
              asm.and_a(0x00F8)
              asm.xba
              asm.sta(asm.direct(s.row))
              asm.lda(asm.direct(s.y))
              asm.and_a(0x0007)
              asm.asl
              asm.ora(asm.direct(s.row))
              asm.sta(asm.direct(s.row))
              asm.rts
            end

            def emit_column_mask_helpers(asm, memory, s)
              # rt_paint_column_mask (JSR): A = the pixels of the tile whose left edge is at A that
              # are between +left+ and +right+ (a byte, top bit leftmost), in both bytes of the word.
              # Uses X, and the tables are read with long addresses, whatever the data bank is.
              asm.label("rt_paint_column_mask")
              asm.sta(asm.direct(s.column))
              asm.lda(asm.direct(s.right))
              asm.sec
              asm.sbc(asm.direct(s.column))
              asm.bmi("rt_paint_column_mask_none")
              asm.beq("rt_paint_column_mask_none")
              asm.cmp(8)
              asm.bcc("rt_paint_column_mask_to")
              asm.lda(8)
              asm.label("rt_paint_column_mask_to")
              asm.asl
              asm.tax
              asm.lda(asm.direct(s.left))
              asm.sec
              asm.sbc(asm.direct(s.column))
              asm.bpl("rt_paint_column_mask_from")
              asm.lda(0)
              asm.label("rt_paint_column_mask_from")
              asm.cmp(8)
              asm.bcs("rt_paint_column_mask_none")
              asm.asl
              asm.pha
              asm.lda(asm.long_x("rt_paint_up_to"))
              asm.plx
              asm.and_a(asm.long_x("rt_paint_from_left"))
              asm.rts
              asm.label("rt_paint_column_mask_none")
              asm.lda(0)
              asm.rts

              # rt_paint_column_masks (JSR): each column +tile+ to +mark_count+ (0 to 31, the first no
              # further on than the last) its rt_paint_column_mask, into COLUMN_MASKS.
              asm.label("rt_paint_column_masks")
              asm.lda(asm.direct(s.tile))
              3.times { asm.asl }
              asm.jsr(asm.abs("rt_paint_column_mask"))
              asm.pha
              asm.lda(asm.direct(s.tile))
              asm.asl
              asm.tax
              asm.pla
              asm.sta(asm.long_x(memory[COLUMN_MASKS]))
              asm.lda(asm.direct(s.tile))
              asm.cmp(asm.direct(s.mark_count))
              asm.inc(asm.direct(s.tile)) # INC leaves the carry as the comparison set it
              asm.bcc("rt_paint_column_masks")
              asm.rts
            end

            # --- clearing ---

            # rt_paint_clear(place): the screen in the colour at +place+, by moving on a generation
            # (see the top). Held to an area, the area alone, painted as a rectangle.
            def emit_clear(asm, memory, s, logged)
              dirty = memory[DIRTY]
              asm.label("rt_paint_clear")
              emit_picture_changed(asm, memory)
              asm.jsr(asm.abs("rt_paint_take_area"))
              asm.lda(asm.direct(s.area_left))
              asm.ora(asm.direct(s.area_top))
              asm.bne("rt_paint_clear_area")
              asm.lda(asm.direct(s.area_right))
              asm.cmp(WIDTH)
              asm.bne("rt_paint_clear_area")
              asm.lda(asm.direct(s.area_bottom))
              asm.cmp(HEIGHT)
              asm.beq("rt_paint_clear_whole")
              asm.label("rt_paint_clear_area")
              asm.lda(asm.direct(R.call(0)))
              asm.sta(asm.direct(R.call(4)))
              [[s.area_left, nil, R.call(0)], [s.area_top, nil, R.call(1)],
               [s.area_right, s.area_left, R.call(2)], [s.area_bottom, s.area_top, R.call(3)]].each do |from, less, out|
                asm.lda(asm.direct(from))
                if less
                  asm.sec
                  asm.sbc(asm.direct(less))
                end
                asm.sta(asm.direct(out))
                asm.stz(asm.direct(out + 2))
              end
              asm.brl("rt_paint_fill")

              # The whole screen. A colour other than the last clear's makes the clear tile again:
              # its planes, kept for making tiles ready, and its 64 bytes, for the blank to send.
              asm.label("rt_paint_clear_whole")
              asm.inc(asm.abs(memory[CLEARS]))
              repeats = RepeatLog.kept?(memory)
              Letterbox.emit_cleared(asm, memory) if Letterbox.follows_rows?(memory) && !repeats
              PaintLog.emit_clear_deferred(asm, memory) if logged
              RepeatLog.emit_clear_deferred(asm, memory) if repeats
              asm.jsr(asm.abs("rt_paint_layer_clear_all")) if TextLayer.kept?(memory)
              asm.lda(asm.direct(R.call(0)))
              asm.cmp(asm.abs(memory[CLEAR_PLACE]))
              asm.branch_long(:beq, "rt_paint_clear_same_colour")
              asm.sta(asm.abs(memory[CLEAR_PLACE]))
              asm.jsr(asm.abs("rt_paint_planes"))
              4.times do |pair|
                asm.lda(asm.direct(s.planes + (pair * 2)))
                asm.sta(asm.abs(memory[CLEAR_PLANES] + (pair * 2)))
                8.times { |row| asm.sta(asm.long(memory[CLEAR_TILE_COPY] + (pair * 16) + (row * 2))) }
              end
              asm.lda(1)
              asm.sta(asm.abs(memory[CLEAR_CHANGED]))
              asm.jsr(asm.abs("rt_paint_seed")) if logged # a fresh tile's key, from the place in R0
              asm.label("rt_paint_clear_same_colour")
              if logged
                # Nothing written down is to be painted now (PaintLog).
                asm.jsr(asm.abs("rt_paint_next_generation"))
                PaintLog.emit_clear(asm, memory)
              else
                if repeats
                  # rt_paint_clear_made (JSR): the clear made, here or once deferred (RepeatLog).
                  asm.jsr(asm.abs("rt_paint_clear_made"))
                  asm.rtl
                  asm.label("rt_paint_clear_made")
                  Letterbox.emit_cleared(asm, memory) if Letterbox.follows_rows?(memory)
                  RepeatLog.emit_cleared(asm, memory)
                end
                emit_next_generation(asm, memory, logged)
                # Every cell shows the clear tile, and nothing painted before is to be sent.
                Picture.emit_fill_work_ram(asm, memory[MAP_COPY], MAP_BYTES, "rt_paint_clear_cell")
                asm.lda(1)
                asm.sta(asm.abs(memory[MAP_CHANGED]))
              end
              emit_dirty_rows_from(asm, memory, logged, "rt_paint_clear_rows_done")
              asm.label("rt_paint_clear_rows")
              asm.lda(NONE_LEFT)
              asm.sta(asm.abs_x(dirty))
              asm.stz(asm.abs_x(dirty + 2))
              asm.inx
              asm.inx
              asm.inx
              asm.inx
              emit_dirty_rows_until(asm, memory, logged, "rt_paint_clear_rows")
              asm.label("rt_paint_clear_rows_done")
              PaintLog.emit_no_rows(asm, memory, DIRTY) if logged
              repeats ? asm.rts : asm.rtl
              return unless logged

              # rt_paint_next_generation (JSR): the clear made, as a clear or once deferred
              # (PaintLog): the next generation, and the cells of the tiles the last one readied to
              # go back to the clear tile, unless painted again.
              asm.label("rt_paint_next_generation")
              emit_next_generation(asm, memory, logged)
              PaintLog.emit_next_generation(asm, memory)
              asm.rts
            end

            # The next generation; coming round, every tile put in none first.
            # A screen that takes turns (PaintTurns) may show an older generation than the newest, so
            # the next is one past the newest, and coming round, the other picture is gone too.
            def emit_next_generation(asm, memory, logged)
              turns = logged && PaintTurns.kept?(memory)
              asm.lda(asm.abs(memory[turns ? PaintTurns::NEWEST_GENERATION : GENERATION]))
              asm.inc
              asm.cmp(NO_GENERATION)
              asm.bcc("rt_paint_clear_generation")
              emit_no_generation_everywhere(asm, memory, "rt_paint_clear")
              Picture.emit_fill_work_ram(asm, memory[PaintLog::PAINTED_IN], TILES, "rt_paint_no_generation") if logged
              asm.stz(asm.abs(memory[PaintTurns::OTHER_VALID])) if turns
              asm.lda(0)
              asm.label("rt_paint_clear_generation")
              asm.sta(asm.abs(memory[GENERATION]))
              asm.sta(asm.abs(memory[PaintTurns::NEWEST_GENERATION])) if turns
            end

            # --- a picture's column, stretched ---

            # rt_paint_column(pointer, step, start, rows, x, y, width): a column of a picture walked
            # down the screen. +pointer+ is where the column's places are, a byte each. +step+ is how
            # far down the picture a row of the screen goes, in 65536ths, and +start+ where the first
            # row stands. Rows that land on one colour are one rectangle, so a wall stretched
            # up close, which holds each colour for many rows, costs a few rectangles and not a
            # rectangle for every row. A place of 0xFF is see-through.
            # +label+ names the routine (PaintDoubled calls it by another name, for an area).
            def emit_column(asm, memory, label: "rt_paint_column")
              # A painted screen's scratch fills the direct page, so all but the pointer are in work RAM.
              pointer = R.call(7)
              kept = %i[step at x y width].to_h { |what| [what, memory.reserve("rt paint column #{what}", 4)] }
              rows = memory.reserve("rt paint column rows", 2)
              shown = memory.reserve("rt paint column shown", 2)
              run = memory.reserve("rt paint column run", 2)
              asm.label(label)
              2.times do |half|
                asm.lda(asm.direct(R.call(0) + (half * 2)))
                asm.sta(asm.direct(pointer + (half * 2)))
              end
              { step: 1, at: 2, x: 4, y: 5, width: 6 }.each do |what, register|
                2.times do |half|
                  asm.lda(asm.direct(R.call(register) + (half * 2)))
                  asm.sta(asm.abs(kept.fetch(what) + (half * 2)))
                end
              end
              asm.lda(asm.direct(R.call(3)))
              asm.sta(asm.abs(rows))
              asm.ldy(asm.abs(kept.fetch(:at) + 2))
              asm.lda(asm.ind_long_y(pointer))
              asm.and_a(0x00FF)
              asm.sta(asm.abs(shown))
              asm.label("rt_paint_column_run")
              asm.lda(1)
              asm.sta(asm.abs(run))
              asm.label("rt_paint_column_same")
              asm.dec(asm.abs(rows))
              asm.beq("rt_paint_column_paint")
              asm.clc
              asm.lda(asm.abs(kept.fetch(:at)))
              asm.adc(asm.abs(kept.fetch(:step)))
              asm.sta(asm.abs(kept.fetch(:at)))
              asm.lda(asm.abs(kept.fetch(:at) + 2))
              asm.adc(asm.abs(kept.fetch(:step) + 2))
              asm.sta(asm.abs(kept.fetch(:at) + 2))
              asm.tay
              asm.lda(asm.ind_long_y(pointer))
              asm.and_a(0x00FF)
              asm.cmp(asm.abs(shown))
              asm.bne("rt_paint_column_paint")
              asm.inc(asm.abs(run))
              asm.bra("rt_paint_column_same")
              asm.label("rt_paint_column_paint")
              asm.pha # the place the next run is in
              asm.lda(asm.abs(shown))
              asm.cmp(0x00FF)
              asm.beq("rt_paint_column_left_alone")
              asm.sta(asm.direct(R.call(4)))
              asm.stz(asm.direct(R.call(4) + 2))
              { x: 0, y: 1, width: 2 }.each do |what, register|
                2.times do |half|
                  asm.lda(asm.abs(kept.fetch(what) + (half * 2)))
                  asm.sta(asm.direct(R.call(register) + (half * 2)))
                end
              end
              asm.lda(asm.abs(run))
              asm.sta(asm.direct(R.call(3)))
              asm.stz(asm.direct(R.call(3) + 2))
              asm.jsl(asm.long("rt_paint_fill"))
              asm.label("rt_paint_column_left_alone")
              asm.clc
              asm.lda(asm.abs(kept.fetch(:y)))
              asm.adc(asm.abs(run))
              asm.sta(asm.abs(kept.fetch(:y)))
              asm.pla
              asm.sta(asm.abs(shown))
              asm.lda(asm.abs(rows))
              asm.bne("rt_paint_column_run")
              asm.rtl
            end

            # --- rectangles ---

            # rt_paint_fill_small(x, y, w, h, place), each number's low half alone (JSL): a fill whose
            # numbers the game knew to be below 65536 and not below nought while it was built, a pixel
            # or a rectangle at places written in the program, and so set up in five stores, not ten.
            # On a screen painted again only where a pass differs from the last (PaintLog,
            # RepeatLog), the block written there is its check, which compares the five
            # (PaintLog::HIGH_HALVES_NOUGHT) and returns when the pass so far is the same, and it
            # then goes on to the fill's own painting. Otherwise the high halves are made nought and
            # it is the fill, placed after.
            def emit_fill_small(asm, checked:)
              asm.label("rt_paint_fill_small")
              return emit_high_halves_nought(asm) unless checked

              yield
              asm.brl("rt_paint_fill_now")
            end

            # Nought in the high half of each of a fill's five working numbers.
            def emit_high_halves_nought(asm) = 5.times { |i| asm.stz(asm.direct(R.call(i) + 2)) }

            # rt_paint_fill(x, y, w, h, place): the rectangle, as far as it is inside the area, in
            # the colour at +place+. Each row of it is a tile's row at the left edge (some of its
            # pixels), the tiles' rows between (all eight), and a tile's row at the right edge.
            def emit_fill(asm, memory, s, bank, logged)
              emit_fill_small(asm, checked: logged) do
                small = PaintLog::KIND_FILL | PaintLog::HIGH_HALVES_NOUGHT
                PaintLog.emit_same_as_last_pass(asm, memory, small, 20, "rt_paint_fill_small_last_pass")
                emit_high_halves_nought(asm)
                asm.lda(small)
                asm.ldx(20)
                asm.jsr(asm.abs("rt_paint_op_begin"))
              end
              asm.label("rt_paint_fill")
              emit_op_begin(asm, memory, PaintLog::KIND_FILL, 20, "rt_paint_fill_now") if logged
              asm.jsr(asm.abs("rt_paint_take_area"))
              [[R.call(0), R.call(2), R.call(5)], [R.call(1), R.call(3), R.call(6)]].each do |at, size, out|
                asm.clc
                asm.lda(asm.direct(at))
                asm.adc(asm.direct(size))
                asm.sta(asm.direct(out))
                asm.lda(asm.direct(at + 2))
                asm.adc(asm.direct(size + 2))
                emit_far_edge(asm, "fill", out)
              end
              emit_clamp(asm, "fill", R.call(0), s.area_left, s.area_right, s.left)
              emit_clamp(asm, "fill", R.call(5), s.area_left, s.area_right, s.right)
              emit_clamp(asm, "fill", R.call(1), s.area_top, s.area_bottom, s.top)
              emit_clamp(asm, "fill", R.call(6), s.area_top, s.area_bottom, s.bottom)
              asm.lda(asm.direct(s.left))
              asm.cmp(asm.direct(s.right))
              asm.branch_long(:bcs, "rt_paint_fill_none")
              asm.lda(asm.direct(s.top))
              asm.cmp(asm.direct(s.bottom))
              asm.bcc("rt_paint_fill_some")
              asm.label("rt_paint_fill_none")
              asm.rtl
              asm.label("rt_paint_fill_some")
              # The colour's place as four words, a pair of planes each.
              asm.lda(asm.direct(R.call(4)))
              asm.jsr(asm.abs("rt_paint_planes"))
              # The tiles across: the first and the last, and the pixels of each edge.
              asm.lda(asm.direct(s.left))
              3.times { asm.lsr }
              asm.sta(asm.direct(s.chunk))
              asm.lda(asm.direct(s.right))
              asm.dec
              3.times { asm.lsr }
              asm.sta(asm.direct(s.last))
              asm.lda(asm.direct(s.chunk))
              3.times { asm.asl }
              asm.jsr(asm.abs("rt_paint_column_mask"))
              emit_masked_planes(asm, s, s.left_planes)
              asm.lda(asm.direct(s.last))
              3.times { asm.asl }
              asm.jsr(asm.abs("rt_paint_column_mask"))
              emit_masked_planes(asm, s, s.right_planes)
              emit_mark_or_log(asm, memory, logged, "rt_paint_fill_paint")
              emit_into_copy(asm, bank)
              asm.lda(asm.direct(s.top))
              asm.sta(asm.direct(s.y))
              asm.label("rt_paint_fill_row")
              emit_fill_band(asm, s, fill_tiles_by_dma?(memory) ? "rt_paint_fill_band_copied" : "rt_paint_fill_band_stored")
              asm.jsr(asm.abs("rt_paint_row_start"))
              asm.lda(asm.direct(s.chunk))
              6.times { asm.asl }
              asm.clc
              asm.adc(asm.direct(s.row))
              asm.tax
              asm.jsr(asm.abs("rt_paint_fill_left"))
              asm.lda(asm.direct(s.last))
              asm.sec
              asm.sbc(asm.direct(s.chunk))
              asm.beq("rt_paint_fill_row_done")
              asm.dec
              asm.sta(asm.direct(s.count))
              asm.beq("rt_paint_fill_right")
              asm.label("rt_paint_fill_middle")
              asm.txa
              asm.clc
              asm.adc(TILE_BYTES)
              asm.tax
              4.times do |pair|
                asm.lda(asm.direct(s.planes + (pair * 2)))
                asm.sta(asm.abs_x(pair * 16))
              end
              asm.dec(asm.direct(s.count))
              asm.bne("rt_paint_fill_middle")
              asm.label("rt_paint_fill_right")
              asm.txa
              asm.clc
              asm.adc(TILE_BYTES)
              asm.tax
              asm.jsr(asm.abs("rt_paint_fill_right_tile"))
              asm.label("rt_paint_fill_row_done")
              asm.inc(asm.direct(s.y))
              asm.lda(asm.direct(s.y))
              asm.cmp(asm.direct(s.bottom))
              asm.branch_long(:bcc, "rt_paint_fill_row")
              asm.plb
              asm.rtl

              # One tile's row at X, through a mask's planes (+planes+: the mask's opposite, then the
              # four pairs of planes held to the mask); and all eight of its rows, for a band.
              [["rt_paint_fill_left", s.left_planes, 1], ["rt_paint_fill_right_tile", s.right_planes, 1],
               ["rt_paint_fill_band_left", s.left_planes, 8], ["rt_paint_fill_band_right_tile", s.right_planes, 8]].each do |label, planes, rows|
                asm.label(label)
                4.times do |pair|
                  rows.times do |row|
                    asm.lda(asm.abs_x((pair * 16) + (row * 2)))
                    asm.and_a(asm.direct(planes))
                    asm.ora(asm.direct(planes + 2 + (pair * 2)))
                    asm.sta(asm.abs_x((pair * 16) + (row * 2)))
                  end
                end
                asm.rts
              end
              fill_tiles_by_dma?(memory) ? emit_fill_band_copied(asm, s, bank) : emit_fill_band_stored(asm, s)
            end

            # Whether a band's whole tiles are copied by the copying engine (rt_paint_fill_band_copied)
            # rather than stored by the processor (rt_paint_fill_band_stored): only on a cartridge
            # that never writes registers a line at a time as the screen is drawn (HDMA: Letterbox,
            # and Picture's bar and bends, which keep HDMA_CHANNELS). The fill copies while the
            # screen is drawn, and on the console's first processor (CPU revision 1) a copy (DMA)
            # ending as a line's register writes (HDMA) start can lock the console up. bsnes does
            # not show that; the console does, so a cartridge with HDMA keeps to stores.
            def fill_tiles_by_dma?(memory)
              !Letterbox.kept?(memory) && !memory.reserved?(Picture::HDMA_CHANNELS)
            end

            # rt_paint_fill_band_stored (JSR, the data bank the copy's, in a band of rt_paint_fill):
            # what rt_paint_fill_band_copied does, by the processor: +count+ tiles side by side from
            # X, each 32 stores of the colour's four words of planes, and X left at the last of them.
            def emit_fill_band_stored(asm, s)
              asm.label("rt_paint_fill_band_stored")
              asm.bra("rt_paint_fill_band_stored_tile")
              asm.label("rt_paint_fill_band_stored_next")
              asm.txa
              asm.clc
              asm.adc(TILE_BYTES)
              asm.tax
              asm.label("rt_paint_fill_band_stored_tile")
              4.times do |pair|
                asm.lda(asm.direct(s.planes + (pair * 2)))
                8.times { |row| asm.sta(asm.abs_x((pair * 16) + (row * 2))) }
              end
              asm.dec(asm.direct(s.count))
              asm.bne("rt_paint_fill_band_stored_next")
              asm.rts
            end

            # The channels of the copying engine rt_paint_fill_band_copied works. Channels 1 to 3
            # and 7 write registers a line at a time as the screen is drawn (Picture's bar and
            # bends, Letterbox, on a plain cartridge too), so they are never touched here. Channel
            # 0 is every other copy's, and each sets it up whole before it copies, never while a
            # fill is painting; 4 to 6 nothing else uses.
            FILL_CHANNELS = [0, 4, 5, 6].freeze

            # A row of bytes $FF, $00 by turns, long enough for every tile of a row of the screen:
            # read from its start it is a pair of planes whose first is set and second not, from its
            # second byte the other way round, and one byte of it, read again and again, is a pair
            # both set or both not.
            PLANE_RUN_BYTES = (COLUMNS * 16) + 1

            # rt_paint_fill_band_copied (JSR, the data bank the copy's, in a band of rt_paint_fill):
            # +count+ tiles side by side from X, each all eight rows of the colour's planes, and X
            # left at the last of them. A tile is four runs of sixteen bytes, eight rows of each
            # pair of planes, and every one of its bytes is $00 or $FF; so instead of 32 stores the
            # processor makes, the copying engine copies each pair's run from PLANE_RUN_BYTES to the
            # work RAM port (WMDATA), four channels one after another, a tile at a time. The engine
            # moves a byte in a third of the time the processor stores one, and the port's place
            # moves on by itself, so only the counts are set again for each tile.
            def emit_fill_band_copied(asm, s, bank)
              h = Console::SNESHardware
              channel = ->(index, register) { asm.long(h::DMA_BASE + (FILL_CHANNELS.fetch(index) << 4) + register) }
              run = "rt_paint_plane_run"
              asm.label("rt_paint_fill_band_copied")
              asm.txa
              asm.sta(asm.long(h::WMADDL)) # and WMADDM
              # The last tile, kept for the end (+row+ is a word to spare: each band works it out).
              asm.lda(asm.direct(s.count))
              asm.dec
              6.times { asm.asl }
              asm.sta(asm.direct(s.row))
              asm.txa
              asm.clc
              asm.adc(asm.direct(s.row))
              asm.pha
              # Each pair of planes: a byte of the run read again and again when its two planes are
              # alike, else the run from where its first plane's byte is; sixteen bytes to copy.
              4.times do |pair|
                planes = asm.direct(s.planes + (pair * 2))
                asm.lda(planes)
                asm.xba
                asm.eor(planes)
                asm.and_a(0x00FF)
                asm.beq("rt_paint_fill_band_copied_alike_#{pair}")
                asm.lda((h::WMDATA & 0xFF) << 8 | h::DMA_TO_ONE_PORT)
                asm.bra("rt_paint_fill_band_copied_way_#{pair}")
                asm.label("rt_paint_fill_band_copied_alike_#{pair}")
                asm.lda((h::WMDATA & 0xFF) << 8 | h::DMA_TO_ONE_PORT | h::DMA_FIXED_SOURCE)
                asm.label("rt_paint_fill_band_copied_way_#{pair}")
                asm.sta(channel.call(pair, h::DMAP)) # and BBAD
                asm.lda(planes)
                asm.and_a(0x00FF)
                asm.beq("rt_paint_fill_band_copied_from_#{pair}")
                asm.lda(asm.imm(run))
                asm.bra("rt_paint_fill_band_copied_start_#{pair}")
                asm.label("rt_paint_fill_band_copied_from_#{pair}")
                asm.lda(asm.imm(run, 1))
                asm.label("rt_paint_fill_band_copied_start_#{pair}")
                asm.sta(channel.call(pair, h::A1TL))
                asm.lda(16)
                asm.sta(channel.call(pair, h::DASL)) # and DASH, nought
              end
              asm.sep(0x20)
              asm.lda(bank & 1)
              asm.sta(asm.long(h::WMADDL + 2))
              asm.lda(asm.bank_of(run))
              4.times { |pair| asm.sta(channel.call(pair, h::A1B)) }
              asm.bra("rt_paint_fill_band_copied_go")
              asm.label("rt_paint_fill_band_copied_tile")
              asm.lda(16)
              4.times { |pair| asm.sta(channel.call(pair, h::DASL)) }
              asm.label("rt_paint_fill_band_copied_go")
              asm.lda(FILL_CHANNELS.sum { |each| 1 << each })
              asm.sta(asm.long(h::MDMAEN))
              asm.dec(asm.direct(s.count)) # its low byte: a band is 32 tiles at most
              asm.bne("rt_paint_fill_band_copied_tile")
              asm.rep(0x20)
              asm.plx
              asm.rts
              asm.label(run)
              asm.data_bytes(Array.new(PLANE_RUN_BYTES) { |at| at.even? ? 0xFF : 0x00 })
            end

            # In rt_paint_fill, at a row +y+ that is the top of a row of tiles whose eight rows the
            # rectangle covers: the whole band painted a tile at a time, its eight rows together,
            # and on to the next row of pixels after it. The tiles the rectangle covers whole go to
            # +whole_tiles+ (rt_paint_fill_band_copied or rt_paint_fill_band_stored) together, not
            # eight rows of the loop for a row; a fill of half the screen is mostly such tiles.
            # Else on to the row at a time.
            def emit_fill_band(asm, s, whole_tiles)
              asm.lda(asm.direct(s.y))
              asm.bit(0x0007)
              asm.branch_long(:bne, "rt_paint_fill_by_row")
              asm.clc
              asm.adc(8)
              asm.cmp(asm.direct(s.bottom))
              asm.beq("rt_paint_fill_band")
              asm.branch_long(:bcs, "rt_paint_fill_by_row")
              asm.label("rt_paint_fill_band")
              asm.jsr(asm.abs("rt_paint_row_start"))
              asm.lda(asm.direct(s.chunk))
              6.times { asm.asl }
              asm.clc
              asm.adc(asm.direct(s.row))
              asm.tax
              # The band's tiles, and of them an edge the rectangle covers only in part (its mask's
              # opposite not nought) painted through its mask; the rest are whole, copied.
              asm.lda(asm.direct(s.last))
              asm.sec
              asm.sbc(asm.direct(s.chunk))
              asm.inc
              asm.sta(asm.direct(s.count))
              asm.lda(asm.direct(s.left_planes))
              asm.beq("rt_paint_fill_band_left_whole")
              asm.jsr(asm.abs("rt_paint_fill_band_left"))
              asm.dec(asm.direct(s.count))
              asm.beq("rt_paint_fill_band_done")
              asm.txa
              asm.clc
              asm.adc(TILE_BYTES)
              asm.tax
              asm.label("rt_paint_fill_band_left_whole")
              asm.lda(asm.direct(s.right_planes))
              asm.beq("rt_paint_fill_band_right_whole")
              asm.dec(asm.direct(s.count))
              asm.beq("rt_paint_fill_band_right")
              asm.jsr(asm.abs(whole_tiles))
              asm.txa
              asm.clc
              asm.adc(TILE_BYTES)
              asm.tax
              asm.label("rt_paint_fill_band_right")
              asm.jsr(asm.abs("rt_paint_fill_band_right_tile"))
              asm.bra("rt_paint_fill_band_done")
              asm.label("rt_paint_fill_band_right_whole")
              asm.jsr(asm.abs(whole_tiles))
              asm.label("rt_paint_fill_band_done")
              asm.lda(asm.direct(s.y))
              asm.clc
              asm.adc(8)
              asm.sta(asm.direct(s.y))
              asm.cmp(asm.direct(s.bottom))
              asm.branch_long(:bcc, "rt_paint_fill_row")
              asm.plb
              asm.rtl
              asm.label("rt_paint_fill_by_row")
            end

            # A painting's start, on a plain cartridge: passed over if it is the last pass's (a clear
            # deferred), else its kind and the +bytes+ of working numbers it is known by
            # (PaintLog::HASHED_NUMBERS), for PaintLog to hash and write down. Painting it again
            # starts at +now+.
            def emit_op_begin(asm, memory, kind, bytes, now)
              PaintLog.emit_same_as_last_pass(asm, memory, kind, bytes, "#{now}_last_pass")
              asm.lda(kind)
              asm.ldx(bytes)
              asm.jsr(asm.abs("rt_paint_op_begin"))
              asm.label(now)
            end

            # Where a painting covers its tiles. On a Super FX cartridge they are made ready and it
            # paints. On a plain one, asked by the game after a clear, it is written down (PaintLog)
            # and paints nothing yet; painted again from the log, it goes straight on to +paint+;
            # asked before any clear in the pass, its tiles are made ready and it paints at once.
            def emit_mark_or_log(asm, memory, logged, paint)
              unless logged
                asm.jsr(asm.abs("rt_paint_mark"))
                return
              end

              asm.lda(asm.abs(memory[PaintLog::REPLAYING]))
              asm.bne(paint)
              asm.lda(asm.abs(memory[PaintLog::LOGGING]))
              asm.beq("#{paint}_at_once")
              asm.jsr(asm.abs("rt_paint_mark"))
              asm.jsr(asm.abs("rt_paint_log_append"))
              asm.rtl
              asm.label("#{paint}_at_once")
              asm.jsr(asm.abs("rt_paint_mark_now"))
              asm.label(paint)
            end

            # The mask in A (in both bytes) made into +out+: its opposite, then the four pairs of the
            # colour's planes held to it.
            def emit_masked_planes(asm, s, out)
              asm.sta(asm.direct(s.mask))
              asm.eor(0xFFFF)
              asm.sta(asm.direct(out))
              4.times do |pair|
                asm.lda(asm.direct(s.planes + (pair * 2)))
                asm.and_a(asm.direct(s.mask))
                asm.sta(asm.direct(out + 2 + (pair * 2)))
              end
            end

            # The data bank switched to the copy's, +bank+, the one it was kept on the stack: from here an
            # address of 16 bits is a byte of the copy. The direct page is in bank 0 whatever the data
            # bank, so the routines' numbers are where they were.
            def emit_into_copy(asm, bank)
              asm.phb
              asm.sep(0x20)
              asm.lda(bank)
              asm.pha
              asm.plb
              asm.rep(0x20)
            end

            # --- pictures ---

            # rt_paint_blit_inked(list, showing, x, y, ink): text whose colour is picked as the game
            # runs (Lowering::Paint#emit_draw_text), from the list of its three pictures — in the
            # colour shown, in the colour picked, and in its ink, a place of the colour list no other
            # colour is painted in.
            #
            # The ink's picture is painted when the ink can stand for the colour wanted: the ink
            # holds it already, or nothing has painted in the ink since the screen was last cleared
            # whole, and then the ink is set to it. Every pixel of the ink on the screen then is this
            # text's, painted since that clear (a tile of an older generation shows the clear tile),
            # so changing the ink's colour changes no pixel the interpreter would keep. Text painted
            # the same each pass in a colour that changes is then the same tiles, which are neither
            # painted nor sent again (PaintLog): only the colour list changes, with the map in the
            # pass's last blank (Tint). A second colour wanted of the ink before the next clear is
            # painted in its own colour's picture, as is any colour when the count of clears comes
            # round to the one the ink was last set at.
            #
            # INK_GENERATIONS keeps, for each ink, one more than the count of clears (CLEARS) it was
            # last set at: nought, at power-on, is none. (+temp+ is the colour wanted, +temp+ + 2 its place's byte.)
            def emit_blit_inked(asm, memory, s)
              now = memory[Tint::COLORS_NOW]
              state = memory[Tint::STATE]
              asm.label("rt_paint_blit_inked")
              asm.lda(asm.direct(R.call(4)))
              3.times { asm.asl }
              asm.tax
              asm.lda(asm.direct(R.call(1)))
              asm.ora(asm.direct(R.call(1) + 2))
              asm.beq("rt_paint_blit_inked_shown")
              asm.lda(asm.long_x("paint inks", 4))
              asm.bra("rt_paint_blit_inked_wanted")
              asm.label("rt_paint_blit_inked_shown")
              asm.lda(asm.long_x("paint inks", 2))
              asm.label("rt_paint_blit_inked_wanted")
              asm.sta(asm.direct(s.temp))
              asm.lda(asm.long_x("paint inks"))
              asm.sta(asm.direct(s.temp + 2))
              asm.lda(asm.direct(R.call(4)))
              asm.asl
              asm.tax
              asm.lda(asm.abs(memory[CLEARS]))
              asm.inc
              asm.cmp(asm.long_x(memory[INK_GENERATIONS]))
              asm.beq("rt_paint_blit_inked_set")
              asm.sta(asm.long_x(memory[INK_GENERATIONS]))
              asm.ldx(asm.direct(s.temp + 2))
              asm.lda(asm.direct(s.temp))
              asm.cmp(asm.long_x(now))
              asm.beq("rt_paint_blit_inked_ink")
              # The ink's colour changed: in the colours a fade moves from, and, with no fade in
              # force, in the copy the blank sends, as Tint's rt_colors_hold changes a colour.
              asm.sta(asm.long_x(now))
              asm.ldy(asm.abs(state + Tint::STEPS_AT))
              asm.bne("rt_paint_blit_inked_faded")
              asm.sta(asm.long_x(memory[Tint::SHADOW]))
              asm.lda(Tint::ALL_LINES) # an ink's colour sends the whole colour memory, as a fade does
              asm.sta(asm.abs(state + Tint::LINES_SENT))
              asm.lda(asm.abs(state + Tint::CHANGED))
              asm.bne("rt_paint_blit_inked_ink")
              asm.lda(Tint::TO_SEND)
              asm.bra("rt_paint_blit_inked_noted")
              asm.label("rt_paint_blit_inked_faded")
              asm.lda(Tint::TO_WORK_OUT)
              asm.label("rt_paint_blit_inked_noted")
              asm.sta(asm.abs(state + Tint::CHANGED))
              asm.bra("rt_paint_blit_inked_ink")
              # Set in this generation already: the ink stands for the colour only if it holds it.
              asm.label("rt_paint_blit_inked_set")
              asm.ldx(asm.direct(s.temp + 2))
              asm.lda(asm.direct(s.temp))
              asm.cmp(asm.long_x(now))
              asm.bne("rt_paint_blit_one_of") # +showing+ picks the picture in the colour
              asm.label("rt_paint_blit_inked_ink")
              asm.lda(2) # the third picture, the ink's
              asm.sta(asm.direct(R.call(1)))
              asm.stz(asm.direct(R.call(1) + 2))
            end

            # rt_paint_blit_one_of(list, which, x, y): the picture numbered +which+ in the list of
            # pictures numbered +list+ (the table "paint picture lists": each a count, then the
            # pictures' numbers), or none for a number outside it. rt_paint_blit(picture, x, y).
            #
            # A picture placed more than 2048 pixels off the screen's left or top, or past its right
            # or bottom, paints nothing, so everything below works in 16 bits; no picture is that big.
            # On a Super FX cartridge (+chip+) the Super FX paints it, from the tiles across on
            # (ChipBlit).
            def emit_blit(asm, memory, s, bank, logged, chip: false)
              emit_blit_inked(asm, memory, s) if memory.reserved?(Tint::COLORS_NOW)
              asm.label("rt_paint_blit_one_of")
              asm.lda(asm.direct(R.call(0)))
              asm.asl
              asm.asl
              asm.tax
              asm.lda(asm.long_x("paint picture lists"))
              asm.sta(asm.direct(s.pointer))
              asm.lda(asm.long_x("paint picture lists", 2))
              asm.sta(asm.direct(s.pointer + 2))
              asm.lda(asm.direct(R.call(1) + 2))
              asm.branch_long(:bne, "rt_paint_blit_none")
              asm.lda(asm.direct(R.call(1)))
              asm.cmp(asm.ind_long(s.pointer))
              asm.branch_long(:bcs, "rt_paint_blit_none")
              asm.inc
              asm.asl
              asm.tay
              asm.lda(asm.ind_long_y(s.pointer))
              asm.sta(asm.direct(R.call(0)))
              [[2, 1], [3, 2]].each do |from, to|
                asm.lda(asm.direct(R.call(from)))
                asm.sta(asm.direct(R.call(to)))
                asm.lda(asm.direct(R.call(from) + 2))
                asm.sta(asm.direct(R.call(to) + 2))
              end

              asm.label("rt_paint_blit")
              # A picture's number and its place: the place is held near the screen (below), where
              # its low word holds it all, and the low word is all that is hashed.
              emit_op_begin(asm, memory, PaintLog::KIND_BLIT, 12, "rt_paint_blit_now") if logged
              RepeatLog.emit_check(asm, memory, RepeatLog::KIND_BLIT, 12) if RepeatLog.kept?(memory)
              # Near enough the screen to paint anything at all.
              [[R.call(1), WIDTH], [R.call(2), HEIGHT]].each do |at, edge|
                asm.clc
                asm.lda(asm.direct(at))
                asm.adc(2048)
                asm.tax
                asm.lda(asm.direct(at + 2))
                asm.adc(0)
                asm.branch_long(:bne, "rt_paint_blit_none")
                asm.cpx(2048 + edge)
                asm.branch_long(:bcs, "rt_paint_blit_none")
              end
              # The picture: where its rows' places are, its columns and its height.
              asm.lda(asm.direct(R.call(0)))
              3.times { asm.asl }
              asm.tax
              asm.lda(asm.long_x("paint pictures"))
              asm.sta(asm.direct(s.pointer))
              asm.lda(asm.long_x("paint pictures", 2))
              asm.sta(asm.direct(s.pointer + 2))
              asm.lda(asm.long_x("paint pictures", 4))
              asm.sta(asm.direct(s.across))
              asm.lda(asm.long_x("paint pictures", 6))
              asm.sta(asm.direct(s.height))
              # Which of each row's runs of columns: the one for the place across modulo eight, where
              # the picture's table of runs shows it starts in a row (SNES::PaintedArt#run_starts,
              # sixteen bytes a picture), in +run+.
              asm.lda(asm.direct(R.call(0)))
              4.times { asm.asl }
              asm.sta(asm.direct(s.run))
              asm.lda(asm.direct(R.call(1)))
              asm.and_a(7)
              asm.asl
              asm.clc
              asm.adc(asm.direct(s.run))
              asm.tax
              asm.lda(asm.long_x("paint picture runs"))
              asm.sta(asm.direct(s.run))
              asm.jsr(asm.abs("rt_paint_take_area"))
              # The rows painted: the picture's, inside the area.
              asm.lda(asm.direct(R.call(2)))
              asm.bmi("rt_paint_blit_top_area")
              asm.cmp(asm.direct(s.area_top))
              asm.bcs("rt_paint_blit_top")
              asm.label("rt_paint_blit_top_area")
              asm.lda(asm.direct(s.area_top))
              asm.label("rt_paint_blit_top")
              asm.sta(asm.direct(s.top))
              asm.lda(asm.direct(R.call(2)))
              asm.clc
              asm.adc(asm.direct(s.height))
              asm.branch_long(:bmi, "rt_paint_blit_none")
              asm.cmp(asm.direct(s.area_bottom))
              asm.bcc("rt_paint_blit_bottom")
              asm.lda(asm.direct(s.area_bottom))
              asm.label("rt_paint_blit_bottom")
              asm.sta(asm.direct(s.bottom))
              asm.cmp(asm.direct(s.top))
              asm.branch_long(:beq, "rt_paint_blit_none")
              asm.bcs("rt_paint_blit_some")
              asm.label("rt_paint_blit_none")
              asm.rtl
              asm.label("rt_paint_blit_some")
              # The tiles across: the picture's first, at its place across divided by eight (rounded
              # down, so -3 is the tile left of the screen), and its columns from there, held to the
              # area's.
              asm.lda(asm.direct(R.call(1)))
              3.times do
                asm.cmp(0x8000)
                asm.ror
              end
              asm.sta(asm.direct(s.first_x))
              asm.clc
              asm.adc(asm.direct(s.across))
              asm.dec # the last: the columns, from the first
              asm.sta(asm.direct(s.last))
              asm.lda(asm.direct(s.area_right))
              asm.dec
              3.times { asm.lsr }
              asm.cmp(asm.direct(s.last))
              asm.bpl("rt_paint_blit_last")
              asm.sta(asm.direct(s.last))
              asm.label("rt_paint_blit_last")
              asm.lda(asm.direct(s.area_left))
              3.times { asm.lsr }
              asm.cmp(asm.direct(s.first_x))
              asm.bpl("rt_paint_blit_first")
              asm.lda(asm.direct(s.first_x))
              asm.label("rt_paint_blit_first")
              asm.sta(asm.direct(s.chunk))
              asm.cmp(asm.direct(s.last))
              asm.beq("rt_paint_blit_across")
              asm.branch_long(:bpl, "rt_paint_blit_none")
              asm.label("rt_paint_blit_across")
              return ChipBlit.emit_console(asm, memory, s) if chip

              emit_mark_or_log(asm, memory, logged, "rt_paint_blit_paint")
              [[s.area_left, s.left], [s.area_right, s.right]].each do |from, to|
                asm.lda(asm.direct(from))
                asm.sta(asm.direct(to))
              end
              emit_blit_whole_tiles_check(asm, s)
              # Held to the area, each tile column's pixels it allows (whole tiles need none).
              asm.lda(asm.direct(s.planes))
              asm.bne("rt_paint_blit_masks_unneeded")
              asm.lda(asm.direct(s.chunk))
              asm.sta(asm.direct(s.tile))
              asm.lda(asm.direct(s.last))
              asm.sta(asm.direct(s.mark_count))
              asm.jsr(asm.abs("rt_paint_column_masks"))
              asm.label("rt_paint_blit_masks_unneeded")
              emit_into_copy(asm, bank)
              asm.lda(asm.direct(s.top))
              asm.sta(asm.direct(s.y))
              asm.lda(asm.direct(s.planes))
              asm.branch_long(:bne, "rt_paint_blit_whole")
              asm.label("rt_paint_blit_row")
              # The row of the picture: its place, from the picture's table of rows, and its run.
              asm.lda(asm.direct(s.y))
              asm.sec
              asm.sbc(asm.direct(R.call(2)))
              asm.asl
              asm.asl
              asm.tay
              asm.lda(asm.ind_long_y(s.pointer))
              asm.clc
              asm.adc(asm.direct(s.run)) # a row is in one bank, so this never carries
              asm.sta(asm.direct(s.temp))
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(s.pointer))
              asm.sta(asm.direct(s.temp + 2))
              asm.jsr(asm.abs("rt_paint_row_start"))
              asm.lda(asm.direct(s.chunk))
              asm.sta(asm.direct(s.count))
              asm.label("rt_paint_blit_tile")
              # The tile's eight pixels the area allows, and of them the ones the picture draws: its
              # column, ten bytes for each tile from the picture's first.
              asm.lda(asm.direct(s.count))
              asm.asl
              asm.tax
              asm.lda(asm.long_x(memory[COLUMN_MASKS]))
              asm.sta(asm.direct(s.not_mask))
              asm.lda(asm.direct(s.count))
              asm.sec
              asm.sbc(asm.direct(s.first_x))
              asm.asl
              asm.sta(asm.direct(s.right_planes))
              asm.asl
              asm.asl
              asm.clc
              asm.adc(asm.direct(s.right_planes))
              asm.tay
              asm.lda(asm.ind_long_y(s.temp))
              asm.and_a(asm.direct(s.not_mask))
              asm.beq("rt_paint_blit_next_tile")
              asm.sta(asm.direct(s.mask))
              asm.eor(0xFFFF)
              asm.sta(asm.direct(s.not_mask))
              asm.lda(asm.direct(s.count))
              6.times { asm.asl }
              asm.clc
              asm.adc(asm.direct(s.row))
              asm.tax
              # Each pair of planes into the tile's row: a word of the column, held to the mask.
              4.times do |pair|
                asm.iny
                asm.iny
                asm.lda(asm.ind_long_y(s.temp))
                asm.and_a(asm.direct(s.mask))
                asm.sta(asm.direct(s.left_planes))
                asm.lda(asm.abs_x(pair * 16))
                asm.and_a(asm.direct(s.not_mask))
                asm.ora(asm.direct(s.left_planes))
                asm.sta(asm.abs_x(pair * 16))
              end
              asm.label("rt_paint_blit_next_tile")
              asm.lda(asm.direct(s.count))
              asm.cmp(asm.direct(s.last))
              asm.beq("rt_paint_blit_row_done")
              asm.inc(asm.direct(s.count))
              asm.brl("rt_paint_blit_tile")
              asm.label("rt_paint_blit_row_done")
              asm.inc(asm.direct(s.y))
              asm.lda(asm.direct(s.y))
              asm.cmp(asm.direct(s.bottom))
              asm.bcs("rt_paint_blit_done")
              asm.brl("rt_paint_blit_row")
              asm.label("rt_paint_blit_done")
              asm.plb
              asm.rtl
              emit_blit_whole_tiles(asm, s)
            end

            # +planes+ not nought when the area takes in every pixel of the tiles +chunk+ to +last+:
            # its left at or before the first's, its right at or past the last's. A picture painted
            # so needs no tile's pixels held to the area, and each of its rows starts the same way
            # (#emit_blit_whole_tiles_row): +mark_count+ the first tile's column of the picture, ten
            # bytes a tile, +column+ the first tile's place in a row of tiles, +tile+ how many.
            def emit_blit_whole_tiles_check(asm, s)
              asm.stz(asm.direct(s.planes))
              asm.lda(asm.direct(s.chunk))
              3.times { asm.asl }
              asm.cmp(asm.direct(s.left))
              asm.bcc("rt_paint_blit_held")
              asm.lda(asm.direct(s.last))
              asm.inc
              3.times { asm.asl }
              asm.sta(asm.direct(s.mask))
              asm.lda(asm.direct(s.right))
              asm.cmp(asm.direct(s.mask))
              asm.bcc("rt_paint_blit_held")
              asm.inc(asm.direct(s.planes))
              asm.lda(asm.direct(s.chunk))
              asm.sec
              asm.sbc(asm.direct(s.first_x))
              asm.asl
              asm.sta(asm.direct(s.mask))
              asm.asl
              asm.asl
              asm.clc
              asm.adc(asm.direct(s.mask))
              asm.sta(asm.direct(s.mark_count))
              asm.lda(asm.direct(s.chunk))
              6.times { asm.asl }
              asm.sta(asm.direct(s.column))
              asm.lda(asm.direct(s.last))
              asm.sec
              asm.sbc(asm.direct(s.chunk))
              asm.inc
              asm.sta(asm.direct(s.tile))
              asm.label("rt_paint_blit_held")
            end

            # rt_paint_blit_whole: the rows of a picture whose tiles the area takes in whole
            # (#emit_blit_whole_tiles_check), from +y+ down to +bottom+, the data bank the copy's. A
            # picture's planes are nought wherever it does not draw, so each pair of planes goes in
            # as the tile's row with the picture's pixels taken out and the picture's put in: two
            # instructions fewer than holding them to a mask. Each row goes on from the last
            # rather than being worked out again: the next of the picture's rows (four bytes on in
            # its table, at +first_x+), and two bytes on in the copy, or on to the next row of
            # tiles after a tile's eighth. Y walks the picture's columns, ten bytes a tile, and X
            # the tiles, 64 bytes each. (+height+ is the rows left.)
            def emit_blit_whole_tiles(asm, s)
              asm.label("rt_paint_blit_whole")
              asm.jsr(asm.abs("rt_paint_row_start"))
              asm.lda(asm.direct(s.bottom))
              asm.sec
              asm.sbc(asm.direct(s.y))
              asm.sta(asm.direct(s.height))
              asm.lda(asm.direct(s.y))
              asm.sec
              asm.sbc(asm.direct(R.call(2)))
              asm.asl
              asm.asl
              asm.sta(asm.direct(s.first_x))
              asm.label("rt_paint_blit_whole_row")
              asm.ldy(asm.direct(s.first_x))
              asm.lda(asm.ind_long_y(s.pointer))
              asm.clc
              asm.adc(asm.direct(s.run)) # a row is in one bank, so this never carries
              asm.sta(asm.direct(s.temp))
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(s.pointer))
              asm.sta(asm.direct(s.temp + 2))
              asm.iny
              asm.iny
              asm.sty(asm.direct(s.first_x))
              asm.ldy(asm.direct(s.mark_count))
              asm.lda(asm.direct(s.column))
              asm.clc
              asm.adc(asm.direct(s.row))
              asm.tax
              asm.lda(asm.direct(s.tile))
              asm.sta(asm.direct(s.count))
              asm.label("rt_paint_blit_whole_tile")
              asm.lda(asm.ind_long_y(s.temp)) # the mask
              asm.beq("rt_paint_blit_whole_none")
              asm.eor(0xFFFF)
              asm.sta(asm.direct(s.not_mask))
              4.times do |pair|
                asm.iny
                asm.iny
                asm.lda(asm.abs_x(pair * 16))
                asm.and_a(asm.direct(s.not_mask))
                asm.ora(asm.ind_long_y(s.temp))
                asm.sta(asm.abs_x(pair * 16))
              end
              asm.iny
              asm.iny
              asm.bra("rt_paint_blit_whole_next")
              asm.label("rt_paint_blit_whole_none")
              asm.tya
              asm.clc
              asm.adc(10)
              asm.tay
              asm.label("rt_paint_blit_whole_next")
              asm.txa
              asm.clc
              asm.adc(TILE_BYTES)
              asm.tax
              asm.dec(asm.direct(s.count))
              asm.bne("rt_paint_blit_whole_tile")
              # The next row in the copy: two bytes on, or past a tile's eighth row (its offset
              # 16) on to the next row of tiles, 2048 bytes from the first.
              asm.lda(asm.direct(s.row))
              asm.clc
              asm.adc(2)
              asm.bit(0x0010)
              asm.beq("rt_paint_blit_whole_same_tiles")
              asm.clc
              asm.adc(COLUMNS * TILE_BYTES - 16)
              asm.label("rt_paint_blit_whole_same_tiles")
              asm.sta(asm.direct(s.row))
              asm.dec(asm.direct(s.height))
              asm.branch_long(:bne, "rt_paint_blit_whole_row")
              asm.plb
              asm.rtl
            end

            # --- a sprite's patch ---

            # rt_paint_save(buffer, x, y, w, h): the patch of the screen at (x, y), w by h, kept at
            # +buffer+ (24 bits; Lowering::Paint sizes it, #patch_bytes): a word saying it was kept,
            # then for each row of the patch each tile's row it touches, eight bytes. A row or a tile
            # off the screen is not kept, and is off the screen again when the patch is put back.
            # rt_paint_restore(buffer, x, y, w, h): the patch put back at the place it was kept from,
            # inside the area, its own pixels alone — nothing if none was kept. Another place works
            # where it is the same distance into a tile across, as the patch is rows of tiles; then
            # the part that was on the screen as it was saved is put back (#emit_restore_clipped).
            def emit_patches(asm, memory, s, bank, logged)
              asm.label("rt_paint_save")
              emit_picture_changed(asm, memory)
              asm.jsr(asm.abs("rt_repeat_at_once")) if RepeatLog.kept?(memory) # it reads the screen
              asm.jsr(asm.abs("rt_paint_patch_start"))
              asm.branch_long(:bcs, "rt_paint_save_none")
              asm.lda(1)
              asm.sta(asm.ind_long(s.pointer))
              # The tiles it reads, as far as they are on the screen, made ready: one of an older
              # generation is the clear colour, whatever the copy holds there.
              asm.lda(asm.direct(s.y))
              asm.bpl("rt_paint_save_top")
              asm.jsr(asm.abs("rt_paint_save_clipped"))
              asm.lda(0)
              asm.label("rt_paint_save_top")
              asm.sta(asm.direct(s.top))
              asm.lda(asm.direct(s.y))
              asm.clc
              asm.adc(asm.direct(s.height))
              asm.branch_long(:bmi, "rt_paint_save_none")
              asm.cmp(HEIGHT)
              asm.bcc("rt_paint_save_bottom")
              asm.jsr(asm.abs("rt_paint_save_clipped"))
              asm.lda(HEIGHT)
              asm.label("rt_paint_save_bottom")
              asm.sta(asm.direct(s.bottom))
              asm.cmp(asm.direct(s.top))
              asm.branch_long(:beq, "rt_paint_save_none")
              asm.branch_long(:bcc, "rt_paint_save_none")
              asm.lda(asm.direct(s.first_x))
              asm.bpl("rt_paint_save_first")
              asm.jsr(asm.abs("rt_paint_save_clipped"))
              asm.lda(0)
              asm.label("rt_paint_save_first")
              asm.sta(asm.direct(s.chunk))
              asm.lda(asm.direct(s.first_x))
              asm.clc
              asm.adc(asm.direct(s.across))
              asm.dec
              asm.branch_long(:bmi, "rt_paint_save_none")
              asm.cmp(COLUMNS)
              asm.bcc("rt_paint_save_last")
              asm.jsr(asm.abs("rt_paint_save_clipped"))
              asm.lda(COLUMNS - 1)
              asm.label("rt_paint_save_last")
              asm.sta(asm.direct(s.last))
              asm.cmp(asm.direct(s.chunk))
              asm.branch_long(:bcc, "rt_paint_save_none")
              if logged # keeping a patch paints nothing, so its tiles' keys stay (PaintLog)
                asm.stz(asm.abs(memory[PaintLog::OP_HASH]))
                asm.stz(asm.abs(memory[PaintLog::OP_HASH] + 2))
              end
              ready = logged && memory.reserved?(SPRITES_AS_DRAWN) && !TextLayer.kept?(memory)
              asm.jsr(asm.abs(ready ? "rt_paint_ready_to_read" : (logged ? "rt_paint_mark_any" : "rt_paint_mark")))
              asm.label("rt_paint_save_marked")
              asm.jsr(asm.abs("rt_paint_flush_logged")) if logged # the copy as the screen is now
              emit_save_rows(asm, s, bank)
              asm.rtl
              # Nothing of it on the screen: nothing is kept, and the patch's first word says so.
              asm.label("rt_paint_save_none")
              asm.lda(0)
              asm.sta(asm.ind_long(s.pointer))
              asm.rtl
              emit_save_clipped(asm, s)

              asm.label("rt_paint_restore")
              emit_picture_changed(asm, memory)
              asm.jsr(asm.abs("rt_repeat_at_once")) if RepeatLog.kept?(memory) # it paints unwritten
              asm.jsr(asm.abs("rt_paint_patch_start"))
              asm.branch_long(:bcc, "rt_paint_restore_kept")
              asm.label("rt_paint_restore_none")
              asm.rtl
              asm.label("rt_paint_restore_kept")
              asm.lda(asm.ind_long(s.pointer))
              asm.branch_long(:beq, "rt_paint_restore_none")
              asm.branch_long(:bmi, "rt_paint_restore_clipped")
              # The columns put back: the patch's, inside the area.
              asm.jsr(asm.abs("rt_paint_take_area"))
              asm.label("rt_paint_restore_held")
              asm.lda(asm.direct(R.call(1)))
              asm.branch_long(:bmi, "rt_paint_restore_left_area")
              asm.cmp(asm.direct(s.area_left))
              asm.branch_long(:bcs, "rt_paint_restore_left")
              asm.label("rt_paint_restore_left_area")
              asm.lda(asm.direct(s.area_left))
              asm.label("rt_paint_restore_left")
              asm.sta(asm.direct(s.left))
              asm.lda(asm.direct(R.call(1)))
              asm.clc
              asm.adc(asm.direct(R.call(3)))
              asm.branch_long(:bmi, "rt_paint_restore_none")
              asm.cmp(asm.direct(s.area_right))
              asm.branch_long(:bcc, "rt_paint_restore_right")
              asm.lda(asm.direct(s.area_right))
              asm.label("rt_paint_restore_right")
              asm.sta(asm.direct(s.right))
              # The rows: every one of the patch's inside the area, marked changed with the tiles.
              asm.lda(asm.direct(R.call(2)))
              asm.branch_long(:bmi, "rt_paint_restore_top_area")
              asm.cmp(asm.direct(s.area_top))
              asm.branch_long(:bcs, "rt_paint_restore_top")
              asm.label("rt_paint_restore_top_area")
              asm.lda(asm.direct(s.area_top))
              asm.label("rt_paint_restore_top")
              asm.sta(asm.direct(s.top))
              asm.lda(asm.direct(R.call(2)))
              asm.clc
              asm.adc(asm.direct(s.height))
              asm.branch_long(:bmi, "rt_paint_restore_none")
              asm.cmp(asm.direct(s.area_bottom))
              asm.branch_long(:bcc, "rt_paint_restore_bottom")
              asm.lda(asm.direct(s.area_bottom))
              asm.label("rt_paint_restore_bottom")
              asm.sta(asm.direct(s.bottom))
              asm.cmp(asm.direct(s.top))
              asm.branch_long(:beq, "rt_paint_restore_none")
              asm.branch_long(:bcc, "rt_paint_restore_none")
              asm.lda(asm.direct(s.left))
              asm.cmp(asm.direct(s.right))
              asm.branch_long(:bcs, "rt_paint_restore_none")
              asm.lda(asm.direct(s.first_x))
              asm.pha
              asm.lda(asm.direct(s.left))
              3.times { asm.lsr }
              asm.sta(asm.direct(s.chunk))
              asm.lda(asm.direct(s.right))
              asm.dec
              3.times { asm.lsr }
              asm.sta(asm.direct(s.last))
              if logged
                # What a patch puts back is whatever was under it, which no hash of its numbers
                # gives, so each one put back is a hash of its own: its tiles never match an older
                # key. What is written down is painted first, and then the patch, now.
                asm.inc(asm.abs(memory[PaintLog::RESTORES]))
                asm.lda(asm.abs(memory[PaintLog::RESTORES]))
                asm.sta(asm.abs(memory[PaintLog::OP_HASH]))
                asm.lda(PaintLog::RESTORE_HASH)
                asm.sta(asm.abs(memory[PaintLog::OP_HASH] + 2))
              end
              asm.jsr(asm.abs(logged ? "rt_paint_mark_any" : "rt_paint_mark"))
              asm.jsr(asm.abs("rt_paint_flush_logged")) if logged
              asm.pla
              asm.sta(asm.direct(s.first_x))
              # The masks of the patch's columns on the screen, from its first (or the screen's)
              # to its last (or the screen's).
              asm.bpl("rt_paint_restore_masks_from")
              asm.lda(0)
              asm.label("rt_paint_restore_masks_from")
              asm.sta(asm.direct(s.tile))
              asm.lda(asm.direct(s.first_x))
              asm.clc
              asm.adc(asm.direct(s.across))
              asm.dec
              asm.cmp(COLUMNS)
              asm.bcc("rt_paint_restore_masks_to")
              asm.lda(COLUMNS - 1)
              asm.label("rt_paint_restore_masks_to")
              asm.sta(asm.direct(s.mark_count))
              asm.jsr(asm.abs("rt_paint_column_masks"))
              emit_restore_columns(asm, memory, s, bank)
              asm.rtl
              emit_restore_clipped(asm, s)

              emit_ready_to_read(asm, memory, s) if logged && memory.reserved?(SPRITES_AS_DRAWN) && !TextLayer.kept?(memory)

              # rt_paint_patch_start (JSR): the buffer's place, and the patch's first row, its height,
              # its first tile across and how many tiles across it touches (+first_x+, +across+), and
              # the bytes of a row of it; the carry set for a patch too far off the screen to touch it.
              asm.label("rt_paint_patch_start")
              asm.lda(asm.direct(R.call(0)))
              asm.sta(asm.direct(s.pointer))
              asm.lda(asm.direct(R.call(0) + 2))
              asm.sta(asm.direct(s.pointer + 2))
              [[R.call(1), WIDTH], [R.call(2), HEIGHT]].each do |at, edge|
                asm.clc
                asm.lda(asm.direct(at))
                asm.adc(2048)
                asm.tax
                asm.lda(asm.direct(at + 2))
                asm.adc(0)
                asm.bne("rt_paint_patch_far")
                asm.cpx(2048 + edge)
                asm.bcs("rt_paint_patch_far")
              end
              asm.lda(asm.direct(R.call(2)))
              asm.sta(asm.direct(s.y))
              asm.lda(asm.direct(R.call(4)))
              asm.sta(asm.direct(s.height))
              asm.beq("rt_paint_patch_far")
              asm.lda(asm.direct(R.call(1)))
              3.times do
                asm.cmp(0x8000)
                asm.ror
              end
              asm.sta(asm.direct(s.first_x))
              asm.lda(asm.direct(R.call(1)))
              asm.clc
              asm.adc(asm.direct(R.call(3)))
              asm.dec
              3.times do
                asm.cmp(0x8000)
                asm.ror
              end
              asm.sec
              asm.sbc(asm.direct(s.first_x))
              asm.inc
              asm.sta(asm.direct(s.across))
              3.times { asm.asl } # ... × 8 bytes: a row of the patch
              asm.sta(asm.direct(s.temp + 2))
              asm.clc
              asm.rts
              asm.label("rt_paint_patch_far")
              asm.sec
              asm.rts
            end

            # rt_paint_ready_to_read (JSR): the tiles of the rows +top+ up to +bottom+ and columns
            # +chunk+ to +last+ made ready to be read, for a save: each this generation's already,
            # which is every one a sprite drawn the pass before is over, costs a few reads, and
            # the first that is not hands them all to the marking (rt_paint_mark_any). A routine
            # that keeps the text layer's words out of the copy marks as ever, as a read there
            # paints the words first.
            def emit_ready_to_read(asm, memory, s)
              logging = memory[PaintLog::LOGGING]
              asm.label("rt_paint_ready_to_read")
              asm.lda(asm.abs(logging))
              asm.bne("rt_paint_ready_to_read_marks")
              asm.lda(asm.direct(s.bottom))
              asm.dec
              3.times { asm.lsr }
              asm.sta(asm.direct(s.temp))
              asm.lda(asm.direct(s.top))
              3.times { asm.lsr }
              asm.sta(asm.direct(s.mark_row))
              asm.label("rt_paint_ready_to_read_row")
              asm.lda(asm.direct(s.mark_row))
              5.times { asm.asl }
              asm.clc
              asm.adc(asm.direct(s.chunk))
              asm.tax
              asm.sec
              asm.adc(asm.direct(s.last))
              asm.sec
              asm.sbc(asm.direct(s.chunk))
              asm.sta(asm.direct(s.mark_count)) # the row's last tile and one
              asm.sep(0x20)
              asm.label("rt_paint_ready_to_read_tile")
              asm.lda(asm.long_x(memory[GENERATIONS]))
              asm.cmp(asm.abs(memory[GENERATION]))
              asm.bne("rt_paint_ready_to_read_stale")
              asm.lda(asm.long_x(memory[PaintLog::PAINTED_IN]))
              asm.cmp(asm.abs(memory[GENERATION]))
              asm.bne("rt_paint_ready_to_read_stale")
              asm.inx
              asm.cpx(asm.direct(s.mark_count))
              asm.bcc("rt_paint_ready_to_read_tile")
              asm.rep(0x20)
              asm.lda(asm.direct(s.mark_row))
              asm.cmp(asm.direct(s.temp))
              asm.beq("rt_paint_ready_to_read_done")
              asm.inc
              asm.sta(asm.direct(s.mark_row))
              asm.bra("rt_paint_ready_to_read_row")
              asm.label("rt_paint_ready_to_read_stale")
              asm.rep(0x20)
              asm.label("rt_paint_ready_to_read_marks")
              asm.jmp(asm.abs("rt_paint_mark_any"))
              asm.label("rt_paint_ready_to_read_done")
              asm.rts
            end

            # rt_paint_save_clipped (JSR, from a save): part of the patch is off the screen. Its
            # first word says so with the top bit, and where it is saved from follows, so a restore
            # elsewhere puts back only the part that was on the screen.
            def emit_save_clipped(asm, s)
              asm.label("rt_paint_save_clipped")
              asm.lda(PATCH_CLIPPED)
              asm.sta(asm.ind_long(s.pointer))
              asm.ldy(2)
              asm.lda(asm.direct(R.call(1)))
              asm.sta(asm.ind_long_y(s.pointer))
              asm.iny
              asm.iny
              asm.lda(asm.direct(R.call(2)))
              asm.sta(asm.ind_long_y(s.pointer))
              asm.rts
            end

            # A restore of a patch saved with part of it off the screen: the area it is held to,
            # held also to where the screen was as it was saved, the rest of it holding nothing.
            # Where it goes back to the place it was saved from, that takes nothing off.
            def emit_restore_clipped(asm, s)
              asm.label("rt_paint_restore_clipped")
              asm.jsr(asm.abs("rt_paint_take_area"))
              # How far from where it was saved, across and down.
              asm.ldy(2)
              [[1, s.tile], [2, s.mark_count]].each do |place, offset|
                asm.lda(asm.direct(R.call(place)))
                asm.sec
                asm.sbc(asm.ind_long_y(s.pointer))
                asm.sta(asm.direct(offset))
                asm.iny
                asm.iny
              end
              [[s.tile, s.area_left, s.area_right, WIDTH, "rt_paint_restore_clipped_across"],
               [s.mark_count, s.area_top, s.area_bottom, HEIGHT, "rt_paint_restore_clipped_down"]].each do |offset, from, to, size, tag|
                # From the offset on, where that is past what the area allows.
                asm.lda(asm.direct(offset))
                asm.bmi("#{tag}_start")
                asm.cmp(asm.direct(from))
                asm.bcc("#{tag}_start")
                asm.sta(asm.direct(from))
                asm.label("#{tag}_start")
                # And no further than the screen's size past it.
                asm.lda(asm.direct(offset))
                asm.clc
                asm.adc(size)
                asm.branch_long(:bmi, "rt_paint_restore_none")
                asm.cmp(asm.direct(to))
                asm.bcs("#{tag}_end")
                asm.sta(asm.direct(to))
                asm.label("#{tag}_end")
              end
              asm.brl("rt_paint_restore_held")
            end

            # The patch's rows that are on the screen, copied a row at a time: each tile's eight
            # bytes of it side by side in the patch, the tiles 64 bytes apart in the copy. A row
            # further down is two bytes on in its tiles, and past the eighth it is a row of tiles
            # on, so the place a row starts is stepped rather than worked out (as
            # rt_paint_blit_whole does). +top+ and +bottom+ are the rows on the screen, +chunk+
            # and +last+ the tiles.
            def emit_save_rows(asm, s, bank)
              asm.lda(asm.direct(s.bottom))
              asm.sec
              asm.sbc(asm.direct(s.top))
              asm.sta(asm.direct(s.height))
              emit_patch_offset(asm, s, "rt_paint_save")
              # The bytes of a row of the patch that are off the screen's sides.
              asm.lda(asm.direct(s.last))
              asm.sec
              asm.sbc(asm.direct(s.chunk))
              asm.inc
              asm.sta(asm.direct(s.mark_count)) # tiles across on the screen
              3.times { asm.asl }
              asm.eor(0xFFFF)
              asm.sec
              asm.adc(asm.direct(s.temp + 2))
              asm.sta(asm.direct(s.column))
              emit_patch_row_start(asm, s)
              emit_into_copy(asm, bank)
              asm.label("rt_paint_save_row")
              asm.ldx(asm.direct(s.row))
              asm.lda(asm.direct(s.mark_count))
              asm.sta(asm.direct(s.count))
              asm.label("rt_paint_save_tile")
              4.times do |pair|
                asm.lda(asm.abs_x(pair * 16))
                asm.sta(asm.ind_long_y(s.pointer))
                asm.iny
                asm.iny
              end
              asm.txa
              asm.clc
              asm.adc(TILE_BYTES)
              asm.tax
              asm.dec(asm.direct(s.count))
              asm.bne("rt_paint_save_tile")
              asm.tya
              asm.clc
              asm.adc(asm.direct(s.column))
              asm.tay
              emit_next_patch_row(asm, s.row, "rt_paint_save_next")
              asm.dec(asm.direct(s.height))
              asm.bne("rt_paint_save_row")
              asm.plb
            end

            # The patch put back a column of tiles at a time, the rows inside each: the mask of a
            # column's pixels is read once for all its rows. A tile's row is merged as
            # screen ^ ((patch ^ screen) & mask), which takes the patch's bits where the mask has
            # them with one working number. +left+ and +right+ are the pixels put back, +top+ and
            # +bottom+ the rows.
            def emit_restore_columns(asm, memory, s, bank)
              # The tiles across that hold a pixel put back.
              asm.lda(asm.direct(s.left))
              3.times { asm.lsr }
              asm.sta(asm.direct(s.chunk))
              asm.lda(asm.direct(s.right))
              asm.dec
              3.times { asm.lsr }
              asm.sta(asm.direct(s.last))
              asm.lda(asm.direct(s.bottom))
              asm.sec
              asm.sbc(asm.direct(s.top))
              asm.sta(asm.direct(s.height))
              emit_patch_offset(asm, s, "rt_paint_restore")
              asm.sty(asm.direct(s.column)) # where the column's first row is in the patch
              # The bytes from the last pair of a tile's eight to the next row's.
              asm.lda(asm.direct(s.temp + 2))
              asm.sec
              asm.sbc(6)
              asm.sta(asm.direct(s.tile))
              emit_patch_row_start(asm, s)
              emit_into_copy(asm, bank)
              asm.label("rt_paint_restore_column")
              asm.lda(asm.direct(s.chunk))
              asm.asl
              asm.tax
              asm.lda(asm.long_x(memory[COLUMN_MASKS]))
              asm.sta(asm.direct(s.mask))
              asm.lda(asm.direct(s.height))
              asm.sta(asm.direct(s.count))
              asm.ldx(asm.direct(s.row))
              asm.ldy(asm.direct(s.column))
              asm.label("rt_paint_restore_row")
              4.times do |pair|
                asm.lda(asm.abs_x(pair * 16))
                asm.eor(asm.ind_long_y(s.pointer))
                asm.and_a(asm.direct(s.mask))
                asm.eor(asm.abs_x(pair * 16))
                asm.sta(asm.abs_x(pair * 16))
                next if pair == 3 # the row's step takes Y past the last pair

                asm.iny
                asm.iny
              end
              asm.tya
              asm.clc
              asm.adc(asm.direct(s.tile))
              asm.tay
              asm.inx
              asm.inx
              asm.txa
              asm.and_a(TILE_ROWS_BYTES - 1)
              asm.bne("rt_paint_restore_same_tile")
              asm.txa
              asm.clc
              asm.adc(TILE_ROW_STEP)
              asm.tax
              asm.label("rt_paint_restore_same_tile")
              asm.dec(asm.direct(s.count))
              asm.bne("rt_paint_restore_row")
              asm.lda(asm.direct(s.row))
              asm.clc
              asm.adc(TILE_BYTES)
              asm.sta(asm.direct(s.row))
              asm.lda(asm.direct(s.column))
              asm.clc
              asm.adc(8)
              asm.sta(asm.direct(s.column))
              asm.lda(asm.direct(s.chunk))
              asm.inc
              asm.sta(asm.direct(s.chunk))
              asm.cmp(asm.direct(s.last))
              asm.branch_long(:bcc, "rt_paint_restore_column")
              asm.branch_long(:beq, "rt_paint_restore_column")
              asm.plb
            end

            # Y = where row +top+, tile +chunk+ is in the patch: past the header word, the rows
            # above the screen's and the tiles left of it.
            def emit_patch_offset(asm, s, tag)
              asm.lda(asm.direct(s.chunk))
              asm.sec
              asm.sbc(asm.direct(s.first_x))
              3.times { asm.asl }
              asm.clc
              asm.adc(PATCH_HEADER_BYTES)
              asm.tay
              asm.lda(asm.direct(s.top))
              asm.sec
              asm.sbc(asm.direct(s.y))
              asm.beq("#{tag}_offset_known")
              asm.tax
              asm.label("#{tag}_offset_rows")
              asm.tya
              asm.clc
              asm.adc(asm.direct(s.temp + 2)) # a row of the patch's bytes
              asm.tay
              asm.dex
              asm.bne("#{tag}_offset_rows")
              asm.label("#{tag}_offset_known")
            end

            # +row+ = where row +top+, tile +chunk+ starts in the copy. Keeps Y.
            def emit_patch_row_start(asm, s)
              asm.lda(asm.direct(s.top))
              asm.sta(asm.direct(s.y))
              asm.jsr(asm.abs("rt_paint_row_start"))
              asm.lda(asm.direct(s.chunk))
              6.times { asm.asl }
              asm.clc
              asm.adc(asm.direct(s.row))
              asm.sta(asm.direct(s.row))
            end

            # The place at +row+ stepped a row of pixels down.
            def emit_next_patch_row(asm, row, tag)
              asm.inc(asm.direct(row))
              asm.inc(asm.direct(row))
              asm.lda(asm.direct(row))
              asm.and_a(TILE_ROWS_BYTES - 1)
              asm.bne(tag)
              asm.lda(asm.direct(row))
              asm.clc
              asm.adc(TILE_ROW_STEP)
              asm.sta(asm.direct(row))
              asm.label(tag)
            end

            # The bytes a patch of +width+ by +height+ keeps: the word saying it was kept, and eight
            # bytes for each tile's row it can touch, wherever it is placed across.
            def patch_bytes(width, height) = PATCH_HEADER_BYTES + (height * (((width + 7) / 8) + 1) * 8)

            # --- the end of a pass ---

            # rt_paint_prepare (JSL, as a pass ends, before its wait): each row's tiles changed and
            # in this generation put on the runs to send, a run for each stretch of them side by
            # side — of tiles on the screen now, or of tiles that are not (SHOWN_IN), each on its own
            # list. A tile of an older generation between them is not sent: its cell shows the
            # clear tile. The rows are marked unchanged again, and this generation is the one shown.
            #
            # A pass that fits in one blank, as near as the rows changed show (#emit_measure), is not
            # split on a Super FX cartridge: every run goes on the list that is sent last, with the
            # map, so the whole pass arrives in one blank, in as few runs as it has. Only a bigger
            # pass is split, its tiles on the screen held back to go with the map. On a plain
            # cartridge (PaintLog) the rows changed show little of what is sent, as most of the tiles
            # in them are sent already, so a pass is always split, which is right for any pass:
            # the tiles not on the screen only go in a blank before the map, unseen until it does.
            # (+mask+ is the kind of the run started, +not_mask+ the tile's: 0 not on the screen, 1
            # on, or held back with the map; +temp+ 1 for a pass that is not split.)
            def emit_prepare(asm, memory, s, logged)
              dirty = memory[DIRTY]
              asm.label("rt_paint_prepare")
              if logged
                # A clear still deferred (PaintLog): a pass that matched the whole of the last
                # pass's log is the screen as it is, and nothing is painted or sent; one that
                # stopped short of it is made, and goes on as any other.
                asm.lda(asm.abs(memory[PaintLog::DEFERRED_CLEAR]))
                asm.beq("rt_paint_prepare_cleared")
                asm.lda(asm.abs(memory[PaintLog::LOG_END]))
                asm.cmp(asm.abs(memory[PaintLog::LAST_PASS_END]))
                asm.beq("rt_paint_prepare_same")
                if PaintTurns.kept?(memory)
                  # Short of the last pass's log, it may be the whole of the other picture's.
                  asm.jsr(asm.abs("rt_paint_try_other_at_end"))
                  asm.bne("rt_paint_prepare_same")
                end
                asm.jsr(asm.abs("rt_paint_apply_deferred_clear"))
                asm.bra("rt_paint_prepare_cleared")
                asm.label("rt_paint_prepare_same")
                emit_show_other_picture_or_clear(asm, memory) if PaintTurns.kept?(memory)
                asm.stz(asm.abs(memory[PaintLog::DEFERRED_CLEAR]))
                asm.stz(asm.abs(memory[PaintLog::LOGGING]))
                asm.stz(asm.abs(memory[RUNS_END]))
                asm.lda(MOST_RUNS * 4)
                asm.sta(asm.abs(memory[IN_PLACE_START]))
                asm.stz(asm.abs(memory[BIG_PASSES])) # nothing to send is a small pass
                asm.rtl
                asm.label("rt_paint_prepare_cleared")
              end
              RepeatLog.emit_pass_end(asm, memory) if RepeatLog.kept?(memory)
              asm.jsr(asm.abs("rt_letterbox_rows")) if Letterbox.follows_rows?(memory) # before the rows are marked unchanged
              asm.stz(asm.abs(memory[RUNS_END]))
              asm.lda(MOST_RUNS * 4)
              asm.sta(asm.abs(memory[IN_PLACE_START]))
              asm.stz(asm.direct(s.temp))
              if logged
                # What the pass wrote down, painted into the copy and put on the runs as it is
                # (PaintLog); the next pass paints at once until it clears.
                asm.lda(asm.abs(memory[PaintLog::LOGGING]))
                asm.beq("rt_paint_prepare_split")
                asm.jsr(asm.abs("rt_paint_flush_sending"))
                asm.jsr(asm.abs("rt_paint_shared_checked")) if PaintTurns.kept?(memory)
                asm.stz(asm.abs(memory[PaintLog::LOGGING]))
                asm.brl("rt_paint_prepare_sent")
              else
                emit_measure(asm, memory, s)
              end
              asm.label("rt_paint_prepare_split")
              emit_dirty_rows_from(asm, memory, logged, "rt_paint_prepare_rows_done")
              asm.txa
              3.times { asm.asl }
              asm.sta(asm.direct(s.row)) # the row's first tile
              asm.label("rt_paint_prepare_row")
              asm.lda(asm.abs_x(dirty + 2))
              asm.cmp(asm.abs_x(dirty))
              asm.branch_long(:bcc, "rt_paint_prepare_next_row")
              asm.clc
              asm.adc(asm.direct(s.row))
              asm.sta(asm.direct(s.last))
              asm.lda(asm.abs_x(dirty))
              asm.clc
              asm.adc(asm.direct(s.row))
              asm.sta(asm.direct(s.tile))
              asm.lda(NONE_LEFT)
              asm.sta(asm.abs_x(dirty))
              asm.stz(asm.abs_x(dirty + 2))
              asm.phx
              asm.lda(0xFFFF) # no run started
              asm.sta(asm.direct(s.chunk))
              logged ? emit_prepare_row_tiles_logged(asm, memory, s) : emit_prepare_row_tiles(asm, memory, s)
              asm.jsr(asm.abs("rt_paint_run_end"))
              asm.plx
              asm.label("rt_paint_prepare_next_row")
              asm.lda(asm.direct(s.row))
              asm.clc
              asm.adc(COLUMNS)
              asm.sta(asm.direct(s.row))
              asm.inx
              asm.inx
              asm.inx
              asm.inx
              emit_dirty_rows_until(asm, memory, logged, "rt_paint_prepare_row")
              asm.label("rt_paint_prepare_rows_done")
              if logged
                PaintLog.emit_no_rows(asm, memory, DIRTY)
                asm.label("rt_paint_prepare_sent")
              end
              asm.lda(asm.abs(memory[GENERATION]))
              asm.sta(asm.abs(memory[SHOWN_GENERATION]))
              asm.jsr(asm.abs("rt_paint_map_runs")) if logged # after the tiles, which ask the map as it is shown
              asm.jsr(asm.abs("rt_paint_choose_load")) if loads_screen_off?(memory, logged)
              asm.rtl
              emit_choose_load(asm, memory, s) if loads_screen_off?(memory, logged)

              # rt_paint_run_end (JSR): the run started at +chunk+, if one is, ended before +tile+
              # and put on its list: the runs of tiles not on the screen from the start, the others
              # from the end back. A run that starts where the last one put on its list ends — the
              # next row's, after a row changed to its end — is that run made longer: the tiles are
              # side by side in video RAM and in the copy, and one copy costs a blank less of its
              # time than two.
              asm.label("rt_paint_run_end")
              asm.lda(asm.direct(s.chunk))
              asm.bmi("rt_paint_run_end_none")
              asm.lda(asm.direct(s.mask))
              asm.bne("rt_paint_run_end_in_place")
              asm.ldx(asm.abs(memory[RUNS_END]))
              asm.beq("rt_paint_run_end_new")
              asm.dex
              asm.dex
              asm.dex
              asm.dex
              emit_run_joined(asm, memory, s, "rt_paint_run_end_new")
              asm.label("rt_paint_run_end_new")
              asm.ldx(asm.abs(memory[RUNS_END]))
              asm.txa
              asm.clc
              asm.adc(4)
              asm.sta(asm.abs(memory[RUNS_END]))
              asm.bra("rt_paint_run_end_put")
              asm.label("rt_paint_run_end_in_place")
              asm.ldx(asm.abs(memory[IN_PLACE_START]))
              asm.cpx(MOST_RUNS * 4)
              asm.bcs("rt_paint_run_end_new_in_place")
              emit_run_joined(asm, memory, s, "rt_paint_run_end_new_in_place")
              asm.label("rt_paint_run_end_new_in_place")
              asm.lda(asm.abs(memory[IN_PLACE_START]))
              asm.sec
              asm.sbc(4)
              asm.sta(asm.abs(memory[IN_PLACE_START]))
              asm.tax
              asm.label("rt_paint_run_end_put")
              asm.lda(asm.direct(s.chunk))
              asm.sta(asm.long_x(memory[RUNS]))
              asm.lda(asm.direct(s.tile))
              asm.sec
              asm.sbc(asm.direct(s.chunk))
              asm.sta(asm.long_x(memory[RUNS] + 2))
              asm.lda(0xFFFF)
              asm.sta(asm.direct(s.chunk))
              asm.label("rt_paint_run_end_none")
              asm.rts
            end

            # Whether a big pass can be loaded with the screen off (rt_paint_choose_load): on a plain
            # cartridge (+logged+) whose picture does not stop early. Letterbox turns the screen on
            # and off itself, a line at a time, so it would show a load meant to be unseen.
            def loads_screen_off?(memory, logged) = logged && !Letterbox.kept?(memory)

            # rt_paint_choose_load (JSR, as a pass on a plain cartridge is prepared, its runs listed):
            # LOAD_SCREEN_OFF set for a pass whose runs, both lists, hold more than SCREEN_OFF_TILES
            # tiles, while BIG_PASSES big passes running are no more than BIG_PASSES_SCREEN_OFF;
            # BIG_PASSES kept for the next. Before the first pass is shown the screen is off
            # already, and that load counts as none. (+count+ is the tiles.)
            def emit_choose_load(asm, memory, s)
              asm.label("rt_paint_choose_load")
              asm.stz(asm.abs(memory[LOAD_SCREEN_OFF]))
              asm.lda(asm.abs(memory[Frame::DISPLAY_ON]))
              asm.beq("rt_paint_choose_load_small")
              asm.stz(asm.direct(s.count))
              [[nil, RUNS_END], [IN_PLACE_START, nil]].each_with_index do |(from, to), list|
                tag = "rt_paint_choose_load_list#{list}"
                from ? asm.ldx(asm.abs(memory[from])) : asm.ldx(0)
                asm.label(tag)
                to ? asm.cpx(asm.abs(memory[to])) : asm.cpx(MOST_RUNS * 4)
                asm.bcs("#{tag}_done")
                asm.lda(asm.long_x(memory[RUNS] + 2))
                asm.clc
                asm.adc(asm.direct(s.count))
                asm.sta(asm.direct(s.count))
                4.times { asm.inx }
                asm.bra(tag)
                asm.label("#{tag}_done")
              end
              asm.lda(asm.direct(s.count))
              asm.cmp(SCREEN_OFF_TILES + 1)
              asm.bcc("rt_paint_choose_load_small")
              asm.lda(asm.abs(memory[BIG_PASSES]))
              asm.cmp(BIG_PASSES_SCREEN_OFF)
              asm.bcs("rt_paint_choose_load_done") # held there: the stretch goes on
              asm.inc
              asm.sta(asm.abs(memory[BIG_PASSES]))
              asm.lda(1)
              asm.sta(asm.abs(memory[LOAD_SCREEN_OFF]))
              asm.rts
              asm.label("rt_paint_choose_load_small")
              asm.stz(asm.abs(memory[BIG_PASSES]))
              asm.label("rt_paint_choose_load_done")
              asm.rts
            end

            # In rt_paint_prepare, a deferred pass that matched the whole of the log it was compared
            # with: when that was the other picture's (PaintTurns), it takes its turn if it can,
            # and is otherwise made as any other pass, from rt_paint_prepare_cleared. A pass that
            # matched the last pass's goes on past.
            def emit_show_other_picture_or_clear(asm, memory)
              t = PaintTurns
              asm.lda(asm.abs(memory[t::MATCHING_OTHER]))
              asm.beq("rt_paint_prepare_last_pass")
              asm.lda(asm.abs(memory[t::OTHER_VALID]))
              asm.beq("rt_paint_prepare_no_turn")
              asm.lda(asm.abs(memory[t::OTHER_CLEAR]))
              asm.cmp(asm.abs(memory[CLEAR_PLACE]))
              asm.bne("rt_paint_prepare_no_turn")
              asm.jsr(asm.abs("rt_paint_turn"))
              asm.lda(asm.abs(memory[GENERATION]))
              asm.sta(asm.abs(memory[SHOWN_GENERATION]))
              asm.bra("rt_paint_prepare_last_pass")
              asm.label("rt_paint_prepare_no_turn")
              asm.jsr(asm.abs("rt_paint_apply_deferred_clear"))
              asm.brl("rt_paint_prepare_cleared")
              asm.label("rt_paint_prepare_last_pass")
            end

            # In rt_paint_run_end, X the run last put on the list: if it ends where the run at +chunk+
            # starts, it takes the run's tiles too, and the routine returns; else on to +apart+.
            def emit_run_joined(asm, memory, s, apart)
              asm.lda(asm.long_x(memory[RUNS]))
              asm.clc
              asm.adc(asm.long_x(memory[RUNS] + 2))
              asm.cmp(asm.direct(s.chunk))
              asm.bne(apart)
              asm.lda(asm.direct(s.tile))
              asm.sec
              asm.sbc(asm.long_x(memory[RUNS]))
              asm.sta(asm.long_x(memory[RUNS] + 2))
              asm.lda(0xFFFF)
              asm.sta(asm.direct(s.chunk))
              asm.rts
            end

            # The pass's bytes at most, on a Super FX cartridge: each changed row's tiles from its
            # leftmost to its rightmost and a run's setting up, then what goes with the map. +temp+ 1
            # if it fits in a blank.
            def emit_measure(asm, memory, s)
              dirty = memory[DIRTY]
              asm.stz(asm.direct(s.count))
              asm.ldx(0)
              asm.label("rt_paint_prepare_measure")
              asm.lda(asm.abs_x(dirty + 2))
              asm.sec
              asm.sbc(asm.abs_x(dirty))
              asm.bcc("rt_paint_prepare_measured_row") # a row with none
              asm.inc
              6.times { asm.asl }
              asm.clc
              asm.adc(RUN_SETTING_UP)
              asm.clc
              asm.adc(asm.direct(s.count))
              asm.sta(asm.direct(s.count))
              asm.cmp(Blank::BLANK_BYTES + 1)
              asm.bcs("rt_paint_prepare_split") # too big already
              asm.label("rt_paint_prepare_measured_row")
              asm.inx
              asm.inx
              asm.inx
              asm.inx
              asm.cpx(ROWS * 4)
              asm.bne("rt_paint_prepare_measure")
              emit_count_with_map(asm, memory, s.count, "rt_paint_prepare_count", false)
              asm.lda(asm.direct(s.count))
              asm.cmp(Blank::BLANK_BYTES + 1)
              asm.bcs("rt_paint_prepare_split")
              asm.inc(asm.direct(s.temp)) # all of it with the map
            end

            # In rt_paint_prepare on a Super FX cartridge: a row's tiles from +tile+ to +last+, each
            # of this generation put on a run of its kind, +tile+ left one past +last+. A tile of this
            # generation is sent, and it is on the screen if it was sent in the generation the screen
            # shows (SHOWN_IN), or held back with the map in a pass that is not split (+temp+).
            #
            # The tile's number stays in X and A is a byte wide throughout, since everything asked
            # of a tile is a byte: this runs once for every tile a pass painted, from a ROM read at
            # the slow speed (Boot), and a first-person view paints hundreds.
            def emit_prepare_row_tiles(asm, memory, s)
              asm.stz(asm.direct(s.mask))
              asm.stz(asm.direct(s.not_mask))
              asm.ldx(asm.direct(s.tile))
              asm.sep(0x20)
              asm.label("rt_paint_prepare_tile")
              asm.lda(asm.long_x(memory[GENERATIONS]))
              asm.cmp(asm.abs(memory[GENERATION]))
              asm.bne("rt_paint_prepare_older")
              asm.lda(asm.direct(s.temp))
              asm.bne("rt_paint_prepare_kind")
              # On the screen: the generation it was last sent in is the one shown, which is a
              # byte unless nothing is shown yet.
              asm.lda(asm.long_x(memory[SHOWN_IN]))
              asm.cmp(asm.abs(memory[SHOWN_GENERATION]))
              asm.bne("rt_paint_prepare_off_screen")
              asm.lda(asm.abs(memory[SHOWN_GENERATION] + 1))
              asm.bne("rt_paint_prepare_off_screen")
              asm.lda(1)
              asm.bra("rt_paint_prepare_kind")
              asm.label("rt_paint_prepare_off_screen")
              asm.lda(0)
              asm.label("rt_paint_prepare_kind")
              asm.sta(asm.direct(s.not_mask))
              asm.lda(asm.abs(memory[GENERATION]))
              asm.sta(asm.long_x(memory[SHOWN_IN]))
              # A run of the other kind is ended first.
              asm.lda(asm.direct(s.chunk + 1))
              asm.bmi("rt_paint_prepare_start")
              asm.lda(asm.direct(s.not_mask))
              asm.cmp(asm.direct(s.mask))
              asm.beq("rt_paint_prepare_next_tile")
              asm.jsr(asm.abs("rt_paint_run_end_at_x"))
              asm.label("rt_paint_prepare_start")
              asm.stx(asm.direct(s.chunk))
              asm.lda(asm.direct(s.not_mask))
              asm.sta(asm.direct(s.mask))
              asm.bra("rt_paint_prepare_next_tile")
              asm.label("rt_paint_prepare_older")
              asm.lda(asm.direct(s.chunk + 1))
              asm.bmi("rt_paint_prepare_next_tile") # no run to end
              asm.jsr(asm.abs("rt_paint_run_end_at_x"))
              asm.label("rt_paint_prepare_next_tile")
              asm.cpx(asm.direct(s.last))
              asm.beq("rt_paint_prepare_row_tiles_done")
              asm.inx
              asm.bra("rt_paint_prepare_tile")

              # rt_paint_run_end_at_x (JSR, A a byte wide): the run ended before tile X; keeps X.
              asm.label("rt_paint_run_end_at_x")
              asm.stx(asm.direct(s.tile))
              asm.rep(0x20)
              asm.jsr(asm.abs("rt_paint_run_end"))
              asm.sep(0x20)
              asm.ldx(asm.direct(s.tile))
              asm.rts

              asm.label("rt_paint_prepare_row_tiles_done")
              asm.inx
              asm.stx(asm.direct(s.tile))
              asm.rep(0x20)
            end

            # The same on a plain cartridge, a tile at a time through its kind (#emit_prepare_kind_logged).
            def emit_prepare_row_tiles_logged(asm, memory, s)
              asm.label("rt_paint_prepare_tile")
              asm.ldx(asm.direct(s.tile))
              emit_prepare_kind_logged(asm, memory, s)
              # A run of the other kind is ended first.
              asm.lda(asm.direct(s.chunk))
              asm.bmi("rt_paint_prepare_start")
              asm.lda(asm.direct(s.not_mask))
              asm.cmp(asm.direct(s.mask))
              asm.beq("rt_paint_prepare_next_tile")
              asm.jsr(asm.abs("rt_paint_run_end"))
              asm.label("rt_paint_prepare_start")
              asm.lda(asm.direct(s.tile))
              asm.sta(asm.direct(s.chunk))
              asm.lda(asm.direct(s.not_mask))
              asm.sta(asm.direct(s.mask))
              asm.bra("rt_paint_prepare_next_tile")
              asm.label("rt_paint_prepare_older")
              asm.lda(asm.direct(s.chunk))
              asm.bmi("rt_paint_prepare_next_tile") # no run to end
              asm.jsr(asm.abs("rt_paint_run_end"))
              asm.label("rt_paint_prepare_next_tile")
              asm.lda(asm.direct(s.tile))
              asm.cmp(asm.direct(s.last))
              asm.inc(asm.direct(s.tile)) # INC leaves the carry as the comparison set it
              asm.branch_long(:bcc, "rt_paint_prepare_tile")
            end

            # The same on a plain cartridge (PaintLog): a tile is sent when its copy changed since its
            # slot was last sent, whatever its generation, and it is on the screen if the map video
            # RAM holds now (MAP_COPY, before rt_paint_map_runs changes it) points at it.
            # (A tile whose slot of video RAM already holds what the copy does is not sent either:
            # PaintLog's rt_paint_slot_behind.)
            def emit_prepare_kind_logged(asm, memory, s)
              asm.lda(asm.long_x(memory[PaintLog::UNSENT]))
              asm.and_a(0x00FF)
              asm.branch_long(:beq, "rt_paint_prepare_older")
              asm.sep(0x20)
              asm.lda(0)
              asm.sta(asm.long_x(memory[PaintLog::UNSENT]))
              asm.rep(0x20)
              asm.txa
              asm.asl
              asm.asl
              asm.tax
              asm.jsr(asm.abs("rt_paint_slot_behind"))
              asm.branch_long(:beq, "rt_paint_prepare_older") # its slot holds it already
              asm.lda(asm.direct(s.tile))
              asm.asl
              asm.tax
              asm.lda(asm.long_x(memory[MAP_COPY]))
              asm.cmp(asm.direct(s.tile))
              asm.beq("rt_paint_prepare_on_screen")
              asm.lda(0)
              asm.bra("rt_paint_prepare_kind")
              asm.label("rt_paint_prepare_on_screen")
              asm.lda(1)
              asm.label("rt_paint_prepare_kind")
              asm.sta(asm.direct(s.not_mask))
            end

            # X at the first row of DIRTY to look at, four bytes a row, or on to +none+ if there is
            # none: every row on a Super FX cartridge, and on a plain one the rows painted since the
            # last pass (PaintLog keeps which).
            def emit_dirty_rows_from(asm, memory, logged, none)
              unless logged
                asm.ldx(0)
                return
              end

              rows = memory[PaintLog::ROWS_OF.fetch(DIRTY)]
              asm.ldx(asm.abs(rows))
              asm.cpx(asm.abs(rows + 2))
              asm.branch_long(:bcs, none)
            end

            # Back to +again+ while X is short of the last row to look at, and its one.
            def emit_dirty_rows_until(asm, memory, logged, again)
              asm.cpx(logged ? asm.abs(memory[PaintLog::ROWS_OF.fetch(DIRTY)] + 2) : ROWS * 4)
              asm.branch_long(:bcc, again)
            end

            # +sum+ (a word of the direct page) and the bytes that go with the map in the blank: the
            # clear tile and the colours if they changed, and the map, whole on a Super FX cartridge
            # when it changed and its runs of changed cells on a plain one (PaintLog); with
            # +sprites+, the sprite table, every pass.
            def emit_count_with_map(asm, memory, sum, tag, logged, sprites: false)
              tint_changed = memory[Tint::STATE] + Tint::CHANGED
              flagged = [[memory[CLEAR_CHANGED], TILE_BYTES], [tint_changed, 512]]
              flagged.unshift([memory[MAP_CHANGED], MAP_BYTES]) unless logged
              flagged.each do |flag, bytes|
                skip = "#{tag}_#{bytes}"
                asm.lda(asm.abs(flag))
                asm.beq(skip)
                asm.lda(asm.direct(sum))
                asm.clc
                asm.adc(bytes)
                asm.sta(asm.direct(sum))
                asm.label(skip)
              end
              if sprites
                asm.lda(asm.direct(sum))
                asm.clc
                asm.adc(SPRITE_TABLE_BYTES)
                asm.sta(asm.direct(sum))
              end
              return unless logged

              runs = [PaintLog::MAP_RUN_BYTES]
              runs << TextLayer::CHANGED_BYTES if TextLayer.kept?(memory)
              runs.each do |name|
                asm.lda(asm.abs(memory[name]))
                asm.clc
                asm.adc(asm.direct(sum))
                asm.sta(asm.direct(sum))
              end
            end

            # --- the blank ---

            # rt_paint_upload (JSR, in the blank, the screen on — or off, before the first pass is
            # shown): the runs of tiles not on the screen, as many at a time as each blank has room
            # for (rt_paint_send_runs); then, all in one blank so they show together, the tiles on
            # the screen now (SHOWN_IN), the clear tile, the map and the colours of a fade or tint,
            # those of them that changed. More than a blank holds of those, the tiles go first, as
            # the others did, and the rest in the blank after. With +sprites+, the sprite table goes
            # with the map on every pass, so a sprite moves in the frame the picture under it changes.
            def emit_upload(asm, memory, s, bank, logged, sprites: false)
              h = Console::SNESHardware
              asm.label("rt_paint_upload")
              if logged
                # A big change: the screen off, and Blank's routines told so, so nothing waits for
                # a blank (LOAD_SCREEN_OFF). The blank has started, so the frame before is whole.
                asm.lda(asm.abs(memory[LOAD_SCREEN_OFF]))
                asm.beq("rt_paint_upload_screen_on")
                asm.sep(0x20)
                asm.lda(Picture::DISPLAY_FORCED_OFF)
                asm.sta(asm.abs(h::INIDISP))
                asm.rep(0x20)
                asm.stz(asm.abs(memory[Frame::DISPLAY_ON]))
                asm.label("rt_paint_upload_screen_on")
              end
              asm.lda(asm.abs(memory[RUNS_END]))
              asm.sta(asm.direct(s.last))
              asm.ldx(0)
              asm.jsr(asm.abs("rt_paint_send_runs"))

              # +height+ is the bytes of the clear tile, the map and the colours; +chunk+ those and
              # the tiles on the screen, each run counted RUN_SETTING_UP more for setting it going.
              asm.label("rt_paint_upload_last")
              asm.stz(asm.abs(memory[RUNS_END]))
              asm.stz(asm.direct(s.height))
              emit_count_with_map(asm, memory, s.height, "rt_paint_upload_count", logged, sprites: sprites)
              asm.lda(asm.direct(s.height))
              asm.sta(asm.direct(s.chunk))
              asm.ldx(asm.abs(memory[IN_PLACE_START]))
              asm.label("rt_paint_upload_count_in_place")
              asm.cpx(MOST_RUNS * 4)
              asm.bcs("rt_paint_upload_counted")
              emit_add_run_bytes(asm, memory, s)
              unless logged
                # Past what a blank holds, the count has told all it is asked for: a first-person
                # view has a run for every row, and the window it is sent in is open meanwhile.
                asm.cmp(Blank::BLANK_BYTES + 1)
                asm.bcs("rt_paint_upload_counted")
              end
              asm.bra("rt_paint_upload_count_in_place")
              asm.label("rt_paint_upload_counted")
              # Nothing to copy, the camera alone moved: a line of the blank for its registers.
              asm.lda(asm.direct(s.chunk))
              asm.bne("rt_paint_upload_copies")
              asm.lda(asm.abs(memory[CAMERA] + CAMERA_CHANGED))
              asm.branch_long(:beq, "rt_paint_upload_done")
              asm.jsr(asm.abs("rt_blank_time"))
              asm.brl("rt_paint_upload_camera")
              asm.label("rt_paint_upload_copies")
              asm.cmp(Blank::BLANK_BYTES + 1)
              asm.bcs("rt_paint_upload_apart")
              asm.jsr(asm.abs("rt_blank_room"))
              asm.jsr(asm.abs("rt_paint_send_ready"))
              asm.ldx(asm.abs(memory[IN_PLACE_START]))
              asm.label("rt_paint_upload_in_place")
              asm.cpx(MOST_RUNS * 4)
              asm.bcs("rt_paint_upload_rest")
              asm.jsr(asm.abs("rt_paint_send_run"))
              asm.inx
              asm.inx
              asm.inx
              asm.inx
              asm.bra("rt_paint_upload_in_place")
              asm.label("rt_paint_upload_apart")
              asm.lda(MOST_RUNS * 4)
              asm.sta(asm.direct(s.last))
              asm.ldx(asm.abs(memory[IN_PLACE_START]))
              asm.jsr(asm.abs("rt_paint_send_runs"))
              asm.lda(asm.direct(s.height))
              asm.jsr(asm.abs("rt_blank_room"))
              asm.label("rt_paint_upload_rest")
              asm.lda(MOST_RUNS * 4)
              asm.sta(asm.abs(memory[IN_PLACE_START]))
              whole = [[CLEAR_CHANGED, CLEAR_TILE_COPY, CLEAR_TILE_AT, TILE_BYTES]]
              if Letterbox.follows_rows?(memory)
                emit_map_rows_upload(asm, memory, s)
              elsif !logged
                whole << [MAP_CHANGED, MAP_COPY, MAP, MAP_BYTES]
              end
              PaintLog.emit_map_runs_upload(asm, memory) if logged
              asm.jsr(asm.abs("rt_paint_layer_upload")) if TextLayer.kept?(memory)
              whole.each do |flag, from, to, bytes|
                skip = "rt_paint_upload_#{to}_sent"
                asm.lda(asm.abs(memory[flag]))
                asm.beq(skip)
                asm.stz(asm.abs(memory[flag]))
                asm.lda(to)
                asm.sta(asm.abs(h::VMADDL))
                asm.lda(bytes)
                asm.sta(asm.abs(h::DMA_BASE + h::DASL))
                asm.lda(memory[from] & 0xFFFF)
                asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
                asm.sep(0x20)
                asm.lda(memory[from] >> 16)
                emit_copy_to_video_ram(asm)
                asm.label(skip)
              end
              if sprites
                oam = memory[Picture::SHADOW_OAM]
                asm.stz(asm.abs(h::OAMADDL))
                Picture.emit_dma(asm, h::DMA_TO_ONE_PORT, h::OAMDATA, asm.imm(oam & 0xFFFF), oam >> 16, SPRITE_TABLE_BYTES)
              end
              asm.jsr(asm.abs("rt_tint_upload"))
              # The camera: the layer's scroll, each register written twice, its low byte and then
              # its high, and the window's columns.
              asm.label("rt_paint_upload_camera")
              asm.lda(asm.abs(memory[CAMERA] + CAMERA_CHANGED))
              asm.beq("rt_paint_upload_done")
              asm.stz(asm.abs(memory[CAMERA] + CAMERA_CHANGED))
              asm.lda(asm.abs(memory[CAMERA] + CAMERA_ACROSS))
              Picture.emit_scroll_register(asm, h::BG1HOFS)
              asm.lda(asm.abs(memory[CAMERA] + CAMERA_DOWN))
              Picture.emit_scroll_register(asm, h::BG1VOFS)
              asm.lda(asm.abs(memory[CAMERA] + CAMERA_WINDOW))
              asm.sep(0x20)
              asm.sta(asm.abs(h::WH0))
              asm.xba
              asm.sta(asm.abs(h::WH1))
              asm.rep(0x20)
              asm.label("rt_paint_upload_done")
              emit_screen_on_after_load(asm, memory) if logged
              asm.rts
            end

            # After a load with the screen off (LOAD_SCREEN_OFF): the screen on again in a blank, so
            # the frame it shows next is the whole picture and none shows it from part of the way
            # down — at once if the load ended inside one, else as the next starts. A game that
            # dims sets its brightness after this, in the same blank (Frame's rt_show_pass).
            def emit_screen_on_after_load(asm, memory)
              h = Console::SNESHardware
              asm.lda(asm.abs(memory[LOAD_SCREEN_OFF]))
              asm.beq("rt_paint_upload_loaded")
              asm.stz(asm.abs(memory[LOAD_SCREEN_OFF]))
              Blank.emit_line_now(asm)
              asm.cmp(Blank::FIRST_BLANK_LINE)
              asm.bcs("rt_paint_upload_in_blank")
              asm.jsr(asm.abs("rt_blank_next"))
              asm.label("rt_paint_upload_in_blank")
              asm.sep(0x20)
              asm.lda(h::FULL_BRIGHTNESS)
              asm.sta(asm.abs(h::INIDISP))
              asm.rep(0x20)
              asm.lda(1)
              asm.sta(asm.abs(memory[Frame::DISPLAY_ON]))
              asm.label("rt_paint_upload_loaded")
            end

            # In rt_paint_upload where the screen is off above and below the picture (Letterbox): the
            # map's rows of the band in force, if the map changed. The band is the last pass's rows
            # and this one's, so every row outside it showed the clear tile before and shows it
            # still, and video RAM holds that already.
            def emit_map_rows_upload(asm, memory, s)
              h = Console::SNESHardware
              asm.lda(asm.abs(memory[MAP_CHANGED]))
              asm.beq("rt_paint_upload_map_rows_sent")
              asm.stz(asm.abs(memory[MAP_CHANGED]))
              # The band's first row of tiles, and its rows: a row is 32 cells, 64 bytes.
              asm.lda(asm.abs(memory[Letterbox::FIRST]))
              asm.dec
              3.times { asm.lsr }
              asm.sta(asm.direct(s.temp))
              asm.lda(asm.abs(memory[Letterbox::LAST]))
              3.times { asm.lsr }
              asm.sec
              asm.sbc(asm.direct(s.temp))
              6.times { asm.asl }
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.lda(asm.direct(s.temp))
              5.times { asm.asl }
              asm.clc
              asm.adc(MAP)
              asm.sta(asm.abs(h::VMADDL))
              asm.lda(asm.direct(s.temp))
              6.times { asm.asl }
              asm.clc
              asm.adc(memory[MAP_COPY] & 0xFFFF)
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.sep(0x20)
              asm.lda(memory[MAP_COPY] >> 16)
              emit_copy_to_video_ram(asm)
              asm.label("rt_paint_upload_map_rows_sent")
            end

            # rt_paint_send_runs (JSR): the runs of RUNS from X up to +last+, as many at a time as
            # the blank has time for (Blank's rt_blank_left), each counted RUN_SETTING_UP more; when
            # not even the next fits, as many of its tiles as do, and the rest in the next blank.
            # One check of the blank for each handful of runs rather than for each run, which costs
            # as much as copying a tile. The handful then goes on that one check, so each run is
            # counted for the time it takes to pick it too (RUN_PICKING), which a handful of many
            # small runs makes lines of. After a handful the line is asked again, and the rest of
            # the blank filled.
            # (+tile+ is where the handful starts, +mark_count+ where it ends, +chunk+ the room,
            # +count+ the handful's bytes.)
            def emit_send_runs(asm, memory, s)
              asm.label("rt_paint_send_runs")
              asm.stx(asm.direct(s.tile))
              asm.cpx(asm.direct(s.last))
              asm.branch_long(:bcs, "rt_paint_send_runs_done")
              asm.jsr(asm.abs("rt_blank_left"))
              asm.sta(asm.direct(s.chunk))
              asm.stz(asm.direct(s.count))
              asm.label("rt_paint_send_runs_scan")
              asm.cpx(asm.direct(s.last))
              asm.bcs("rt_paint_send_runs_scanned")
              asm.lda(asm.long_x(memory[RUNS] + 2))
              6.times { asm.asl }
              asm.clc
              asm.adc(RUN_SETTING_UP + RUN_PICKING)
              asm.clc
              asm.adc(asm.direct(s.count))
              asm.cmp(asm.direct(s.chunk))
              asm.beq("rt_paint_send_runs_take")
              asm.bcs("rt_paint_send_runs_scanned")
              asm.label("rt_paint_send_runs_take")
              asm.sta(asm.direct(s.count))
              asm.inx
              asm.inx
              asm.inx
              asm.inx
              asm.bra("rt_paint_send_runs_scan")
              asm.label("rt_paint_send_runs_scanned")
              asm.stx(asm.direct(s.mark_count))
              asm.ldx(asm.direct(s.tile))
              asm.lda(asm.direct(s.count))
              asm.bne("rt_paint_send_runs_go")
              # Not even the next run fits: as many of its tiles as do go now, and the run starts
              # past them, so the blank is filled rather than left with room unused.
              asm.lda(asm.direct(s.chunk))
              asm.sec
              asm.sbc(RUN_SETTING_UP + RUN_PICKING)
              asm.bcc("rt_paint_send_runs_full")
              6.times { asm.lsr }
              asm.beq("rt_paint_send_runs_full")
              asm.sta(asm.direct(s.y)) # the tiles that fit
              asm.jsr(asm.abs("rt_paint_send_ready"))
              asm.lda(asm.long_x(memory[RUNS] + 2))
              asm.pha
              asm.lda(asm.direct(s.y))
              asm.sta(asm.long_x(memory[RUNS] + 2))
              asm.jsr(asm.abs("rt_paint_send_run"))
              asm.pla
              asm.sec
              asm.sbc(asm.direct(s.y))
              asm.sta(asm.long_x(memory[RUNS] + 2))
              asm.lda(asm.long_x(memory[RUNS]))
              asm.clc
              asm.adc(asm.direct(s.y))
              asm.sta(asm.long_x(memory[RUNS]))
              asm.label("rt_paint_send_runs_full")
              # With the screen off there is no blank to wait for: the next piece goes now.
              asm.lda(asm.abs(memory[Frame::DISPLAY_ON]))
              asm.beq("rt_paint_send_runs_next")
              asm.jsr(asm.abs("rt_blank_next"))
              asm.label("rt_paint_send_runs_next")
              asm.brl("rt_paint_send_runs")
              asm.label("rt_paint_send_runs_go")
              asm.jsr(asm.abs("rt_paint_send_ready"))
              asm.label("rt_paint_send_runs_one")
              asm.cpx(asm.direct(s.mark_count))
              asm.branch_long(:bcs, "rt_paint_send_runs")
              asm.jsr(asm.abs("rt_paint_send_run"))
              asm.inx
              asm.inx
              asm.inx
              asm.inx
              asm.bra("rt_paint_send_runs_one")
              asm.label("rt_paint_send_runs_done")
              asm.rts
            end

            # rt_paint_send_ready (JSR): the copying engine's channel 0 set to copy from the copy in
            # +bank+ to video RAM's two ports, what every run shares, so each run (rt_paint_send_run)
            # sets only its own place and length. Set again after anything else could copy, as
            # after a wait for the next blank.
            # rt_paint_send_run (JSR): the run at X of RUNS copied to video RAM, its tiles to their
            # own slots. Keeps X.
            def emit_send_run(asm, memory, bank)
              h = Console::SNESHardware
              asm.label("rt_paint_send_ready")
              asm.sep(0x20)
              asm.lda(bank)
              asm.sta(asm.abs(h::DMA_BASE + h::A1B))
              asm.lda(h::DMA_TO_TWO_PORTS)
              asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
              asm.lda(h::VMDATAL & 0xFF)
              asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
              asm.rep(0x20)
              asm.rts

              asm.label("rt_paint_send_run")
              asm.lda(asm.long_x(memory[RUNS] + 2))
              6.times { asm.asl }
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.lda(asm.long_x(memory[RUNS]))
              5.times { asm.asl } # the first tile's word in video RAM
              asm.sta(asm.abs(h::VMADDL))
              asm.asl # ...and its byte in the copy
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.sep(0x20)
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
              asm.rts
            end

            # What setting a run going costs the blank, counted as bytes copied: a little over half a
            # line (Blank::BYTES_A_LINE), for the hundred or so cycles of code that start its copy
            # (rt_paint_send_run sets only what differs from run to run, which keeps it inside that
            # even for many runs of a tile each).
            RUN_SETTING_UP = 96
            # What picking a run for a handful costs the blank (rt_paint_send_runs), counted the same
            # way: under a third of a line, for the sixty or so cycles of looking at it.
            RUN_PICKING = 48

            # The run at X of RUNS added to +chunk+, as its bytes and RUN_SETTING_UP; X on to the next.
            def emit_add_run_bytes(asm, memory, s)
              asm.lda(asm.long_x(memory[RUNS] + 2))
              6.times { asm.asl }
              asm.clc
              asm.adc(RUN_SETTING_UP)
              asm.clc
              asm.adc(asm.direct(s.chunk))
              asm.sta(asm.direct(s.chunk))
              asm.inx
              asm.inx
              asm.inx
              asm.inx
            end

            # The copying engine's channel 0 sending to video RAM's two ports, from the bank in A (8
            # bits wide), the address and count already set; A back to 16 bits.
            def emit_copy_to_video_ram(asm)
              h = Console::SNESHardware
              asm.sta(asm.abs(h::DMA_BASE + h::A1B))
              asm.lda(h::DMA_TO_TWO_PORTS)
              asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
              asm.lda(h::VMDATAL & 0xFF)
              asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
            end

            # The masks of a tile's row from a pixel to its right end (rt_paint_from_left, nine: from
            # pixel 0 to past pixel 7) and from its left end up to a pixel (rt_paint_up_to, nine); and
            # the bytes the copying engine fills work RAM with: a generation no tile is in, and either
            # byte of a cell showing the clear tile.
            def emit_tables(asm)
              asm.label("rt_paint_from_left")
              asm.data_words(*(0..8).map { |from| (0xFF >> from) * 0x0101 })
              asm.label("rt_paint_up_to")
              asm.data_words(*(0..8).map { |to| ((0xFF00 >> to) & 0xFF) * 0x0101 })
              asm.label("rt_paint_no_generation")
              asm.data_bytes(NO_GENERATION)
              asm.label("rt_paint_clear_cell")
              asm.data_bytes(CLEAR_CELL & 0xFF)
            end
          end
        end
      end
    end
  end
end
