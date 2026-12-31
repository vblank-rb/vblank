# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # A game's pictures, made into what a Super Nintendo draws from, while the program is built.
        #
        # The Super Nintendo draws everything from TILES: 8×8 pictures in which each pixel is a
        # number, here four bits — one of sixteen places in a list of colours (a palette). A tile
        # is kept as four BITPLANES: for each row, a byte holding bit 0 of each of its eight
        # pixels, then a byte holding bit 1, and after all eight rows the same again for bits 2 and
        # 3 — 32 bytes a tile. A background is a grid of cells (a map), each naming a tile and one of
        # eight palettes for it; a sprite is a tile placed anywhere, drawn from one of eight palettes
        # of its own. Place 0 of every palette is see-through, and where nothing is drawn the screen
        # shows colour 0 of the first palette, the BACKDROP, black as the interpreter's empty
        # screen is.
        #
        # So a picture the game declared is cut into 8×8 pieces, each piece's pixels written as
        # places in a palette of fifteen colours, and the palettes the game's pictures need gathered
        # into the console's colour memory (CGRAM): 128 colours for the backgrounds, then 128 for
        # the sprites. What cannot fit — more colours than the palettes hold, more tiles than video
        # memory has room for — is refused here with plain words.
        class Art
          # A palette's places, and how many hold a colour of the picture's own: place 0 is
          # see-through.
          PLACES = Console::SUPER_NINTENDO.list_colors
          OWN_COLORS = PLACES - 1
          PALETTES = 8

          # How many tiles there is room for in video memory (see Runtime::Picture for the layout):
          # 1024 for the backgrounds and 512 for the sprites.
          MOST_BACKGROUND_TILES = 1024
          MOST_SPRITE_TILES = 512

          # In a game with a status bar on the third layer the last 64 of the 1024 places hold
          # that layer's map instead (Runtime::Picture::THIRD_LAYER_MAP).
          THIRD_LAYER_TILE_PLACES = 960

          TILE_BYTES = 32

          # The third layer's tiles are four-colour: two bit planes, so each pixel is one of four
          # places (place 0 see-through) and a tile is 16 bytes, the first half of a sixteen-colour
          # tile's 32 (#tile_bytes). The console reads them from video memory address 0, as the
          # other two layers do, counting 16 bytes a tile where those count 32; so one place of the
          # backgrounds' list holds two of them, numbered twice its own number and one more.
          # Their number is ten bits of a cell, so those places are among the first 512.
          BAR_TILE_BYTES = 16
          BAR_TILE_SLOTS = 512

          # And their colours are eight lists of three (and see-through), in the first 32 colours
          # of the colour memory: list n is colours 4n+1 to 4n+3. Those are where the backgrounds'
          # lists 0 and 1 are, so each four of the bar's lists take one of the backgrounds' eight
          # away from them (#reserve_bar_palettes).
          BAR_PALETTES = 8
          BAR_OWN_COLORS = 3
          BAR_PALETTES_A_LIST = PLACES / (BAR_OWN_COLORS + 1)

          # A tile number and attributes as a cell of a map holds them: the tile in the low ten
          # bits, the palette in the next three.
          PALETTE_SHIFT = 10

          # A cell's priority bit: with it, a cell of BG1 or BG2 is drawn in front of a sprite of
          # priority 2, BG1's over BG2's (Mode 1's order, front first: sprites of priority 3, BG1
          # high, BG2 high, sprites of 2, BG1 low, BG2 low, sprites of 1).
          CELL_IN_FRONT = 0x2000

          # A sprite's picture, cut into pieces: each piece where it sits in the picture, its tile
          # and its palette. A +big+ piece is a whole square of 16×16, which the console draws from
          # four tiles as one row of its table of 128. +number+ is what the runtime knows it by.
          Piece = Data.define(:dx, :dy, :tile, :palette, :big) do
            def initialize(dx:, dy:, tile:, palette:, big: false) = super
          end
          SpritePicture = Data.define(:name, :number, :width, :height, :pieces)

          # The name a picture drawn from a room is kept under (#room_sprite_picture): the picture
          # +pose+, in the colours +swapped+ or nil for its own, in the room of the sprite +sprite+.
          RoomKey = Data.define(:pose, :swapped, :sprite)

          # Tiles side by side in video memory, from tile +first+: what one copy of a room's pose
          # moves.
          TileRun = Data.define(:first, :bytes)

          # The table of sprites has 128 ROWS, and a character is often bigger than one 8×8 tile, so
          # a screen of big sprites cut into 8×8 pieces runs out of rows the console's own games do
          # not. The console can be told a row is the larger of its two sprite sizes, 16×16 here.
          # It then draws four tiles from one row: the one the row names, the one beside it, and the
          # two under those. Under means sixteen on, since the console keeps its sprite tiles in
          # rows of sixteen, and within one page of 256: the row after the last of a page is that
          # page's first, not the next page's. So a square's four tiles have to be laid out in that
          # shape, which is why this class places tiles rather than only listing them.
          SQUARE = SpritePieces::BIG
          TILES_ACROSS = 16
          TILE_ROWS_IN_PAGE = 16

          # A square with one piece drawn saves no row and costs four tiles.
          SQUARE_LEAST_PIECES = SpritePieces::BIG_LEAST_SQUARES

          # A grid of map cells, as the console's video memory holds it: +columns+ and +rows+ of
          # 32 or 64, and the bytes, two a cell, laid out in screens of 32×32 cells — the left top
          # screen, then the right one, then the two below — as the console reads a map wider or
          # taller than one screen.
          Grid = Data.define(:number, :columns, :rows, :bytes) do
            # The size bits of a background's map register (BGnSC): one screen, two across, two
            # down or four.
            def size_bits = (columns == 64 ? 1 : 0) | (rows == 64 ? 2 : 0)
          end

          # Raised for art the console cannot hold.
          class TooMuch < LoweringError; end

          # The game's backgrounds need more sets of colours than one list of eight can hold, which
          # is not yet the end of it: built again, each scene brings its own in (+screen_colors+).
          class TooManyBackgroundColors < TooMuch; end

          # The same for the sprites' (+sprite_colors+).
          class TooManySpriteColors < TooMuch; end

          # A scene's sprites hold more lists of colours the game changes than its eight sets, some of
          # them lists that only other scenes draw with too, which is not yet the end of it: built
          # again, such a list keeps a set only in the scenes that draw with it (+sprite_colors+ of
          # :lists, #held_scene_sprite_palette).
          class TooManySceneSpriteLists < TooMuch; end

          # A screen's sprites shown all at once take more rows of the sprite table than it has, and
          # these pictures had squares with a blank side split into pieces of 8×8, a row more each:
          # built again, their squares stay joined (+joined_pictures+).
          class SpriteTableShort < LoweringError
            attr_reader :pictures

            def initialize(pictures)
              super("The sprites take more rows of the sprite table than it has.")
              @pictures = pictures
            end
          end

          # The same for the sprites' tiles (+scene_tiles+).
          class TooManySpriteTiles < TooMuch; end

          # Screens whose sprites do not fit video memory cut into squares of 16×16, in a game whose
          # screens each keep their own (+scenes+, every one the try found: #refuse_crowded_scenes!).
          # Those screens alone give up squares, and the others keep theirs: a title's words in
          # squares take half the rows of the sprite table they take cut small, and it has only 128.
          class ScreenSpritesFull < TooMuch
            attr_reader :scenes

            def initialize(message, scenes:)
              super(message)
              @scenes = scenes
            end
          end

          # The same for the backgrounds' tiles (+background_tiles+).
          class TooManyBackgroundTiles < TooMuch; end

          # A screen's backgrounds still need more sets of colours than eight with each scene bringing
          # its own in, and some of those sets hold a list the game changes, alone: built again, the
          # short lists one background changes share a set (+shared_held_lists+, #held_palette).
          class TooManyHeldBackgroundLists < TooMuch; end

          # A screen's backgrounds need more sets of colours than eight with every way of fitting
          # them tried. Nothing a try for the sprites changes can help, so such a try passes it on
          # (SNES#one_sprite_tile_set_attempt) rather than leaving a later one to fail on sprites.
          class BackgroundColorsFull < TooMuch; end

          # A background on the third layer, a status bar or one held above a row, whose art does not
          # fit four-colour tiles. Nothing a second build tries can help, so it is not one of TooMuch.
          class ThirdLayerArtTooColorful < LoweringError; end

          # A background held above a row on the third layer that could show see-through there
          # (Lowering::Picture#refuse_held_see_through!). Not one of TooMuch, for the same reason; kept
          # beside ThirdLayerArtTooColorful, the other art the third layer cannot show.
          class HeldArtSeeThrough < LoweringError; end

          attr_reader :background_tiles, :sprite_tiles, :grids, :sprite_pictures

          # The pictures a square with a blank side was split in, and those it stayed joined in
          # (+joined_pictures+), by name.
          attr_reader :split_pictures, :joined_blank_sides

          # The names of the game's pictures whose banks each take room in a set of their own, told
          # before any picture is made so that a refusal can name them (BankedPictureRefusal).
          attr_writer :banked_pictures

          # What a background tile's pixels come to, worked out once a build. A map names the same
          # tile in many cells, and a build is tried several times over (SNES#build), and each time
          # a cell is made its picture was read pixel by pixel again: which colours it draws, and the
          # 32 bytes of each 8×8 quarter. Those depend on the picture alone, and on where its
          # colours sit in the palette it is drawn from, so they are kept here by exactly that.
          #
          # Which palette a cell takes, and which tile number, are not kept: those are the Art's
          # choices, made against the palettes and tiles placed so far, and a cell made twice can
          # take an earlier palette the second time (one that has since gained its colours). So
          # every call still makes those choices as it always did, and only reading the pixels is
          # saved.
          #
          # It is one object for the whole build, handed to each try's Art, and shared as it is by
          # the copies a measurement makes (Lowering#bytes_of): what it holds is true of the
          # pictures whatever a try or a measurement places.
          class TileMemo
            def initialize
              @colors = {}
              @tiles = {}
              @joined = {}.compare_by_identity
            end

            # The colours the first +count+ pixels of +image+ draw, each once, in the order the
            # pixels first draw them.
            def colors_drawn(image, count)
              @colors[[image, count]] ||= (0...count).reject { |at| image.tile_see_through_at?(at) }
                                                     .map { |at| image.color_at(at) }.uniq.freeze
            end

            # The bytes the block makes of +image+'s first +count+ pixels, kept by +places+: where
            # each of its colours is in the palette it is drawn from (#places_of), or :held for a
            # picture drawn from a list place for place.
            def tiles(image, count, places) = @tiles[[image, count, places]] ||= Ractor.make_shareable(yield)

            # A big tile's quarters as one string, the key Art finds its tile number by.
            def joined(quarters) = @joined[quarters] ||= quarters.join.freeze

            # Where each of +colors+ is in +palette+.
            def self.places_of(colors, palette) = colors.map { |color| palette.index(color) }
          end

          # The backdrop of a game that names none: black, as the interpreter's empty screen is.
          BACKDROP = 0

          # +backdrop+ is the colour the game shows wherever nothing is drawn (`screen ... backdrop:`),
          # a 15-bit colour, or nil for black. +sprite_squares+ draws a sprite's squares of 16×16 as
          # one row each. A square keeps its four tiles together, so it shares them less often than
          # 8×8 pieces do, and a game that only just fits is built without (SNES#build).
          #
          # Each screen's colours (+screen_colors+). The console draws a background from eight sets
          # of colours at once, and nothing says they cannot change between two screens, so a game's
          # own screens load theirs as they load their maps: dozens across a game, and never more
          # than eight up. A game that does not fit the eight is built that way (SNES#build). What
          # every screen shows takes its sets first (#background_palettes). Then each scene starts
          # from a copy of them and adds its own, so it can hand out all that are left and even
          # add to one of theirs, and what it brings in as it takes over is whatever differs from
          # those (#scene_colors). The sprites' eight sets go the same way (+sprite_colors+), the
          # pictures only one scene's sprites show drawn from that scene's (#sprite_palettes), so a
          # list of one screen pushes out no list of another screen, which never share a frame. A
          # picture the sprites of several scenes show, but not every screen's, takes one set in each
          # of their copies, the same in all (#palette_alike_for). Built with +sprite_colors+ of
          # :lists, a list the game changes that the sprites of several scenes draw with, but not
          # every screen's, keeps its set in those scenes alone (#held_scene_sprite_palette).
          #
          # Each screen's sprite tiles (+scene_tiles+). Video memory holds 512 sprite tiles at once, and
          # nothing says they stay the same ones. Those of what every screen keeps go in at power-on
          # and stay. Each scene starts from a copy of that list and adds its own in the places left
          # (#with_sprite_tiles_of), and those come in as it takes over (#scene_sprite_tiles). The
          # backgrounds' 1024 tiles go the same way (+background_tiles+, #with_background_tiles_of).
          #
          # A status bar on the third layer (+third_layer+, #bar_cell) takes the last 64 tile places
          # for its map (Runtime::Picture::THIRD_LAYER_MAP), so the backgrounds keep 960.
          #
          # Short lists one background changes share a set (+shared_held_lists+, #held_background_palette).
          # A list the game changes has a set of colours to itself, and a set holds fifteen. A
          # background from the data pack of four-colour tiles is drawn from banks of three colours and
          # see-through, each a list, so walking its four banks up from black takes four sets where its
          # colours fill a fifth of one. On the console, the four-colour layer's banks sit one after
          # another in the first sixteen colours of colour memory, so in a game that does not fit
          # otherwise those lists go one after another in one set, each tile's places counted from
          # where its list starts there.
          #
          # Where a picture's squares of 16×16 go. Each picture puts them where it takes the fewest
          # rows of the sprite table (SpritePieces.big_squares). Pictures alike in part are then cut
          # alike less often, and share fewer tiles, so a game whose tiles do not fit that way puts
          # every square on the grid of 16 from the picture's corner (+squares_on_grid+).
          #
          # A picture whose lit rows leave blank rows of pieces above or below has its two sides cut
          # at rows of their own, so those rows hold half the strips (SpritePieces.staggered_cut,
          # +staggered_columns+). Such pieces share fewer tiles with other pictures, so a game whose
          # tiles do not fit with one cut so is built with every picture on the grid's cut.
          #
          # A square with a blank side (+joined_pictures+). A square whose left or right half draws
          # nothing is split into its pieces of 8×8 (SpritePieces.squares_drawn_on_both_sides),
          # which takes a strip off each of its lines and costs a row of the sprite table. A picture
          # named in +joined_pictures+, or every picture for :all, keeps it: a game whose screens can
          # fill the table is built so (SNES#build).
          #
          # A crowded screen's sprites (+lean_square_scenes+, +small_sprite_scenes+). The console takes
          # squares of 16×16 and pieces of 8×8 on one screen, a size bit on each row of its sprite
          # table, so a screen whose pictures do not all fit as squares need not give up every square.
          # It is built again with +lean_square_scenes+ naming it, and the number of spare tiles it may
          # spend. A square takes four tiles side by side, where its quarters as pieces of 8×8 take
          # only the new ones that draw something: a blank quarter, two quarters alike, or a quarter
          # some tile already holds is a tile the square wastes (#square_waste). A square that wastes
          # none is always made, so with no spare tiles the screen takes the tiles it would cut small,
          # and fits wherever that does. A square that wastes some is made while the spare tiles last,
          # the pictures made first first (SNES#build gives them what the first build left free). The
          # rest are drawn in pieces of 8×8. A screen that does not fit even with none spent is cut
          # small alone (+small_sprite_scenes+). What each crowded screen gave up is in #lost_squares,
          # for the build to say.
          #
          # Sprites over a painted screen (+painted_screen_room+). The painted screen takes video
          # memory up to $7800 and two of its tiles past it (Runtime::Paint, "sprites over the
          # picture"), so the sprites' tiles are the places left among the last 128: every other place
          # is taken from the start, and the tiles copied at power-on start at the first of those
          # (#sprite_tile_data). Each screen bringing its own tiles or colours in is not made there,
          # so a game that does not fit is refused in plain words, naming the room.
          def initialize(backdrop: nil, sprite_squares: true, screen_colors: false, sprite_colors: false, scene_tiles: false,
                         background_tiles: false, lean_square_scenes: {}, small_sprite_scenes: [], third_layer: false,
                         shared_held_lists: false, tile_memo: TileMemo.new, painted_screen_room: false,
                         squares_on_grid: false, staggered_columns: true, joined_pictures: [])
            @tile_memo = tile_memo
            @banked_pictures = []
            @shared_held_lists = shared_held_lists
            @held_offsets = {} # whose list => where in its palette it starts, where not at the first place
            @held_owners = {} # [a scene or nil, a palette] => the background whose held lists may share it
            @held_lengths = {} # a background whose held lists may share => each such list's colours, how many
            @most_background_tiles = third_layer ? THIRD_LAYER_TILE_PLACES : MOST_BACKGROUND_TILES
            @bar_palettes = []
            @scene_bar_palettes = nil # a scene -> its third layer's lists, in a game keeping them by scene
            @bar_tile_numbers = { blank_bar_tile => 0 }
            @bar_open_slots = {}.compare_by_identity
            @sprite_squares = sprite_squares
            @squares_on_grid = squares_on_grid
            @staggered_columns = staggered_columns
            @squares_off_grid = false # a picture made so far put a square somewhere the grid has none
            @columns_staggered = false # a picture made so far had its two sides cut apart
            @joined_pictures = joined_pictures
            @split_pictures = {}      # picture name => true, for one with a square split at a blank side
            @joined_blank_sides = {}  # picture name => true, for one whose such square stayed joined
            @sprite_tiles_ran_out = false
            @spare_sprite_tiles = lean_square_scenes.dup # scene => the tiles its squares may still waste
            @small_sprite_scenes = small_sprite_scenes
            @crowded_scenes = {} # a scene whose sprites did not fit => the words of the refusal (#sprite_picture)
            @lost_squares = Hash.new { |scenes, scene| scenes[scene] = {} }
            @rows_added = 0 # rows the picture being made takes past its squares (#count_rows_added)
            @scene_of_sprite_tiles = nil
            @screen_colors = screen_colors
            @sprite_colors = sprite_colors
            @scene_tiles = scene_tiles
            @scene_background_tiles = background_tiles
            @scene_sprite_stores = {}
            @scene_background_stores = {}
            @scene_palettes = {}
            @scene_sprite_palettes = {}
            @scene_sprite_held = {}
            @sprite_square_numbers = {}
            @square_tile_numbers = {}
            @backdrop = (backdrop || BACKDROP) & 0x7FFF
            @background_tiles = [blank_tile] # tile 0: nothing drawn, for an empty cell
            @background_tile_numbers = { blank_tile => 0 }
            @background_palettes = [[]] # each a list of up to fifteen colours
            @sprite_tiles = []
            @sprite_tile_numbers = {}
            @painted_screen_room = painted_screen_room
            take_painted_screen_tiles if painted_screen_room
            @sprite_palettes = [] # each a list of up to fifteen colours, or nil for one not used yet
            @sprite_palettes_for = { false => (0...PALETTES), true => (0...PALETTES) }
            @unmixed_scenes = []
            @held_palettes = {} # whose list => its palette (#held_palette)
            @worn_list_palettes = {} # a list the game changes => its copies' sets (#worn_list_palettes)
            @list_places_kept = false # whether a set is laid out as a list's places (#joined_colors)
            @held = { backgrounds: [], sprites: [] }
            @scene_held = {} # a scene -> the same, for its own copy of the background palettes
            @sprite_pictures = {}
            @grids = []
            @room_tiles = {}  # RoomKey => each of its pieces' tiles
            @room_copies = {} # RoomKey => [tile, its bytes], in the room's places
            @full_sprite_scenes = Set.new # the scenes, nil for every screen's, whose sprite tiles ran out
          end

          # --- backgrounds ---

          # A cell with nothing in it names tile 0, and on a layer of 16×16 tiles the console draws that
          # as tile 0 and the three that make up a big tile with it. In a game of 8×8 tiles too, one
          # could land there and show in every empty cell, so those three stay blank.
          def reserve_blank_big_tile
            BIG_TILE_PLACES.drop(1).each { |place| @background_tiles[place] = blank_tile }
          end

          # The cell +image+ (an Assets::Image of 8×8) makes in a map: its tile number and its
          # palette, as two numbers.
          # +held+ is the palette of a list the game changes (#held_background_palette), whose
          # tiles are drawn from it place for place. +scene+ is the scene whose own background this
          # is, in a game of +screen_colors+, and nil for what every screen shows; +tile_scene+ the
          # same for its tiles, in a game of +background_tiles+. +held_offset+ is where the held list
          # starts in its palette (#held_offset_of).
          def background_cell(image, held: nil, held_offset: 0, scene: nil, tile_scene: nil)
            palettes = background_palettes(scene)
            colors = @tile_memo.colors_drawn(image, 64)
            palette = held || palette_for(palettes, colors, backgrounds_in_message(scene))
            bytes = @tile_memo.tiles(image, 64, held ? [:held, held_offset] : TileMemo.places_of(colors, palettes[palette])) do
              TileBytes.of(Array.new(64) do |at|
                if image.tile_see_through_at?(at) then 0
                elsif held then place_in_list(image, at) + held_offset
                else palettes[palette].index(image.color_at(at)) + 1
                end
              end)
            end
            number = with_background_tiles_of(tile_scene) do
              @background_tile_numbers[bytes] ||= begin
                at = @background_tiles.index(nil) || @background_tiles.length
                refuse_too_many!(at, @most_background_tiles, "backgrounds", background_tiles_error)
                @background_tiles[at] = bytes
                at
              end
            end
            [number, palette]
          end

          # The cell a 16×16 tile makes, on a background the console draws from tiles of that size. The
          # console still keeps 8×8 tiles, and draws a big one as four: the one a cell names, the one
          # after it, and the two sixteen on (the row below, in video memory's rows of sixteen tiles).
          # So the four quarters of +image+ (an Assets::Image of 16×16) go in four places that
          # pattern takes, the first of them at an even place in an even row, and the whole tile is
          # drawn from one palette. Its tile number (the top left quarter's) and the palette.
          def background_big_cell(image, held: nil, held_offset: 0, scene: nil, tile_scene: nil)
            palettes = background_palettes(scene)
            colors = @tile_memo.colors_drawn(image, 256)
            palette = held || palette_for(palettes, colors, backgrounds_in_message(scene))
            quarters = @tile_memo.tiles(image, 256, held ? [:held, held_offset] : TileMemo.places_of(colors, palettes[palette])) do
              (0...4).map do |quarter|
                TileBytes.of(Array.new(64) do |at|
                  pixel = ((((quarter / 2) * 8) + (at / 8)) * 16) + ((quarter % 2) * 8) + (at % 8)
                  if image.tile_see_through_at?(pixel) then 0
                  elsif held then place_in_list(image, pixel) + held_offset
                  else palettes[palette].index(image.color_at(pixel)) + 1
                  end
                end)
              end
            end
            number = with_background_tiles_of(tile_scene) do
              @background_tile_numbers[@tile_memo.joined(quarters)] ||= begin
                at = free_big_place
                refuse_too_many!(at + BIG_TILE_PLACES.last, @most_background_tiles, "backgrounds", background_tiles_error)
                BIG_TILE_PLACES.zip(quarters) { |offset, bytes| @background_tiles[at + offset] = bytes }
                at
              end
            end
            [number, palette]
          end

          # The background a third-layer cell is made for, as a refusal names it: its name, and whether
          # it is held above a row (+held_above+) or a status bar.
          ThirdLayerOwner = Data.define(:name, :held_above) do
            def kind = held_above ? "background" : "status bar"

            def layer_words
              return "a background held above a row beside two other backgrounds" if held_above

              "a status bar beside two backgrounds or beside a sprite behind a background"
            end
          end

          # A colour of the third layer that a walk changes (`draw_with`): kept by the list and place
          # it was drawn at, not by its colour, since two places of one colour can walk apart. Its
          # +color+ is the one it was drawn in.
          BarPlace = Data.define(:list, :place, :color)

          # The cell +image+ (8×8) makes on the third layer, for +owner+ (a ThirdLayerOwner): its
          # four-colour tile's number and its list, of the layer's eight. A tile of more than three
          # colours, or more colours than the eight lists hold, is refused naming the background and
          # the tile (+tile+). On a background drawn with other colours (+walks+) each colour is a
          # BarPlace, so the lists hold one colour for each place of a list a tile is drawn at.
          def bar_cell(image, owner:, tile:, walks: false, scene: nil)
            drawn = (0...64).reject { |at| image.tile_see_through_at?(at) }
            colors = drawn.map { |at| bar_color_key(image, at, walks) }.uniq
            if colors.length > BAR_OWN_COLORS
              raise ThirdLayerArtTooColorful, "The #{owner.kind} :#{owner.name} shows the tile :#{tile} in #{colors.length} colours. " \
                                              "On a Super Nintendo, #{owner.layer_words} uses tiles of four colours. " \
                                              "A tile shows #{BAR_OWN_COLORS} colours and see-through. To fix this, " \
                                              "draw the tile :#{tile} in #{BAR_OWN_COLORS} colours or fewer."
            end

            lists = bar_lists(scene)
            palette = bar_palette_for(lists, colors, owner)
            places = Array.new(64) do |at|
              image.tile_see_through_at?(at) ? 0 : lists[palette].index(bar_color_key(image, at, walks)) + 1
            end
            [bar_tile_number(TileBytes.of(places).byteslice(0, BAR_TILE_BYTES)), palette]
          end

          # The third layer's colours as a walk writes them (Runtime::Tint's rt_colors_hold): for each of
          # the backgrounds' lists the layer's are in, where it starts in the colour memory and its
          # fifteen colours. +swaps+ (Nodes::Background#list_swaps) gives each list a tile is drawn
          # from the list it is drawn with, and nil leaves every colour as drawn. A BarPlace takes the
          # colour at its place in the list its own list is drawn with, as the interpreter's swap by
          # place does (Assets::Recolor); a colour kept by its colour stays. +scene+ is the scene whose
          # third layer it is, in a game keeping its lists by scene (#keep_bar_lists_by_scene!).
          def bar_held_set(swaps, scene = nil)
            lists = bar_lists(scene)
            Array.new(bar_background_palettes(scene)) do |palette|
              colors = (1...PLACES).map do |at|
                list = lists[(palette * BAR_PALETTES_A_LIST) + (at / (BAR_OWN_COLORS + 1))]
                index = at % (BAR_OWN_COLORS + 1)
                index.zero? || list.nil? || list[index - 1].nil? ? 0 : bar_color_shown(list[index - 1], swaps)
              end
              [background_palette_at(palette), colors]
            end
          end

          # Keeps the third layer's lists for each of +scenes+ apart, before any of its cells is made: in
          # a game of screen colours whose third layer shows only the backgrounds of some scenes, each
          # its own. The colour memory those lists are in is the third layer's only while a screen with
          # it is up, so each screen holds its own layer's lists alone, and a screen that does not show
          # the layer has those sets for its other backgrounds (#free_bar_palettes). That screen brings
          # its layer's colours back in as it takes over (#scene_colors).
          def keep_bar_lists_by_scene!(scenes)
            @scene_bar_palettes = scenes.to_h { |scene| [scene, []] } if @screen_colors
          end

          # The third layer's lists +scene+ shows, or the game's where they are not kept by scene.
          def bar_lists(scene)
            return @bar_palettes unless @scene_bar_palettes

            @scene_bar_palettes.fetch(scene) { raise LoweringError, "the scene #{scene.inspect} shows no third layer" }
          end

          # The backgrounds' lists the bar's colours are in, kept from the other backgrounds: one for
          # each four lists of the bar's, the most any screen needs. Called once the bar's cells are
          # made and before any other background's, so those are the first lists and nothing else is
          # in them yet.
          def reserve_bar_palettes
            bar_background_palettes.times do |palette|
              @background_palettes[palette] = Array.new(OWN_COLORS, BAR_LIST_HOLDER)
              @held[:backgrounds] << palette
            end
          end

          # +scene+'s copy of the sets of colours with the lists its own third layer does not take handed
          # back to it, in a game keeping those by scene (#keep_bar_lists_by_scene!). An area of a
          # background every screen shows keeps them all: it is on screen beside every scene's layer.
          def free_bar_palettes(scene, palettes)
            return if @scene_bar_palettes.nil? || scene.is_a?(AreaKey)

            kept = @scene_bar_palettes.key?(scene) ? bar_background_palettes(scene) : 0
            (kept...bar_background_palettes).each do |palette|
              palettes[palette] = nil
              @scene_held[scene].delete(palette)
            end
          end

          # What a background list given to the bar holds until the colour memory is written: no
          # colour a picture can have, so no picture's colours are found in it.
          BAR_LIST_HOLDER = -1

          # A list the game changes as it runs has a palette to itself, its colours in the order of its
          # places: changing it is writing another list over that palette, so every pixel has to
          # be the place it was drawn at, and nothing else's colours can share it. +key+ names whose
          # it is, a background's name and a list or a sprites' list. Its colours are the first ones
          # it holds; the rest go in as the game runs (Runtime::Tint's rt_colors_hold).
          #
          # +owner+ names the background the list is drawn on, where its tiles are made here and so
          # can count their places from anywhere in a set: in a game of +shared_held_lists+ the list
          # then goes after another of that owner's in a set with room for it (#held_offset_of).
          def held_background_palette(key, colors, scene: nil, owner: nil)
            # Must come first: the first ask for a scene's palettes takes its copy of every screen's.
            palettes = background_palettes(scene)
            return @held_palettes[key] if @held_palettes.key?(key)

            if @shared_held_lists && owner
              shared = share_held_palette!(palettes, scene, key, colors, owner)
              return shared if shared
            end

            held_palette([palettes], key, colors, backgrounds_in_message(scene), 0...PALETTES).tap do |palette|
              @held_owners[[scene, palette]] = owner
              (@held_lengths[owner] ||= []) << colors.length if owner
            end
          end

          # Where the list kept under +key+ starts in its palette: 0, its first place, unless it
          # shares the palette with lists before it.
          def held_offset_of(key) = @held_offsets.fetch(key, 0)

          # Puts +colors+, the list kept under +key+, after +owner+'s lists in a palette of +palettes+
          # (+scene+'s) with room for them, and hands back that palette; nil, changing nothing, where
          # none has room.
          def share_held_palette!(palettes, scene, key, colors, owner)
            palette = (0...PALETTES).find do |at|
              @held_owners[[scene, at]] == owner && palettes[at].length + colors.length <= OWN_COLORS
            end
            return nil unless palette

            @held_offsets[key] = palettes[palette].length
            palettes[palette] += colors
            @held_palettes[key] = palette
            palette
          end

          # Whether some background holds two lists of its own short enough to share a palette, which
          # a build of +shared_held_lists+ would put in one.
          def held_lists_can_share?
            @held_lengths.each_value.any? { |lengths| lengths.length > 1 && lengths.min(2).sum <= OWN_COLORS }
          end

          # The sets of colours +scene+'s own backgrounds are drawn from: in a game of +screen_colors+
          # a copy of what every screen shows, taken the first time it is asked for, by when those
          # are all made (Lowering::Picture#make_shared_background_colors). Otherwise the game's.
          # An AreaKey's copy is taken from its scene's, or from what every screen shows.
          def background_palettes(scene)
            return @background_palettes unless scene

            base = scene.is_a?(AreaKey) ? background_palettes(scene.colors_base) : @background_palettes
            @scene_held[scene] ||= (scene.is_a?(AreaKey) ? held_in(base) : @held[:backgrounds]).dup
            @scene_palettes[scene] ||= base.map { |list| list&.dup }.tap do |copy|
              free_bar_palettes(scene, copy) if base.equal?(@background_palettes)
            end
          end

          # One area of a background that walks between areas (`background ..., tiles: { shrine: ..., clearing: ... }`):
          # video memory holds one area's tiles at a time, so each area keeps a copy of the tiles and the
          # sets of colours of its screen, its own added (#with_background_tiles_of, #background_palettes),
          # and walking into it brings in what differs from what every screen keeps (Lowering::Picture's
          # area copies). +scene+ is the scene the walking background belongs to (nil for one every
          # screen shows) and +area+ the area's name; +tiles_base+ and +colors_base+ are the scene whose
          # copy the area's is taken from, in a game keeping those by scene, and nil otherwise.
          AreaKey = Data.define(:scene, :area, :tiles_base, :colors_base)

          # What +scene+ brings in as it takes over, as [where in the colour memory, its colours] for
          # each set: those that are not as every screen left them. Never none, since the routine
          # that copies them counts down from how many (Runtime::Tint's rt_colors_hold).
          #
          # A screen that shows the third layer, in a game where only some do, brings the layer's
          # colours in too (#reserve_bar_palettes): another screen may have used those lists.
          def scene_colors(scene)
            palettes = background_palettes(scene)
            changed = palettes.each_index.select { |palette| palettes[palette] && palettes[palette] != @background_palettes[palette] }
            sprites = scene_sprite_colors(scene)
            bar = @scene_bar_palettes&.key?(scene) ? bar_held_set(nil, scene) : []
            changed = [(0...PALETTES).find { |palette| !@scene_held[scene].include?(palette) } || 0] if changed.empty? && sprites.empty? && bar.empty?
            bar + changed.map { |palette| [background_palette_at(palette), palettes[palette] || []] } + sprites
          end

          # The sets of colours +scene+'s own sprites are drawn from: in a game of +sprite_colors+ a
          # copy of what every screen keeps, taken the first time it is asked for, by when those are
          # all made (Lowering::Picture#reserve_shared_sprite_colors). Otherwise the game's.
          def sprite_palettes(scene)
            return @sprite_palettes unless scene

            @scene_sprite_held[scene] ||= @held[:sprites].dup
            @scene_sprite_palettes[scene] ||= @sprite_palettes.map { |list| list&.dup }
          end

          def held_sprite_palette(key, colors, mixed: false, scene: nil)
            allocate_sprite_palette(mixed, [scene]) { |within| held_palette([sprite_palettes(scene)], key, colors, "sprites", within) }
          end

          # A list the game changes that the sprites of +scenes+ alone draw with keeps a set in those
          # scenes' copies (#sprite_palettes) and no other's, so every other scene has that set for its
          # own pictures. The console's colour memory is written freely during the blank (fullsnes,
          # "CGRAM"), so a screen's sets can be loaded as the screen loads. The set has one number in
          # all of them, since a sprite drawn with the list names it: the first that none of their
          # copies holds yet. The lowering writes the list's colours only while one of +scenes+ is
          # up, and again as one of them takes over.
          #
          # Must be called once every set every screen keeps is placed, and before any scene's own,
          # which then go around it: the copies are taken the first time they are asked for.
          def held_scene_sprite_palette(key, colors, scenes, mixed: false)
            allocate_sprite_palette(mixed, scenes) do |within|
              held_palette(scenes.map { |scene| sprite_palettes(scene) }, key, colors, "sprites", within)
            end
          end

          # The set a sprite's own picture drawn with other lists takes, in a game of +shared_pose_tiles+,
          # where it keeps the places of its list: +colors+, the list past place 0, from the set's first
          # place, so each tile names a place of the list as it is drawn (#sprite_picture's +held+),
          # and a copy in another list is the same tiles drawn from a set of that list's colours in
          # its places. The console's sprite names its set and draws its tile's places in it (fullsnes,
          # "OAM"), and its own games draw players of one set of tiles in a set each that way. Unlike
          # a list the game changes, the set is not the picture's alone: other pictures find their
          # colours in it and add theirs after it (#joined_colors). The same in each of +scenes+'
          # copies (#sprite_palette_copies), the first set whose first places are +colors+ or that
          # none of them uses yet.
          def list_places_palette(colors, scenes, mixed: false)
            copies = sprite_palette_copies(scenes)
            allocate_sprite_palette(mixed, scenes || [nil]) do |within|
              unheld = within.reject { |p| copies.any? { |palettes| held_in(palettes).include?(p) } }
              found = unheld.find { |p| copies.all? { |palettes| palettes[p]&.take(colors.length) == colors } }
              next found if found

              free = unheld.find { |p| copies.all? { |palettes| palettes[p].nil? } }
              raise too_much_error_for(copies.first), picture_colors_message("sprites") unless free

              @list_places_kept = true
              copies.each { |palettes| palettes[free] = colors.dup }
              free
            end
          end

          # The colours and tiles of +image+, a picture of what every screen keeps, placed before any
          # scene takes its copies, whichever order pictures are made in. Making the picture itself
          # later finds both where they were put. A picture only +scenes+ show has its colours placed
          # in their copies alone (#sprite_palette_copies), before any picture of one scene, so a set
          # alike in all of them is still free; its tiles are every screen's.
          def reserve_shared_sprite_picture(image, mixed: false, held: nil, scenes: nil, worn: nil)
            sprite_picture(:reserved, image, mixed: mixed, held: held, scenes: scenes, worn: worn)
            @sprite_pictures.delete(:reserved)
          end

          # A sprite's picture drawn with another list, kept as the picture's own tiles in a set of
          # its own. Each row of the console's sprite table names one of the eight sets its tile is
          # drawn from (fullsnes, "OAM", the palette bits of a sprite's attributes), so a set holding
          # the copy's colours where the picture's own set holds the picture's draws the copy from
          # the very same tiles, and four players of one set of poses take its tiles once, as the
          # console's own games keep them.
          #
          # +colors+ has, for each set of colours the list can hold, the colour the copy shows for
          # each colour the picture draws: one for a list the game never changes, and one for each
          # list a list the game changes can be told to hold, its own first (Runtime::Tint's
          # rt_colors_hold). +list+ names such a list, whose changes write every set of it
          # (#worn_list_palettes), and is nil for one that never changes. +scenes+ are the scenes the
          # set is kept in, as #sprite_picture's.
          Worn = Data.define(:colors, :scenes, :list)

          # The Worn for +image+ drawn with each of +recolors+ (Assets::Recolor, one for each set of
          # colours the list can hold), kept in +scenes+, or nil where a list gives two places of one
          # colour of the picture two colours: a tile names a place in its set, and those two pixels
          # name the same one, so the copy needs tiles of its own.
          #
          # A colour of the picture's list that this picture does not draw takes the colour at its
          # place in the list worn, so every pose of a set drawn with one list comes to the same set.
          def worn_for(image, recolors, scenes, list: nil)
            colors = recolors.map do |recolor|
              shown = worn_color_pairs(image, recolor).group_by(&:first).transform_values { |pairs| pairs.map(&:last).uniq }
              return nil unless shown.each_value.all?(&:one?)

              list_swaps(image, recolor).merge(shown.transform_values(&:first))
            end
            Worn.new(colors: colors, scenes: scenes, list: list)
          end

          # The sets that show copies drawn with the list the game changes named +list+ (Worn), each
          # by its number, with its colours for each set the list can hold: what a change of the list
          # writes, beside the list's own set where it has one (#held_palette_of).
          def worn_list_palettes(list) = @worn_list_palettes.fetch(list, {})

          # What +scene+ brings into video memory as it takes over, as [the first tile, its tiles'
          # bytes], or nil for a scene with none of its own.
          def scene_sprite_tiles(scene) = tiles_past_shared(@scene_sprite_stores.dig(scene, 0), @sprite_tiles)

          # The same for its background tiles.
          def scene_background_tiles(scene) = tiles_past_shared(@scene_background_stores.dig(scene, 0), @background_tiles)

          # [the first tile of area +key+'s that is not as every screen keeps it, every tile's bytes from
          # there]: what walking into the area brings in, its scene's own tiles with its own. Never nil: an
          # area that adds nothing brings in one tile, so the copy is always the same routine.
          def area_background_tiles(key)
            own = @scene_background_stores.dig(key, 0) || @background_tiles
            tiles_past_shared(own, @background_tiles) || [0, own.first]
          end

          # How many tile places the backgrounds' tiles of any screen reach, and the sprites'.
          def background_places_taken = places_reached(@background_tiles, @scene_background_stores)
          def sprite_places_taken = places_reached(@sprite_tiles, @scene_sprite_stores)

          private def places_reached(shared, scenes) = [shared, *scenes.each_value.map(&:first)].map(&:length).max

          # The palette kept under +key+, or nil for a list nothing is drawn with.
          def held_palette_of(key) = @held_palettes[key]

          # Where a palette starts in the 512 bytes of the colour memory: the backgrounds' from
          # colour 1 of each, the sprites' after them.
          def background_palette_at(palette) = ((palette * PLACES) + 1) * 2
          def sprite_palette_at(palette) = ((128 + (palette * PLACES)) + 1) * 2

          # The set of +within+ that the list kept under +key+ takes, the same one in each of +copies+
          # (each a game's or a scene's sets of colours), the first none of them holds yet.
          def held_palette(copies, key, colors, what, within)
            @held_palettes.fetch(key) do
              free = within.find { |p| copies.all? { |palettes| held_palette_free?(palettes, p) } }
              raise too_much_error_for(copies.first), held_lists_message(what) unless free

              copies.each do |palettes|
                palettes[free] = colors.dup
                held_in(palettes) << free
              end
              @held_palettes[key] = free
            end
          end

          # Whether set +palette+ of +palettes+ holds nothing yet, and so can take a list the game changes.
          def held_palette_free?(palettes, palette)
            palettes[palette].nil? || (palettes[palette].empty? && !held_in(palettes).include?(palette))
          end

          def held_lists_message(what)
            "The #{what} hold more lists of colours the game changes than a Super Nintendo can show. " \
              "It holds #{PALETTES} sets of #{OWN_COLORS} colours. To fix this, change fewer lists."
          end

          # Which place of its list pixel +at+ of +image+ was drawn at.
          # Place 0 is see-through and holds no colour to find, whatever is written there.
          def place_in_list(image, at)
            image.place_at(at) || (1...image.colors.length).find { |place| image.colors[place] == image.color_at(at) }
          end

          # Where a big tile's quarters go, from the place its cell names.
          BIG_TILE_PLACES = [0, 1, 16, 17].freeze

          # The first place a big tile fits: even, in an even row of sixteen, with all four places free.
          def free_big_place
            at = 0
            at += 2 until (at % 32) < 16 && BIG_TILE_PLACES.all? { |offset| @background_tiles[at + offset].nil? }
            at
          end

          # The word of a map showing +cell+, [tile, palette] or [tile, palette, true] for one in
          # front of the sprites, or nought for none.
          def self.cell_word(cell)
            cell ? cell[0] | (cell[1] << PALETTE_SHIFT) | (cell[2] ? CELL_IN_FRONT : 0) : 0
          end

          # The map +cells+ ([tile, palette] or nil, by row and column) made into the console's grid
          # of +columns+ × +rows+ cells, and its number. A cell given as [tile, palette, true] has
          # the priority bit (CELL_IN_FRONT).
          def grid(cells, columns, rows)
            bytes = +"".b
            (rows / 32).times do |screen_row|
              (columns / 32).times do |screen_column|
                32.times do |row|
                  32.times do |column|
                    cell = cells.dig((screen_row * 32) + row, (screen_column * 32) + column)
                    bytes << [Art.cell_word(cell)].pack("v")
                  end
                end
              end
            end
            @grids << Grid.new(number: @grids.length, columns: columns, rows: rows, bytes: bytes)
            @grids.last
          end

          # --- sprites ---

          # The palettes a see-through sprite is drawn from: the console's colour math reaches a
          # sprite drawn from the last four alone, so in a game with see-through sprites those are
          # theirs and the first four the others' (#split_sprite_palettes!).
          MIXED_SPRITE_PALETTES = (4...PALETTES)

          # Keeps the last four sprite palettes for see-through sprites, before any sprite is made.
          #
          # A see-through layer that only some scenes show leaves the colour math off while any other
          # scene is up (Lowering::Picture#emit_see_through_for_scene), and then the last four sets
          # blend nothing. +unmixed_scenes+ names those scenes: in a game where each scene brings its
          # own sprite colours in (+sprite_colors+), a picture of one of them that fills the first
          # four goes on into the last four, as a console game's stage does with all eight.
          def split_sprite_palettes!(unmixed_scenes: [])
            @sprite_palettes_for = { false => (0...MIXED_SPRITE_PALETTES.begin), true => MIXED_SPRITE_PALETTES }
            @unmixed_scenes = unmixed_scenes
          end

          # The sprite picture +name+ (an Assets::Image), cut into pieces. A picture whose width or
          # height is not a multiple of 8 has its last pieces' extra pixels left undrawn.
          # +mixed+ draws it from a see-through sprite's palettes (#split_sprite_palettes!).
          # +held+ is the palette of a list the game changes (#held_sprite_palette), whose pictures
          # are drawn from it place for place. +scenes+ are the scenes whose sprites alone show it, in a
          # game of +sprite_colors+, and nil for what every screen keeps (#sprite_palette_copies);
          # +tile_scene+ the one scene that shows it, for its tiles, in a game of +scene_tiles+.
          # +number+ is its place in the table of pictures, where
          # it is not made in that order.
          #
          # A screen whose sprites do not fit (ScreenSpritesFull) fails the try, but it is one screen of
          # many, and each screen keeps its own tiles, so the others can be crowded too and the next
          # try would only find the next. So the screen is noted, its pictures from then on stand in
          # with no pieces, and the try goes on to find every screen that does not fit before it
          # stops (#refuse_crowded_scenes!).
          #
          # +worn+ (a Worn) makes +image+, a sprite's own picture, into its copy in another list: the
          # picture's own tiles, made as ever, each piece naming the set that shows the copy's colours
          # in the places of the picture's own (#worn_picture).
          def sprite_picture(name, image, mixed: false, held: nil, scenes: nil, tile_scene: nil, worn: nil, number: @sprite_pictures.length)
            @sprite_pictures[name] ||= begin
              raise ScreenSpritesFull.new(@crowded_scenes[tile_scene], scenes: [tile_scene]) if @crowded_scenes.key?(tile_scene)

              picture = with_sprite_tiles_of(tile_scene) do
                recording_lost_squares(name) { make_sprite_picture(name, image, mixed, held, scenes, number) }
              end
              worn ? worn_picture(picture, worn, mixed, scenes) : picture
            rescue ScreenSpritesFull => e
              @crowded_scenes[tile_scene] ||= e.message
              SpritePicture.new(name: name, number: number, width: image.width, height: image.height, pieces: [])
            end
          end

          # --- rooms (Lowering::PoseRooms) ---
          #
          # A room is a sprite's own places in video memory for one pose: the pose it shows is
          # copied there from the cartridge as it changes, as a Super Nintendo's own games keep a
          # big character. Its pictures are cut as any picture is, then their pieces are moved to
          # the room's places, squares first.

          # The picture +image+ cut and coloured as #sprite_picture's, with its tiles kept aside
          # rather than in video memory, to be given places by #place_pose_room.
          def room_sprite_picture(key, image, mixed:, held:, scenes:, worn: nil, number: @sprite_pictures.length)
            return if @room_tiles.key?(key)

            with_scratch_sprite_tiles do
              @cutting_room = true
              picture = sprite_picture(key, image, mixed: mixed, held: held, scenes: scenes, worn: worn, number: number)
              @room_tiles[key] = picture.pieces.map do |piece|
                (piece.big ? square_tiles_from(piece.tile) : [piece.tile]).map { |at| @sprite_tiles.fetch(at) }
              end
            ensure
              @cutting_room = false
            end
          end

          # The block, with the sprite tiles it makes kept in a list of its own and then dropped:
          # for the colours of a picture whose tiles take no places of their own.
          def with_scratch_sprite_tiles
            stores = [@sprite_tiles, @sprite_tile_numbers, @sprite_square_numbers, @square_tile_numbers]
            @sprite_tiles, @sprite_tile_numbers, @sprite_square_numbers, @square_tile_numbers = [], {}, {}, {}
            begin
              yield
            ensure
              @sprite_tiles, @sprite_tile_numbers, @sprite_square_numbers, @square_tile_numbers = stores
            end
          end

          # A room for the pictures +keys+, one at a time, among +scene+'s tiles, or every screen's
          # for nil: as many places for squares and for single tiles as the most any of them has.
          # Each picture's pieces then name the room's places. A room of every screen's takes the
          # same places in each scene's tiles, so it must be placed before any room of one scene.
          def place_pose_room(keys, scene)
            stores = sprite_tile_stores(scene)
            counts = keys.map { |key| @room_tiles.fetch(key).partition { |tiles| tiles.length > 1 }.map(&:length) }
            squares = Array.new(counts.map(&:first).max) { take_room_square(stores) }
            singles = Array.new(counts.map(&:last).max) { take_room_tile(stores) }
            keys.each { |key| move_into_room(key, squares.dup, singles.dup) }
          end

          # What a copy of the picture +key+ into its room moves: its tiles, those side by side in
          # video memory in one run (TileRun).
          def room_runs(key)
            @room_copies.fetch(key).chunk_while { |(at, _), (after, _)| after == at + 1 }.map do |run|
              TileRun.new(first: run.first.first, bytes: run.map(&:last).join)
            end
          end

          # The scenes, nil for what every screen keeps, whose sprites' tiles ran out.
          attr_reader :full_sprite_scenes

          private def sprite_tile_stores(scene)
            return [@sprite_tiles, *@scene_sprite_stores.values.map(&:first)] unless scene && @scene_tiles

            shared = [@sprite_tiles, @sprite_tile_numbers, @sprite_square_numbers, @square_tile_numbers]
            [(@scene_sprite_stores[scene] ||= shared.map(&:dup)).first]
          end

          private def take_room_square(stores)
            first = (0...MOST_SPRITE_TILES).find do |at|
              column = at % TILES_ACROSS
              next false if column.odd? || (at / TILES_ACROSS) % TILE_ROWS_IN_PAGE == TILE_ROWS_IN_PAGE - 1

              square_tiles_from(at).all? { |tile| tile < MOST_SPRITE_TILES && stores.all? { |tiles| tiles[tile].nil? } }
            end
            refuse_full_room!(stores) unless first
            square_tiles_from(first).each { |at| stores.each { |tiles| tiles[at] = blank_tile } }
            first
          end

          private def take_room_tile(stores)
            first = (0...MOST_SPRITE_TILES).find { |at| stores.all? { |tiles| tiles[at].nil? } }
            refuse_full_room!(stores) unless first
            stores.each { |tiles| tiles[first] = blank_tile }
            first
          end

          private def refuse_full_room!(stores)
            @scene_of_sprite_tiles = @scene_sprite_stores.find { |_, store| store.first.equal?(stores.first) }&.first
            begin
              refuse_too_many!(MOST_SPRITE_TILES, MOST_SPRITE_TILES, "sprites", sprite_tiles_error)
            ensure
              @scene_of_sprite_tiles = nil
            end
          end

          private def move_into_room(key, squares, singles)
            picture = @sprite_pictures.fetch(key)
            copies = []
            pieces = picture.pieces.zip(@room_tiles.fetch(key)).map do |piece, tiles|
              first = tiles.length > 1 ? squares.shift : singles.shift
              places = tiles.length > 1 ? square_tiles_from(first) : [first]
              places.zip(tiles) { |at, bytes| copies << [at, bytes] }
              piece.with(tile: first)
            end
            @sprite_pictures[key] = picture.with(pieces: pieces)
            @room_copies[key] = copies.sort_by(&:first)
          end

          # Stops the try where a screen's sprites did not fit (#sprite_picture), naming every such
          # screen it found.
          def refuse_crowded_scenes!
            return if @crowded_scenes.empty?

            raise ScreenSpritesFull.new(@crowded_scenes.values.first, scenes: @crowded_scenes.keys)
          end

          # Whether any picture has a square of 16×16, which the runtime then reads off each piece.
          def sprite_squares? = @sprite_pictures.each_value.any? { |picture| picture.pieces.any?(&:big) }

          # The pictures of each crowded scene (+lean_square_scenes+) drawn in pieces of 8×8 where a
          # square would have cost more tiles: scene => { picture's name => the rows of the sprite
          # table one of it shown takes past what its squares would }.
          def lost_squares = @lost_squares.reject { |_, pictures| pictures.empty? }

          # How many of the console's sprite tiles +scene+'s sprites leave free, with what every
          # screen keeps, in a game of +scene_tiles+.
          def free_sprite_tiles(scene)
            tiles = @scene_sprite_stores.dig(scene, 0) || @sprite_tiles
            MOST_SPRITE_TILES - tiles.count { |bytes| !bytes.nil? }
          end

          # --- tiles a game paints from a list (a run: Builder::TileRuns) ---
          #
          # Their pixels are not known while the game is built, so each run has tiles of its own,
          # blank until the game copies its list into them, never merged with another tile, and a
          # palette whose places are its colours in the order the game listed them: each four
          # bits of the list name a place (Runtime::Picture's rt_tile_run_copy), place 0 see-through.

          # +count+ background tiles for a run in +colors+ (place 0 first): the first's number, and
          # the palette: +held+ for a run in a list the game changes (#held_background_palette).
          def background_run(colors, count, held: nil, scene: nil, tile_scene: nil)
            palette = held || run_palette(background_palettes(scene), colors, backgrounds_in_message(scene))
            first = with_background_tiles_of(tile_scene) do
              at = @background_tiles.length
              refuse_too_many!(at + count - 1, @most_background_tiles, "backgrounds", background_tiles_error)
              count.times { @background_tiles << blank_tile }
              at
            end
            [first, palette]
          end

          # +count+ big tiles for a run in +colors+, each in the four places the console draws one from
          # (#background_big_cell), blank until the game shows a picture: each one's number, and the
          # palette.
          def background_big_run(colors, count, held: nil, scene: nil, tile_scene: nil)
            palette = held || run_palette(background_palettes(scene), colors, backgrounds_in_message(scene))
            numbers = with_background_tiles_of(tile_scene) do
              Array.new(count) do
                at = free_big_place
                refuse_too_many!(at + BIG_TILE_PLACES.last, @most_background_tiles, "backgrounds", background_tiles_error)
                BIG_TILE_PLACES.each { |offset| @background_tiles[at + offset] = blank_tile }
                at
              end
            end
            [numbers, palette]
          end

          # +values+, tiles as a painted run's list keeps them (32 bytes each, two places a byte,
          # the left one low), as the bytes of the console's own form. +first_place+ is the palette
          # place the list's place 0 is drawn from: 0, see-through, or 1 where the run keeps its
          # list's first colour (#first_place_of), which moves every place along by one.
          def in_console_form(values, first_place: 0)
            values.each_slice(TILE_BYTES).flat_map do |tile|
              TileBytes.of(tile.flat_map { |byte| [byte & 0x0F, (byte >> 4) & 0x0F] }.map { |place| place + first_place }).bytes
            end
          end

          # Where the palette places of +run+'s list start (#in_console_form). A background told to
          # keep each list's first colour (Nodes::TileRun#first_color_solid) cannot draw it from
          # place 0 of a palette, which is see-through, so its whole list is kept one place along.
          def first_place_of(run) = run.first_color_solid ? 1 : 0

          # The colours #background_run keeps for +run+: its list, after a place nothing draws where
          # the first colour is one of them.
          def run_colors_of(run) = run.first_color_solid ? [0, *run.colors] : run.colors

          # A sprite's picture +name+ of +width+ × +height+, painted from a list in +colors+: a piece
          # for each 8×8 tile, left to right and then top to bottom, as the list holds them.
          def sprite_run_picture(name, width, height, colors, number: @sprite_pictures.length)
            palette = run_palette(@sprite_palettes, colors, "sprites", @sprite_palettes_for.fetch(false))
            across = width / 8
            count = across * (height / 8)
            first = first_free_tiles(count)
            refuse_too_many!(first + count - 1, MOST_SPRITE_TILES, "sprites", sprite_tiles_error)
            pieces = (0...(height / 8)).flat_map do |down|
              (0...across).map do |left|
                @sprite_tiles[first + (down * across) + left] = blank_tile
                Piece.new(dx: left * 8, dy: down * 8, tile: first + (down * across) + left, palette: palette)
              end
            end
            @sprite_pictures[name] = SpritePicture.new(name: name, number: number, width: width, height: height, pieces: pieces)
          end

          # --- the colour memory ---

          # All 256 colours, as the console's colour memory holds them: two bytes each, the
          # backgrounds' eight palettes and then the sprites'. Colour 0 is the backdrop. With +area+
          # (an AreaKey), the backgrounds' are that area's: the one a walking background shows at power-on.
          def cgram(area = nil)
            colors = Array.new(256, 0)
            colors[0] = @backdrop
            (area ? background_palettes(area) : @background_palettes).each_with_index { |list, p| list&.each_with_index { |c, i| colors[(p * PLACES) + i + 1] = c } }
            @sprite_palettes.each_with_index { |list, p| list&.each_with_index { |c, i| colors[128 + (p * PLACES) + i + 1] = c } }
            (1...(bar_background_palettes * PLACES)).each { |at| colors[at] = 0 }
            # A game keeping the lists by scene has none of its own here: each screen brings its own in.
            @bar_palettes.each_with_index do |list, p|
              list.each_with_index { |c, i| colors[(p * (BAR_OWN_COLORS + 1)) + i + 1] = bar_color_shown(c, nil) }
            end
            colors.pack("v*")
          end

          # The colours a picture can show, as [first, count] runs of the colour memory: the
          # backdrop and the backgrounds' palettes the game's pictures use, then the sprites'. The
          # rest are never drawn from, so a fade has no need to move them.
          def colors_shown
            runs = [[0, [@background_palettes, *@scene_palettes.values].map(&:length).max * PLACES]]
            sprites = [@sprite_palettes, *@scene_sprite_palettes.values].map(&:length).max
            runs << [PALETTES * PLACES, sprites * PLACES] unless sprites.zero?
            runs
          end

          # The tiles in video memory from power-on: those every screen keeps, with those of +scene+,
          # the scene the game opens on, already beside them in a game that keeps tiles by scene.
          # Beside a painted screen, the tiles from the first place the sprites have (+painted_screen_room+).
          def sprite_tile_data(scene = nil)
            tiles = (@scene_sprite_stores.dig(scene, 0) || @sprite_tiles).map { |bytes| bytes || blank_tile }
            tiles = tiles.drop(Runtime::Paint::FIRST_SPRITE_TILE) if @painted_screen_room
            tiles.join
          end
          def background_tile_data(scene = nil) = ((@scene_background_stores.dig(scene, 0) || @background_tiles).map { |bytes| bytes || blank_tile }.join)

          private

          def blank_tile = ("\0".b * TILE_BYTES)
          def blank_bar_tile = ("\0".b * BAR_TILE_BYTES)

          # Every sprite tile place the painted screen takes, filled so no sprite tile goes there:
          # those before the last 128, and the clear and see-through tiles among those.
          def take_painted_screen_tiles
            taken = (0...Runtime::Paint::FIRST_SPRITE_TILE).to_a + Runtime::Paint::SPRITE_TILES_TAKEN
            taken.each { |place| @sprite_tiles[place] = blank_tile }
          end

          # How many sprite tiles a painted screen leaves.
          def painted_screen_sprite_tiles = MOST_SPRITE_TILES - Runtime::Paint::FIRST_SPRITE_TILE - Runtime::Paint::SPRITE_TILES_TAKEN.length

          # How many of the backgrounds' lists the third layer's colours take: one for each four of its
          # lists, +scene+'s in a game keeping them by scene, and with none named there the most any
          # screen takes.
          def bar_background_palettes(scene = nil)
            count = if @scene_bar_palettes && scene.nil?
                      @scene_bar_palettes.each_value.map(&:length).max || 0
                    else
                      bar_lists(scene).length
                    end
            (count + BAR_PALETTES_A_LIST - 1) / BAR_PALETTES_A_LIST
          end

          # What the third layer's lists hold for pixel +at+ of +image+: its colour, or, where the
          # background walks its colours, the BarPlace it was drawn at.
          def bar_color_key(image, at, walks)
            return image.color_at(at) unless walks

            BarPlace.new(list: image.list_drawn_from, place: place_in_list(image, at), color: image.color_at(at))
          end

          # The colour +held+, an entry of the third layer's lists, shows with +swaps+ (#bar_held_set).
          def bar_color_shown(held, swaps)
            return held unless held.is_a?(BarPlace)

            swapped = swaps && swaps[held.list]
            (swapped && swapped[held.place]) || held.color
          end

          # The third layer's list holding every one of +colors+, adding them to one with room, or
          # starting another of the eight of +lists+; refused naming +owner+ (a ThirdLayerOwner) where none
          # is left.
          def bar_palette_for(lists, colors, owner)
            found = lists.index { |list| (colors - list).empty? }
            return found if found

            roomy = lists.each_index.select { |p| (lists[p] | colors).length <= BAR_OWN_COLORS }
                         .max_by { |p| (lists[p] & colors).length }
            return roomy.tap { lists[roomy] |= colors } if roomy

            if lists.length >= BAR_PALETTES
              raise ThirdLayerArtTooColorful, "The tiles of the #{owner.kind} :#{owner.name} use more colours than its layer holds. On a " \
                                              "Super Nintendo, #{owner.layer_words} uses tiles of four colours. " \
                                              "The layer holds #{BAR_PALETTES} lists of #{BAR_OWN_COLORS} colours, and each " \
                                              "tile uses one list. To fix this, use fewer colours in the tiles of :#{owner.name}."
            end

            lists << colors.dup
            lists.length - 1
          end

          # A four-colour tile's number: half of one of the backgrounds' places, the second half of
          # the last place started where it is free (BAR_TILE_BYTES). A place is never shared with a
          # sixteen-colour tile, and is not one #background_cell can find by its bytes. Each list of
          # places a scene keeps (#with_background_tiles_of) has a half free of its own.
          def bar_tile_number(bytes)
            @bar_tile_numbers[bytes] ||= begin
              open = @bar_open_slots.delete(@background_tiles)
              if open
                @background_tiles[open] = @background_tiles[open].byteslice(0, BAR_TILE_BYTES) + bytes
                (open * 2) + 1
              else
                slot = @background_tiles.index(nil) || @background_tiles.length
                refuse_too_many!(slot, [@most_background_tiles, BAR_TILE_SLOTS].min, "backgrounds", background_tiles_error)
                @background_tiles[slot] = bytes + blank_bar_tile
                @bar_open_slots[@background_tiles] = slot
                slot * 2
              end
            end
          end

          # The palettes of +palettes+ that hold a list the game changes, which nothing else can share.
          def held_in(palettes)
            return @held[:sprites] if palettes.equal?(@sprite_palettes)
            return @held[:backgrounds] if palettes.equal?(@background_palettes)

            sprites_of = @scene_sprite_palettes.find { |_, own| own.equal?(palettes) }
            return @scene_sprite_held.fetch(sprites_of.first) if sprites_of

            @scene_held.fetch(@scene_palettes.find { |_, own| own.equal?(palettes) }.first)
          end

          # What +scene+'s sprites bring in as it takes over, as #scene_colors gives it.
          def scene_sprite_colors(scene)
            palettes = @scene_sprite_palettes.fetch(scene, [])
            changed = palettes.each_index.select { |palette| palettes[palette] && palettes[palette] != @sprite_palettes[palette] }
            changed.map { |palette| [sprite_palette_at(palette), palettes[palette]] }
          end

          # Every colour a picture of a sprite draws with.
          def sprite_image_colors(image)
            return (0...(image.width * image.height)).select { |at| image.drawn_at?(at) }.map { |at| image.color_at(at) }.uniq unless image.pieces

            pieces = (squares_here? ? image.pieces : image.small_pieces).reject { |_, _, own| own.bytes.all?(&:zero?) }
            pieces.flat_map { |_, _, own| own.bytes }.uniq.reject(&:zero?).map { |place| image.colors.fetch(place) & 0x7FFF }
          end

          # What the words of a refusal call +scene+'s backgrounds.
          def backgrounds_in_message(scene)
            return "backgrounds of the area :#{scene.area}" if scene.is_a?(AreaKey)

            scene ? "backgrounds of the scene :#{Modes.strip_scene_prefix(scene)}" : "backgrounds"
          end

          # The refusal for +palettes+ being full: the one that builds the game again with each scene
          # bringing its own colours in, where that has not been tried and is what would help.
          #
          # With each scene's colours already its own, a game whose backgrounds hold a list the game
          # changes is built again with those lists sharing sets (+shared_held_lists+): that is tried
          # last, so a game that fits without it keeps the sets it had.
          def too_much_error_for(palettes)
            return TooManySpriteColors if palettes.equal?(@sprite_palettes) && !@sprite_colors && !@painted_screen_room
            return TooManyBackgroundColors if palettes.equal?(@background_palettes) && !@screen_colors
            return TooManyHeldBackgroundLists if !@shared_held_lists && held_lists_can_share? && background_palettes?(palettes)

            background_palettes?(palettes) ? BackgroundColorsFull : TooMuch
          end

          # Whether +palettes+ are the backgrounds', every screen's or a scene's own copy.
          def background_palettes?(palettes)
            palettes.equal?(@background_palettes) || @scene_palettes.each_value.any? { |own| own.equal?(palettes) }
          end

          # The refusal for the sprites' tiles being full: the one that builds the game again with each
          # scene bringing its own in, where that has not been tried.
          def sprite_tiles_error = (@scene_tiles || @painted_screen_room) ? TooMuch : TooManySpriteTiles
          def background_tiles_error = @scene_background_tiles ? TooMuch : TooManyBackgroundTiles

          # [the first tile of +own+ that is not as +shared+ has it, every tile's bytes from there], or
          # nil for a scene with no copy, or nothing added to it.
          def tiles_past_shared(own, shared)
            return nil unless own

            first = own.each_index.find { |at| own[at] != shared[at] } or return nil
            [first, own[first..].map { |bytes| bytes || blank_tile }.join]
          end

          # The block, with the background tiles it makes kept in +scene+'s copy of the list. As
          # #with_sprite_tiles_of.
          def with_background_tiles_of(scene)
            return yield unless scene && (@scene_background_tiles || scene.is_a?(AreaKey))

            shared = [@background_tiles, @background_tile_numbers]
            base = scene.is_a?(AreaKey) && scene.tiles_base ? background_tile_store(scene.tiles_base) : shared
            @background_tiles, @background_tile_numbers = (@scene_background_stores[scene] ||= base.map(&:dup))
            begin
              yield
            ensure
              @background_tiles, @background_tile_numbers = shared
            end
          end

          # +scene+'s copy of the background tiles and their numbers, taken from every screen's the
          # first time it is asked for.
          def background_tile_store(scene)
            @scene_background_stores[scene] ||= [@background_tiles, @background_tile_numbers].map(&:dup)
          end

          # The block, with the sprite tiles it makes kept in +scene+'s copy of the list, taken the
          # first time it is asked for. For nil, or in a game not built that way, in the list every
          # screen keeps.
          def with_sprite_tiles_of(scene)
            return yield unless @scene_tiles && scene

            shared = [@sprite_tiles, @sprite_tile_numbers, @sprite_square_numbers, @square_tile_numbers]
            @sprite_tiles, @sprite_tile_numbers, @sprite_square_numbers, @square_tile_numbers =
              (@scene_sprite_stores[scene] ||= shared.map(&:dup))
            @scene_of_sprite_tiles = scene
            begin
              yield
            rescue TooMuch => e
              raise unless e.instance_of?(TooMuch) && squares_here?

              raise ScreenSpritesFull.new(e.message, scenes: [scene])
            ensure
              @scene_of_sprite_tiles = nil
              @sprite_tiles, @sprite_tile_numbers, @sprite_square_numbers, @square_tile_numbers = shared
            end
          end

          # Are the sprite pictures being made now cut into squares where they can be?
          def squares_here? = @sprite_squares && !@small_sprite_scenes.include?(@scene_of_sprite_tiles)

          def sprite_tile_number(bytes)
            @sprite_tile_numbers[bytes] ||= begin
              number = first_free_tiles(1)
              refuse_too_many!(number, MOST_SPRITE_TILES, "sprites", sprite_tiles_error)
              @sprite_tiles[number] = bytes
              number
            end
          end

          # The first of +count+ free tiles in a row, or past the last where there are none. Tiles
          # a game paints are written one after the other, so they stay together.
          def first_free_tiles(count)
            (0..(MOST_SPRITE_TILES - count)).find { |at| @sprite_tiles[at, count].to_a.none? } || MOST_SPRITE_TILES
          end

          # The picture's squares of 16×16 with SQUARE_LEAST_PIECES or more drawn, taken out of
          # +cut+ and given back as pieces. What is left of +cut+ stays 8×8, and so does a square
          # the tiles do not take (#sprite_square_number). Where a square has been moved off the
          # grid, that raises instead, and the game is built again on the grid (SNES#build).
          def square_pieces(cut, squares, palette)
            squares.filter_map do |across, down|
              parts = SpritePieces.big_square_quarters(across, down)
              # A room copies every tile it holds, so a blank quarter is bytes copied for nothing.
              next if @cutting_room && parts.any? { |part| !cut[part] }

              tile = sprite_square_number(parts.map { |part| cut[part] ? TileBytes.of(cut[part]) : blank_tile })
              unless tile
                refuse_square_without_tiles! if @squares_off_grid || @columns_staggered
                count_rows_added(parts.count { |part| cut[part] })
                next
              end

              parts.each { |part| cut.delete(part) }
              Piece.new(dx: across, dy: down, tile: tile, palette: palette, big: true)
            end
          end

          # +image+'s squares of 8×8 (+cells+) with its two sides cut at rows of their own
          # (SpritePieces.staggered_cut), or nil where they stay on the grid. The block gives the
          # number at x, y, as SpritePieces.cut's does.
          def staggered_pieces(cells, image, split_blank_sides:, &place)
            return nil unless @staggered_columns && !@squares_on_grid

            staggered = SpritePieces.staggered_cut(cells, image.width, image.height, split_blank_sides: split_blank_sides, &place)
            @columns_staggered = true if staggered
            staggered
          end

          # Is a square of the picture +name+ with a blank side split?
          def splits_blank_sides?(name) = @joined_pictures != :all && !@joined_pictures.include?(pose_name(name))

          private def pose_name(name) = name.is_a?(RoomKey) ? name.pose : name

          # The +squares+ of the picture +name+, over its pieces of 8×8 at +cells+, that are drawn as
          # squares, and the picture noted where one of them has a blank side.
          def split_at_blank_sides(name, squares, cells)
            both = SpritePieces.squares_drawn_on_both_sides(squares, cells)
            return squares if both.length == squares.length

            split = splits_blank_sides?(name)
            (split ? @split_pictures : @joined_blank_sides)[pose_name(name)] = true
            split ? both : squares
          end

          # Whether the sprites' tiles ran out with a square split at a blank side, which the same
          # game with every such square joined may have room for (SNES#build).
          public def split_squares_out_of_tiles? = @sprite_tiles_ran_out && !@split_pictures.empty?

          # Whether the sprites' tiles ran out with a picture's sides cut apart, which the same game
          # with every picture on the grid's cut may have room for (SNES#build).
          public def staggered_columns_out_of_tiles? = @sprite_tiles_ran_out && @columns_staggered

          # Where +image+'s squares of 16×16 go, over its squares of 8×8 at +drawn+.
          def squares_of(drawn, image)
            on_grid = SpritePieces.grid_squares(drawn, image.width, image.height, least: SQUARE_LEAST_PIECES)
            return on_grid if @squares_on_grid

            squares = SpritePieces.big_squares(drawn, image.width, image.height, least: SQUARE_LEAST_PIECES)
            @squares_off_grid ||= squares != on_grid
            squares
          end

          def refuse_square_without_tiles!
            @sprite_tiles_ran_out = true
            raise sprite_tiles_error, "The sprites use more squares of 16×16 than a Super Nintendo has room for."
          end

          # Whether the sprites' tiles ran out where a picture had a square off the grid, which the
          # same game with every square on the grid may have room for (SNES#build). With none off it
          # so far, that game is this one.
          public def moved_squares_out_of_tiles? = @sprite_tiles_ran_out && @squares_off_grid

          # The sets of colours a picture of +scenes+ is drawn from (one copy's, every copy holding it
          # alike), and the one it takes: +held+, or one found for its colours (#palette_alike_for).
          def sprite_picture_palette(image, mixed, held, scenes)
            copies = sprite_palette_copies(scenes)
            palette = held || allocate_sprite_palette(mixed, scenes || [nil]) do |within|
              palette_alike_for(copies, sprite_image_colors(image), "sprites", within)
            end
            [copies.first, palette]
          end

          # +picture+, made of a sprite's own picture shown by +scenes+, as its copy +worn+ (a Worn): each
          # piece naming the set that holds the copy's colours in the places of the set the picture was
          # drawn from. That set is kept for the copy alone, since its places must not move, and a
          # list's colours can hold one colour twice, which a set shared with other pictures would
          # fold into one place; copies of one list in the same places share it. Two lists the game
          # changes never do, even alike, since a change of one must leave the other as it was.
          def worn_picture(picture, worn, mixed, scenes)
            return picture if picture.pieces.empty?

            own = sprite_palette_copies(scenes).first.fetch(picture.pieces.first.palette)
            sets = worn.colors.map { |swaps| own.map { |color| swaps.fetch(color, color) } }
            shown = allocate_sprite_palette(mixed, worn.scenes || [nil]) do |within|
              held_palette(sprite_palette_copies(worn.scenes), [:worn, worn.list, sets, mixed, worn.scenes], sets.first, "sprites", within)
            end
            (@worn_list_palettes[worn.list] ||= {})[shown] = sets if worn.list
            picture.with(pieces: picture.pieces.map { |piece| piece.with(palette: shown) })
          end

          # Each colour +image+ draws beside the one its copy drawn with +recolor+ shows there, a pair
          # for each pixel drawn, or for each place a piece of a picture of pieces draws.
          def worn_color_pairs(image, recolor)
            unless image.pieces
              return (0...(image.width * image.height)).select { |at| image.drawn_at?(at) }.map do |at|
                color = image.color_at(at)
                [color, recolor.color_for(at, color) & 0x7FFF]
              end
            end

            image.pieces.flat_map { |_, _, own| own.bytes }.uniq.reject(&:zero?).map { |place| place_swap(image, recolor, place) }
          end

          # Each colour of +image+'s list beside the one +recolor+ shows at its first place.
          def list_swaps(image, recolor)
            (1...image.colors.length).reverse_each.to_h { |place| place_swap(image, recolor, place) }
          end

          # The colour at +place+ of +image+'s list beside the one its copy drawn with +recolor+ shows there.
          def place_swap(image, recolor, place)
            color = image.colors.fetch(place)
            shown = recolor.color_at_place(place, color)
            [color & 0x7FFF, shown & 0x7FFF]
          end

          # The sets of colours a sprite picture of +scenes+ takes its set in: each of those scenes'
          # copies (#sprite_palettes), or the game's where +scenes+ is nil. The console's colour memory
          # is written freely during the blank (fullsnes, "CGRAM"), so a screen's sets are loaded as
          # the screen loads, and a picture only some screens show holds its set on those screens
          # alone: every other screen has that set for its own.
          def sprite_palette_copies(scenes) = scenes ? scenes.map { |scene| sprite_palettes(scene) } : [sprite_palettes(nil)]

          # #palette_for, the same set in each of +copies+: a picture's tiles name a colour by its place
          # in the set, so the set must hold the same colours in the same places in every copy. One
          # copy is #palette_for itself. With more, a set kept for no list the game changes is taken:
          # one holding the colours in the same places in every copy already, else one alike in all
          # of them with room, sharing the most of them, else one none of them uses yet. A set only
          # grows at its end, so the colours placed first stay where they are as one copy's own
          # pictures join it.
          def palette_alike_for(copies, colors, what, within)
            return palette_for(copies.first, colors, what, within) if copies.one?

            refuse_too_many_picture_colors!(colors, what)
            first = copies.first
            unheld = within.select { |p| copies.all? { |palettes| palettes[p] && !held_in(palettes).include?(p) } }
            found = unheld.find do |p|
              colors.all? do |color|
                place = first[p].index(color)
                place && copies.all? { |palettes| palettes[p].index(color) == place }
              end
            end
            return found if found

            alike = within.select do |p|
              copies.all? { |palettes| palettes[p] == first[p] && !held_in(palettes).include?(p) }
            end
            used = alike.select { |p| first[p] }
            free = used.select { |p| joined_colors(first[p], colors).length <= OWN_COLORS }.max_by { |p| (first[p] & colors).length } ||
                   alike.find { |p| first[p].nil? }
            raise too_much_error_for(first), picture_colors_message(what) unless free

            joined = joined_colors(first[free] || [], colors)
            copies.each { |palettes| palettes[free] = joined.dup }
            free
          end

          # #sprite_picture's picture, made in the tiles in use.
          def make_sprite_picture(name, image, mixed, held, scenes, number)
            return pieced_sprite_picture(name, image, mixed, held, scenes, number) if image.pieces

            palettes, palette = sprite_picture_palette(image, mixed, held, scenes)
            number_at = lambda do |x, y|
              i = (y * image.width) + x
              if !image.drawn_at?(i) then 0
              elsif held then place_in_list(image, i)
              else palettes[palette].index(image.color_at(i)) + 1
              end
            end
            squares = SpritePieces.cut(image.width, image.height, &number_at).to_h { |across, down, places| [[across, down], places] }
            pieces = []
            if squares_here?
              staggered = staggered_pieces(squares, image, split_blank_sides: splits_blank_sides?(name), &number_at)
              squares = staggered.cells if staggered
              chosen = staggered ? staggered.squares : squares_of(squares.keys, image)
              pieces = square_pieces(squares, split_at_blank_sides(name, chosen, squares), palette)
            end
            pieces += squares.map do |(across, down), places|
              Piece.new(dx: across, dy: down, tile: sprite_tile_number(TileBytes.of(places)), palette: palette)
            end
            SpritePicture.new(name: name, number: number, width: image.width, height: image.height, pieces: pieces)
          end

          # The block's picture +name+, and in a crowded scene the rows its squares given up add
          # (#count_rows_added), kept in #lost_squares.
          def recording_lost_squares(name)
            @rows_added = 0
            picture = yield
            @lost_squares[@scene_of_sprite_tiles][name] = @rows_added if @rows_added.positive? && lean_squares_here?
            picture
          end

          # A square of 16×16 the picture being made gives up for +quarters+ pieces of 8×8.
          def count_rows_added(quarters)
            @rows_added += quarters - 1
          end

          # Is the scene whose sprite pictures are being made crowded (+lean_square_scenes+)?
          def lean_squares_here? = @spare_sprite_tiles.key?(@scene_of_sprite_tiles)

          # How many more tiles the square +tiles+ takes than its quarters of 8×8 would: its four,
          # less those that are new and draw something. A blank quarter, two quarters alike and a
          # quarter a tile already holds each waste one. A square made already is shared, and wastes
          # none.
          def square_waste(tiles)
            return 0 if @sprite_square_numbers.key?(tiles.join)

            new_tiles = tiles.uniq.reject do |bytes|
              bytes == blank_tile || @sprite_tile_numbers.key?(bytes) || @square_tile_numbers.key?(bytes)
            end
            tiles.length - new_tiles.length
          end

          # A picture the game made of pieces (Assets::Image#pieces) is shown from those pieces, each
          # where the game put it and in its order, the first in front, and each one row of the
          # table: not cut again on a grid, which would turn a letter of 16×16 sitting off the grid
          # into several rows. A cartridge's own pieces overlap and sit anywhere, and a screen lifted
          # from one fits the table only as the rows it was made of. A piece that draws nothing takes
          # no row. Without squares (SNES#build) a big piece is its four quarters.
          #
          # Its colours are read from the pieces rather than the composed pixels: all of a piece can
          # lie under another, and its tile still needs them.
          def pieced_sprite_picture(name, image, mixed, held, scenes, number)
            given = (squares_here? ? image.pieces : image.small_pieces).reject { |_, _, own| own.bytes.all?(&:zero?) }
            pieces = if image.banks_past_one_list?(PLACES)
                       pieces_in_bank_sets(given, image, mixed, scenes)
                     else
                       palettes, palette = sprite_picture_palette(image, mixed, held, scenes)
                       given.flat_map { |dx, dy, own| sprite_pieces_from_places(dx, dy, own, image, palette, held, palettes) }
                     end
            # Last given first: sprites go into the table back-most first (Lowering::Picture
            # #emit_present_objects), so the piece placed last is the one in front.
            SpritePicture.new(name: name, number: number, width: image.width, height: image.height, pieces: pieces.reverse)
          end

          # The +given+ pieces of a pose of several banks, each piece drawn from a set holding its
          # own bank's colours: a piece is rows of the sprite table, and each row names its set
          # (fullsnes, "SNES PPU Sprites (OBJs)", attribute bits 1-3). A piece is of one bank, being
          # cut from one piece of the frame. The set is asked for with the bank's whole list, so
          # every piece and pose drawing from a bank takes the same set. No list of the game's
          # stands in for such a pose's banks (the builder refuses `draw_with`), so no set here
          # keeps a list's places.
          def pieces_in_bank_sets(given, image, mixed, scenes)
            copies = sprite_palette_copies(scenes)
            sets = {}
            given.flat_map do |dx, dy, own|
              part = image.part_of_piece(own)
              palette = sets[part] ||= allocate_sprite_palette(mixed, scenes || [nil]) do |within|
                palette_alike_for(copies, image.bank_colors(part).uniq, "sprites", within)
              end
              sprite_pieces_from_places(dx, dy, own, image, palette, nil, copies.first)
            end
          end

          # One piece of a game's own, of 8×8 or 16×16, as the pieces it is drawn with, its tiles
          # shared with any piece alike. A big piece is one square of 16×16. In a crowded scene
          # (+lean_square_scenes+), one whose square wastes more tiles than are spare, or has no
          # place, is its quarters that draw something. Anywhere else a big piece with no place
          # for its four tiles raises, and the game is built again another way (SNES#build).
          def sprite_pieces_from_places(dx, dy, own, image, palette, held, palettes)
            ours = held ? own : own.bytes.map { |place| place.zero? ? 0 : palettes[palette].index(image.colors.fetch(place) & 0x7FFF) + 1 }
                                   .pack("C*")
            if Assets::Image.side(own) == Assets::PIECE_SIZE
              return [Piece.new(dx: dx, dy: dy, tile: shared_sprite_tile_number(TileBytes.of(ours.bytes)), palette: palette)]
            end

            quarters = Assets::Image.quarters(ours).select { |_, _, quarter| quarter.bytes.any?(&:positive?) }
            tile = sprite_square_number(Assets::Image.quarters(ours).map { |_, _, quarter| TileBytes.of(quarter.bytes) })
            return [Piece.new(dx: dx, dy: dy, tile: tile, palette: palette, big: true)] if tile
            refuse_square_without_tiles! unless lean_squares_here?

            count_rows_added(quarters.length)
            quarters.map do |across, down, quarter|
              Piece.new(dx: dx + across, dy: dy + down, tile: shared_sprite_tile_number(TileBytes.of(quarter.bytes)), palette: palette)
            end
          end

          # The number of a tile of 8×8, which may be one of a square's four.
          def shared_sprite_tile_number(bytes) = @square_tile_numbers[bytes] || sprite_tile_number(bytes)

          # The first of the four tiles of the square +tiles+ (left top, right top, left bottom,
          # right bottom), laid out as the console reads them, or nil with no place for them, or in a
          # crowded scene where they waste more tiles than it has spare (#square_waste). Two squares
          # alike share their tiles.
          def sprite_square_number(tiles)
            scene = @scene_of_sprite_tiles
            waste = lean_squares_here? ? square_waste(tiles) : 0
            return nil if waste.positive? && waste > @spare_sprite_tiles.fetch(scene)

            @sprite_square_numbers.fetch(tiles.join) do |same|
              first = (0...MOST_SPRITE_TILES).find { |at| square_fits_at?(at) }
              next unless first

              square_tiles_from(first).zip(tiles) do |at, bytes|
                @sprite_tiles[at] = bytes
                @square_tile_numbers[bytes] ||= at
              end
              @spare_sprite_tiles[scene] -= waste if waste.positive?
              @sprite_square_numbers[same] = first
            end
          end

          def square_fits_at?(first)
            column = first % TILES_ACROSS
            row = first / TILES_ACROSS
            return false if column.odd? || row % TILE_ROWS_IN_PAGE == TILE_ROWS_IN_PAGE - 1

            square_tiles_from(first).all? { |at| at < MOST_SPRITE_TILES && @sprite_tiles[at].nil? }
          end

          def square_tiles_from(first) = [first, first + 1, first + TILES_ACROSS, first + TILES_ACROSS + 1]

          # The sprite palette the block allocates from the sets it is handed: those a picture that is
          # +mixed+ (or not) is drawn from, and where those are full, all eight where every one of
          # +scenes+ is of +unmixed_scenes+ (#split_sprite_palettes!). The four come first, so a game
          # they hold keeps the palettes it had. Neither the block's palette_for nor held_palette
          # changes a set before refusing, so the second try starts from what the first found.
          def allocate_sprite_palette(mixed, scenes)
            yield @sprite_palettes_for.fetch(mixed)
          rescue TooMuch
            raise if mixed || !scenes.all? { |scene| @unmixed_scenes.include?(scene) }

            yield (0...PALETTES)
          end

          # The palette of +palettes+ that holds every one of +colors+, adding them to one with
          # room where none does, or starting another — of the palettes +within+. +what+ names
          # whose palettes they are.
          def palette_for(palettes, colors, what, within = (0...PALETTES))
            refuse_too_many_picture_colors!(colors, what)

            held = held_in(palettes)
            used = within.select { |p| palettes[p] && !held.include?(p) }
            found = used.find { |p| (colors - palettes[p]).empty? }
            return found if found

            roomy = used.select { |p| joined_colors(palettes[p], colors).length <= OWN_COLORS }
                        .max_by { |p| (palettes[p] & colors).length }
            if roomy
              palettes[roomy] = joined_colors(palettes[roomy], colors)
              return roomy
            end
            unused = within.find { |p| palettes[p].nil? }
            raise too_much_error_for(palettes), picture_colors_message(what) unless unused

            palettes[unused] = colors.dup
            unused
          end

          # +palette+ with those of +colors+ it does not hold added at its end. A set laid out as a
          # list's places (#list_places_palette) can hold one colour twice, and its places must not
          # move, so in a game that has such a set the two are kept, where `|` would fold them into
          # one. Every other game joins as it always has, and builds the same bytes.
          def joined_colors(palette, colors)
            return palette | colors unless @list_places_kept

            palette + (colors.uniq - palette)
          end

          # Refuses a sprite or background picture of more colours than a tile shows.
          def refuse_too_many_picture_colors!(colors, what)
            return if colors.length <= OWN_COLORS

            raise TooMuch, "A picture of the #{what} uses #{colors.length} colours, and on a tiled screen a " \
                           "Super Nintendo tile shows #{OWN_COLORS} colours and see-through. To fix this, draw it in #{OWN_COLORS} colours or fewer."
          end

          def picture_colors_message(what)
            fix = BankedPictureRefusal.fix_words(what == "sprites" ? @banked_pictures : [],
                                                 otherwise: "use fewer colours in those pictures",
                                                 beside: "use fewer colours in the other pictures")
            "The pictures of the #{what} use more colours than a Super Nintendo can show for them. It holds " \
              "#{PALETTES} sets of #{OWN_COLORS} colours. #{fix}"
          end

          # The palette of +palettes+ whose first places are a run's +colors+ (past place 0) in their
          # order, starting one where none is. Other pictures' colours may join it later, after them.
          def run_palette(palettes, colors, what, within = (0...PALETTES))
            own = colors.drop(1)
            found = within.find { |p| palettes[p]&.take(own.length) == own }
            return found if found

            empty = within.find { |p| palettes[p].nil? || palettes[p].empty? }
            return empty.tap { palettes[empty] = own.dup } if empty

            raise too_much_error_for(palettes), "The pictures of the #{what} use more colours than a Super Nintendo can show " \
                                          "for them. It holds #{PALETTES} sets of #{OWN_COLORS} colours, and each list " \
                                          "of colours a game paints with takes a set of its own. To fix this, use " \
                                          "fewer colours or fewer lists."
          end

          def refuse_too_many!(count, most, what, error = TooMuch)
            return if count < most

            if what == "sprites"
              @sprite_tiles_ran_out = true
              @full_sprite_scenes << @scene_of_sprite_tiles
            end
            if @painted_screen_room && what == "sprites"
              raise error, "The sprites over the painted picture use more different 8×8 squares of picture than a " \
                           "Super Nintendo has room for beside a painted screen (#{painted_screen_sprite_tiles}). The " \
                           "painted screen takes the rest of video memory. To fix this, use fewer different " \
                           "pictures for those sprites, or smaller ones."
            end

            raise error,"The #{what} use more different 8×8 squares of picture than a Super Nintendo has room " \
                           "for (#{most}). To fix this, use fewer different pictures."
          end
        end
      end
    end
  end
end
