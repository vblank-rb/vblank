# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # Where everything the console draws for you goes, worked out once from the program
        # before a single instruction is emitted.
        #
        # A tiled screen is not painted by the game. The console composes it on its own,
        # every frame, out of things set up in its video memory: up to four background
        # layers, each a grid of references to 8x8 tiles, and a table of 128 sprites, each
        # pointing at pictures kept in 32K of sprite memory. Both are fixed, small budgets,
        # and deciding who gets what is the whole job here:
        #
        #   * which of the four layers each background uses, per screen (a scene that
        #     takes over can reuse the layers the last one had);
        #   * how every tile is stored — half a byte a pixel when it draws from sixteen
        #     colours or fewer, a byte otherwise — and which group of sixteen it reads;
        #   * where each layer's tiles and map land in video memory;
        #   * how each sprite's pictures are cut into rectangles the console can draw, where
        #     they sit in sprite memory, and which slots in the table each sprite takes.
        #
        # What comes back is a finished plan plus the cartridge data it needs (the colour
        # tables, the tile pictures, the maps). Nothing here emits code, so the plan can be
        # asked about directly — which layer a background landed on, how a sprite was cut
        # up — without building a cartridge or running one. The code generator reads the
        # plan; a mistake in the plan is a mistake here and nowhere else.
        #
        # A program that breaks one of the budgets is refused with a friendly error naming
        # what did not fit, raised as the plan is made.
        class ScreenLayout
          include Console::Hardware

          # A background, once given hardware to live in: where its map sits, which of the
          # console's layers draws it, and how far forward that layer is. +affine+ marks a
          # `screen :rotozoom` background — its map is one byte per cell (a plain tile
          # number, no flip bits), and it lives on the console's rotate/scale layer (BG2)
          # rather than a plain scrolling one. +small+ marks a layer whose tiles are stored
          # half a byte a pixel, each naming its own bank of sixteen colors — worked out
          # from the colors in its art, never asked for. +size+ is the grid it scrolls over,
          # already shifted into place for the layer's own settings.
          # +char_base+ is which of the four 16K places this layer counts its tile numbers
          # from, so two layers can each name a full run of tiles out of different parts of
          # the same memory.
          # +map_count+ is how many maps this background can be handed and +map_bytes+ how far
          # apart two of them sit in that blob: they are all the same size and laid end to
          # end, so the map numbered N starts N of these along. A background declared with one
          # map counts 1 and has nothing to step to.
          # +sets+ is set on a background whose maps draw from several sets of tiles (see
          # TileSetSwap), and nil on every other.
          # +stream+ is set on a background whose maps are brought into view a strip at a time
          # (see StreamedMaps), and nil on every other; such a background has no +grid+.
          # +in_blocks+ is the bit of the layer's settings that has the display draw it in
          # blocks, in a game that pixelates, and 0 in every other (see Pixelation).
          BackgroundPlacement = Data.define(:map, :map_units, :bg, :screen_block, :size,
                                            :priority, :in_blocks, :affine, :small, :char_base,
                                            :map_count, :map_bytes, :grid, :colors, :sets, :stream)

          # A background's maps kept whole in the cartridge, for one whose maps are bigger than
          # the grid or of different sizes (see MapStreaming). +maps+ holds each map row after
          # row at its own size, one after another; +table+ holds four words a map — how far
          # into +maps+ it starts, its columns, its rows, and what a cell outside it holds (the
          # blank tile of the area it draws from) — so a map of any size is found by its number.
          # +name+ is the background's, and +routine+ the one that brings its view along (see
          # MapStreaming#emit_stream_view_routine), which is one for each scene's declaration of
          # a background declared in several.
          #
          # +kept+ is set where the game changes a cell of it (`set_tile`): the map showing is then
          # kept in the roomy memory, +kept_bytes+ for the biggest map, and the strips come from that
          # copy (see MapStreaming#emit_kept_map_source), and +writer+ is the routine that changes a
          # cell of it. +cells+ is each of the background's tiles as a map entry holds it, every
          # set's, nil the blank.
          StreamedMaps = Data.define(:name, :routine, :maps, :table, :kept, :kept_bytes, :writer, :cells)

          # Bringing another set of tiles in, for a background that walks between areas. Every
          # set's tile pictures are in +tiles+, +stride+ bytes each, and one of them at a time
          # sits +at+ bytes into video memory. +sets_of_maps+ is a byte a map saying which set
          # it draws from; +char_base_table+ is a byte a set holding where the layer counts that
          # set's tiles from, for sets that need different starting points (nil where they all
          # start at one); +var+ names which set is in place now. +colors+ is the whole background
          # colour table of each set's area, +color_units+ entries each, which goes in with it.
          # +routine+ is the one that brings a set in (see BackgroundDrawing#emit_set_swap_routines).
          # +areas+ is each set's area by its number (see #area_number), and +area_numbers+ the
          # same as a byte a set in the cartridge, for the set the game walked into.
          TileSetSwap = Data.define(:tiles, :at, :stride, :sets_of_maps, :char_base_table, :var,
                                    :colors, :color_units, :routine, :areas, :area_numbers)

          # The area whose colours the console's background table holds, by its number (see
          # #area_number), or NO_AREA while it holds a scene's own table. Two backgrounds that walk
          # together read one table, so the second to bring an area in finds the area's colours
          # already up and sends none (BackgroundDrawing#emit_bring_set_in). And a group a walking
          # layer borrows in one area is written back only while that area's colours are up (see
          # #walking_restore_banks): the first of two layers into an area must not write the
          # second's groups of the area it is leaving over the new one's.
          AREA_COLORS_UP = :_area_colors_up
          NO_AREA = 255

          # A number for each area of a scene's walking backgrounds, the same for every layer
          # that walks into it.
          def area_number(scene, area)
            numbers = (@area_numbers ||= {})
            numbers.fetch([scene, area]) do
              raise LoweringError, "this game walks between more areas than a byte can number" if numbers.size >= NO_AREA

              numbers[[scene, area]] = numbers.size
            end
          end

          # Does any background walk between areas, so that the background colour table in
          # place is one area's of several (see #assign_area_banks)?
          def walks_areas? = @backgrounds.values.any?(&:sets)

          # The walking backgrounds of +nodes+, which take the first area's colours back as
          # they go up as declared.
          def walking_placements(nodes) = nodes.filter_map { |node| declared_background(node)&.then { |bg| bg if bg.sets } }

          # A background of one name declared in several scenes is a declaration in each, and
          # each scene lays its own tiles, maps and colours out from the same starting place
          # (see #place_each_scene and #assign_tile_banks). So the same name can land in a
          # different place in each scene — after a scene's other backgrounds, which differ —
          # and each declaration can hold a different map or different tiles, the way a game's
          # levels each have a :world of their own. Each declaration is laid out on its own,
          # and what it puts in the cartridge is named for its scene too.
          #
          # Where +node+, one declaration, landed.
          def declared_background(node) = @declarations[[node.name, node.scene]] || @backgrounds[node.name]

          # The point of the screen the background +name+ turns about, in pixels, which is the same
          # in every line that turns it (Builder#set_background_pivot), or the screen's corner for
          # one nothing turns, whose picture is upright wherever it would turn.
          def pivot_of(name)
            turn = turn_of(name)
            turn ? [turn.around_x, turn.around_y] : [0, 0]
          end

          # The first line that turns or resizes the background +name+, or nil. Every such line
          # names the same pivot and the same point of the map.
          def turn_of(name) = turns_by_background[name]

          # Whether a line of the program sets the variable +var+.
          def sets_variable?(var) = set_variables.include?(var)

          # Each background that is turned or resized, to the first line that does it. Read from the
          # program once: it is asked for each background and at each line that puts one up.
          private def turns_by_background
            @turns_by_background ||= @program.walk.each_with_object({}) do |node, turns|
              turns[node.name] ||= node if node.kind == :affine_background
            end
          end

          private def set_variables
            @set_variables ||= @program.walk.filter_map { |node| node.var if node.kind == :set }.to_set
          end

          # Whether the program scrolls a background that turns.
          def scrolls_turning_layer?
            turning = @backgrounds.select { |_name, place| place.affine }
            @program.walk.any? { |node| node.kind == :scroll_background && turning.key?(node.name) }
          end

          # Each scene's own placement of the background +name+, by scene, for one declared in
          # several scenes; empty for every other background, which has one placement whichever
          # scene is up.
          def declarations_of(name)
            return {} unless @declared_in_several.include?(name)

            @declarations.filter_map { |(declared, scene), place| [scene, place] if declared == name }.to_h
          end

          # The other lists of colours a layer can be drawn from, for a background that was
          # told `draw_with`, and nil for every other one.
          #
          # +blob+ holds them end to end in the cartridge, a whole bank of sixteen for each list
          # and the layer's own colours last — so picking one is arithmetic on a number rather
          # than a test per list, and a number naming none of them can be answered by handing
          # over the last one instead of by branching around the write.
          #
          # A layer's tiles can be drawn from several lists, each in a group of sixteen of its
          # own, and then one version of the layer is a list for each: those sit side by side
          # in the blob, one version after another. +banks+ is the group each of the layer's
          # lists is in, in that order, which the swap writes into; +shift+ is how far apart two
          # versions are, as a power of two, so finding one is a shift rather than a multiply —
          # three lists take the room of four. +count+ is how many versions there are besides
          # its own. +at+ names the variable holding where the version it is showing now starts,
          # which is what lets a tint put the swap back after walking the whole table over it.
          #
          # A layer that walks between areas has one set of versions for each area, area after
          # area, +area_bytes+ apart (nil for every other layer). Each area hands its groups out
          # again, so a group this layer's list is in, in one area, can be another layer's in the
          # next. So +banks+ there is a list for each area, in the order of the layer's sets: the
          # groups this layer's lists are in, in that area, and the send writes the area's
          # groups only.
          BackgroundColorLists = Data.define(:blob, :banks, :count, :at, :shift, :area_bytes)

          # A background's grid of cells, for changing one of them while the game runs: how many
          # cells there are each way, and what to write into one to show a given tile. Nothing
          # else needs either, and a background that turns and resizes has no grid of this shape
          # at all — its cells hold a tile number and nothing else, so it is nil there.
          #
          # +across+ and +down+ are the map's own size, past which a cell is left alone, and +cols+
          # and +rows+ the grid it sits in, which has empty cells past a smaller map. A background
          # whose maps differ in size has no grid: it is brought into view a strip at a time.
          MapGrid = Data.define(:cols, :rows, :across, :down, :cells) do
            def holds?(col, row) = col >= 0 && col < across && row >= 0 && row < down
          end

          # What one scene needs of the tiled screen: which layers are switched on, and which
          # of the console's two arrangements this screen is — four layers that scroll, or two
          # that scroll beside one that turns and resizes.
          # +bar+ marks that a status bar is on this screen, which switches the display's second window
          # on (see BackgroundDrawing#emit_bar_registers).
          SceneScreen = Data.define(:on, :turning, :bar)

          # The priority a status bar's layer is given: the back, so every sprite is in front.
          BAR_PRIORITY = 3

          # What one scene sends as it takes over, in one place: its own tile pictures (a
          # SceneTiles for each stretch, or nil), the screen it has on (a SceneScreen, for a
          # tiled scene), its own sprite pictures (blob, at, units for each), and the blobs of its sprite colour
          # table and its background colour table (or nil). Each pass that decides one of these
          # fills in its part.
          #
          # +art+ is nil for a scene that owns no sprites, and a list — empty when there is
          # nothing to copy — for one that does, since a scene whose sprites keep one frame at
          # a time still marks its pictures as up (see Drawing#emit_scene_art_upload).
          SceneSend = Data.define(:tiles, :screen, :art, :obj_palette, :bg_palette)
          NOTHING_SENT = Ractor.make_shareable(SceneSend.new(tiles: nil, screen: nil, art: nil, obj_palette: nil,
                                                             bg_palette: nil))

          AFFINE_MAX_TILES = 256

          # The console keeps four levels of depth, and a picture can ask for more of them
          # than that. Say so in the author's own layer names — the number this refuses is
          # a hardware fact, but "BG2" is not a thing anybody wrote.
          #
          # There are only two ways to run out, so the message names the one that happened
          # rather than listing both: too much scenery, or a layer of sprites sitting
          # behind every piece of it (which needs a level of its own, above the lot).
          MAX_LEVELS = 4

          # Sprite tile memory: 32KB, holding all the sprites' tile pictures at once.
          OBJ_TILE_CAPACITY = 0x8000

          # Turning sprites (see ScreenLayout#prepare_affine). The console applies a rotation to a
          # sprite through one of 32 shared "affine" parameter groups, so at most 32
          # sprites can turn at once. To rotate, a sprite points at a group; each frame we
          # fill that group with a rotation matrix built from the angle.
          MAX_AFFINE_GROUPS = 32

          # Where a sprite's banks are kept, which entry is its own colours, and whether any entry
          # is a list that borrows its group as the game runs (see LentColors).
          RecolorBanks = Data.define(:table, :own, :lends)

          # Lists of sprite colours that borrow a group, for a game whose things between them
          # draw with more lists than the console has groups. +blob+ holds each such list's
          # colours, sixteen to a list, in the order the lists are numbered; +banks+ are the
          # groups nothing else uses in any scene, which the lists take turns in. Which list
          # holds which group is worked out as the game runs (see
          # SpriteDrawing#emit_lend_colors_routine). +families+ is the blob holding each lent
          # list's family, a word a list in the same order, or nil for a game with none (see
          # ScreenLayout#lent_families). +wearers+ is each lent list's number -> the names of the
          # sprite objects drawn with it, so a list that found no group can be told by them.
          LentColors = Data.define(:blob, :banks, :families, :wearers) do
            # Where the colours of the group lent out as number +k+ are written.
            def group_at(k) = OBJ_PALETTE + (banks[k] * PaletteBanks::BANK_SIZE * 2)

            # The variables that hold, for that group: which list holds it (-1 for none), the
            # frame it was last drawn with, and where in +blob+ its colours were read from (0
            # for none, which is how a tint putting colours back knows to leave it alone).
            def holder_var(k) = :"__lent_colors_#{k}_list"
            def last_drawn_var(k) = :"__lent_colors_#{k}_last"
            def source_var(k) = :"__lent_colors_#{k}_at"
          end

          # A sprite's table of banks holds this plus a list's number, in place of a bank, for a
          # list that borrows its group. A bank there is at most 15 shifted twelve places, so
          # the two never meet.
          LENT_MARK = 0x10000

          # Where a list of colours that changes landed (see IR::Nodes::ColorList). +blob+ is the
          # sets it can hold, laid end to end in the cartridge sixteen colours each, with the
          # colours it was declared with last; +count+ is how many sets come before those.
          # +group_at+ is where the group of sixteen its sprites read sits in the console's
          # table of sprite colours — the list's alone, since the colours are written into it
          # as the game runs. +source_var+ is the variable holding where the set in force
          # starts. +table+ is the name of the scene's table of sprite colours that holds the
          # group, written only while that table is in; nil when it is in a table nothing sends
          # again.
          ChangingColors = Data.define(:blob, :count, :group_at, :source_var, :table)

          # The backdrop, where it follows a list (IR::Nodes::ColorList#backdrop_place): +name+ is the
          # list's, and +blob+ the one colour the backdrop is in each set the list can hold, laid end
          # to end a halfword each, the colour it was declared with last, as a ChangingColors blob
          # lays its sets out; +count+ is how many come before that one.
          #
          # The console has no say in where its backdrop is: it is the first colour of the
          # background colours, always. A list's colours land in a group of sixteen of their own,
          # so the backdrop cannot read them where they are, and its colour is copied there
          # instead — one colour, from this blob, on the frame the list's own are.
          BackdropColors = Data.define(:name, :blob, :count)

          # A list of colours that changes, followed by a background drawn with several such lists
          # (IR::Nodes::Background#follows_each). The console keeps two tables of colours, one the
          # backgrounds read and one the sprites read, and a list's colours are written into a
          # group of the sprites' (ChangingColors). A background's tiles cannot read that group, so
          # the tiles drawn from the list have a group of their own in the backgrounds' table, and
          # the list's colours are copied there as well, each time the list is told what to hold.
          # That is all a console's own game does to fade a screen: it writes palette entries.
          #
          # +blob+, +count+ and +source_var+ are the list's own, as a ChangingColors has them: its
          # sets end to end sixteen colours each, the declared colours last, and the variable
          # holding where the set in force starts. So nothing of the list is kept twice, and a
          # list no sprite is drawn with still has them. +groups+ is each group to write.
          FollowedColors = Data.define(:blob, :count, :source_var, :groups)

          # One such group: where it sits in the table of background colours, and the scene its
          # background belongs to, nil for one every scene shows. Another scene's colours sit in
          # a scene's group while that scene is up.
          FollowedGroup = Data.define(:group_at, :scene)

          # The variable holding where in its blob the backdrop's colour in force is: nought until
          # the list is told anything, while the colour table already holds the declared one.
          BACKDROP_AT = :__backdrop_at

          # Where a sprite's depths are kept, and which entry is the layer it was declared in.
          # +scene_var+, where the depths differ from screen to screen, is the variable that picks
          # the screen, and the table holds +scene_count+ rows for its values and one for any other.
          LayerDepths = Data.define(:table, :own, :scene_var, :scene_count)

          # Where a sprite that can be put in and out of a see-through layer keeps the see-through
          # bit of its first word for each layer, counted as LayerDepths counts them, and which
          # entry is the layer it was declared in.
          SeeThroughPicks = Data.define(:table, :own)

          # Everything that changes between poses that are not interchangeable, one word
          # each, read by the per-frame draw.
          #
          # A uniform sprite needs none of this: its size is the same every frame, so it
          # sits in the sprite's own entry and the pose is a stride. Once the poses differ
          # in size, four things move with the pose — which tiles, what shape, what size,
          # and how far along to draw it so the picture does not shift. A pose that is
          # another one mirrored or turned UPSIDE DOWN breaks the stride too, since its tiles
          # are the pose it was turned from, and adds a bit for each way. All of it fits in
          # one word: one read a frame and some shifting, against storing every pose at the
          # biggest one's size and every turned pose a second time.
          #
          #   bits  0..9   the piece's first tile
          #        10..11  shape          12..13  size
          #        14..21  how far right   22..29  how far down (both a whole number of tiles)
          #           30   draw it mirrored, left to right
          #           31   draw it upside down
          #
          # One word per piece per pose, laid out piece first: a picture too big for one
          # object is drawn as several, and each of them reads its own row of this. Piece
          # first is what keeps the read cheap — the game's pose number is scaled by four and
          # the piece's row is a constant the build already knows, so a piece costs the same
          # one read whether it is the first or the fourth.
          POSE_MIRRORED = 1 << 30
          POSE_UPSIDE_DOWN = 1 << 31

          # Plan the screen for +program+. Everything it needs is worked out from the
          # program itself; a caller that has already collected the pictures or resolved the
          # display modes can pass them in rather than have them worked out twice. How the
          # picture stacks is always worked out here, so there is one answer to it.
          def self.plan(program, bitmaps: nil, modes: nil)
            new(program, bitmaps: bitmaps || bitmaps_of(program), modes: modes || IR::Modes.resolve(program))
          end

          # Every picture the program declares, by name — and each tile of a run the game paints
          # from a list, as the blank picture it is until the first copy, drawn from the run's
          # own colours so it gets a bank of sixteen like any tile with a list of its own.
          def self.bitmaps_of(program)
            pictures = program.walk.select { |node| node.kind == :bitmap }.to_h { |node| [node.name, Assets::Image.of(node)] }
            program.walk.select { |node| node.kind == :tile_run }.each { |run| pictures.merge!(painted_tile_pictures(run)) }
            program.walk.select { |node| node.kind == :tile_pose }.each { |pose| pictures[pose.name] = tile_pose_picture(program, pose) }
            pictures
          end

          # A pose drawn from a set of sprite tiles, as the picture everything that sizes a sprite
          # or works out its colours reads: blank, in the set's colours. Its pixels are the set's.
          def self.tile_pose_picture(program, pose)
            set = program.walk.find { |node| node.kind == :sprite_tiles && node.name == pose.tiles }
            blank_picture(pose.width, pose.height, set)
          end

          # A run's tiles, or the one picture a sprite shows, each blank until the first copy.
          def self.painted_tile_pictures(run)
            return { run.picture => blank_picture(run.width, run.height, run) } if run.picture

            blank = blank_picture(TILE_PX, TILE_PX, run)
            run.tiles.to_h { |tile| [tile, blank] }
          end

          # ...drawn from +run+'s list of colours, by its colours and its name.
          def self.blank_picture(width, height, run)
            Assets::Image.new(width: width, height: height, transparent: Graphics::Image::TRANSPARENT,
                              pixels: ([Graphics::Image::TRANSPARENT] * (width * height)).pack("v*"),
                              colors: run.colors, places: ("\x00" * (width * height)).b, colors_name: run.colors_name)
          end

          # Does this sprite turn or change size? It does unless both its angle and its size
          # are still the constants they default to. Either one being a variable (or any
          # other constant) means it goes through one of the console's rotation groups; both
          # at their defaults draws upright at its drawn size, for free.
          def self.transformed?(node) = rotates?(node) || scales?(node)

          def self.rotates?(node)
            value = const_int(node.angle)
            value.nil? || !value.zero?
          end

          def self.scales?(node) = const_int(node.scale) != Build::SCALE_ONE

          # A number settled while the program was built, or nil for one worked out as it runs.
          def self.const_int(node) = Primitives.const_int(node)

          def initialize(program, bitmaps:, modes:)
            @bitmaps = bitmaps
            @modes = modes
            # How the picture stacks: which scenery and sprites there are, in what order, and
            # how deep each sits — and the same picture cut into what can be on screen at once,
            # which is what the console's four layers and four depths actually have to cover.
            @picture = IR::Stacking.picture(program)
            @screenfuls = IR::Stacking.screenfuls(program)
            @program = program # read again for the scenes a sprite's depth table is picked by
            @blobs = {}           # cartridge data by name: colour tables, tile pictures, maps
            @codecs = {}          # names of the data that must stay unpacked in the cartridge
            @backgrounds = {}     # name -> where a background landed (see #prepare_one_background)
            @declarations = {}    # [name, scene] -> where one declaration landed (see #declared_background)
            @declared_in_several = IR::Stacking.names_in_several_scenes(@picture.scenery)
            @hardware_layers = {} # name -> which of the console's layers it uses
            @bg_shared = nil      # the one colour table and tile run every layer shares
            @objects = {}         # name -> where a sprite landed (see #object_record)
            @obj_pictures = {}    # name -> its pictures, cut and encoded
            @scene_sends = {}     # scene -> what it sends as it takes over (see SceneSend)
            @placed_fade = PlacedFade.new(@picture, program)
            @pixelation = Pixelation.new(@picture, program)
            # The lists of colours that change as the game runs, as declared; and where each
            # one a sprite draws with landed (see #place_changing_color_lists).
            @color_list_nodes = program.walk.select { |node| node.kind == :color_list }.to_h { |node| [node.name, node] }
            @color_lists = {}
            @followed_groups = {} # changing list -> the background groups that follow it (see FollowedColors)
            @followed_colors = {}
            # The sets of picture groups, and what the cartridge needs to bring each set's groups up
            # (see GroupedPictures).
            @grouped_pictures = GroupedPictures.new(program)
            @picture_group_plans = {}
            # Each tile the game paints from a list, by its picture's name -> its run; and
            # where each run landed in video memory (see #note_painted_runs).
            runs = program.walk.select { |node| node.kind == :tile_run }
            @painted_runs = runs.flat_map { |run| run.tiles.map { |tile| [tile, run] } }.to_h
            # ...and each picture a sprite shows that is painted the same way, by its name.
            @painted_pictures = runs.select(&:picture).to_h { |run| [run.picture, run] }
            @painted_vram = {}
            # The sets of sprite tiles the game loads, the poses drawn from them, and where each
            # set's room landed in video memory (see SpriteLayout#tile_set_placement).
            @sprite_tile_sets = program.walk.select { |node| node.kind == :sprite_tiles }.to_h { |node| [node.name, node] }
            @tile_poses = program.walk.select { |node| node.kind == :tile_pose }.to_h { |node| [node.name, node] }
            @sprite_tiles_vram = {}
            @handover = IR::SceneHandover.of(program) # what each scene puts up as it takes over
            @see_through = IR::SeeThrough.layers(program).map(&:name) # the layers a sprite blends in
            if Modes.draws_with_tiles?(program)
              check_stack_depth_fits!
              prepare_backgrounds(program)
            end
            # A game in a border keeps its sprites' pictures where a painted screen's do, as one with
            # a sprite over a painted screen does: the border's sprites are on every screen, painted
            # ones too, and their pictures sit at the end of that half (see BorderSprites).
            @border_tiles = program.described_console.bordered? ? BorderSprites.tiles_for(program.described_console) : 0
            @sprites_over_picture = IR::SpritesOverPicture.any?(program) || @border_tiles.positive?
            prepare_objects(program) if program.walk.any? { |node| node.kind == :object }
            @backdrop_colors = place_backdrop_colors
            @followed_colors = place_followed_colors
          end

          # Where the backdrop's colours are, in a game whose backdrop follows a list; nil otherwise.
          attr_reader :backdrop_colors

          # Each changing list a background drawn with several follows, by name (see
          # FollowedColors). Empty in a game with no such background.
          attr_reader :followed_colors

          # Lay out the sets of each list a background follows, the sprites' own blob where a
          # sprite is drawn with the list too.
          private def place_followed_colors
            @followed_groups.to_h do |name, groups|
              [name, FollowedColors.new(blob: color_sets_blob(name), count: @color_list_nodes.fetch(name).recolors.length,
                                        source_var: IR::Nodes::ColorList.source_var(name), groups: groups)]
            end
          end

          private def place_backdrop_colors
            node = @color_list_nodes.each_value.find(&:backdrop_place) or return nil

            place = node.backdrop_place
            blob = :"__backdrop_colors_#{node.name}"
            @blobs[blob] = [*node.recolors, node.colors].map { |set| set.fetch(place) & 0x7FFF }.pack("v*")
            keep_unpacked!(blob) # picked out of by a number the game works out
            BackdropColors.new(name: node.name, blob: blob, count: node.recolors.length)
          end

          # Which groups of sixteen a layer is drawing from a list of its own, so a tint that
          # walks the whole colour table can put those back rather than over: for each, where
          # the group sits, the variable holding where the layer's current version starts, how
          # far along that version this group's list is, and the scene the layer belongs to (nil
          # for one every scene shows) — since another scene's colours sit in that group while
          # that scene is up.
          #
          # A group that follows a changing list (FollowedColors) is put back the same way, from the
          # set that list holds now.
          #
          # A backdrop that follows a list is one more, last since it is the first colour of the
          # first group and a layer's group may be that one: one colour, read from its own blob.
          def bg_recolor_restore_banks
            layers = @picture.scenery.flat_map do |node|
              place = declared_background(node)
              next [] unless place&.colors
              next walking_restore_banks(node, place) if place.colors.area_bytes

              place.colors.banks.each_with_index.map do |bank, at|
                [BG_PALETTE + (bank * PaletteBanks::BANK_SIZE * 2), place.colors.at,
                 at * BackgroundDrawing::COLOR_LIST_BYTES, node.scene]
              end
            end
            layers += followed_restore_banks
            @backdrop_colors ? layers + [[BG_PALETTE, BACKDROP_AT, 0, nil, 1]] : layers
          end

          def followed_restore_banks
            @followed_colors.each_value.flat_map do |list|
              list.groups.map { |group| [group.group_at, list.source_var, 0, group.scene] }
            end
          end

          # ...and for a layer that walks between areas, the groups of each area, each with a sixth
          # part (a WalkingArea), since the group is the layer's only while the layer is in that
          # area and the area's colours are the ones up.
          def walking_restore_banks(node, place)
            place.colors.banks.each_with_index.flat_map do |groups, set|
              groups.each_with_index.map do |bank, at|
                [BG_PALETTE + (bank * PaletteBanks::BANK_SIZE * 2), place.colors.at,
                 at * BackgroundDrawing::COLOR_LIST_BYTES, node.scene, PaletteBanks::BANK_SIZE,
                 WalkingArea.new(set_var: place.sets.var, set: set, area_number: place.sets.areas[set])]
              end
            end
          end

          # Which area a walking layer's group of colours belongs to: the variable that holds which
          # set the layer is in, the number of that set, and its area's number (see AREA_COLORS_UP).
          WalkingArea = Data.define(:set_var, :set, :area_number)

          # The same for sprites: each group of sixteen that a list of colours which changes is
          # written into, in the same four parts, so whatever rewrites the sprite colours — a
          # tint, a scene sending its own — can put the set in force back.
          def obj_recolor_restore_banks
            lent = @lending ? @lending.banks.each_index.map { |k| [@lending.group_at(k), @lending.source_var(k), 0, nil] } : []
            own = @color_lists.each_value.map { |list| [list.group_at, list.source_var, 0, list.table] }
            own + lent
          end

          attr_reader :color_lists # name -> where a changing list of sprite colours landed (see ChangingColors)
          attr_reader :lending # where groups lent to lists come from, or nil when every list has its own (see LentColors)

          attr_reader :picture, :screenfuls # how the picture stacks, whole and one screen at a time

          # Does the game show a sprite over a painted screen (`sprite ..., over_picture: true`)?
          # Then the sprite layer is on there, and every sprite picture is kept in the half of
          # sprite memory a painted picture never reaches (see SPRITE_TILES_UNDER_PICTURE).
          def sprites_over_picture? = @sprites_over_picture
          attr_reader :handover # what each scene puts up as it takes over (see IR::SceneHandover)

          # The backgrounds every screen shows that can be down when a screen drawn from tiles comes
          # up: those whose line runs after the setting up, in a game that also has a painted screen
          # (see BackgroundDrawing::LAYERS_NOT_UP).
          def late_backgrounds
            @late_backgrounds ||=
              if @modes.crosses_display_systems?
                handover.always_up.scenery.select { handover.line_can_run_late?(it) && declared_background(it) }
              else
                []
              end
          end
          attr_reader :backgrounds, :hardware_layers, :bg_shared, :vram,
                      :objects, :obj_pictures, :sprite_art, :placed_fade, :pixelation,
                      :obj_palette_blob, :obj_palette_units, :blobs, :codecs,
                      :painted_vram, # run of painted tiles -> where it sits in video memory (see #note_painted_runs)
                      :sprite_tiles_vram # set of sprite tiles -> where its room sits in video memory

          # What +scene+ sends as it takes over (see SceneSend). A scene with nothing of its
          # own, or no scene at all, sends nothing.
          def scene_send(scene) = @scene_sends.fetch(scene, NOTHING_SENT)

          # +scene+'s SceneCopy: whether it is left in memory as others are copied in (#scene_copies).
          def scene_copy(scene) = scene_copies.fetch(scene, SceneCopy.new(bit: nil, replaces: 0))

          # Is any scene left in memory as others are copied in?
          def keeps_scene_copies? = scene_copies.each_value.any?(&:bit)

          # Each pool whose poses go into sprite memory as they are first shown, by the blob of its
          # pictures (see PoseSends). Empty in a game with none.
          def pools_sending_poses = @pools_sending_poses || {}

          # ...the ones +scene+ owns, whose record of what has been sent goes back to nothing as it
          # takes over.
          def pools_sending_poses_in(scene) = pools_sending_poses.each_value.select { |pool| pool.scene == scene }

          # Every set of rooms that sprites kept to one frame share (see SpriteLayout::SharedRooms).
          # Empty in a game with none.
          def shared_rooms = @sprite_art&.shared_rooms || []

          # Do the tiled scenes want different layers on? Only then does each scene tell the
          # display which, as it takes over (see #scene_screens_for).
          def layers_differ_by_scene? = @scene_sends.each_value.filter_map(&:screen).uniq.size > 1

          # Does the game ever switch the background layers off to send them something, a scene's
          # scenery or its own sprite pictures as it takes over (a painted scene's too), or a set of
          # tiles a background walks to, and on again after? (See BackgroundDrawing::LAYERS_HELD.)
          def layers_off_while_sending? = walks_areas? || @scene_sends.each_value.any? { |send| send.screen || send.art }

          # The screen of the first tiled scene declared — the one boot sets up where the
          # scenes differ (see Drawing#first_scene_layers).
          def first_scene_screen = @scene_sends.each_value.find(&:screen)&.screen

          # Does any scene own sprites of its own? Then a scene's sprite pictures are marked
          # as up or not as scenes take turns, even for a scene with nothing to send.
          def scene_art? = @scene_sends.each_value.any?(&:art)

          # What the cartridge needs to bring each set of picture groups up, by the set's name.
          attr_reader :picture_group_plans

          # Does any scene send a sprite colour table of its own?
          def scene_obj_palettes? = @scene_sends.each_value.any?(&:obj_palette)

          # A scene whose sprite colour table goes in where the frame's sprites are written, picked
          # by +value+ in the variable that picks it, and the table's blob.
          ScenePickedColors = Data.define(:scene, :value, :blob)

          # The sprite color tables a build takes: the table each scene's sprites read, with every
          # screen's under nil, and the name each scene's table is sent under as it is entered.
          ObjectTables = Data.define(:banks, :sent)

          # The sprite colour tables sent with the sprites (see
          # SpriteDrawing#emit_scene_colors_on_change), and the one variable that picks their scenes.
          # Only in a game whose loop writes the frame's sprites, and where every scene sending a
          # table of its own is reached one way: by one clause of a scene dispatch on that one variable,
          # and by nothing else. There the variable says which scene's sprites are up, so it can say
          # which table goes in. A scene also called by name, or picked by a second variable, is up
          # when the variable does not say so, and two variables could each send a table over the
          # other's; such a game keeps sending each table as its scene takes over. nil then.
          ScenesPicked = Data.define(:state, :picks)

          def scene_colors_picker
            return @scene_colors_picker if defined?(@scene_colors_picker)

            @scene_colors_picker = find_picked_color_scenes
          end

          # Does +scene+'s sprite colour table go in with the sprites (#scene_colors_picker),
          # rather than as the scene takes over?
          def scene_colors_picked?(scene) = scene_colors_picker&.picks&.any? { |pick| pick.scene == scene } || false

          def find_picked_color_scenes
            return nil unless scene_obj_palettes? && @program.walk.any? { |node| node.kind == :present_objects }

            colored = @scene_sends.select { |_scene, send| send.obj_palette }
            reached = scene_reaches
            return nil unless colored.each_key.all? { |scene| reached[scene].one? && reached[scene].first }

            states = colored.each_key.map { |scene| reached[scene].first.first }.uniq
            return nil unless states.one?

            picks = colored.map do |scene, send|
              ScenePickedColors.new(scene: scene, value: reached[scene].first.last, blob: send.obj_palette)
            end
            ScenesPicked.new(state: states.first, picks: picks)
          end

          # Every way each scene is reached: [variable, value] for each scene dispatch clause naming it,
          # nil for each call by name. With +skip_unreached+, an arm whose scene the variable never
          # holds the name of is left out.
          def scene_reaches(skip_unreached: false)
            @program.walk.each_with_object(Hash.new { |hash, scene| hash[scene] = [] }) do |node, reached|
              case node.kind
              when :case
                node.clauses.each do |value, target|
                  reached[target] << [node.var, value] unless skip_unreached && node.unreached_scenes&.include?(target)
                end
              when :call then reached[node.target] << nil
              when :call_one_of then node.targets.each { |target| reached[target] << nil }
              end
            end
          end

          # Does any scene send a background colour table of its own as it takes over?
          def scene_bg_palettes? = @scene_sends.each_value.any?(&:bg_palette)

          # Which row of the console's table each sprite is given, and which take turns at rows
          # with another scene's (see IR::SpriteRows).
          def sprite_rows = @sprite_rows

          # How many more of the console's 128 places the twins holding a placed fade off some
          # sprites take.
          def twin_object_count = @placed_fade.places_spent { |name| @obj_pictures.fetch(name).pieces }

          # The sprites whose rows of the console's table have to be written every frame, even
          # when nothing in the program moves them. There are two, and both are this layout's
          # own doing:
          #
          #   A sprite that keeps one frame at a time copies its pictures into its room as the
          #   frame is drawn, and the scene it belongs to marks that room empty again as it
          #   takes over — later in the same frame. Written once, the copy would be undone and
          #   never made again, so the sprite would draw whatever tiles were left there.
          #
          #   A sprite kept out of a placed fade has a twin standing over it, and where the
          #   fade sits in the stack is a number the game moves. The twin is filled in from the
          #   sprite's own numbers on the way past, so it can only be written when the sprite
          #   is.
          #
          #   A sprite drawn with a list that borrows its group shows it still needs the group by
          #   being written: a group nothing was drawn with on the frame before is free to lend
          #   to another list (see SpriteDrawing#emit_lend_colors_routine).
          def written_every_frame
            @objects.each_key.select do |name|
              object = @objects[name]
              object.frames || @placed_fade.fade_window_for(name) || object.recolor_banks&.lends
            end
          end

          # Where each piece of a sprite stands, pose by pose: for every pose, one
          # [x, y, width, height, mirrored, upside_down] per piece, measured from the corner of the canvas
          # the art was drawn on.
          #
          # Read back out of what the console will actually be given — the per-pose words for a
          # sprite whose poses differ, the sprite's own size and offset for one whose poses all
          # came out alike — rather than out of the cut that produced them, so a word packed
          # wrong shows up here as a piece standing in the wrong place.
          def pieces_of(name)
            sprite = @objects.fetch(name)
            unless sprite.pose_words
              size = OBJ_SIZES.key([sprite.attr0_base >> 14, sprite.attr1_base >> 14])
              return Array.new(sprite.pose_count) { [[sprite.offset_x, sprite.offset_y, *size, false, false]] }
            end

            (0...sprite.pose_count).map do |pose|
              (0...sprite.pieces).map do |piece|
                word = sprite.pose_words.fetch((piece * sprite.pose_count) + pose)
                size = OBJ_SIZES.key([(word >> 10) & 3, (word >> 12) & 3])
                [*decode_pose_offset(word), *size, word.anybits?(POSE_MIRRORED), word.anybits?(POSE_UPSIDE_DOWN)]
              end
            end
          end

          # How many rows of the sprite table the build handed out, the fade windows' twins among
          # them: more than the console's 128 is a game that keeps its rows in a bigger copy of
          # the table (see SpriteDrawing::HeldTable). Nought for a game with no sprites.
          def sprite_table_rows = @sprite_table_rows || 0

          # Which place of the sprite table each declared sprite was given.
          #
          # The console composes the picture from a table of 128 sprites, and each row of it is known
          # by its place — a number the build handed out and the author never saw (a game
          # with more than 128 keeps them in a bigger copy, and its places count there). So a
          # cartridge that did not carry this can be asked where its sprites are and cannot say
          # which of the answers is the hero.
          #
          # Several places under one name is the ordinary case twice over. A picture too large
          # for the console to draw in one go is cut up, and the pieces stand shoulder to
          # shoulder from its first place; and every slot of a pool is a sprite of its own, all
          # of them the one thing the author declared. Both come back as the whole run of places
          # under that name, which is what somebody asking where a thing is wants.
          #
          # Keyed on the name the author wrote. The program's own names for these are handed out
          # as it is built, so they mean nothing to anybody, and a sprite drawn for something the
          # author named nothing (a letter of text) is left out rather than given one.
          def sprite_slots
            each_built_sprite.each_with_object({}) do |(node, sprite), places|
              next unless node.declared

              (places[node.declared] ||= []).concat((sprite.slot...(sprite.slot + sprite.pieces)).to_a)
            end
          end

          # Every sprite the picture declares, paired with the record the build made of it — what
          # the three reports below all walk. Nothing at all for a program that draws no picture.
          def each_built_sprite
            return to_enum(:each_built_sprite) unless block_given?
            return if @picture.nil?

            @picture.objects.each { |node| yield node, @objects[node.name] }
          end

          # How far along the build moved each of a sprite's stored poses.
          #
          # A pose is kept trimmed to the part of its canvas that actually draws something, and
          # the sprite is told to stand that much further along so the picture does not move (see
          # SpriteCut#pose_box). A pose drawn backwards is trimmed from the other side, so it
          # stands a different amount further along again. Both are this backend's own doing, so
          # a place read back off the console is that much past the corner of the picture — right
          # for a sprite facing one way and wrong for the same sprite facing the other, which is
          # the worst way for a number to be wrong.
          #
          # Keyed by the place in the console's table — which is the one thing a row of that table
          # holds about itself that is its own — and then by whatever tells that place's poses apart
          # (see #pose_key, which is where the two answers to that are).
          #
          # The place has to be the outer key rather than the sprite's name, because a picture
          # cut into pieces can hold the same tiles in more than one of them (a wide plain wall
          # is the easy case) and those pieces stand at different distances.
          def sprite_offsets
            each_built_sprite.each_with_object({}) do |(_node, sprite), moved|
              sprite.pieces.times { |piece| moved[sprite.slot + piece] = pose_offsets(sprite, piece) }
            end
          end

          # Which picture each sprite's first place is showing, by the name the game gave it.
          #
          # Keyed as #sprite_offsets is, by the place in the console's table and then by what tells
          # that place's poses apart (#pose_key), so a row read back off the console finds its
          # picture the way it finds how far it was moved. Only a sprite's first place is here: a
          # picture cut into pieces is one picture, named once. Two poses stored as one picture
          # facing one way are one key, and the first of them names it.
          def shown_picture_names
            each_built_sprite.each_with_object({}) do |(node, sprite), named|
              named[sprite.slot] = pose_pictures(node, sprite)
            end
          end

          # The keys of #sprite_offsets that more than one pose answers to at different distances,
          # each with the poses it could be (see Cartridge::BuildRecord#sprite_pose_choices). Keyed
          # as #sprite_offsets is; a place with no such key is left out.
          def sprite_pose_choices
            each_built_sprite.each_with_object({}) do |(node, sprite), choices|
              sprite.pieces.times do |piece|
                found = pose_choices(node, sprite, piece)
                choices[sprite.slot + piece] = found if found
              end
            end
          end

          # Which sprite is in a place sprites of several scenes take turns at (see
          # Cartridge::BuildRecord#sprite_turns). The block gives the address of what the
          # variable picking the scenes held when the table was last written for a change of
          # scene, and of the pose a sprite keeping one frame at a time is showing.
          def sprite_turns(&address_of)
            keys = @sprite_rows&.keys || {}
            each_built_sprite.each_with_object({}) do |(node, sprite), turns|
              state, value = keys[node.name]
              next if state.nil? || node.declared.nil?

              at = address_of.call(SpriteDrawing.scene_rows_hidden_for(state)) or next
              pose_var = sprite.frames && address_of.call(sprite.resident_frame_var)
              sprite.pieces.times do |piece|
                (turns[sprite.slot + piece] ||= []) << VBlank::Cartridge::BuildRecord::SpriteTurn.new(
                  at: at, value: value, name: node.declared, offsets: pose_offsets(sprite, piece), pose_var: pose_var,
                  pictures: piece.zero? ? pose_pictures(node, sprite) : {},
                  choices: pose_choices(node, sprite, piece)
                )
              end
            end
          end

          # What the pictures cost in video memory, and what storing them the small way saved.
          #
          # The console keeps sprite pictures in 32K and background tiles in a block of their
          # own, and a game that outgrows either gets a build error rather than a slow frame. So
          # what is worth reporting is the room left — and, since the framework chose the
          # storage without being asked, how much of that room the choice bought back. A build
          # with no sprites and no tiles has nothing to say and reports nothing.
          def video_memory_report
            return nil if @objects.empty? && @backgrounds.empty?

            VBlank::Diagnostics::VideoMemory.new(sprites: sprite_memory_report, tiles: tile_memory_report,
                                     objects: object_count_report)
          end

          private

          def const_int(node) = self.class.const_int(node)
          def object_transformed?(node) = self.class.transformed?(node)
          def object_scales?(node) = self.class.scales?(node)

          # Is this sprite in a layer the program sees through, in every layer it can be put in? Then
          # its own table entry marks it so, and the display blends it with what is behind it.
          def see_through_object?(node) = sprite_layers(node).all? { |layer| @see_through.include?(layer) }

          # The layers a sprite can be in, counted as #layer_depth_row counts them: each it can be put
          # in, then the one it was declared in.
          def sprite_layers(node) = [*node.layers, node.layer]

          # The see-through bit of a sprite's first word for each layer it can be in, for a sprite put
          # in and out of a see-through layer as the game runs, or nil for one whose bit is the same in
          # every layer (#see_through_object?). The bit is the display's own: it blends that sprite
          # with what is behind it, so moving the sprite out of the layer is clearing it.
          def sprite_see_through_table(node)
            words = sprite_layers(node).map { |layer| @see_through.include?(layer) ? LayerBlend::OBJ_SEMI_TRANSPARENT : 0 }
            return nil if words.uniq.one?

            blob = :"__see_through_picks_#{words.join('_')}"
            @blobs[blob] = words.pack("V*")
            keep_unpacked!(blob) # read from the middle, by the layer the game picked
            SeeThroughPicks.new(table: blob, own: node.layers.length)
          end

          # Turn the tiled backgrounds into the data tile hardware reads — one shared color
          # palette, the tile pictures, and a map per layer — and stash them as ROM blobs
          # uploaded at startup. Done up front (after every tile image is collected) so the
          # addresses exist before the code refers to them. emit_background (in Drawing) is
          # the run-time half.
          def prepare_backgrounds(program)
            # Back to front. A layer can put a background behind one declared before it,
            # and this order becomes the hardware layer number, which is the paint order —
            # so it has to be settled here, before any layer is given a number.
            #
            # A `screen :rotozoom` background lives on its own rotate/scale layer (BG2) —
            # a different pair of hardware layers from the four `screen :tiled` scrolls on
            # — so it's set aside from the regular stack rather than counted against it.
            check_layers_fit!(program)
            affine_nodes, regular_nodes = @picture.scenery.partition(&:affine)

            banks, big = assign_tile_banks(regular_nodes, affine_nodes)

            slots = layer_slots
            scene_screens_for(slots).each { |scene, screen| record_scene_send(scene, screen: screen) }
            everywhere = place_shared_scenery(slots, banks, big)
            fullest = place_each_scene(everywhere, slots, banks, big)

            # Which layer each background ended up on, for everything that has to name one by
            # number afterwards. The blend unit is the only such thing today, and it cannot
            # work it out for itself: the number is not where the background sits in the
            # program, it is what was free on the screen the background belongs to.
            @hardware_layers = @backgrounds.transform_values(&:bg)

            # The first colour of the table is the backdrop, shown wherever nothing is drawn: the
            # game's in the table every scene shows, and each scene's own in the table it sends.
            handover = backdrops
            colors = with_backdrop(banks.entries, handover.game_backdrop)
            @blobs[BG_SHARED_PAL] = colors.pack("v*")
            # ...and the table each scene with backgrounds of its own sends as it takes over.
            banks.scenes.each_with_index do |scene, index|
              blob = :"__bg_palette_scene_#{index}"
              @blobs[blob] = with_backdrop(banks.table(scene), handover.arrival(scene).backdrop).pack("v*")
              keep_unpacked!(blob)
              record_scene_send(scene, bg_palette: blob)
            end
            @blobs[BG_SHARED_CHAR] = everywhere.bytes
            @vram = fullest.vram # what the report reads the room left out of
            @bg_shared = shared_scenery_summary(regular_nodes + affine_nodes, big, colors, boot: everywhere, fullest: fullest)
          end

          # A table of background colours with +backdrop+ in its first place, where the console keeps
          # the colour it shows wherever nothing is drawn. A backdrop that follows a list (nil here)
          # is put there as the table goes in (PaletteTint#emit_recolored_banks), and the table
          # holds the game's meanwhile.
          def with_backdrop(table, backdrop) = [backdrop || backdrops.game_backdrop, *table.drop(1)]

          # Which backdrop each scene shows (IR::SceneHandover#arrival, #game_backdrop).
          def backdrops = @backdrops ||= IR::SceneHandover.of(@program)

          # Does the game hold a background to a box (`show_only_inside`), which takes the display's
          # second window (see BackgroundDrawing#emit_box_background)? A line that only ever shows a
          # background everywhere (held 0, written in the program) needs no window, as
          # Checks::BoxedBackgroundCannotShare says, and nor does one only ever hidden whole.
          def boxes_backgrounds?
            return @boxes_backgrounds unless @boxes_backgrounds.nil?

            @boxes_backgrounds = @program.walk.any? { |node| node.kind == :box_background && node.in_part? }
          end
          public :boxes_backgrounds?

          # Does the game hide a background whole (`hide`), which switches its layer off in the
          # display's settings (see BackgroundDrawing#emit_layer_switch)?
          def hides_layers?
            return @hides_layers unless @hides_layers.nil?

            @hides_layers = @program.walk.any? { |node| node.kind == :box_background && node.hides_whole? }
          end
          public :hides_layers?

          # Fill in part of what +scene+ sends as it takes over.
          def record_scene_send(scene, **part) = @scene_sends[scene] = scene_send(scene).with(**part)

          # Where a scene's own tile pictures are sent as it takes over: the blob holding them,
          # how far into video memory they go, and how many halfwords that is. A scene sends a
          # list of these, one for each stretch of its room that holds something, so the copy
          # skips the gaps no map names (see BackgroundTiles#stretches). Only scenes with
          # pictures of their own are here.
          SceneTiles = Data.define(:blob, :offset, :units)

          # Where a run of painted tiles sits: how far into video memory it starts, how many
          # bytes it takes, and the list its pixels are copied from.
          #
          # +places+ is where it starts on each screen that shows it, by scene (nil for one
          # every screen shows). Scenes lay their own tiles out from the same starting point,
          # so a run shown in two of them can land in two places, and the place a run has in
          # one scene is some other picture's in the next. So +at+ is set only for a run every
          # screen shows, which sits in one place throughout; for a run that belongs to scenes
          # it is nil, and the copy reads where it goes from a variable each scene sets as it
          # runs (see Drawing#emit_painted_run_places).
          #
          # +walk+ is for a run in a background that walks between areas (see WalkingRun): where it
          # sits changes with the set of tiles in place, so it moves wherever it is shown.
          #
          # +held_in+ is the table of a group of `tile_pictures`, whose bytes come straight from the
          # cartridge (see .held_var), and nil for a run painted from its list.
          PaintedRun = Data.define(:at, :bytes, :list, :what, :places, :walk, :held_in) do
            # +earlier+ is what was noted for the run before, if anything: one more screen's
            # place is added to its places.
            def self.with_place(earlier, scene:, at:, walk: nil, held_in: nil, **rest)
              places = (earlier&.places || {}).merge(scene => at)
              new(at: places.key?(nil) && !walk ? at : nil, places: places, walk: walk, held_in: held_in, **rest)
            end

            # The variable a group of `tile_pictures` keeps the place of its picture in, in the cartridge.
            def self.held_var(name) = :"__painted_#{name}_from"

            # Is it shown on +scene+'s screen?
            def shown_in?(scene) = places.key?(scene) || places.key?(nil)

            # The variable a run that moves keeps its address in: where it sits on the screen
            # up now, as a whole address, or 0 on a screen that does not show it.
            def self.place_var(name) = :"__painted_#{name}_at"

            def moves? = at.nil?
          end

          # A run of painted tiles in a background that walks between areas. Each set of tiles lays
          # the room out afresh, so the run sits somewhere else in each, or nowhere in a set
          # that leaves it out. +table+ is a word for each set, the address the run starts at, or
          # 0; +var+ names which set is in place.
          WalkingRun = Data.define(:table, :var)

          # The scenery every screen shows goes in first, and stays for the whole game: its
          # pictures are sent at boot and its maps are set up once. What it takes is what
          # each scene has left.
          def place_shared_scenery(slots, banks, big)
            store = BackgroundTiles.new(vram: TileVram.new)
            place_scenery(store, @picture.scenery.reject(&:scene), slots, banks, big)
            store
          end

          # Then each scene's own, in the same room as every other scene's.
          #
          # This is what makes the budget one scene's rather than the whole game's, the way
          # it already is for sprite pictures. Two scenes are never on screen together, so
          # each goes on from what every screen shows and puts its pictures and maps in the
          # same place the others put theirs — and sends its pictures in as it takes over
          # (see Drawing#emit_scene_scenery), which is also when its maps are sent. A picture
          # every screen already has is shared rather than sent again, since that part of the
          # memory never changes hands.
          #
          # Returns the tile run of the screen that holds the most, which is what the report
          # has to say about: that one is the budget.
          def place_each_scene(everywhere, slots, banks, big)
            shared = everywhere.bytes.bytesize
            fullest = everywhere
            @picture.scenery.filter_map(&:scene).uniq.each_with_index do |scene, index|
              store = everywhere.dup
              place_scenery(store, @picture.scenery.select { |node| node.scene == scene }, slots, banks, big, scene: scene)
              sends = store.stretches(shared).each_with_index.map do |(offset, own), part|
                blob = part.zero? ? :"__bg_scene_tiles_#{index}" : :"__bg_scene_tiles_#{index}_#{part}"
                @blobs[blob] = own
                keep_unpacked!(blob)
                SceneTiles.new(blob: blob, offset: offset, units: own.bytesize / 2)
              end
              record_scene_send(scene, tiles: sends) unless sends.empty?
              fullest = store if store.vram.free_bytes < fullest.vram.free_bytes
            end
            fullest
          end

          # Put +nodes+ in video memory — into +store+, the tile pictures and maps of the
          # screen they are on — the scrolling ones before any that turn. A screen whose
          # scenery does not fit is refused naming its scene, and counting what every screen
          # shows with it, since that is part of what the scene has to fit beside.
          def place_scenery(store, nodes, slots, banks, big, scene: nil)
            nodes.reject(&:affine).each { |node| prepare_one_background(store, node, slots.fetch(node.name), banks, big) }
            nodes.select(&:affine).each { |node| prepare_affine_background(store, node, banks) }
          rescue TileVram::Full => e
            raise LoweringError, tiles_overflow_message(e, @picture.scenery.reject(&:scene) + nodes, scene)
          end

          # Which of the console's four scrolling layers each background gets.
          #
          # A layer is spent while something is being drawn, so the four have to cover one
          # screenful and never the whole program: two scenes that take turns can have four
          # backgrounds each, because the console is only ever holding one scene's.
          #
          # Which layer a background sits on is not what puts it in front, and that is what
          # makes this straightforward. Paint order is a separate field of the layer's own
          # settings — its priority — so a slot is only a set of registers to use, free to be
          # handed out in whatever order suits, while the picture's order is carried by the
          # priority (see #hardware_priority, which reads the screenful's own depths).
          #
          # Scenery every screen shows is pinned the first time it is seen and keeps that
          # slot throughout, because nothing re-points it as scenes come and go. Each scene's
          # own backgrounds then take whatever is left, which is why a scene can have four
          # only when there is no always-there scenery beside them.
          #
          # There is always a slot to hand out, because #check_layers_fit! has already refused
          # a screenful asking for more than there are. It runs first for that reason.
          #
          # Two backgrounds at one level are the exception to "a slot is only registers". They
          # get the same priority, and the console then draws the lower-numbered layer in
          # front. So the backgrounds of a level take their slots front first, and the front one
          # gets the lower number.
          def layer_slots
            slots = {}
            @screenfuls.each do |screenful|
              free = scrolling_slots(screenful) - screenful.scrolling.filter_map { |node| slots[node.name] }
              front_first_within_levels(screenful).each { |node| slots[node.name] ||= free.shift }
              refuse_shared_level_slots!(screenful, slots)
            end
            slots
          end

          # +screenful+'s scrolling backgrounds back to front, but front first among the ones
          # that share a level.
          def front_first_within_levels(screenful)
            screenful.scrolling.chunk_while { |a, b| level_of(screenful, a) == level_of(screenful, b) }
                     .flat_map(&:reverse)
          end

          def level_of(screenful, node) = node.bar? ? nil : screenful.depths.of_scenery(node)

          # A background every screen shows keeps the slot it was given first, so on another
          # screen it can have a higher number than the background in front of it at the same
          # level, and be drawn in front of it.
          def refuse_shared_level_slots!(screenful, slots)
            screenful.scrolling.each_cons(2) do |back, front|
              next if back.bar? || level_of(screenful, back) != level_of(screenful, front)
              next if slots.fetch(front.name) < slots.fetch(back.name)

              raise LoweringError,
                    "#{whose_picture(screenful)} puts the backgrounds :#{back.name} and :#{front.name} at " \
                    "one level, and the console cannot draw :#{front.name} in front of :#{back.name} there. " \
                    "A background that every scene shows keeps its place in every scene. To fix this, " \
                    "declare both backgrounds in the same scene, or do not share the level."
            end
          end

          # The slots a screenful has to hand out — the same counts the check above refuses
          # against, read from the same place (the Advance's description) so the two cannot
          # drift apart.
          #
          # A screen holding a background that turns has fewer, and they are not the same
          # ones: the console gives its rotate hardware to a particular layer (AFFINE_BG) and
          # the arrangement that provides it leaves only the two below that one scrolling.
          def scrolling_slots(screenful)
            most = Console::ADVANCE.scrolling_backgrounds(turning: screenful.turning_on_tiled_screen(@modes).any?)
            (0...most).to_a
          end

          # What each scene tells the display — and this is the half that has to happen while
          # the game runs, where the numbering above is settled during the build.
          #
          # Both were settled once for the whole program, from every background in it. That
          # was right while every background had a layer of its own and one arrangement held
          # the lot. Now that scenes share them, neither is:
          #
          #   A scene that uses fewer layers than the one before it left the extra ones
          #   switched on and still pointed at the last scene's maps, so walking out of a
          #   parallax field into a plain room showed the field's far layers through the
          #   room's floor.
          #
          #   A scene that turns nothing was still put in the arrangement that holds a turning
          #   layer, because some other scene turned one — and that arrangement has only two
          #   scrolling layers, so a game could not have a title screen with something flying
          #   at the player AND a game played on four layers. The console is told which
          #   arrangement it is in as each screen is set up, so this is simply what it is for.
          #
          # Nothing is emitted for a program whose scenes all want the same screen, which is
          # every program with no scene-owned scenery and most of those that have it (see
          # #layers_differ_by_scene?). Returns each tiled scene's screen.
          def scene_screens_for(slots)
            wanted = @screenfuls.reject { |s| s.scene.nil? }.to_h do |screenful|
              [screenful.scene, scene_screen(screenful, slots)]
            end
            wanted.select { |scene, _| @modes.func_mode[scene] == IR::Modes::TILED }
          end

          # A turning background is always on the layer the console keeps that hardware on,
          # so it is switched on beside this screen's scrolling ones rather than taking one
          # of their slots — which is also why it does not count against them.
          def scene_screen(screenful, slots)
            turning = screenful.turning_on_tiled_screen(@modes).any?
            on = screenful.scrolling.filter_map { |node| slots[node.name] }
            on += [AFFINE_BG] if turning
            SceneScreen.new(on: on, turning: turning, bar: screenful.scenery.any?(&:bar?))
          end

          # Do the declared layers fit an arrangement the console has? A layer that did not
          # fit would simply not be drawn, and a picture missing one layer reads as a bug in
          # the art rather than as a budget — so lowering stops rather than dropping it.
          #
          # The rule and its wording live with the guardrail of the same name, because the
          # question is answerable from the program long before any of this runs and an
          # author should hear it then. This stays as the lowering's own invariant: a
          # program that reached a backend without passing the guardrails still cannot
          # build a cartridge with a layer quietly missing from it.
          def check_layers_fit!(program)
            refusal = Guardrails::Checks::LayerRefusals.message(program) ||
                      Guardrails::Checks::SeeThroughPerScreen.new.refusal_message(program)
            raise LoweringError, refusal if refusal
          end

          # Sort every tile of every layer into the color table they all read from.
          #
          # A layer is stored one way or the other as a WHOLE — that is one bit in the
          # layer's own settings — but within a small-storage layer each tile names which
          # bank of sixteen it draws from. So a tileset of hundreds of colors still stores
          # small, as long as no single 8x8 tile needs more than fifteen at once, which is
          # almost always true and is why this is worth doing.
          #
          # A layer with even one tile past that keeps the big storage, and then all of its
          # tiles read across the whole table together — so it is handed in as one picture
          # rather than as its tiles.
          #
          # A `screen :rotozoom` layer is always big: its map is one byte a cell, with no
          # room to name a bank. That is the console, not a choice.
          #
          # A background that walks between areas takes its colours a different way, since an
          # area's colours go in with its tiles (see #assign_area_banks).
          #
          # Each scene's colours are its own, the way its tile pictures are (see #place_each_scene).
          # Two scenes are never on screen together, so the colours every scene shows are laid
          # out first and keep their place throughout, and each scene's own go on from them into
          # the room the other scenes use too; a scene sends its table as it takes over. So a
          # title whose light rays keep a group to themselves and a room that fills every other
          # group fit, where one table for the whole game would not.
          def assign_tile_banks(regular_nodes, affine_nodes)
            (regular_nodes + affine_nodes).each { |node| validate_tile_sizes!(node.name, node.tiles) }
            walking, staying = regular_nodes.partition(&:several_sets?)
            refuse_walking_everywhere_and_in_scene!(walking)
            return one_table_for_every_scene(walking, staying, affine_nodes) if !walking.empty? && walking.first.scene.nil?

            shared, big = assign_fixed_tile_banks(staying.reject(&:scene), affine_nodes.reject(&:scene))
            by_scene = { nil => shared }
            (regular_nodes + affine_nodes).filter_map(&:scene).uniq.each do |scene|
              own, own_big = assign_fixed_tile_banks(staying.select { |node| node.scene == scene },
                                                     affine_nodes.select { |node| node.scene == scene },
                                                     after: shared, scene: scene)
              by_scene[scene] = own
              big += own_big
            end
            # Each scene's walking backgrounds lay their areas' colours out in that scene's own
            # table, past its other colours, and send them as they walk: one scene's areas are
            # never up beside another's.
            walking.group_by(&:scene).each do |scene, nodes|
              by_scene[scene] = assign_area_banks(nodes, by_scene.fetch(scene))
            end
            [SceneBanks.new(by_scene: by_scene), big]
          end

          # One table for the whole game, for one whose walking backgrounds every scene shows. An
          # area's colours are up in every scene then, and each area lays its colours out in the
          # room after what never changes — the same room a scene's own colours would take. So a
          # scene's colours go in that one table beside every area's, as they all did before
          # scenes had tables of their own.
          def one_table_for_every_scene(walking, staying, affine_nodes)
            fixed, big = assign_fixed_tile_banks(staying, affine_nodes)
            areas = assign_area_banks(walking, fixed)
            [SceneBanks.new(by_scene: { nil => areas }), big]
          end

          # Backgrounds that walk between areas on every screen lay their areas' colours out in the one
          # table every screen shows, where a scene's own walking backgrounds would lay theirs too. So
          # walking backgrounds are on every screen or in scenes, not both.
          def refuse_walking_everywhere_and_in_scene!(walking)
            everywhere = walking.find { |node| node.scene.nil? }
            other = everywhere && walking.find(&:scene)
            return unless other

            raise LoweringError,
                  "background :#{everywhere.name} walks between areas on every screen, and background :#{other.name} " \
                  "walks between areas in the scene :#{IR::Modes.strip_scene_prefix(other.scene)}. On the Advance, " \
                  "the colors of their areas cannot be kept at the same time. To fix this, declare " \
                  ":#{everywhere.name} in each scene that shows it."
          end

          # How a message names +scene+: "the scene :title", or +otherwise+ for the scenery every
          # scene shows.
          def scene_phrase(scene, otherwise) = scene ? "the scene :#{IR::Modes.strip_scene_prefix(scene)}" : otherwise

          # Where a background tile's colours are, in a game whose scenes each have a table of
          # background colours: the table of the scene the tile's background belongs to, which
          # goes on from the one every scene shows. +by_scene+ holds one table per scene, the
          # one every scene shows under nil; a scene whose backgrounds walk between areas holds
          # its AreaBanks there.
          #
          # Every table comes out the same length (#units), so the one in the console can be
          # walked with one count whichever it is, as the sprite tables are.
          class SceneBanks
            def initialize(by_scene:)
              @by_scene = by_scene
            end

            def placement(key) = table_of(key).placement(key)
            def known?(key) = table_of(key).known?(key)

            # The table at power-on: the one every scene shows.
            def entries = table(nil)

            # The scenes that have colours of their own to send.
            def scenes = @by_scene.keys.compact

            # One scene's whole table, padded to #units.
            def table(scene) = padded(@by_scene.fetch(scene).entries)

            # One area's whole table, padded to #units, for +scene+, which walks between areas (nil
            # for walking backgrounds every scene shows).
            def area_entries(area, scene) = padded(@by_scene.fetch(scene).area_entries(area))

            # An area's table is already as long as the longest area's, so a walking scene's
            # first table speaks for all of them.
            def units = @by_scene.values.map { |banks| banks.entries.size }.max

            private

            def padded(entries) = entries + ([0] * (units - entries.size))

            # A tile's key ends with the scene its background was declared in (see
            # ScreenLayout#tile_key), so one name declared in two scenes reads each scene's own
            # table. A scene with no table of its own is in the one every scene shows, which is
            # every background in a game kept to one table (see
            # ScreenLayout#one_table_for_every_scene).
            def table_of(key) = @by_scene.fetch(key.last) { @by_scene.fetch(nil) }
          end

          # The colours of a game that walks between areas, which are one area's at a time.
          #
          # An area brings its own colours in with its tiles, into the same groups of sixteen
          # every other area's colours use — so the colours that have to fit in the console's
          # table are one area's and what never changes, not every area's together. What never
          # changes is laid out first and keeps its place in every area's table; each area then
          # goes on from it into the room it left. The backgrounds that draw from one area share
          # its groups, because they change area on the same frame and read the same table.
          #
          # Every walking background must start in the same area, since there is one table at
          # power-on to hold the colours of whichever area they start in.
          def assign_area_banks(walking, fixed)
            refuse_walking_layers_stored_big!(walking)
            refuse_walking_layers_starting_apart!(walking)
            areas = walking.flat_map(&:sets).uniq
            by_area = areas.to_h do |area|
              # A tile drawn from a list the game draws with another keeps its group to the layer
              # and that list, as on a layer that stays in one area (#bank_pictures). Every other
              # tile shares groups as it would on a layer never told `draw_with`: an area of many
              # small lists fits only by sharing them.
              pictures = walking.flat_map do |node|
                set = node.sets.index(area)
                set ? node.set_tiles(set).map { |i| tile_bank_picture(node, i, walking_bank_owner(node, i)) } : []
              end
              [area, area_palette_banks(area, pictures, fixed)]
            end
            AreaBanks.new(fixed: fixed, by_area: by_area, first: walking.first.sets.first,
                          area_of_key: walking.flat_map { |node| area_keys(node) }.to_h)
          end

          # Every tile here fits a group (#refuse_walking_layers_stored_big! saw to that), so a tile
          # that got none, or a table that overflowed once such tiles were spread across it, both
          # mean one thing: the area's tiles need more groups than are left.
          def area_palette_banks(area, pictures, fixed)
            banks = PaletteBanks.new(pictures, after: fixed)
            return banks if pictures.all? { |picture| banks.placement(picture.key).narrow? }

            refuse_area_out_of_groups!(area)
          rescue PaletteBanks::Overflow
            refuse_area_out_of_groups!(area)
          end

          def refuse_area_out_of_groups!(area)
            raise LoweringError,
                  "The area :#{area} needs more groups of colors than the console has room for. A tile of a " \
                  "background that walks between areas reads one group of 16 colors. Tiles drawn from the same " \
                  "colors share a group. The backgrounds that every area shows use some of the groups too. " \
                  "To fix this, draw more of the area's tiles from the same colors."
          end

          # Each tile of a walking background, by the key its placement is kept under, and the area it is in.
          def area_keys(node)
            node.sets.each_index.flat_map { |set| node.set_tiles(set).map { |i| [tile_key(node, i), node.sets[set]] } }
          end

          def refuse_walking_layers_stored_big!(walking)
            big = walking.find { |node| !every_tile_small?(node) }
            return unless big

            raise LoweringError,
                  "background :#{big.name} walks between areas, and some of its tiles are drawn from more than 15 " \
                  "colors. A tile of a background that walks between areas reads one group of 16 colors, the " \
                  "first of them see-through. To fix this, draw each tile from 15 colors or fewer."
          end

          def refuse_walking_layers_starting_apart!(walking)
            other = walking.find { |node| node.sets.first != walking.first.sets.first }
            return unless other

            raise LoweringError,
                  "background :#{walking.first.name} starts in the area :#{walking.first.sets.first}, and background " \
                  ":#{other.name} starts in :#{other.sets.first}. Every background that walks between areas must " \
                  "start in the same area, because the console holds the colors of one area at a time. To fix this, " \
                  "give each of them its maps of :#{walking.first.sets.first} first."
          end

          # Where a tile's colours are, for a game whose backgrounds walk between areas: the
          # table of the area the tile belongs to, or the one every area shares for anything
          # else. +entries+ is the table at power-on, the first area's.
          class AreaBanks
            def initialize(fixed:, by_area:, first:, area_of_key:)
              @fixed = fixed
              @by_area = by_area
              @first = first
              @area_of_key = area_of_key
            end

            def placement(key) = table_of(key).placement(key)
            def known?(key) = table_of(key).known?(key)
            def entries = area_entries(@first)

            # One area's whole table, padded to the size the biggest area's needs so that every
            # area's table can be copied in with the same count.
            def area_entries(area)
              entries = @by_area.fetch(area).entries
              entries + ([0] * (longest - entries.size))
            end

            private

            def table_of(key)
              area = @area_of_key[key]
              area ? @by_area.fetch(area) : @fixed
            end

            def longest = @by_area.values.map { |banks| banks.entries.size }.max
          end

          # The table +regular_nodes+ and +affine_nodes+ draw from, going on from +after+ for a
          # scene's own (+scene+ names it for the message), and which of them are stored big.
          def assign_fixed_tile_banks(regular_nodes, affine_nodes, after: nil, scene: nil)
            nodes = regular_nodes + affine_nodes
            big = affine_nodes + regular_nodes.reject { |node| every_tile_small?(node) }

            loop do
              banks = PaletteBanks.new(bank_pictures(nodes, big), after: after)
              spilled = (regular_nodes - big).reject do |node|
                node.tiles.each_index.all? { |i| banks.placement(tile_key(node, i)).narrow? }
              end
              return [banks, big] if spilled.empty?

              big += spilled
            end
          rescue PaletteBanks::Overflow
            whose = scene ? "The backgrounds of #{scene_phrase(scene, nil)}" : "The tiled backgrounds"
            shared = scene && @picture.scenery.any? { |node| node.scene.nil? }
            beside = shared ? " This count includes the backgrounds that every scene shows." : ""
            raise LoweringError,
                  "#{whose} use more colors between them than the console's background table holds " \
                  "(#{PaletteBanks::CAPACITY}).#{beside} Draw the tiles from fewer different colors."
          end

          def every_tile_small?(node)
            node.tiles.each_index.all? { |i| tile_colors(node, i).size <= PaletteBanks::BANK_COLORS }
          end

          # One picture per tile for a layer stored the small way, and one picture for the
          # whole of a layer stored the big way (its tiles share the table, so they share
          # an entry).
          #
          # A layer stored the big way is read a whole byte a pixel, so it is handed over as
          # +wide+ — its colours must run across the whole table, however few of them there
          # are. A layer that went big because one greedy tile has too many colours is wide
          # on the count alone; a turning layer is the one that needs saying, because the
          # console gives it no other way to be read (its map holds one byte a cell, with no
          # room to name a bank) and it can still be drawn from a handful of colours.
          def bank_pictures(nodes, big)
            nodes.map do |node|
              if big.include?(node)
                colors = node.tiles.each_index.flat_map { |i| tile_colors(node, i) }.uniq
                PaletteBanks::Picture.new(key: big_layer_key(node), colors: colors, authored: nil, wide: true)
              else
                # A layer that can be drawn with other colours keeps its bank to itself: the
                # swap writes into that bank, so anything else reading it would change colour
                # along with the layer (see PaletteBanks::Picture#keeps_to). And to each of its
                # lists by name, since two named apart are swapped apart whatever they hold.
                node.tiles.each_index.map { |i| tile_bank_picture(node, i, recolored_bank_owner(node, i)) }
              end
            end.flatten
          end

          # Whose bank tile +index+ of a recoloured layer keeps to: the layer's, and the list's by
          # name (IR::Nodes::Background#recolored_list_of). Nil for a layer only ever drawn in its
          # own colours.
          #
          # A layer that follows several changing lists keeps a bank to itself and each list it
          # follows, for the same reason: the list's colours are written into that bank (see
          # FollowedColors). Its tiles drawn from any other list share banks as they always did.
          def recolored_bank_owner(node, index)
            drawn = @bitmaps.fetch(node.tiles[index]).list_drawn_from
            return node.list_followed_by(drawn)&.then { |list| [node.name, list] } if node.follows_several?
            return nil if node.recolors.empty?

            [node.name, node.recolored_list_of(drawn)&.first]
          end

          # Whose group tile +index+ of a walking layer keeps to: as #recolored_bank_owner, but only
          # where the list it is drawn from is drawn with another at some step.
          def walking_bank_owner(node, index)
            owner = recolored_bank_owner(node, index)
            owner if owner && swapped_palette?(node, palette_of_tile(node, index))
          end

          # Which of +node+'s lists (#drawn_lists) tile +index+ is drawn from.
          def palette_of_tile(node, index)
            node.drawn_lists.index(node.recolored_list_of(@bitmaps.fetch(node.tiles[index]).list_drawn_from))
          end

          # Is +node+'s list number +palette+ drawn with other colours at any step?
          def swapped_palette?(node, palette) = node.recolors.any? { |step| step[palette] != node.palettes[palette] }

          def tile_bank_picture(node, index, keeps_to)
            PaletteBanks::Picture.new(key: tile_key(node, index), colors: tile_colors(node, index),
                                      authored: @bitmaps.fetch(node.tiles[index]).colors, keeps_to: keeps_to)
          end

          # What a tile's colours are kept under: its background's name, its place in the
          # tileset, and the scene the background was declared in, since one name can be
          # declared in two scenes with colours laid out differently in each.
          def tile_key(node, index) = [node.name, index, node.scene]

          # ...and the whole of a layer stored the big way, whose tiles share an entry.
          def big_layer_key(node) = [node.name, node.scene]

          # Does this sprite show a picture the game paints from a list? One that does shows
          # nothing else: a painted picture is a sprite's only pose.
          def painted_sprite?(node) = node.poses.any? { |pose| @painted_pictures.key?(pose) }

          # Where sprite pictures start, counted from the start of video memory, as a painted
          # run's address is.
          def obj_tile_vram_offset = SpriteDrawing::OBJ_TILE_BASE - VRAM_START

          # Sprites over a painted screen have half the sprite memory.
          #
          # A painted screen keeps its picture in video memory too, and a whole picture is
          # bigger than the room set aside for backgrounds: the direct-colour screen's runs
          # 0x2C00 bytes into the sprites' memory, and the second page of the tear-free screen
          # ends 0x3600 bytes into it. So in the painted modes the display itself draws no
          # sprite picture from the first 512 tiles of that memory (the first 16K), and takes
          # them from the 512 after. A game with a sprite shown over a painted screen keeps
          # every sprite picture there. Tile numbers still count from the start of sprite
          # memory, so the first is 512.
          SPRITE_TILES_UNDER_PICTURE = 512
          SPRITE_MEMORY_BESIDE_PICTURE = OBJ_TILE_CAPACITY / 2

          # The first tile a sprite picture may take (see SPRITE_TILES_UNDER_PICTURE).
          def first_sprite_tile = sprites_over_picture? ? SPRITE_TILES_UNDER_PICTURE : 0

          # How many bytes of sprite pictures fit, at the most.
          # A border's pictures take the end of it (see BorderSprites).
          def sprite_memory_capacity
            (sprites_over_picture? ? SPRITE_MEMORY_BESIDE_PICTURE : OBJ_TILE_CAPACITY) - (@border_tiles * 32)
          end

          # What the words for sprite memory that is full add for a game with sprites over a
          # painted screen: why it is half.
          def beside_painted_screen_words
            return "" unless sprites_over_picture?

            ", because the painted screen keeps its picture in the other half of that memory"
          end

          # Where each run of painted tiles landed, as bytes into video memory: the copy that
          # paints it writes there (see BackgroundDrawing#emit_copy_tiles). One copy is one
          # stretch of memory, so the run has to have landed in order and side by side, which
          # it does because its tiles are stored one after another and never shared.
          def note_painted_runs(store, node, images)
            images.map { |image| @painted_runs.fetch(image) }.uniq.each do |run|
              first = store.painted_at.fetch(run.tiles.first)
              unless run.tiles.each_with_index.all? { |tile, k| store.painted_at[tile] == first + (k * SMALL_TILE_BYTES) }
                raise LoweringError, "background :#{node.name} shows only part of tiles :#{run.name}, or shows them " \
                                     "out of order. Its tileset must hold all #{run.tiles.size} of them."
              end
              earlier = @painted_vram[run.name]
              unless one_place_per_screen?(earlier&.places || {}, node.scene, first)
                refuse_painted_run_in_two_places!(run, node)
              end
              @painted_vram[run.name] = PaintedRun.with_place(earlier, scene: node.scene, at: first,
                                                              bytes: run.tiles.size * SMALL_TILE_BYTES,
                                                              list: run.list, what: "tiles", held_in: run.held_in)
            end
          end

          # A screen copies the run to one place, so every background on one screen that shows
          # it has to show it from the same place — and a background every screen shows is on
          # all of them at once.
          def one_place_per_screen?(places, scene, first)
            same = places.select { |shown_in, _| shown_in == scene || shown_in.nil? || scene.nil? }
            same.values.all?(first)
          end

          # Where each run of painted tiles landed in each set of a background that walks between
          # areas (see WalkingRun).
          def note_walking_painted_runs(node, images, painted_at)
            images.map { |image| @painted_runs.fetch(image) }.uniq.each do |run|
              starts = painted_at.map { |landed| walking_run_start(node, run, landed) }
              table = :"__painted_places_#{run.name}_#{declaration_tag(node)}"
              @blobs[table] = starts.map { |at| at ? VRAM_START + at : 0 }.pack("V*")
              keep_unpacked!(table)
              walk = WalkingRun.new(table: table, var: IR::Nodes::Background.set_var(node.name))
              @painted_vram[run.name] = PaintedRun.with_place(@painted_vram[run.name], scene: node.scene, at: starts.compact.first,
                                                              walk: walk, bytes: run.tiles.size * SMALL_TILE_BYTES,
                                                              list: run.list, what: "tiles", held_in: run.held_in)
            end
          end

          # Where +run+ starts in one set, or nil for a set that leaves it out.
          def walking_run_start(node, run, landed)
            first = landed[run.tiles.first] or return nil
            return first if run.tiles.each_with_index.all? { |tile, k| landed[tile] == first + (k * SMALL_TILE_BYTES) }

            raise LoweringError, "background :#{node.name} shows only part of tiles :#{run.name}, or shows them " \
                                 "out of order. Each of its tilesets that holds one must hold all #{run.tiles.size} of them."
          end

          def refuse_painted_run_in_two_places!(run, node)
            raise LoweringError, "background :#{node.name} shows tiles :#{run.name}, and so does another background " \
                                 "on the same screen. Background :#{node.name} counts its tiles from too far along " \
                                 "video memory to reach the copy the other one shows. The game paints the tiles in " \
                                 "one copy, so one screen must show them from one place. To fix this, declare " \
                                 "background :#{node.name} before the backgrounds with the biggest tilesets, or give " \
                                 "it its own list and its own tiles."
          end

          def refuse_painted_tiles_stored_big!(node)
            raise LoweringError, "background :#{node.name} shows tiles the game paints from a list, and its other " \
                                 "tiles need more than 15 colours. A painted tile holds 16 colours or fewer. To " \
                                 "fix this, draw the other tiles from fewer colours, or put the painted tiles on " \
                                 "a background of their own."
          end

          # A tile's distinct colors, first-seen order, without the see-through one.
          def tile_colors(node, index)
            bmp = @bitmaps.fetch(node.tiles[index])
            seen = {}
            (TILE_PX * TILE_PX).times do |i|
              seen[bmp.color_at(i)] = true unless bmp.tile_see_through_at?(i)
            end
            seen.keys
          end

          # What every layer shares, once they are all stored: the one color table and the
          # one run of tile pictures, with how many tiles got each storage and what the small
          # ones saved. Those two are counted off the layers rather than off the banks, since
          # a layer stored the big way is one picture there however many tiles it has.
          def shared_scenery_summary(nodes, big, colors, boot:, fullest:)
            small = nodes.reject { |node| big.include?(node) }.sum { |node| node.tiles.size }
            SharedScenery.new(palette_units: colors.size, tile_units: boot.bytes.bytesize / 2,
                              tile_bytes: fullest.bytes.bytesize,
                              small: small, big: nodes.sum { |node| node.tiles.size } - small,
                              saved: small * SMALL_TILE_BYTES,
                              shared: fullest.shared, mirrored: fullest.mirrored, skipped: fullest.skipped)
          end

          # The tiles and the maps grow toward each other and met. Name the biggest tileset,
          # since "out of room" with no name attached is the least useful thing a build can
          # say — and say what each half took, because which one to shrink is the decision.
          #
          # A scene is only ever measured against the room it has on its own screen, so a scene
          # that ran out is named — "the scenery" would send the author adding up the whole game.
          def tiles_overflow_message(full, nodes, scene = nil)
            worst = nodes.max_by { |node| node.tiles.size }
            whose = scene ? "The scenery of the scene :#{IR::Modes.strip_scene_prefix(scene)}" : "The scenery"
            everywhere = scene && @picture.scenery.any? { |node| node.scene.nil? }
            "#{whose} does not fit in the #{TileVram::TOTAL_BYTES} bytes the console keeps it in. " \
              "Its tile pictures take #{full.tile_bytes} bytes, and its #{full.map_blocks} maps take " \
              "#{full.map_blocks * SCREENBLOCK_BYTES} more.#{' This includes the scenery that every scene shows.' if everywhere} " \
              "The background with the most tiles is :#{worst.name} (#{worst.tiles.size}). Use fewer " \
              "different tiles, or draw fewer layers #{scene ? 'in this scene' : 'at once'}."
          end

          # Put one layer's tiles in video memory and build its map. +layer+ is its place in
          # the stack, which is also its hardware layer number (BG0, BG1, ...). What decides
          # its paint order is the priority below.
          def prepare_one_background(store, node, layer, banks, big)
            name = node.name
            streams = node.streams? # a map too big for any grid is one of these, so it always fits
            small = !big.include?(node)
            painted = node.tiles.each_with_index.select { |tile, _| @painted_runs.key?(tile) }.to_h { |tile, i| [i, tile] }
            refuse_painted_tiles_stored_big!(node) if !small && !painted.empty?
            unit = small ? SMALL_TILE_BYTES : BIG_TILE_BYTES
            # Each set of tiles the background draws from, as how its map names them: one for
            # nearly every background, and one per area for one that walks between areas.
            if node.several_sets?
              drawn = tile_pictures(node, banks)
              painted_sets = node.sets.each_index.map do |set|
                node.set_tiles(set).each_with_index.filter_map { |i, k| [k, painted[i]] if painted.key?(i) }.to_h
              end
              laid = store.add_sets(name, node.sets.each_index.map { |set| node.set_tiles(set).map { |i| drawn[i] } },
                                    unit: unit, painted: painted_sets)
              note_walking_painted_runs(node, painted.values, laid.painted_at)
              set_stores = laid.stored.each_with_index.map { |stored, set| [stored, node.set_tiles(set).first] }
            else
              stored = store.add(name, tile_pictures(node, banks), unit: unit, painted: painted, mirrors: true)
              note_painted_runs(store, node, painted.values)
              set_stores = [[stored, 0]]
            end

            # The map: one 16-bit entry per cell, holding the tile to draw there and — for a
            # layer stored the small way — which bank of sixteen that tile reads from. Cells
            # outside the authored map, and blank cells, get this layer's blank tile: every
            # pixel see-through, so a layer behind shows through. Which number that is
            # depends on where the layer counts from, and it is 0 for a layer counting from
            # the bottom, which is nearly all of them.
            cols, rows = streams ? [MapStreaming::STREAM_CELLS] * 2 : IR::TileMap.grid(node.map)
            cells_of_sets = set_stores.each_with_index.map do |(stored, first), set|
              indices = node.several_sets? ? node.set_tiles(set) : node.tiles.each_index
              indices.to_h do |index|
                bank = small ? banks.placement(tile_key(node, index)).bank : 0
                [index, stored.number(index - first) | (bank << BG_BANK_SHIFT)]
              end
            end
            cell_for = cells_of_sets.first
            every_set_cell = cells_of_sets.reduce(:merge) # the sets number different tiles of the background
            refuse_emptied_cell_of_two_blanks!(node, set_stores)
            stored = set_stores.first.first
            entries = map_entries(node.map, cols, rows, stored.blank) { |index| cell_for.fetch(index) }

            grids = every_map(node)
            map_sets = node.several_sets? ? node.map_sets : [0] * grids.size
            map_blob = :"__bg_map_#{declaration_tag(node)}"
            stream = (streamed_maps(node, grids, map_sets, set_stores, cells_of_sets) if streams)
            unless streams
              @blobs[map_blob] = grids.each_with_index.map do |map, k|
                set_stored, = set_stores[map_sets[k]]
                cells = cells_of_sets[map_sets[k]]
                map_entries(map, cols, rows, set_stored.blank) { |i| cells.fetch(i) }.pack("v*")
              end.join
              keep_unpacked!(map_blob) if grids.size > 1
              keep_unpacked!(map_blob) if node.scene
            end
            record_background(node, BackgroundPlacement.new(
              sets: (tile_set_swap(node, laid, map_sets, banks) if node.several_sets?),
              map: map_blob, map_units: entries.size,
              bg: layer,                           # hardware layer (BG0..BG3), in stack order
              screen_block: store.vram.take_map(entries.size / MAP_ENTRIES_A_BLOCK),
              size: regular_map_size(cols, rows),
              # A status bar is drawn alone inside its window with the sprites, all of them in
              # front of it, so it sits at the back; and it is in blocks only where the game puts
              # it there.
              priority: node.bar? ? BAR_PRIORITY : hardware_priority(name, scene: own_scene(node)),
              in_blocks: node.bar? ? @pixelation.bar_bit(name) : @pixelation.background_bit(name),
              affine: false,
              small: small,
              char_base: stored.char_base,
              map_count: grids.size, map_bytes: entries.size * 2,
              # A tile of nil is the empty cell (Nodes::SetTile), the layer's blank tile, as the map's own are.
              # Every set's tiles are there, each as its own set names it: a cell is written with a
              # tile of the area showing, whose set is the one in video memory.
              grid: (map_grid(node, cols, rows, every_set_cell.merge(nil => stored.blank)) unless streams),
              colors: background_color_lists(node, banks, small),
              stream: stream
            ))
            note_followed_groups(node, banks, small)
          end

          # A cell emptied (`set_tile` with no tile) is the layer's blank tile, one entry for the
          # background whichever area is up (MapGrid#cells, StreamedMaps#cells). Each set's blank is
          # where that set's tiles are counted from, so sets counted from different places have
          # different blanks, and the one entry would be wrong for all but the first. Refused here
          # rather than written wrong.
          def refuse_emptied_cell_of_two_blanks!(node, set_stores)
            return if set_stores.map { |stored, _| stored.blank }.uniq.one?
            return unless @program.walk.any? { |each| each.kind == :set_tile && each.name == node.name && each.tile.nil? && !each.picked? }

            raise LoweringError, "background :#{node.name} walks between areas whose tiles sit in different places, and " \
                                 "the game empties a cell of it. The Game Boy Advance build does not make that yet. To " \
                                 "fix this, give the cell a see-through tile of the area instead."
          end

          # Keep which group of background colours each changing list +node+ follows is written
          # into (see FollowedColors). Nothing for a background that follows one list or none.
          def note_followed_groups(node, banks, small)
            return unless node.follows_several?

            raise LoweringError, followed_colors_message(node) unless small
            raise LoweringError, followed_while_walking_message(node) if node.several_sets?

            node.drawn_lists.zip(node.follows_each).each do |drawn, list|
              next if list.nil?

              at = BG_PALETTE + (bank_drawn_from(node, drawn, banks) * PaletteBanks::BANK_SIZE * 2)
              (@followed_groups[list] ||= []) << FollowedGroup.new(group_at: at, scene: node.scene)
            end
          end

          def followed_colors_message(node)
            "background :#{node.name} draws with #{node.lists_followed.length} lists of colors that the game changes " \
              "with `recolor`. On the Advance, each of its tiles must read one group of 16 colors for that, and they " \
              "do not: a tile is drawn from more than 15 colors, or the other backgrounds on its screen use every " \
              "group. To fix this, draw each tile from 15 colors or fewer, or draw the other backgrounds from fewer colors."
          end

          def followed_while_walking_message(node)
            "background :#{node.name} walks between areas, and it draws with #{node.lists_followed.length} lists of " \
              "colors that the game changes with `recolor`. The Game Boy Advance build does not make that yet. To fix " \
              "this, give the background one set of tiles, or tell it to draw with one of those lists only."
          end

          # Keep where +node+ landed, by its name and by its declaration (see #declared_background).
          def record_background(node, placement)
            @backgrounds[node.name] = placement
            @declarations[[node.name, node.scene]] = placement
          end

          # What the cartridge data of +node+ is named by: the background's own name, and for one
          # declared in several scenes, the scene of this declaration as well, since each scene's
          # is laid out on its own (see #declared_background).
          def declaration_tag(node)
            return node.name unless @declared_in_several.include?(node.name)

            DerivedNames.join(node.name, "__in_", IR::Modes.strip_scene_prefix(node.scene))
          end

          # The scene +node+'s declaration is laid out for on its own, which names its routines
          # along with its background and is the one screen its depth is read from; nil for a
          # background with one layout whichever scene is up (see #declaration_tag).
          def own_scene(node) = (node.scene if @declared_in_several.include?(node.name))

          # Every map of a background brought into view a strip at a time, kept whole: each one
          # row after row at its own size, and a table of where each starts and how big it is
          # (see StreamedMaps). Both are read from the middle, by the map the game names, so
          # neither is packed.
          def streamed_maps(node, grids, map_sets, set_stores, cells_of_sets)
            at = 0
            table = []
            bytes = grids.each_with_index.map do |map, k|
              set_stored, = set_stores[map_sets[k]]
              cells = cells_of_sets[map_sets[k]]
              cols, rows = IR::TileMap.size_of(map)
              entries = map.flat_map do |row|
                Array.new(cols) { |c| (index = row[c]).nil? ? set_stored.blank : cells.fetch(index) }
              end
              table.push(at, cols, rows, set_stored.blank)
              at += entries.size * 2
              entries.pack("v*")
            end
            maps = :"__bg_map_#{declaration_tag(node)}"
            @blobs[maps] = bytes.join
            keep_unpacked!(maps)
            sizes = :"__bg_map_sizes_#{declaration_tag(node)}"
            @blobs[sizes] = table.pack("V*")
            keep_unpacked!(sizes)
            kept = @program.walk.any? { |each| each.kind == :set_tile && each.name == node.name }
            StreamedMaps.new(name: node.name, routine: MapStreaming.view_routine(node.name, scene: own_scene(node)),
                             maps: maps, table: sizes, kept: kept,
                             writer: (MapStreaming.cell_write_routine(node.name, scene: own_scene(node)) if kept),
                             kept_bytes: grids.map { |map| IR::TileMap.size_of(map).reduce(:*) * 2 }.max,
                             cells: cells_of_sets.reduce(:merge).merge(nil => set_stores.first.first.blank))
          end

          # What it takes to bring one of a background's sets of tiles in (see TileSetSwap): every
          # set's bytes in one blob, the same length each, so set N starts N lengths along.
          def tile_set_swap(node, laid, map_sets, banks)
            tag = declaration_tag(node)
            tiles = :"__bg_sets_#{tag}"
            @blobs[tiles] = laid.bytes.join
            keep_unpacked!(tiles) # read from the middle, by the set the game walked into
            sets_of_maps = :"__bg_map_sets_#{tag}"
            @blobs[sets_of_maps] = map_sets.pack("C*")
            keep_unpacked!(sets_of_maps)
            bases = laid.stored.map(&:char_base)
            unless bases.uniq.size == 1
              base_table = :"__bg_set_bases_#{tag}"
              @blobs[base_table] = bases.pack("C*")
              keep_unpacked!(base_table)
            end
            colors = :"__bg_set_colors_#{tag}"
            backdrop = node.scene ? backdrops.arrival(node.scene).backdrop : backdrops.game_backdrop
            tables = node.sets.map { |area| with_backdrop(banks.area_entries(area, node.scene), backdrop) }
            @blobs[colors] = tables.flatten.pack("v*")
            keep_unpacked!(colors)
            areas = node.sets.map { |area| area_number(node.scene, area) }
            area_numbers = :"__bg_set_areas_#{tag}"
            @blobs[area_numbers] = areas.pack("C*")
            keep_unpacked!(area_numbers)
            TileSetSwap.new(tiles: tiles, at: laid.start, stride: laid.bytes.first.bytesize,
                            sets_of_maps: sets_of_maps, char_base_table: base_table,
                            var: IR::Nodes::Background.set_var(node.name),
                            colors: colors, color_units: tables.first.size,
                            routine: BackgroundDrawing.set_swap_routine(node.name, scene: own_scene(node)),
                            areas: areas, area_numbers: area_numbers)
          end

          # Lay out the other lists of colours a background can be drawn from (see
          # BackgroundColorLists), and return where in the display's table they are written.
          def background_color_lists(node, banks, small)
            return nil if node.recolors.empty?

            raise LoweringError, recolor_colors_message(node) unless small
            return walking_color_lists(node, banks) if node.several_sets?

            room = 1 << (node.palettes.length - 1).bit_length # lists a version takes, rounded up to a power of two
            blob = :"__bg_colors_#{declaration_tag(node)}"
            @blobs[blob] = (node.recolors + [node.palettes]).flat_map do |version|
              version.flat_map { |list| pad_to_bank(list) } + ([0] * (PaletteBanks::BANK_SIZE * (room - version.length)))
            end.pack("v*")
            keep_unpacked!(blob) # picked out of by a number the game works out, so it stays where it is put
            BackgroundColorLists.new(blob: blob, count: node.recolors.length,
                                     banks: node.drawn_lists.map { |list| bank_drawn_from(node, list, banks) },
                                     at: IR::Nodes::Background.colors_at_var(node.name),
                                     shift: BackgroundDrawing::COLOR_LIST_SHIFT + room.bit_length - 1, area_bytes: nil)
          end

          # The other lists of a layer that walks between areas: each area's versions, area after
          # area, in the order of the layer's sets (see BackgroundColorLists). A version of an
          # area holds a list for each group the layer's lists are in there, and nothing for any
          # other group: another layer walking beside this one can have its own list there. Only
          # the lists the game draws with another have groups of their own (#walking_bank_owner),
          # so only those are written; the rest share groups and stay as drawn.
          def walking_color_lists(node, banks)
            palettes_by_area = node.sets.each_index.map do |set|
              node.set_tiles(set).filter_map do |i|
                palette = palette_of_tile(node, i)
                [banks.placement(tile_key(node, i)).bank, palette] if swapped_palette?(node, palette)
              end.to_h
            end
            groups_by_area = palettes_by_area.map { |owned| owned.keys.sort }
            most = [groups_by_area.map(&:length).max, 1].max
            room = 1 << (most - 1).bit_length # groups a version takes, rounded up to a power of two
            versions = node.recolors + [node.palettes]
            blob = :"__bg_colors_#{declaration_tag(node)}"
            @blobs[blob] = palettes_by_area.zip(groups_by_area).flat_map do |owned, groups|
              versions.flat_map do |version|
                groups.flat_map { |bank| pad_to_bank(version[owned[bank]]) } +
                  ([0] * (PaletteBanks::BANK_SIZE * (room - groups.length)))
              end
            end.pack("v*")
            keep_unpacked!(blob)
            BackgroundColorLists.new(blob: blob, count: node.recolors.length, banks: groups_by_area,
                                     at: IR::Nodes::Background.colors_at_var(node.name),
                                     shift: BackgroundDrawing::COLOR_LIST_SHIFT + room.bit_length - 1,
                                     area_bytes: versions.length * room * BackgroundDrawing::COLOR_LIST_BYTES)
          end

          # The group of sixteen a layer's tiles drawn from +list+ (its name and colours) read. Every
          # such tile reads the same one: a list someone wrote down shares a group only with that
          # very list.
          def bank_drawn_from(node, list, banks)
            tile = node.tiles.index { |image| @bitmaps.fetch(image).list_drawn_from == list }
            banks.placement(tile_key(node, tile)).bank
          end

          # A list as the display holds it: sixteen entries, the author's own order kept, and
          # nothing in the places a shorter list does not reach.
          def pad_to_bank(list)
            list.first(PaletteBanks::BANK_SIZE) + ([0] * [PaletteBanks::BANK_SIZE - list.length, 0].max)
          end

          # Two ways a layer drawn with other colours misses the group of sixteen it needs to
          # itself: its own tiles hold too many colours, or the other backgrounds on its screen
          # took every group first. Each says what to change.
          def recolor_colors_message(node)
            colors = node.tiles.each_index.flat_map { |i| tile_colors(node, i) }.uniq
            return recolor_crowded_message(node) if colors.size <= PaletteBanks::BANK_COLORS

            "background :#{node.name} is told to draw with other colors, and its tiles are drawn from " \
              "too many colors for that. A background can be given other colors only when its tiles " \
              "are drawn from 16 colors or fewer between them. To fix this, draw its tiles from fewer " \
              "colors, or do not give it other colors."
          end

          def recolor_crowded_message(node)
            whose = scene_phrase(node.scene, "the game")
            "background :#{node.name} is told to draw with other colors, so it needs a group of 16 colors " \
              "of its own. The other backgrounds of #{whose} use every group that " \
              "backgrounds can have, so no group is left for it. To fix this, draw the other backgrounds of #{whose} from fewer different colors, " \
              "or do not give :#{node.name} other colors."
          end

          # Every grid a background can be handed, the one it was declared showing first. A
          # background declared with a single map has just that one.
          def every_map(node) = node.maps&.any? ? node.maps : [node.map]

          # Keep a blob out of the packer. A background's maps are laid end to end so the map
          # numbered N can be found by counting N strides along from the first — arithmetic
          # the game does as it runs, and which packing the lot into one compressed stream
          # would destroy. Registering the codec here is what stops the first upload packing
          # it (see BlobUpload#pack_blob, which asks this table before doing anything).
          #
          # What a scene sends as it takes over is kept unpacked too, for a different reason:
          # time. Packed data is unpacked by the console's own built-in routine, a few bytes at
          # a time, and a scene's art is sent inside the pass that switches to it — so a big
          # scene unpacking its tiles and maps made that pass run three frames long, and the
          # game lost those frames of its logic on the console alone (the interpreter spends no
          # time copying). A plain copy is the console's copying engine, which moves the
          # largest scene's scenery in a fraction of a frame. What it costs is cartridge space,
          # which a game has far more of than frames. Art sent once at power-on still packs.
          def keep_unpacked!(name) = @codecs[name] = :none

          def regular_map_size(cols, rows) = REGULAR_MAP_SIZES.fetch([cols, rows]) << MAP_SIZE_SHIFT

          # A map wider or taller than one block is several blocks, and the console reads
          # them in a fixed order: the left half first, then the right, and for a tall map
          # the top pair before the bottom pair. So a 64x64 map is four 32x32 squares laid
          # out top-left, top-right, bottom-left, bottom-right — not 64 rows of 64.
          #
          # That is why this cannot simply walk the authored rows: a cell's place in the
          # blob depends on which quarter of the map it is in. The blocks are consecutive in
          # memory (TileVram hands out a run), so the whole thing still uploads as one copy.
          def map_entries(map, cols, rows, blank = 0)
            entries = Array.new(cols * rows, blank)
            map.each_with_index do |row, r|
              next if r >= rows

              row.each_with_index do |index, c|
                next if c >= cols || index.nil?

                entries[map_offset(c, r, cols)] = yield(index)
              end
            end
            entries
          end

          def map_offset(col, row, cols)
            quarter = ((row / MAP_CELLS) * (cols / MAP_CELLS)) + (col / MAP_CELLS)
            (quarter * MAP_ENTRIES_A_BLOCK) + ((row % MAP_CELLS) * MAP_CELLS) + (col % MAP_CELLS)
          end

          # A layer's tiles as {BackgroundTiles} takes them: each the picture it was drawn
          # from, and where that tile's colors sit — its own bank if the layer is stored the
          # small way, else the whole table the layer shares.
          def tile_pictures(node, banks)
            node.tiles.each_index.map do |index|
              key = tile_key(node, index)
              [@bitmaps.fetch(node.tiles[index]), banks.placement(banks.known?(key) ? key : big_layer_key(node))]
            end
          end

          # Fold an affine background's tiles into the shared character block (same as a
          # regular one) but build its map differently: one byte per cell, not two, because
          # the console's rotate/scale layer reads a plain tile number with no flip bits —
          # so it can name only 256 tiles, not the 1024 a regular layer's map can.
          #
          # That one byte is also why this layer is always stored the big way: with no room
          # in a map entry to name a bank of sixteen, its tiles have nothing to draw from
          # but the whole table.
          def prepare_affine_background(store, node, banks)
            name = node.name
            tiles = node.tiles
            validate_map_fits!(name, node.map)
            if node.several_sets?
              raise LoweringError, "background :#{name} turns or resizes, and it walks between areas. " \
                                   "A turning background keeps the tiles of one area. To fix this, give it one tileset."
            end
            if tiles.any? { |tile| @painted_runs.key?(tile) }
              raise LoweringError, "background :#{name} turns or resizes, and it shows tiles the game paints from a " \
                                   "list. A turning background stores every tile with 256 colours, and a painted " \
                                   "tile holds 16. To fix this, put the painted tiles on a background that does " \
                                   "not turn."
            end

            # The same shared sine table a turning sprite reads (see #prepare_affine) —
            # baked in here too, since a program can turn a background without ever
            # turning a sprite.
            @blobs[OBJ_SINE_BLOB] ||= build_sine_table

            begin
              stored = store.add(name, tile_pictures(node, banks),
                                 unit: BIG_TILE_BYTES, most: AFFINE_MAX_TILES)
            rescue LoweringError
              raise LoweringError,
                    "background :#{name} turns and resizes, so its map can only name " \
                    "#{AFFINE_MAX_TILES} tiles — one byte per cell, no room for more. It has #{tiles.size} of " \
                    "its own, and they must all sit inside one #{CHAR_BLOCK_BYTES}-byte stretch of video " \
                    "memory. Use fewer distinct tiles, or declare this background first."
            end

            # A rotate/scale layer's map is one BYTE per cell and is laid out as plain rows
            # of the whole grid — not as squares of 32x32 the way a regular layer's is. So a
            # bigger one of these needs no re-arranging, only more room.
            cols, rows = IR::TileMap.grid(node.map)
            grids = every_map(node).map { |map| affine_map_entries(map, cols, rows, stored) }
            entries = grids.first

            map_blob = :"__bg_map_#{declaration_tag(node)}"
            @blobs[map_blob] = grids.map { |one| one.pack("C*") }.join
            keep_unpacked!(map_blob) if grids.size > 1
            keep_unpacked!(map_blob) if node.scene
            blocks = ((entries.size + SCREENBLOCK_BYTES - 1) / SCREENBLOCK_BYTES)
            record_background(node, BackgroundPlacement.new(
              map: map_blob, map_units: entries.size / 2, # DMA copies halfwords, so a byte map is half as many
              bg: AFFINE_BG,
              screen_block: store.vram.take_map(blocks),
              size: affine_map_size(cols, rows, name),
              priority: hardware_priority(name, scene: own_scene(node)), in_blocks: @pixelation.background_bit(name),
              affine: true,
              small: false,
              char_base: stored.char_base,
              map_count: grids.size, map_bytes: entries.size,
              grid: nil, # its cells are one byte and hold a tile number alone: no grid of that shape
              colors: nil, # ...and its tiles read the whole table rather than a group of sixteen
              sets: nil, stream: nil
            ))
          end

          # One rotate/scale map's cells, plain rows of the whole grid, one byte each.
          def affine_map_entries(map, cols, rows, stored)
            entries = Array.new(cols * rows, stored.blank)
            map.each_with_index do |row, r|
              next if r >= rows

              row.each_with_index do |index, c|
                next if c >= cols || index.nil?

                entries[(r * cols) + c] = stored.number(index)
              end
            end
            entries
          end

          def affine_map_size(cols, rows, name)
            side = [cols, rows].max
            unless cols == rows
              raise LoweringError,
                    "background :#{name} turns about its middle, so its map must be square. This one " \
                    "is #{cols}x#{rows} tiles. Make it #{side}x#{side}."
            end

            AFFINE_MAP_SIZES.fetch(side) << MAP_SIZE_SHIFT
          end

          # Asked one screenful at a time, the same way the layers are (see #layer_slots).
          # A level is spent while something is being drawn, so what has to fit is what can be
          # on screen together — and scenes that take turns never are. Counted across the
          # whole program instead, a game that declared a stack and three backgrounds in each
          # of two scenes passed the layer count and then died here at six levels.
          def check_stack_depth_fits!
            return if @picture.stack.empty?

            deepest = @screenfuls.max_by { |screenful| screenful.depths.count }
            needed = deepest.depths.count
            return if needed <= MAX_LEVELS

            raise LoweringError,
                  "#{whose_picture(deepest)} needs #{needed} levels of depth and the console " \
                  "stacks #{MAX_LEVELS} at one time. #{stack_overflow_cause(deepest)}\n" \
                  "The stack is #{@picture.stack.map { |name| ":#{name}" }.join(', ')}, back to front."
          end

          def whose_picture(screenful)
            return "This picture" unless screenful.scene

            "The scene :#{IR::Modes.strip_scene_prefix(screenful.scene)}'s picture"
          end

          # Which of the two ways it ran out, and what to do about that one.
          def stack_overflow_cause(screenful)
            backmost = screenful.objects.select { |node| screenful.depths[node.name].zero? }
            if backmost.any? && screenful.scenery.reject(&:bar?).none? { |node| screenful.depths[node.name].zero? }
              behind = backmost.map(&:layer).uniq.compact
              "The sprites in #{behind.map { |name| ":#{name}" }.join(', ')} sit behind every background, " \
                "which takes a level of its own. To fix this, move that layer in front of one background, " \
                "use one background less, or let two neighbouring layers share a level: " \
                "`layers :back, [:ground, :scenery], :front`."
            else
              "Each background takes a level, and the sprites in front of it share that level. " \
                "To fix this, use fewer backgrounds, or let two neighbouring layers share a level: " \
                "`layers :back, [:ground, :scenery], :front`."
            end
          end

          # What the console's stacking hardware is told about how deep a thing sits.
          #
          # It counts the other way round from the picture: 0 is the front and 3 the back,
          # and there are only four of them. So the levels the picture needs are flipped
          # onto that scale, deepest first. Several named layers can land on one number,
          # which is the point — the console has more layers than it has priorities, and
          # it can already tell apart what shares one (a sprite is drawn over a background
          # of the same priority, and two sprites keep their table order).
          #
          # Read off one screenful, for the same reason the layer slots are: there are four
          # of these too, and they are spent while something is being drawn. A game whose
          # scenes take turns would otherwise run out of depths having never shown more than
          # four things at once — and ask the console for a priority it does not have.
          # The furthest back it has to be on any screen, which matters for scenery every
          # screen shows. Such a thing is drawn once, where it was declared, so it carries one
          # priority — while the screens it appears on can hold different numbers of layers,
          # and so place it differently.
          #
          # Taking the backmost of those is what keeps every screen right. A backdrop behind
          # one layer in a quiet scene and behind three in a busy one has to be told the
          # busier number, or the busy scene draws it in front of its own backmost layer.
          # Measured before this used `max`: a backdrop beside scenes of one and three
          # backgrounds came out in front of the three-background scene's back layer.
          #
          # Pushing it further back can never disturb the quiet screen, because there is
          # nothing behind it there to get in the way of.
          #
          # A background of one name declared in several scenes is a declaration in each, laid
          # out on its own, so each takes the priority of its own +scene+'s screen alone (see
          # #own_scene).
          def hardware_priority(name, scene: nil)
            @screenfuls.filter_map do |screenful|
              next unless screenful.depths.of.key?(name)
              next if scene && screenful.scene != scene

              screenful.depths.count - 1 - screenful.depths[name]
            end.max
          end

          # This color's slot in the shared background palette, adding it if it's new.
          #
          # Every tiled layer draws from one 256-color palette, and a tile pixel is a
          # single byte holding an index into it. So the 257th distinct color has no
          # index that fits in a pixel. The check belongs here, at the moment a color is
          # added, because the very next thing the caller does is pack the index into a
          # byte — past 255 that is a raw range error from deep inside the packing, which
          # tells the developer nothing.
          # A tiled background scrolls over a grid that comes in fixed sizes, and the biggest
          # is 64x64 tiles — 512x512 pixels, four screenfuls. Past that a level has to be
          # split, and saying so is better than a silently cropped one.
          def validate_map_fits!(name, map)
            return if IR::TileMap.fits?(map)

            cols = map.map(&:length).max || 0
            most = IR::TileMap.max_grid_size
            raise LoweringError,
                  "background :#{name} is #{cols}x#{map.length} tiles, and a tiled background is at most " \
                  "#{most}x#{most} tiles (#{most * TILE_PX}x#{most * TILE_PX} pixels, which is four " \
                  "screenfuls and scrolls and wraps). Use a smaller map, or split the level."
          end

          def map_grid(node, cols, rows, cells)
            across, down = IR::TileMap.size_of(node.map)
            MapGrid.new(cols: cols, rows: rows, across: across, down: down, cells: cells)
          end

          def validate_tile_sizes!(name, tiles)
            tiles.each do |tile|
              bmp = @bitmaps.fetch(tile) do
                raise LoweringError, "background :#{name} references undefined tile image #{tile.inspect}"
              end
              next if bmp.width == TILE_PX && bmp.height == TILE_PX

              raise LoweringError,
                    "screen :tiled needs #{TILE_PX}x#{TILE_PX} tiles, but tile #{tile.inspect} is " \
                    "#{bmp.width}x#{bmp.height} — resize it, or draw this background under screen :bitmap"
            end
          end
          # Lay all the declared sprites out: one shared color table every sprite indexes
          # into, then each sprite's picture as tiles and its place in the sprite table.
          # Done up front so the addresses exist before the per-frame draw refers to them;
          # the boot upload (emit_boot_objects) and the per-frame draw
          # (emit_present_objects) are the run-time halves.
          #
          # Slots run backwards: the sprite drawn last takes the lowest table slot, and a
          # lower slot draws in front — so the last one in the frame's draw order sits on
          # top, the same front-to-back order the interpreter and the software sprites
          # use. That ordering is fixed at build time, which is what lets hardware sprites
          # hold a stable stack (one reliably in front of another) that software
          # save-under sprites can't.
          #
          # The order comes from the frame's own draw list, not from where the sprites
          # happen to sit in the tree. The two are usually the same and are not always:
          # a HUD is drawn after the game whatever order it was written in, and a layer
          # can put a sprite in front of one declared later. Reading the list the frame
          # actually draws is what keeps this console agreeing with every other backend
          # about which sprite is on top.
          def prepare_objects(program)
            nodes = @picture.objects
            # The guardrails have these rules and their words; this is the lowering's own
            # invariant, for a program that reached it without passing the guardrails.
            refusal = Guardrails::Checks::TooManySprites.new.refusal_message(program) ||
                      Guardrails::Checks::PaintedPictureWithOtherPoses.new.refusal_message(program) ||
                      Guardrails::Checks::PosesWithDifferentColors.new.refusal_message(program)
            raise LoweringError, refusal if refusal
            homes = changing_color_list_homes(nodes)
            @pose_bank_colors = {}
            scene_palettes = lay_out_object_colors(nodes, homes)
            # Every sprite's pictures, cut into the rectangles the console draws and encoded,
            # before any of them is given a place: a picture the console can draw in one go is
            # one object, and a bigger one is several (see PoseCutter), so the places are handed
            # out in runs rather than one apiece. None of this changes while the pictures are
            # fitted into memory below, so it is done once.
            cutter = PoseCutter.new(@bitmaps)
            encode_sprite_pictures(nodes, cutter)
            if (banked_palettes = bank_pose_colors(nodes, homes))
              scene_palettes = banked_palettes
              encode_sprite_pictures(nodes, cutter)
            end
            write_object_colors(homes, scene_palettes)
            # Which row each sprite is given, the ones of scenes never up together taking turns
            # at the same rows (see IR::SpriteRows). Weighed in pieces, since a picture drawn as
            # several objects takes a row for each.
            @sprite_rows = SpriteRows.plan(program) { |node| @obj_pictures.fetch(node.name).pieces }
            check_sprite_count_fits!(nodes)
            check_fade_windows_fit!

            # The window twins take the front slots and every real sprite moves back by as
            # many, which changes nothing about what is in front of what (a twin paints
            # nothing, and the sprites keep their order among themselves). It has to be
            # this way round: a twin only holds the effect off a sprite that is behind it.
            front = @placed_fade.place_fade_windows { |name| @obj_pictures.fetch(name).pieces }
            slot_of = nodes.to_h { |node| [node.name, front + @sprite_rows.rows.fetch(node.name)] }
            @sprite_table_rows = front + @sprite_rows.count
            affine_of = affine_slots(nodes) # ...and which rotation group each turning sprite uses
            prepare_affine(nodes)

            one_frame = Set.new # the names of the sprites kept to one frame at a time
            blobs = SpriteLayout::Blobs.new(data_blobs: @blobs, codecs: @codecs)
            painted = painted_sprite_pictures(nodes)
            sets = one_frame_candidates(painted)
            lay_out = lambda do |into, starts|
              lay_out_sprites(nodes, painted, one_frame, blobs: into, starts: starts) do |pictures, placed|
                object_record(pictures, slot: slot_of.fetch(pictures.name),
                                        affine_slot: affine_of[pictures.name], blobs: into, **placed)
              end
            end
            keep_to_one_frame_until_fit(sets, one_frame) { lay_out.call(blobs, nil) } or sprite_memory_full!(nodes)
            give_scenes_own_pictures(nodes, blobs, lay_out)
            @objects = @sprite_art.sprites
            @painted_sprite_scenes = painted.keys.to_h { |name| [nodes.find { |node| node.name == name }.scene, true] }
            @sprite_art.tile_set_rooms.each do |set, unit|
              @sprite_tiles_vram[set] = [obj_tile_vram_offset + (unit * 32), @sprite_tile_sets.fetch(set).count]
            end
            @least_sprite_screens = least_sprite_screens(nodes, sets, painted)
            scene_of = nodes.to_h { |node| [node.name, node.scene] }
            painted.each do |name, picture|
              run = @painted_pictures.fetch(picture)
              at = obj_tile_vram_offset + (@objects.fetch(name).tile_index * 32)
              @painted_vram[run.name] = PaintedRun.with_place(@painted_vram[run.name], scene: scene_of.fetch(name), at: at,
                                                              bytes: run.width * run.height / 2, list: run.list,
                                                              what: "image")
            end
            # A pool's pictures that wait to be shown are copied a pose at a time out of the
            # cartridge, so they stay unpacked too; they are just not copied as the scene arrives.
            @pools_sending_poses = PoseSends.new(objects: @objects, pictures: @obj_pictures, blobs: @blobs).pools
            @pools_sending_poses.each_value do |pool|
              pool.sprites.each { |name| @objects[name] = @objects.fetch(name).with(pose_sends: pool) }
            end
            @sprite_art.scene_art.each do |scene, sent|
              sent.each { |blob, *| keep_unpacked!(blob) }
              record_scene_send(scene, art: sent.reject { |blob, *| @pools_sending_poses.key?(blob) })
            end
            # A grouped picture is copied out of the cartridge as its group comes up, so it stays
            # unpacked too.
            @picture_group_plans = @grouped_pictures.copy_plans(@sprite_art.group_bases) do |blob, bytes|
              @blobs[blob] = bytes
              keep_unpacked!(blob)
            end
            # A scene whose only sprite pictures are grouped still puts something down as it takes
            # over: the groups of the scene before.
            @picture_group_plans.each_value do |plan|
              record_scene_send(plan.scene, art: []) if plan.scene && scene_send(plan.scene).art.nil?
            end
          end

          # Each sprite's pictures, cut and encoded (#sprite_pictures), by name, and the places
          # of the pictures of the sets of picture groups.
          def encode_sprite_pictures(nodes, cutter)
            @obj_pictures = nodes.to_h { |node| [node.name, sprite_pictures(node, cutter)] }
            @grouped_pictures.place_pictures(@obj_pictures)
          end

          # The painted picture each sprite showing one is given, by the sprite's name.
          def painted_sprite_pictures(nodes)
            nodes.select { |node| painted_sprite?(node) }.to_h { |node| [node.name, node.poses.first] }
          end

          # The sets of pictures that can be kept to one frame at a time: every one but a painted
          # one (+painted+), which has nothing to give back, one drawn from a set's tiles, and one
          # whose poses are copied in by their groups, whose pictures are in sprite memory only
          # while their groups are up.
          def one_frame_candidates(painted)
            sets = @obj_pictures.values.group_by(&:stored).values.map { |sprites| PictureSet.new(sprites: sprites) }
            sets.reject do |set|
              set.names.any? { |name| painted.key?(name) } || set.sprites.any?(&:tile_set?) || set.sprites.any?(&:grouped?)
            end
          end

          # One attempt at fitting the sprites (see SpriteLayout), the sprites named in +one_frame+
          # kept to one frame at a time. +record+ makes what the drawing reads of each sprite.
          def lay_out_sprites(nodes, painted, one_frame, blobs:, starts:, &record)
            SpriteLayout.new(nodes: nodes, pictures: @obj_pictures, painted: painted,
                             one_frame: one_frame, blobs: blobs, first_tile: first_sprite_tile,
                             grouped: @grouped_pictures, starts: starts,
                             tile_sets: @sprite_tile_sets.transform_values(&:count), &record)
          end

          # Lays the sprites out (the block, which reads +one_frame+), keeping one more set of
          # +sets+ to one frame at a time until they fit. False where nothing left would help.
          def keep_to_one_frame_until_fit(sets, one_frame)
            loop do
              @sprite_art = yield
              return true if @sprite_art.fits?(sprite_memory_capacity)

              set = pick_set_for_one_frame(sets, one_frame) or return false
              set.names.each { |name| @blobs.delete(:"__obj_tiles_#{name}") }
              one_frame.merge(set.names)
            end
          end

          # Would the sprites as they are encoded now fit in sprite memory? Nothing is stored in
          # the cartridge.
          def sprites_fit_memory?(nodes)
            laid_out = @sprite_art
            painted = painted_sprite_pictures(nodes)
            one_frame = Set.new
            unstored = SpriteLayout::Blobs.new(data_blobs: {}, codecs: {})
            keep_to_one_frame_until_fit(one_frame_candidates(painted), one_frame) do
              lay_out_sprites(nodes, painted, one_frame, blobs: unstored, starts: nil) { nil }
            end
          ensure
            @sprite_art = laid_out
          end

          # The colors of each of a sprite's poses, for a sprite that can be stored the small way
          # with a bank of colors for each pose: each pose within a bank's colors, and more than
          # that between them. +sets+ is the different lists, and +of_pose+ which list each pose
          # draws.
          PoseColors = Data.define(:sets, :of_pose)

          # +node+'s PoseColors, or nil. A sprite with a list of colors of its own, drawn with other
          # lists, that turns, resizes, is painted or drawn from sprite tiles is left as it is, and
          # so is one whose poses are copied in by their groups, which are told apart by their
          # bytes alone.
          def pose_colors(node)
            return nil if tile_pose_sprite?(node) || object_transformed?(node) || painted_sprite?(node)
            return nil unless node.recolors.empty? && authored_palette(node).nil?
            return nil if @grouped_pictures.any? && node.poses.any? { |pose| @grouped_pictures.set_holding(node, pose) }

            by_pose = node.poses.map { |pose| @bitmaps.fetch(pose).colors_drawn.uniq.sort }
            sets = by_pose.uniq
            return nil if sets.any? { |set| set.size > PaletteBanks::BANK_COLORS }
            return nil if sets.reduce([], :|).size <= PaletteBanks::BANK_COLORS

            PoseColors.new(sets: sets, of_pose: by_pose.map { |colors| sets.index(colors) })
          end

          # Where the sprites do not fit in sprite memory as they are, the sprites that can be half
          # the size with a bank of colors for each pose (#pose_colors) are, as far as the banks
          # hold them, the ones that give back the most memory first. Returns the name each scene's
          # table of colors is now sent under, or nil where nothing changes: the pose table the draw
          # then reads costs instructions on every frame, so a game that fits is built as it was. A
          # game that lends groups of colors to its lists is left as it is, since it has none to
          # spare.
          def bank_pose_colors(nodes, homes)
            return nil if @lent_lists.any?

            found = nodes.filter_map { |node| pose_colors(node)&.then { |colors| [node.name, colors] } }.to_h
            return nil if found.empty? || sprites_fit_memory?(nodes)

            lay_out_object_tables(nodes, homes) # before any scenes share a table
            unbanked = @obj_banks
            taken = found
            unless pose_banks_hold?(nodes, homes, unbanked: unbanked, taken: taken)
              taken = largest_frames_first(found).reduce({}) do |kept, (name, colors)|
                more = kept.merge(name => colors)
                pose_banks_hold?(nodes, homes, unbanked: unbanked, taken: more) ? more : kept
              end
            end
            @pose_bank_colors = taken
            lay_out_object_colors(nodes, homes)
          end

          # +found+ (name -> PoseColors) as pairs, the sprite with the largest frame first: half a
          # frame is what each gives back. Sprites with frames of one size stay as declared.
          def largest_frames_first(found)
            found.sort_by.with_index { |(name, _colors), at| [-@obj_pictures.fetch(name).frame_bytes, at] }
          end

          # Do the banks hold the pose colors of the sprites of +taken+ (name -> PoseColors), with
          # everything stored the small way in +unbanked+, the tables without them, still so?
          def pose_banks_hold?(nodes, homes, unbanked:, taken:)
            @pose_bank_colors = taken
            lay_out_object_tables(nodes, homes)
            banked = @obj_banks
            @obj_banks = unbanked # what #tables_as_small? compares against
            tables_as_small?(nodes, homes, banked) && nodes.all? do |node|
              colors = taken[node.name]
              !colors || colors.sets.each_index.all? { |k| banked[node.scene].placement(bank_part_key(node.name, k)).narrow? }
            end
          rescue SpriteColorsOverflow
            false
          ensure
            @obj_banks = unbanked
            @pose_bank_colors = {}
          end

          # A sprite whose pictures do not all fit keeps one frame in sprite memory at a time.
          #
          # Every picture a sprite can show normally sits in the console's 32K of sprite memory
          # from the moment its scene starts, so a character costs every frame of every
          # animation it has, all the time. That is the fast arrangement — showing another
          # frame is pointing at different tiles — and it is what every sprite gets while the
          # pictures fit.
          #
          # When they do not, the sprite with the most to give back is given room for one frame
          # instead, and whenever the frame it is showing changes, that frame's pictures are
          # copied into the room out of the cartridge before the sprite is drawn. It is how the
          # console's own retail games put a full cast on screen: The Minish Cap gives each
          # character a slot of sixteen tiles and copies a frame into it when the frame changes.
          # More are given room this way until the pictures fit, and when nothing left would
          # give anything back, that is the friendly error.
          #
          # What it costs is the copy, and only on a frame where the pose changed: a sprite
          # holding still copies nothing, and one animating copies one frame's worth of tiles
          # each time it steps. The cartridge holds every frame at the same stride, blank room
          # included, so finding a frame is one multiply.
          #
          # What is weighed is a set of pictures and every sprite showing it (see PictureSet),
          # because a set is stored once however many sprites show it — so it gives nothing back
          # until all of them are kept to one frame, and then each costs a frame's room. A pool is
          # the usual case, and is often worth more kept whole. What has to give back is what is
          # over: the pictures every screen shows and the fullest scene's.
          def pick_set_for_one_frame(sets, one_frame)
            scene = @sprite_art.fullest_scene
            best = sets.reject { |set| one_frame.include?(set.names.first) }
                       .select(&:can_keep_to_one_frame?)
                       .max_by { |set| set.bytes_freed_by_one_frame(scene) }
            best if best&.bytes_freed_by_one_frame(scene)&.positive?
          end

          # Scenes take turns in sprite memory, and a scene's pictures are copied in as it is
          # entered, while the last scene's sprites are still on the screen: for a frame they are
          # drawn with the new pictures, and two scenes up at once show one scene's pictures for
          # both. So where there is room each scene's pictures keep places of their own, from those
          # of the scenes #scene_place_tiers names. +lay_out+ lays the sprites out into the blobs
          # given, each scene's from the unit given.
          def give_scenes_own_pictures(nodes, blobs, lay_out)
            scenes = nodes.filter_map(&:scene).uniq
            return if scenes.size < 2

            @scene_pictures = :shared
            measure = lambda do |starts|
              lay_out.call(SpriteLayout::Blobs.new(data_blobs: {}, codecs: {}), starts)
            end
            turns = measure.call(nil)
            # A picture of 256 colours starts on an even unit, so a scene is measured there as well
            # as where the pictures every screen shows end.
            base = turns.resident_end
            even = base.even? ? turns : measure.call(scenes.to_h { |scene| [scene, base + 1] })
            sizes = scenes.to_h { |scene| [scene, [turns.scene_spans.fetch(scene).size, even.scene_spans.fetch(scene).size]] }
            scene_place_tiers(scenes).each do |places, apart|
              starts = scene_starts_apart(sizes, base, apart)
              next unless measure.call(starts).fits?(sprite_memory_capacity)

              @sprite_art = lay_out.call(blobs, starts)
              return @scene_pictures = places
            end
          end

          # Which scenes keep places apart, most first, by the name the build report reads: all of
          # them, those that can be up together, those up together from the first pass.
          def scene_place_tiers(scenes)
            tiers = { apart: ->(_scene, _other) { true } }
            { partly_apart: scenes_up_together, together_apart: scenes_up_together_from_start }.each do |places, apart|
              tiers[places] = apart if scenes.combination(2).any? { |scene, other| apart.call(scene, other) }
            end
            tiers
          end

          # The most scenes every order of placing is tried for.
          MOST_SCENES_EVERY_ORDER = 7

          # Where each scene's pictures start so that no two scenes +apart+ picks share a unit.
          # +sizes+ is each scene's size in units where it starts at +base+, the end of the pictures
          # every screen shows, and where it starts on an even unit.
          #
          # Each scene in turn takes the first place that is clear of the scenes it must not share
          # with. The order decides how much that takes, so for a few scenes every order is tried
          # and the least taken, and for more the biggest scenes are placed first. The order starts
          # from the sizes and names, never from how the game declared the scenes.
          def scene_starts_apart(sizes, base, apart)
            order = sizes.keys.sort_by { |scene| [-sizes.fetch(scene).first, scene.to_s] }
            orders = order.size > MOST_SCENES_EVERY_ORDER ? [order] : order.permutation
            best = nil
            orders.each do |tried|
              spans = place_in_order(tried, sizes, base, apart)
              top = spans.each_value.map(&:end).max
              best = [top, spans] if best.nil? || top < best.first
            end
            best.last.transform_values(&:begin)
          end

          def place_in_order(order, sizes, base, apart)
            order.each_with_object({}) do |scene, spans|
              others = spans.filter_map { |other, span| span if apart.call(scene, other) }
              at_base, on_even = sizes.fetch(scene)
              tries = [base...(base + at_base)] +
                      others.map { |span| span.end + (span.end & 1) }.sort.map { |start| start...(start + on_even) }
              spans[scene] = tries.find { |span| others.none? { |other| spans_meet?(span, other) } }
            end
          end

          def spans_meet?(one, other) = one.begin < other.end && other.begin < one.end

          # A test of two scenes: can one's sprites be on the screen as the other runs? A scene runs
          # where a line picks it, the variable of that line holding its value, or calls it by name.
          # So two scenes picked by one value of one variable can be up together, and so can two
          # picked by two variables. A scene called by name may be up with any other; a scene
          # nothing calls is never up.
          def scenes_up_together
            ways = scene_reaches(skip_unreached: true)
            lambda do |scene, other|
              ways.fetch(scene, []).product(ways.fetch(other, [])).any? { |one, two| picked_at_once?(one, two) }
            end
          end

          def picked_at_once?(one, two) = one.nil? || two.nil? || one.first != two.first || one.last == two.last

          # A test of two scenes: are both up from the first pass?
          def scenes_up_together_from_start
            up = scenes_up_on_first_pass
            ->(scene, other) { up.include?(scene) && up.include?(other) }
          end

          # The scenes certain to run on the first pass: each picked by a line of the game loop
          # itself, by a variable nothing before that line has written, so it still holds the value
          # it started with.
          def scenes_up_on_first_pass
            loop_node = @program.children.find { |node| node.kind == :loop } or return []
            starts = IR::Movement.start_values(@program)
            routines = @program.children.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
            written = Set.new
            loop_node.children.each_with_object([]) do |statement, up|
              if statement.kind == :case && !written.include?(statement.var)
                up.concat(statement.clauses.filter_map { |value, target| target if value == starts[statement.var] })
              end
              written.merge(IR::Movement.written_by(statement))
              IR::Movement.written_below(statement, routines, Set.new) { |name| written << name }
            end.uniq
          end

          # A scene's pictures and colors stay in the console's memory until a scene that uses the
          # same places is copied in. +bit+ is the scene's bit in the note of which are still there,
          # or nil for one copied in each time it takes over; +replaces+ is the bits its copy
          # clears.
          SceneCopy = Data.define(:bit, :replaces)

          # The most scenes the note has bits for.
          MOST_SCENES_KEPT = 32

          # A scene is kept where some other scene's copy leaves it alone, and the other way round.
          # One with a picture the game paints never is, since its list can change while its scene
          # is away.
          def scene_copies
            @scene_copies ||= begin
              sending = @scene_sends.select { |_scene, send| send.art || send.obj_palette }.keys.sort_by(&:to_s)
              kept = sending.reject { |scene| painted_in_scene?(scene) }.select do |scene|
                sending.any? { |other| other != scene && !copy_replaces?(other, scene) && !copy_replaces?(scene, other) }
              end.first(MOST_SCENES_KEPT)
              sending.to_h do |scene|
                replaces = kept.each_with_index.sum { |other, bit| other != scene && copy_replaces?(scene, other) ? 1 << bit : 0 }
                [scene, SceneCopy.new(bit: kept.index(scene), replaces: replaces)]
              end
            end
          end

          def painted_in_scene?(scene) = @painted_sprite_scenes&.key?(scene) || handover.arrival(scene).painted_pictures.any?

          # Does the copy of +scene+ write over pictures or colors that +other+ draws from?
          def copy_replaces?(scene, other)
            spans = [scene, other].map { |name| @sprite_art&.scene_spans&.[](name) }
            return true if spans.all? && spans_meet?(*spans)

            tables = [scene, other].map { |name| (@scene_sends.fetch(name, NOTHING_SENT).obj_palette unless scene_colors_picked?(name)) }
            tables.all? && tables.first != tables.last
          end

          # The pairs of scenes up from the first pass that share places, as [name, name].
          def scenes_up_together_sharing
            scenes_up_on_first_pass.combination(2).select { |scene, other| copy_replaces?(scene, other) || copy_replaces?(other, scene) }
                                   .map { |pair| pair.map { |scene| IR::Modes.strip_scene_prefix(scene).to_sym } }
          end

          # The least sprite memory each scene could need, by scene as SpriteLayout#screens returns
          # them: laid out again with every set of pictures kept to one frame at a time where that
          # is smaller than the set kept whole. Only the report reads it, so nothing of this layout
          # is kept — not its records, not its blobs.
          def least_sprite_screens(nodes, sets, painted)
            smaller = sets.select { |set| set.can_keep_to_one_frame? && set.smaller_kept_to_one_frame? }
            blobs = SpriteLayout::Blobs.new(data_blobs: {}, codecs: {})
            SpriteLayout.new(nodes: nodes, pictures: @obj_pictures, painted: painted, first_tile: first_sprite_tile,
                             one_frame: Set.new(smaller.flat_map(&:names)), blobs: blobs,
                             grouped: @grouped_pictures,
                             tile_sets: @sprite_tile_sets.transform_values(&:count)) { |_pictures, placed| placed }
                        .screens
          end

          # Each scene's sprite memory for the report: what it takes, how much of that is shared
          # rooms, and the least it could take — never more than it takes, since a set the least
          # layout keeps to one frame on a screen where that is bigger is not one the build would.
          #
          # +least+ is nil where the build stopped before working it out, and then the least is
          # given as what the scene took.
          def sprite_screens_report(objects, least)
            sent = sprites_sent_as_shown(objects)
            @sprite_art.screens.map do |scene, (bytes, rooms)|
              fewest, = least ? least.fetch(scene) : [bytes]
              VBlank::Diagnostics::VideoMemory::Screen.new(scene: scene && Modes.strip_scene_prefix(scene).to_sym,
                                                            used: bytes, room_bytes: rooms,
                                                            least_needed: [fewest, bytes].min,
                                                            sprites: sprite_map(scene, objects, sent),
                                                            own_from: scene ? @sprite_art.own_tiles_from(scene) : 0,
                                                            picture_groups: @grouped_pictures.map_entries(scene, @sprite_art.group_bases))
            end
          end

          # Where each sprite up in +scene+ drew from, its own and the ones every screen shows: the
          # run of tiles it was given, what is in them and who else draws from the same run.
          # A sprite is listed under the name the game wrote — nil for one it named nothing, a
          # letter of text — and the sprites of one name drawing from one run, a pool's slots, are
          # one entry saying how many there are. +sent+ is the names of the sprites whose pool's
          # pictures are copied in the first time each is shown.
          def sprite_map(scene, objects, sent)
            nodes = @picture.objects.select { |node| up_in_scene?(node, scene) }
            runs = nodes.to_h { |node| [node.name, sprite_tile_run(objects.fetch(node.name), node)] }
            nodes.group_by { |node| [node.declared, runs.fetch(node.name)] }.map do |(name, (first, tiles)), alike|
              node = alike.first
              record = objects.fetch(node.name)
              VBlank::Diagnostics::VideoMemory::Placed.new(
                sprite: name, count: alike.size, pictures: node.poses.uniq, first_tile: first, tiles: tiles,
                tiles_alone: record.rooms ? record.rooms.units : tiles,
                address: SpriteDrawing::OBJ_TILE_BASE + (first * VBlank::Diagnostics::VideoMemory::TILE_BYTES),
                pieces: record.pieces, poses: pose_piece_tiles(node, record, first),
                held: tiles_held(node, record, sent),
                # A sprite with no run of its own shares nothing: its pictures come by groups.
                shares_with: nodes.select { |other| tiles.positive? && other.declared != name && runs.fetch(other.name) == [first, tiles] }
                                  .map(&:declared).uniq
              )
            end
          end

          # Is +node+ up while +scene+ is (nil being what every screen shows)?
          def up_in_scene?(node, scene) = node.scene.nil? || node.scene == scene

          # A sprite's run of tiles: the one it was given, or, for a sprite sharing rooms with the
          # others of its scene showing the same pictures, every one of those rooms. A sprite whose
          # pictures all come by groups keeps no run, and is counted as starting where its first picture
          # is in its set's room.
          def sprite_tile_run(record, node)
            rooms = record.rooms
            return [rooms.first, rooms.units * rooms.count] if rooms
            return [pose_piece_tiles(node, record, 0).flat_map(&:last).min, 0] if record.tile_units.zero? && @obj_pictures.fetch(node.name).grouped?

            [record.tile_index, record.tile_units]
          end

          # Each of a sprite's pictures with the first tile of each of its pieces. A sprite kept to
          # one frame has every picture start where its room does, with its pieces following one
          # another from there.
          #
          # A sprite whose pictures come by groups has each pose's tiles written in its table of
          # poses, since a grouped pose is drawn from its place in its set's room and not from the
          # sprite's run (see SpriteLayout#grouped_placement).
          def pose_piece_tiles(node, record, first)
            pictures = @obj_pictures.fetch(node.name)
            if pictures.grouped?
              return node.poses.each_index.map do |k|
                [node.poses[k], (0...record.pieces).map { |piece| record.pose_words[(piece * record.pose_count) + k] & OBJ_TILE_NUMBER_MASK }]
              end
            end

            starts = record.frames ? pictures.room_starts : pictures.starts
            node.poses.zip(starts).map { |pose, at| [pose, at.map { |tile| first + tile }] }
          end

          # A word of a sprite's table of poses keeps the tile number in its low ten bits.
          OBJ_TILE_NUMBER_MASK = 0x3FF

          # What a sprite's run holds, in the words of Diagnostics::VideoMemory::Placed.
          def tiles_held(node, record, sent)
            return :shared_rooms if record.rooms
            return :one_frame if record.frames
            return :painted if painted_sprite?(node)
            return :sent_as_shown if sent.include?(node.name)
            return :by_groups if @obj_pictures.fetch(node.name).grouped?

            :whole
          end

          # The sprites whose pool's pictures are copied in the first time each is shown, worked
          # out from +objects+ the way the finished build works them out (see PoseSends), so a
          # build that stops on sprite memory says the same of them. The tables it would write
          # are thrown away.
          def sprites_sent_as_shown(objects)
            PoseSends.new(objects: objects, pictures: @obj_pictures, blobs: {}).pools.values.flat_map(&:sprites).to_set
          end

          # Out of sprite memory: the friendly words, and the map of the last try with them.
          def sprite_memory_full!(nodes)
            raise SpriteMemoryFull.new(sprite_art_overflow_message(nodes),
                                       sprite_memory: sprite_memory_report(@sprite_art.sprites, least: nil))
          end

          # Out of room for sprite pictures. Name the greediest, since the fix is nearly
          # always one piece of art rather than "fewer sprites" — and say what sharing
          # already saved, because a reader's first question is whether it is doing
          # anything.
          def sprite_art_overflow_message(nodes)
            scene = @sprite_art.fullest_scene
            sprites = @sprite_art.sprites
            # A sprite whose pictures all come by groups holds nothing of its own, and is not named.
            holding = nodes.select { |node| up_in_scene?(node, scene) && sprites[node.name].tile_units.positive? }
            worst = holding.max_by(3) { |node| sprites[node.name].tile_units }
            # Name the pictures rather than the sprites: an author named the pictures, and a
            # sprite's own name is the framework's.
            named = worst.map { |node| ":#{node.poses.first} (#{sprites[node.name].tile_units * 32})" }
            biggest = named.any? ? ", and its biggest pictures are #{named.uniq.join(', ')}" : ""
            "The sprites' pictures need #{@sprite_art.bytes} bytes at once, and the console keeps them in " \
              "#{sprite_memory_capacity}#{beside_painted_screen_words}. Only one scene's are needed at a time. #{fullest_scene_phrase(scene)}" \
              "#{biggest}. When that makes room, a sprite that animates keeps only one frame at a time in this " \
              "memory, and that was not enough. To fix this, use fewer pictures there, or smaller ones." \
              "#{picture_groups_overflow_words(scene)}" \
              "#{" Sharing already saved #{@sprite_art.saved} bytes." if @sprite_art.saved.positive?}"
          end

          # The set of picture groups to make smaller, when the scene's groups are what fill it: the
          # sentences that name the set and its worst groups up together, or nothing where taking
          # every group's room out of the scene would still leave it too full.
          def picture_groups_overflow_words(scene)
            worst = @grouped_pictures.biggest_set_on(scene)
            return "" unless worst && @grouped_pictures.room_bytes_on(scene) >= @sprite_art.bytes - sprite_memory_capacity

            pictures = worst.biggest.map { |picture, size| ":#{picture} (#{size})" }.join(", ")
            together = VBlank::Diagnostics::VideoMemory::UpTogether.groups_words(worst.groups)
            " Of that, picture_groups :#{worst.name} take #{worst.room_bytes} bytes. In it, #{together} " \
              "#{worst.groups.length == 1 ? 'needs' : 'can be up together and need'} the most: #{worst.bytes} bytes. " \
              "The biggest pictures there are #{pictures}. To make room for the groups, use fewer pictures in " \
              "#{worst.groups.length == 1 ? 'that group' : 'those groups'}, or smaller ones" \
              "#{", or take the set [#{worst.groups.join(', ')}] out of up_together" if worst.groups.length > 1}."
          end

          # A scene is a routine named after the state it draws, with a prefix of the
          # framework's in front. The author wrote the state.
          def fullest_scene_phrase(scene)
            return "The fullest is what every screen shows" if scene.nil?

            "The fullest is the :#{scene.to_s.delete_prefix('_scene_')} scene"
          end

          # Which rotation group each turning sprite uses. The console draws a sprite that turns
          # or changes size through one of 32 parameter groups (its "affine slot"); a sprite that
          # does neither keeps its default upright, drawn-size settings, gets no group, and costs
          # nothing. More than 32 is a friendly error — the hardware simply has no more.
          #
          # Worked out here, beside the sprites' places and before any of them is built, because
          # it is the same kind of fact: something the build hands the sprite. It used to be
          # written into each sprite after it was built, which left the drawing reading a field
          # nothing in the construction mentioned.
          def affine_slots(nodes)
            turning = nodes.select { |node| object_transformed?(node) }
            if turning.size > MAX_AFFINE_GROUPS
              raise LoweringError,
                    "#{turning.size} sprites turn or change size, but the console can do that to at " \
                    "most #{MAX_AFFINE_GROUPS} at once. Turn or resize fewer sprites at the same time."
            end
            turning.each_with_index.to_h { |node, group| [node.name, group] }
          end

          # The sine table every turning sprite reads, baked into ROM once. A game with nothing
          # that turns or resizes has no table at all.
          def prepare_affine(nodes)
            return if nodes.none? { |node| object_transformed?(node) }

            @blobs[OBJ_SINE_BLOB] = build_sine_table
          end

          # The sine lookup table as ROM bytes: sin(d°) in 8.8 fixed point for d in
          # 0..449, each a signed 16-bit little-endian value (256 = 1.0, -256 = -1.0).
          # Built from the same helper the reference interpreter reads, so the two cannot
          # turn a sprite through different numbers.
          def build_sine_table
            (0...OBJ_SINE_ENTRIES).map { |degrees| Affine.sine(degrees) }.pack("s<*")
          end

          def check_fade_windows_fit!
            spent = @sprite_rows.count
            total = spent + twin_object_count
            # A twin is drawn at a place it keeps for itself, so a game with any keeps its rows in
            # the console's own table (see SpriteDrawing::HeldTable).
            return if twin_object_count.zero? || total <= MAX_SPRITES

            raise LoweringError,
                  "#{@placed_fade.count} sprites are kept out of a fade, and each one needs a second " \
                  "slot in the sprite table to hold the fade off it. That is #{total} slots with the " \
                  "#{spent} sprites themselves, and the console draws #{MAX_SPRITES} at once. " \
                  "To fix this, keep fewer sprites out of the fade, or use fewer sprites."
          end

          # Out of places in the console's sprite table. A game whose sprites are one object
          # each gets the plain count; one with a picture too big for a single object gets
          # told which sprites are spending several, since that is the part nobody wrote.
          def check_sprite_count_fits!(nodes)
            spent = @sprite_rows.count
            most = Console::ADVANCE.sprite_places
            return if spent <= most

            raise LoweringError,
                  "This game needs #{spent} places for sprites. A game can keep places for #{most} sprites." \
                  "#{busiest_scene_sentence}#{big_sprites_sentence(nodes)}"
          end

          # Which scene spends the most places, in a game whose scenes take turns at them.
          def busiest_scene_sentence
            scenes = @sprite_rows.busiest.scenes
            return "" if scenes.empty?

            named = scenes.map { |scene| ":#{Modes.strip_scene_prefix(scene)}" }.join(" and ")
            " The sprites of two scenes that are not on the screen at the same time use the same places. " \
              "The busiest is #{named}, with #{@sprite_rows.busiest.count}."
          end

          # Which sprites are drawn as more than one object, given in the author's own names
          # — the pictures, since a sprite's own name is the framework's.
          def big_sprites_sentence(nodes)
            big = nodes.select { |node| @obj_pictures.fetch(node.name).pieces > 1 }
            return " To fix this, use fewer sprites." if big.empty?

            named = big.map { |node| ":#{node.poses.first} (#{@obj_pictures.fetch(node.name).pieces} each)" }
            " A picture bigger than #{OBJ_MAX_SIDE}x#{OBJ_MAX_SIDE} is drawn as several sprites at once. " \
              "These pictures spend more than one: #{named.uniq.join(', ')}. To fix this, draw them " \
              "smaller, or use fewer sprites."
          end

          # Sort the sprites' colors into the table they all read from.
          #
          # A sprite that draws from few enough colors is stored half a byte a pixel and
          # reads one bank of that table — sixteen colors of its own, shared with nothing
          # unless it happens to use the same ones. It costs half the sprite memory of the
          # same picture stored the old way, and nothing about the program asks for it: the
          # count of colors in the art decides it. A sprite with more colors than a bank
          # holds keeps the whole-byte storage and reads across the whole table, exactly
          # as every sprite did before this.
          #
          # The unit is the sprite, not the picture, because which way the console reads a
          # sprite is one bit in that sprite's own table entry — so all of its poses are
          # stored the same way, out of one bank.
          #
          # The sixteen groups take turns by scene, the way the pictures do. The sprites every
          # screen shows are laid out first and keep their groups throughout; each scene's own
          # go on from that into the same groups as every other scene's (see
          # PaletteBanks#allocate_after), and that scene's table is sent as it takes over (see
          # Drawing#emit_scene_art_upload). So the budget is one screen's, not the game's. A game
          # whose sprites belong to no scene has the one table, exactly as before.
          #
          # #lay_out_object_colors settles where every color goes and returns the name each
          # scene's table is sent under; #write_object_colors puts the tables in the cartridge.
          def lay_out_object_colors(nodes, homes)
            @lent_lists = {}
            @lending = nil
            # Every list with a group of its own, the way a game that fits is laid out. Too many
            # lists can spill so many colours into the big way of storing them that even that
            # runs out, which is the same news: borrow.
            scene_palettes = begin
              lay_out_object_tables(nodes, homes)
            rescue SpriteColorsOverflow
              nil
            end
            unless scene_palettes && nodes.all? { |node| recolor_banks_narrow?(node) }
              @lent_lists = lists_to_lend(nodes)
              scene_palettes = lay_out_object_tables(nodes, homes)
              lend_spare_groups(nodes)
            end
            nodes.each { |node| recolor_banks_fit!(node) }
            give_scenes_own_colors(nodes, homes, scene_palettes)
          end

          # The tables of sprite colors #lay_out_object_colors settled, into the cartridge.
          def write_object_colors(homes, scene_palettes)
            place_changing_color_lists(homes, scene_palettes)

            # Every table the same length, so walking the one on screen (a tint, a fade that moves
            # the colours) is the same walk whichever it is.
            tables = @obj_banks.transform_values(&:entries)
            units = tables.values.map(&:size).max
            refuse_sprite_colors_over_border!(units)
            tables.transform_values! { |colors| colors + ([0] * (units - colors.size)) }
            @obj_palette_blob = :__obj_palette
            @obj_palette_units = units
            @blobs[@obj_palette_blob] = tables.fetch(nil).pack("v*")
            scene_palettes.each do |scene, blob|
              @blobs[blob] = tables.fetch(scene).pack("v*")
              keep_unpacked!(blob)
              record_scene_send(scene, obj_palette: blob)
            end
          end

          # A game in a border leaves the last group of sprite colours to the border (see
          # BorderSprites). A game laid out for the Color has at most eight lists of three colours for
          # its sprites, so its table never comes near; one that does would put its colours where the
          # border's are, and is told so rather than drawn in the border's colours.
          def refuse_sprite_colors_over_border!(units)
            return unless @border_tiles.positive?
            return if units <= border_first_color

            raise VBlank::BuildError,
                  "The game's sprites use #{units} places of the console's #{PaletteBanks::CAPACITY} sprite colors. " \
                  "The border round the screen uses the last #{PaletteBanks::BANK_SIZE}. To fix this, use fewer " \
                  "colors in the sprites, or give fewer sprites colors of their own."
          end

          # The table every scene shows, then each scene's own going on from it; returns the
          # name each scene's table is sent under. +homes+ is #changing_color_list_homes.
          def lay_out_object_tables(nodes, homes)
            everywhere = nodes.reject(&:scene)
            @obj_banks = { nil => object_banks(everywhere, lists: homes.select { |_name, scene| scene.nil? }.keys) }
            nodes.filter_map(&:scene).uniq.each_with_index.to_h do |scene, index|
              in_scene = nodes.select { |node| node.scene == scene }
              @obj_banks[scene] = object_banks(in_scene, after: @obj_banks[nil], scene: scene,
                                                         lists: homes.select { |_name, home| home == scene }.keys)
              [scene, :"__obj_palette_scene_#{index}"]
            end
          end

          # A scene's table of sprite colors is sent as the scene is entered, so for a frame the
          # last scene's sprites are drawn in the new colors. Where the colors of every scene fit
          # together, one table holds them all and nothing is sent; failing that, a table holds the
          # colors of each group of scenes up together (#scene_place_tiers). Takes and returns the
          # name each scene's table is sent under. A game that lends groups of colors to its lists
          # is laid out as it was.
          def give_scenes_own_colors(nodes, homes, scene_palettes)
            scenes = scene_palettes.keys
            return scene_palettes if scenes.size < 2

            @scene_colors = :shared
            return scene_palettes if @lending

            together = lay_out_grouped_tables(nodes, homes, {})
            if together
              @scene_colors = :apart
              return use_object_tables(together)
            end

            scene_place_tiers(scenes).except(:apart).each do |places, apart|
              groups = scene_groups(scenes, apart)
              next unless groups.any? { |group| group.size > 1 }

              grouped = lay_out_grouped_tables(nodes, homes, groups.each_with_index.to_h do |group, index|
                [:"__obj_palette_group_#{index}", group]
              end)
              next unless grouped

              @scene_colors = places
              return use_object_tables(grouped)
            end
            scene_palettes
          end

          # +scenes+ parted so that any two +apart+ picks are in one part.
          def scene_groups(scenes, apart)
            scenes.each_with_object([]) do |scene, found|
              joined, rest = found.partition { |group| group.any? { |other| apart.call(scene, other) } }
              found.replace(rest + [joined.flatten + [scene]])
            end
          end

          # The tables where the colors of each of +groups+ (by the name its table is sent under)
          # are laid together, or where no group is given one table of every sprite's colors. nil
          # where they do not fit, or a sprite now stored the small way would be stored the big way.
          def lay_out_grouped_tables(nodes, homes, groups)
            everywhere = groups.empty? ? nodes : nodes.reject(&:scene)
            base_lists = homes.select { |_name, scene| groups.empty? || scene.nil? }.keys
            base = object_banks(everywhere, lists: base_lists)
            banks = Hash.new(base)
            banks[nil] = base
            sent = {}
            groups.each do |name, group|
              in_group = nodes.select { |node| group.include?(node.scene) }
              lists = homes.select { |_list, home| group.include?(home) }.keys
              table = object_banks(in_group, after: base, lists: lists)
              group.each do |scene|
                banks[scene] = table
                sent[scene] = name
              end
            end
            return unless tables_as_small?(nodes, homes, banks)

            ObjectTables.new(banks: @obj_banks.keys.to_h { |scene| [scene, banks[scene]] }, sent: sent)
          rescue SpriteColorsOverflow
            nil
          end

          # Is every picture and list that is stored the small way under the tables laid out already
          # still so under +banks+, and do the tables stay clear of a border's colors?
          def tables_as_small?(nodes, homes, banks)
            return false if @border_tiles.positive? &&
                            banks.values.any? { |table| table.entries.size > border_first_color }

            pictures = nodes.all? do |node|
              keys = [node.name, *node.recolors.each_index.map { |index| recolor_key(node, index) },
                      *pose_bank_keys(node)]
              keys.all? { |key| stored_as_small?(node, key, banks[node.scene]) }
            end
            pictures && homes.all? { |name, scene| banks[scene].placement(color_list_key(name)).narrow? }
          end

          def stored_as_small?(node, key, table)
            laid = @obj_banks.fetch(node.scene)
            !laid.known?(key) || !laid.placement(key).narrow? || table.placement(key).narrow?
          end

          def border_first_color = BorderSprites::COLOR_GROUP * PaletteBanks::BANK_SIZE

          def use_object_tables(tables)
            @obj_banks = tables.banks
            tables.sent
          end

          # More lists than groups: the lists that borrow a group as the game runs, numbered.
          #
          # The original games hand groups out this way — a thing takes one as it is made and
          # gives it back as it goes — so what has to fit is what is on screen at once, never a
          # room or a scene. Here the framework does it for the game: every list a sprite can
          # draw with borrows, except two kinds that keep a group of their own. A list told to
          # hold other colours as the game runs already is a group that takes turns. And a list
          # the same as a sprite's own colours shares that sprite's group for nothing, so
          # borrowing would only cost one. The same means the same colours drawn: a list that differs
          # from a sprite's only in its see-through slot shares that sprite's group too.
          def lists_to_lend(nodes)
            own = nodes.filter_map { |node| authored_palette(node) }
            nodes.flat_map { |node| node.recolors.grep(Array) }.uniq
                 .reject { |list| own.any? { |colors| PaletteBanks.same_drawn_colors?(colors, list) } }
                 .each_with_index.to_h
          end

          # The groups no table uses in any scene are the ones lent out, and the borrowed
          # lists' colours go in the cartridge for the copy into them, with each one's family when
          # any sprite has one.
          def lend_spare_groups(nodes)
            used = @obj_banks.each_value.flat_map(&:banks_used)
            spare = (0...PaletteBanks::BANKS).to_a - used
            return @lending = nil if spare.empty?

            blob = :__lent_colors
            @blobs[blob] = @lent_lists.keys.flat_map { |list| pad_to_bank(list) }.pack("v*")
            keep_unpacked!(blob) # read from the middle, by the list being lent
            family = lent_families(nodes)
            families = (:__lent_color_families unless family.empty?)
            if families
              @blobs[families] = @lent_lists.each_value.map { |number| family.fetch(number, 0) }.pack("V*")
              keep_unpacked!(families) # read by the list's number
            end
            wearers = @lent_lists.to_h { |list, number| [number, nodes.select { |node| node.recolors.include?(list) }.map(&:name)] }
            @lending = LentColors.new(blob: blob, banks: spare, families: families, wearers: wearers)
          end

          # Lent lists one sprite wears by turns, and no other sprite ever does — the lists of its
          # `draw_with` that borrow — are a family, numbered from 1. A sprite stepping through them
          # a frame at a time (a fade done with lists) wears a new one every frame, and a group
          # goes back only once a whole frame has passed without it, so every such sprite would
          # hold two groups at once: the one it wears and the one it wore. With a family it takes
          # back the one its family held the frame before instead (see
          # SpriteDrawing#emit_lend_colors_routine). Since no other sprite wears the family's lists,
          # that group was its own, and nothing drawn later in the frame loses its colours. A list
          # two sprites can wear — a pool's things, two sprites drawn with the same lists — is in
          # no family. A lent list's number -> its family's.
          def lent_families(nodes)
            worn = nodes.map { |node| node.recolors.grep(Array).select { |list| lent?(list) }.map { |list| @lent_lists.fetch(list) }.uniq }
            wearers = worn.flatten.tally
            own = worn.map { |numbers| numbers.select { |number| wearers[number] == 1 } }.select { |numbers| numbers.length > 1 }
            own.each_with_index.with_object({}) { |(numbers, i), family| numbers.each { |number| family[number] = i + 1 } }
          end

          # Does the list of colours +list+ borrow its group?
          def lent?(list) = @lent_lists.key?(list)

          # Does +node+ draw with a list that borrows its group?
          def lends?(node) = node.recolors.any? { |list| lent?(list) }

          # Which table each changing list's group goes in: name -> the scene, or nil for the table
          # every scene shows. A list only one scene's sprites draw with takes a group while
          # that scene is up and gives it back to the others. One that sprites of several
          # scenes draw with — or a sprite every scene shows — keeps one group throughout, so
          # the colours it holds are in the same place whichever scene asks.
          def changing_color_list_homes(nodes)
            users = Hash.new { |hash, name| hash[name] = [] }
            nodes.each do |node|
              node.recolors.grep(Symbol).uniq.each { |name| users[declared_color_list!(name, node).name] << node.scene }
            end
            users.transform_values { |scenes| scenes.uniq.one? ? scenes.first : nil }
          end

          # The declaration of the changing list +name+ that +node+ is drawn with.
          def declared_color_list!(name, node)
            @color_list_nodes.fetch(name) do
              raise LoweringError,
                    "sprite object #{node.name.inspect} is drawn with undeclared list of colors #{name.inspect}"
            end
          end

          # Lay each changing list's sets out in the cartridge and record where its group landed.
          # A list goes with the table that holds its group (+sent+ is the name each scene's table
          # goes under): sending that table puts the declared colors back, so the list is written
          # again after it, and another table holds other colors in that group, so the list is
          # written only while its own is in. A table nothing sends holds the group for good, so
          # the list is written as it changes, whichever scene is up.
          def place_changing_color_lists(homes, sent)
            homes.each do |name, scene|
              node = @color_list_nodes.fetch(name)
              bank = @obj_banks.fetch(scene).placement(color_list_key(name)).bank
              @color_lists[name] = ChangingColors.new(blob: color_sets_blob(name), count: node.recolors.length,
                                                      group_at: OBJ_PALETTE + (bank * PaletteBanks::BANK_SIZE * 2),
                                                      source_var: IR::Nodes::ColorList.source_var(name),
                                                      table: sent[scene])
            end
          end

          # The sets the changing list +name+ can hold, laid end to end in the cartridge sixteen
          # colours each with its declared colours last, made the first time it is asked for.
          def color_sets_blob(name)
            blob = :"__color_sets_#{name}"
            return blob if @blobs.key?(blob)

            node = @color_list_nodes.fetch(name)
            @blobs[blob] = (node.recolors + [node.colors]).flat_map { |set| pad_to_bank(set) }.pack("v*")
            keep_unpacked!(blob) # picked out of by a number the game works out, so it stays where it is put
            blob
          end

          # What a changing list's group is asked for by.
          def color_list_key(name) = [:color_list, name]

          # What the group one of a sprite's other lists landed in is asked for by: the list's
          # own where it is one that changes, since every sprite drawn with it reads the same
          # group, and otherwise the sprite's.
          def recolor_key(node, index)
            list = node.recolors[index]
            list.is_a?(Symbol) ? color_list_key(list) : [:recolor, node.name, index]
          end

          # The colour table +nodes+ draw from, going on from +after+ for a scene's own. +lists+
          # are the changing lists whose groups go in this table.
          def object_banks(nodes, after: nil, scene: nil, lists: [])
            pictures = nodes.flat_map do |node|
              colors = []
              node.poses.each do |image|
                bmp = @bitmaps.fetch(image) do
                  raise LoweringError,
                        "sprite object #{node.name.inspect} references undefined image #{image.inspect}"
                end
                scan_object_colors(bmp, colors)
              end
              authored = authored_palette(node)
              if (banked = @pose_bank_colors[node.name])
                (@banked_sprite_colors ||= {})[node.name] = colors.size
                next pose_color_pictures(node, banked)
              end
              if sprite_bank_parts(node)
                (@banked_sprite_colors ||= {})[node.name] = colors.size
                next bank_part_pictures(node, authored)
              end
              # A pose of several banks whose cut cannot follow its pieces (SpriteCut#parts_of: more
              # pieces than one sprite takes, or a sprite that turns) has entries that mix banks, so
              # it is stored a whole byte a pixel, drawn from the whole table.
              next PaletteBanks::Picture.new(key: node.name, colors: colors, wide: true) if authored && authored.length > PaletteBanks::BANK_SIZE

              PaletteBanks::Picture.new(key: node.name, colors: colors, authored: authored)
            end
            pictures += recolor_pictures(nodes) + changing_list_pictures(lists)
            # Nothing is ever drawn from the first entry of the sprites' table, so its first
            # group is a group like any other.
            PaletteBanks.new(pictures, after: after, first_entry_shown: false)
          rescue PaletteBanks::Overflow
            raise SpriteColorsOverflow, object_colors_overflow_message(pictures, scene)
          end

          # A sprite of poses of several banks (Assets::Image#banked?, `image ..., banks:`), drawn the
          # console's way: each entry of the sprite table names its own bank of sixteen (GBATEK, "LCD
          # OBJ - OAM Attributes": attribute 2, bits 12-15), so each bank's part of the poses' list is
          # laid as a bank of its own, pinned as written, and two sprites or lists of the same colours
          # share it. The sprite's own key is its first part, so it is stored the small way.
          def bank_part_pictures(node, authored)
            places = @bitmaps.fetch(node.poses.first).bank_places
            parts = authored.each_slice(places).each_with_index.map do |part, k|
              PaletteBanks::Picture.new(key: bank_part_key(node.name, k), colors: [], authored: part)
            end
            [PaletteBanks::Picture.new(key: node.name, colors: [], authored: authored.first(places)), *parts]
          end

          # A sprite whose poses each name a bank of their own colors (#pose_colors): each list is
          # a bank's picture, so two that fit in one bank share it, and the sprite's own key is its
          # first list, so it is stored the small way.
          def pose_color_pictures(node, banked)
            lists = banked.sets.each_with_index.map do |colors, k|
              PaletteBanks::Picture.new(key: bank_part_key(node.name, k), colors: colors)
            end
            [PaletteBanks::Picture.new(key: node.name, colors: banked.sets.first), *lists]
          end

          # The keys of the banks a sprite's poses name (#pose_color_pictures), none for any other
          # sprite. A table that cannot keep one of them narrow has no bank for its poses to name.
          def pose_bank_keys(node)
            banked = @pose_bank_colors[node.name] or return []

            banked.sets.each_index.map { |k| bank_part_key(node.name, k) }
          end

          # What the bank of part +part+ of sprite +name+'s colours is asked for by.
          def bank_part_key(name, part) = [:bank_part, name, part]

          # Whether +key+ is one #bank_part_key made.
          def bank_part_key?(key) = key.is_a?(Array) && key.first == :bank_part

          # How many colours +picture+ (a PaletteBanks::Picture) draws, for a message: a sprite cut
          # into banks counts every bank's colours it draws, which its own picture does not hold.
          def colors_counted(picture) = @banked_sprite_colors&.[](picture.key) || picture.colors.size

          # Which bank's part each entry of each pose of +node+ DRAWS, for a sprite whose poses are all
          # of several banks and cut along their pieces (SpriteCut#parts_of): a list for each pose, an
          # entry a box, in the order of the cut. nil for any other sprite, which is drawn as before:
          # one that turns, resizes or is painted is one box, and one drawn with other lists names one
          # bank for all its entries. A pose that is another one turned has the parts of that one.
          def sprite_bank_parts(node)
            (@sprite_bank_parts ||= {}).fetch(node.name) do
              @sprite_bank_parts[node.name] = bank_parts_found(node)
            end
          end

          def bank_parts_found(node)
            images = node.poses.map { |pose| @bitmaps.fetch(pose) }
            return nil unless images.all?(&:banked?) && images.map(&:colors).uniq.one?
            return nil if object_transformed?(node) || painted_sprite?(node) || !node.recolors.empty?

            cutter = SpriteCut.new(@bitmaps)
            mirrors = PoseCutter.new(@bitmaps).cut(node, transformed: false).mirrors
            parts = images.map { |bmp| cutter.parts_of(bmp) }
            return nil if parts.each_with_index.any? { |list, k| list.nil? && mirrors[k].nil? }

            parts.each_with_index.map { |list, k| mirrors[k] ? parts.fetch(mirrors[k].source) : list }
          end

          # The table a sprite's colours are in: its scene's, or the one every screen shows.
          def obj_banks_for(node) = @obj_banks.fetch(node.scene)

          # The other lists a sprite can be drawn with, each a bank of its own.
          #
          # Which colours a sprite's pixels show is the bank named in its table entry, and
          # nothing else — the pixels themselves are places in a bank. So drawing a sprite with
          # another list is naming another bank, laid out the way the sprite's own is: each list
          # goes in as a table no picture draws from, pinned as written, and two sprites (or the
          # thirty slots of a pool) that name the same list share its bank.
          def recolor_pictures(nodes)
            nodes.flat_map do |node|
              node.recolors.each_with_index.filter_map do |list, index|
                next if list.is_a?(Symbol) # a list that changes has one group, its own (see below)
                next if lent?(list) # ...and one that borrows has whichever it is lent

                PaletteBanks::Picture.new(key: [:recolor, node.name, index], colors: [], authored: list)
              end
            end
          end

          # A list that changes takes one group, and shares it with nothing. Its colours are
          # written into the group as the game runs, so anything else reading those sixteen —
          # a picture that happens to use the same colours, another list declared the same —
          # would change colour with it. However many sets pass through it, and however many
          # sprites draw with it, it is the one group.
          def changing_list_pictures(names)
            names.map do |name|
              PaletteBanks::Picture.new(key: color_list_key(name), colors: [],
                                        authored: @color_list_nodes.fetch(name).colors, keeps_to: color_list_key(name))
            end
          end

          # A sprite drawn with other lists has to be stored the small way, and so does every
          # list — a bank is the only thing its table entry can name. When the banks ran out,
          # one of them was stored the big way instead, and that is a friendly error.
          def recolor_banks_fit!(node)
            return if recolor_banks_narrow?(node) && (@lending || !lends?(node))

            shared = scene_lists_in_use(node.scene)
            unless shared.empty?
              raise LoweringError,
                    "#{whose_sprites(node.scene)} and the lists of colors they draw with need more than the " \
                    "#{PaletteBanks::BANKS} groups of colors the console holds for sprites. The sets given to " \
                    "`colors_in_use` take #{shared.length} of these groups. The biggest is " \
                    "#{@color_list_nodes.fetch(shared.first).busiest_set}. Each list in no set takes one group, " \
                    "and so does each sprite with different colors.#{shared_sprites_note(node.scene)}" \
                    "#{wide_pictures_note(node.scene)} To fix " \
                    "this, give that set fewer lists, or tell sprites to draw_with fewer lists that are in no set."
            end
            unless @lent_lists.empty?
              raise LoweringError,
                    "#{whose_sprites(node.scene)} draw with more lists of colors than the console can hold. The " \
                    "console holds #{PaletteBanks::BANKS} groups of colors for sprites. Each sprite with " \
                    "different colors takes one group, and so does each list told to `recolor` or given to " \
                    "`colors_in_use`.#{shared_sprites_note(node.scene)}#{wide_pictures_note(node.scene)} " \
                    "The other lists use the groups that " \
                    "are left, in turn, but no group is left. To fix this, give more sprites the same " \
                    "`colors:` list."
            end
            raise LoweringError,
                  "#{whose_sprites(node.scene)} and the lists of colors they draw with need more than the " \
                  "#{PaletteBanks::BANKS} groups of colors the console holds for sprites. Each different list " \
                  "takes one group, and so does each sprite with different colors.#{shared_sprites_note(node.scene)}" \
                  "#{wide_pictures_note(node.scene)} " \
                  "To fix this, tell sprites to draw_with fewer different lists, or give more sprites the same " \
                  "`colors:` list. Or tell the sprites to draw_with one list. Then change the colors that " \
                  "list holds with `recolor`. If no one room uses all these lists, say which lists each room " \
                  "uses with `colors_in_use`."
          end

          # The lists that lists never in use together take turns in (see
          # IR::Nodes::ColorList.shared_name) which the sprites of +scene+, and the sprites
          # every scene shows, are drawn through. Each takes a group of its own.
          def scene_lists_in_use(scene)
            @picture.objects.select { |node| node.scene.nil? || node.scene == scene }
                    .flat_map { |node| node.recolors.grep(Symbol) }
                    .select { |name| IR::Nodes::ColorList.shared?(name) }.uniq
          end

          # Is +node+, and every list it draws with that has a group of its own, stored the small
          # way? A list that borrows has no group yet to ask about.
          def recolor_banks_narrow?(node)
            return true if node.recolors.empty?

            keys = [node.name, *node.recolors.each_index.reject { |index| lent?(node.recolors[index]) }
                                                       .map { |index| recolor_key(node, index) }]
            keys.all? { |key| obj_banks_for(node).placement(key).narrow? }
          end

          # Which sprites ran out. Only one scene's sprites are on screen at a time, so a scene
          # is measured on its own and named — "the sprites" would send the author counting
          # every sprite in the game.
          def whose_sprites(scene)
            scene ? "The sprites of the scene :#{IR::Modes.strip_scene_prefix(scene)}" : "The sprites"
          end

          # ...and that a scene's count includes the sprites every scene shows, when there are any.
          def shared_sprites_note(scene)
            return "" unless scene && @picture.objects.any? { |node| node.scene.nil? }

            " This count includes the sprites that every scene shows."
          end

          # The note, for a refusal of too many groups, of the groups the sprites of +scene+ with
          # too many colours for one group took, which the count of lists and sprites leaves out.
          # Such a picture is read across the whole table, and its colours fill whole groups there
          # that no list can have. Named in the author's own words, the pictures; empty when no
          # sprite of +scene+'s is one.
          def wide_pictures_note(scene)
            table = @obj_banks.fetch(scene)
            wide = @picture.objects.select { |node| node.scene.nil? || node.scene == scene }.filter_map do |node|
              place = table.placement(node.name) if table.known?(node.name)
              [node, place] if place && !place.narrow? && place.indices.size > PaletteBanks::BANK_COLORS
            end
            return "" if wide.empty?

            groups = wide.flat_map { |_node, place| place.groups }
            pictures = wide.map { |node, _place| ":#{node.poses.first}" }.uniq
            named = pictures.join(", ")
            " A picture with more than #{PaletteBanks::BANK_COLORS} colors also takes groups, because its colors " \
              "fill whole groups. Here #{named} #{pictures.one? ? 'takes' : 'take'} #{groups.uniq.length} of " \
              "these groups. To get these groups back, draw #{named} from #{PaletteBanks::BANK_COLORS} colors or fewer."
          end

          # The bank each of a sprite's other lists landed in, in the order the program counts
          # them, then its own. nil for a sprite never drawn with another list.
          #
          # The draw reads it as a table of the bank already shifted to where the table entry
          # carries it, one word each, so a frame picks one with a single read. Sprites whose
          # lists landed in the same banks — every slot of a pool — share the one table.
          def sprite_recolor_bank_table(node)
            return nil if node.recolors.empty?

            words = node.recolors.each_with_index.map do |list, index|
              next LENT_MARK + @lent_lists.fetch(list) if lent?(list)

              obj_banks_for(node).placement(recolor_key(node, index)).bank << OBJ_BANK_SHIFT
            end
            words << (obj_banks_for(node).placement(node.name).bank << OBJ_BANK_SHIFT)
            named = words.map { |word| word >= LENT_MARK ? "lent#{word - LENT_MARK}" : word >> OBJ_BANK_SHIFT }
            blob = :"__recolor_banks_#{named.join('_')}"
            @blobs[blob] = words.pack("V*")
            keep_unpacked!(blob) # read from the middle, by the list the game picked
            RecolorBanks.new(table: blob, own: words.length - 1, lends: lends?(node))
          end

          # The depth each of the other layers a sprite can be put in puts it at, in the order
          # the program counts them, then the depth of the layer it was declared in. nil for a
          # sprite that stays where it was declared. Kept the same way as the bank table above:
          # one word each, already shifted to where the sprite's entry carries it.
          #
          # A depth is a number on one screen, and the same layer can be a different number on
          # the next. The console counts depth from the front, so a room with a top layer puts
          # the ground floor one further back than a room without one does — and a sprite every
          # room shows has to be told the number of the room that is up. Where the rooms agree
          # there is one row; where they differ there is a row per value of the variable the
          # game picks its scenes with, read by that variable as the sprite is drawn. A value
          # that puts up no scene of its own reads the deepest of them, which is what a sprite
          # that stays where it was declared is given everywhere.
          def sprite_layer_depth_table(node)
            return nil if node.layers.nil?

            rows = @screenfuls.select { |screenful| screenful.depths.of.key?(node.name) }
                              .to_h { |screenful| [screenful.scene, layer_depth_row(node, screenful.depths)] }
            deepest = rows.values.transpose.map(&:max)
            return layer_depth_blob(node, [deepest], scene_var: nil, scene_count: 0) if rows.values.uniq.length == 1

            state, by_value = scene_rows_by_value(node, rows)
            table = (0..by_value.keys.max).map { |value| by_value.fetch(value, deepest) } + [deepest]
            layer_depth_blob(node, table, scene_var: state, scene_count: table.length - 1)
          end

          # Where +node+ sits on one screen, for each layer it can be put in and then its own.
          def layer_depth_row(node, depths)
            names = [*node.layers.map { |layer| IR::Stacking.choice_name(node, layer) }, node.name]
            names.map { |name| depths.count - 1 - depths[name] }
          end

          # The variable the scenes in +rows+ are picked with, and each row by the value that
          # puts its scene up. A sprite shown on screens picked by two different variables, or
          # by none, cannot be told which screen it is on.
          def scene_rows_by_value(node, rows)
            gates = IR::Movement.scene_dispatch_tests(@program)
            states = rows.keys.map { |scene| scene && gates[scene]&.first }.uniq
            if states.length != 1 || states.first.nil?
              raise LoweringError,
                    "The sprite :#{node.declared || node.name} can put_in_layer, and it is on screens where its " \
                    "layers are at different depths. The game does not pick those screens with one variable, " \
                    "so the sprite cannot know which screen is up. To fix this, declare the sprite inside each " \
                    "scene, or pick every scene with one `case`."
            end
            [states.first, rows.to_h { |scene, row| [gates[scene].last, row] }]
          end

          def layer_depth_blob(node, table, scene_var:, scene_count:)
            words = table.flatten.map { |depth| depth << OBJ_PRIORITY_SHIFT }
            blob = :"__layer_depths_#{words.join('_')}"
            @blobs[blob] = words.pack("V*")
            keep_unpacked!(blob) # read from the middle, by the layer the game picked
            LayerDepths.new(table: blob, own: node.layers.length, scene_var: scene_var, scene_count: scene_count)
          end

          # The table a sprite's art came with, or nil where the framework works one out.
          # Art made somewhere else on this console arrives as numbers picking out of its
          # own sixteen, so the order is the whole point and the framework must not
          # rearrange it. Every pose names the same one: pictures the game declared with lists
          # that disagree were refused before any sprite was laid out (see #prepare_objects).
          # What is left to stop here is a picture the game paints from a list standing beside
          # other poses, in a program that skipped the guardrail refusing that.
          def authored_palette(node)
            tables = node.poses.map { |image| @bitmaps.fetch(image).colors }.uniq
            return tables.first if tables.size == 1

            raise LoweringError,
                  "sprite object #{node.name.inspect} shows pictures drawn from different lists of colors"
          end

          # Every non-see-through color in a sprite picture, first-seen order, deduped.
          def scan_object_colors(bmp, colors)
            seen = colors.to_h { |color| [color, true] }
            bmp.colors_drawn.each { |color| colors << color unless seen[color] }
          end

          # Nothing fits: even stored the big way, the sprites name more colors than the
          # console's sprite table holds. Name the greediest pictures, since "255 colors"
          # on its own leaves the author hunting through their own art.
          def object_colors_overflow_message(pictures, scene = nil)
            counted = pictures.reject { |picture| bank_part_key?(picture.key) }
                              .map { |picture| [picture.key, colors_counted(picture)] }
            named = counted.max_by(3) { |_, count| count }.map { |key, count| ":#{key} (#{count})" }.join(", ")
            "#{whose_sprites(scene)} use more colors between them than the console's sprite table holds " \
              "(#{PaletteBanks::CAPACITY}, one of which means see-through).#{shared_sprites_note(scene)} The sprites " \
              "with the most colors are #{named}. Draw them from fewer colors, or use fewer sprites at once."
          end

          # One sprite's pictures, encoded once for the whole build (see SpritePictures).
          #
          # Where each pose's tiles begin, in the 32-byte units a tile number counts in —
          # taken from the bytes already written rather than from a tile count, since a
          # picture stored the big way is two units to the tile. One number per piece, and
          # a mirrored pose adds nothing and points back at the pose it mirrors.
          #
          # A piece that holds tiles already written is not written again, and this is the
          # one saving a game written straight against the console cannot have. An object
          # reads a contiguous run of tiles, so by hand every frame of an animation has to
          # be its own run and a part that did not move between two frames is kept twice.
          # A pose built as a table of pieces is under no such rule — each piece names its
          # own first tile — so the head and the still arm of a walk cycle are stored once
          # and every frame points at them. Judged on the encoded bytes, which hold the
          # pixels and the size of the box together, so two pieces match only when they
          # would draw the same thing.
          def sprite_pictures(node, cutter)
            return tile_set_pictures(node) if tile_pose_sprite?(node)

            # A painted picture is kept whole, never trimmed to what it draws: it draws nothing
            # until the game paints it, and then whatever the game paints.
            cut = cutter.cut(node, transformed: object_transformed?(node) || painted_sprite?(node))
            mirrors = cut.mirrors
            boxes = cut.boxes
            pieces = boxes.map(&:size).max
            place = obj_banks_for(node).placement(node.name)
            pose_places = @pose_bank_colors[node.name]&.then do |banked|
              banked.of_pose.map { |k| obj_banks_for(node).placement(bank_part_key(node.name, k)) }
            end
            encoded = node.poses.each_with_index.map do |image, k|
              next if mirrors[k]

              bmp = @bitmaps.fetch(image)
              # A sprite cut into banks stores each entry from its own piece (SpriteCut#piece_places_of).
              next SpriteCut.new(@bitmaps).piece_places_of(bmp).map { |own| cutter.encode_piece(own, bmp.bank_places) } if sprite_bank_parts(node)

              boxes[k].map { |box| cutter.encode(bmp, pose_places ? pose_places[k] : place, box) }
            end
            in_set = grouped_pose_sets(node, mirrors)
            grouped = {}
            stored = +"".b
            starts = []
            repeats = 0
            written = {} # the bytes of every run so far -> the unit it starts at
            node.poses.each_index do |k|
              if mirrors[k]
                starts << starts[mirrors[k].source].dup # point it at the pose it mirrors and store nothing
                grouped[k] = grouped[mirrors[k].source] if grouped.key?(mirrors[k].source)
                next
              end
              if in_set[k]
                # A grouped pose keeps its pieces to itself, each distinct one once, counted from
                # its own start: they are copied in as one of its groups comes up.
                own = +"".b
                mine = {}
                starts << encoded[k].map { |bytes| mine[bytes] ||= (own.bytesize / 32).tap { own << bytes } }
                grouped[k] = GroupedPose.new(set: in_set[k], bytes: own, pieces: encoded[k].length)
                next
              end
              # Poses in different banks keep their own tiles though the numbers in them are the
              # same: the running cartridge tells its poses apart by the tiles a row draws.
              starts << encoded[k].map do |bytes|
                same = pose_places ? [pose_places[k].bank, bytes] : bytes
                at = written[same]
                if at
                  repeats += bytes.bytesize # already written: point at it, and count it
                else
                  at = written[same] = stored.bytesize / 32
                  stored << bytes
                end
                at
              end
            end
            pad_object_pieces(boxes, starts, stored, place, pieces)
            SpritePictures.new(node: node, place: place, boxes: boxes, mirrors: mirrors, encoded: encoded,
                               stored: stored, starts: starts, repeats: repeats,
                               width: cut.width, height: cut.height,
                               animates: const_int(node.pose).nil? && node.poses.length > 1, grouped: grouped,
                               tile_set: nil, piece_banks: sprite_piece_banks(node, pieces))
          end

          # The bank each entry of each pose of +node+ names, for a sprite of poses of several banks
          # (#sprite_bank_parts), a filler entry naming 0, or of poses of several lists of colors
          # (#pose_colors), every entry naming its pose's bank; nil for any other sprite.
          def sprite_piece_banks(node, pieces)
            banks = obj_banks_for(node)
            if (banked = @pose_bank_colors[node.name])
              return banked.of_pose.map { |k| Array.new(pieces, banks.placement(bank_part_key(node.name, k)).bank) }
            end

            parts = sprite_bank_parts(node) or return nil

            parts.map do |list|
              list.map { |part| banks.placement(bank_part_key(node.name, part)).bank } + Array.new(pieces - list.length, 0)
            end
          end

          # A sprite whose poses are drawn from a set of sprite tiles the game loads (Nodes::TilePose):
          # each of a pose's tiles is one object of 8×8, pointing at that tile in the set's room, so
          # a pose keeps no tiles of its own and a load changes every pose drawing the tiles it
          # writes. Nothing is stored but the blank tile a pose with fewer pieces than another is
          # filled out with. Its poses are all the set's, and it neither turns nor resizes: the
          # console turns an object about its own middle, so the pieces would pull apart.
          def tile_set_pictures(node)
            poses = node.poses.map { |name| @tile_poses[name] }
            sets = poses.map { |pose| pose&.tiles }.uniq
            if sets.include?(nil) || sets.length > 1
              raise LoweringError, "the sprite #{(node.declared || node.name).inspect} shows pictures drawn from sprite " \
                                   "tiles and other pictures. Each of its pictures must be drawn from the same set."
            end
            if object_transformed?(node)
              raise LoweringError, "the sprite #{(node.declared || node.name).inspect} shows pictures drawn from sprite " \
                                   "tiles, and it turns or resizes. Such a sprite cannot turn or resize."
            end

            place = obj_banks_for(node).placement(node.name)
            boxes = poses.map { |pose| pose.pieces.map { |dx, dy, _| [dx, dy, TILE_PX, TILE_PX] } }
            starts = poses.map { |pose| pose.pieces.map { |_, _, tile| tile } }
            own = poses.map { |pose| pose.pieces.length }
            stored = +"".b
            pad_object_pieces(boxes, starts, stored, place, own.max)
            SpritePictures.new(node: node, place: place, boxes: boxes, mirrors: Array.new(poses.length), encoded: [],
                               stored: stored, starts: starts, repeats: 0,
                               width: poses.map(&:width).max, height: poses.map(&:height).max,
                               animates: const_int(node.pose).nil? && node.poses.length > 1, grouped: {},
                               tile_set: [sets.first, own], piece_banks: nil)
          end

          # Does +node+ show a pose drawn from a set of sprite tiles?
          def tile_pose_sprite?(node) = node.poses.any? { |pose| @tile_poses.key?(pose) }

          # The set of picture groups each pose of a sprite is copied in by, by the pose's number,
          # for the poses that are.
          #
          # Two kinds of sprite keep every picture whatever its groups: one that turns or resizes,
          # whose draw finds its poses one fixed stride apart, and one showing a picture the game
          # paints. And a pose another pose of the sprite is drawn from, reversed, is grouped only
          # when that pose is in exactly the same groups: the build can find a picture that is
          # another one mirrored without the game saying so, and the two can be in different rooms.
          def grouped_pose_sets(node, mirrors)
            return {} unless @grouped_pictures&.any?
            return {} if object_transformed?(node) || painted_sprite?(node)

            node.poses.each_with_index.each_with_object({}) do |(picture, k), sets|
              next if mirrors[k]

              set = @grouped_pictures.set_holding(node, picture)
              next unless set

              groups = set.groups_holding(picture)
              reversed = node.poses.each_index.select { |other| mirrors[other]&.source == k }
              next unless reversed.all? do |other|
                @grouped_pictures.set_holding(node, node.poses[other]) == set &&
                set.groups_holding(node.poses[other]) == groups
              end

              sets[k] = set.name
            end
          end

          # The record the drawing reads, from what either layout worked out. +starts+ is where
          # each pose's pieces begin, counted from +tile_index+, for the pose table of a sprite
          # whose poses are not alike. That table holds tile numbers, so it goes into +blobs+, the
          # layout's own, and a layout made only to measure leaves the cartridge's alone.
          def object_record(pictures, slot:, affine_slot:, blobs:, starts:, alike:, per_pose:, tiles:, tile_units:,
                            tile_index:, frames: nil, frame_bytes: nil, rooms: nil, room_member: nil)
            node = pictures.node
            name = node.name
            place = pictures.place
            boxes = pictures.boxes
            mirrors = pictures.mirrors
            # Poses that trimmed alike carry their one size in the sprite's own entry. Poses
            # that differ carry nothing here — the size and shape come out of the table with
            # the rest of what changes, so these bases must not also hold the canvas's.
            shape, size = alike ? OBJ_SIZES.fetch(boxes.first.first.last(2)) : [0, 0]
            piece_banks = (object_piece_bank_bits(pictures) unless alike)
            Sprite.new(
              slot: slot,
              pieces: pictures.pieces, # how many of the console's 128 places this one sprite takes
              tiles: tiles, tile_units: tile_units, # sprite memory counts in 32-byte units
              scene: node.scene, # sent when that scene takes over, rather than at boot
              tile_index: tile_index, # this sprite's base tile number
              frames: frames, frame_bytes: frame_bytes, # every frame in the cartridge, for one kept to one frame
              rooms: rooms, room_member: room_member, # ...and the rooms it shares, and which sprite of them it is
              pose_sends: nil, # a pool's poses sent as they are first shown, settled once every sprite has landed
              per_pose: per_pose,    # stride to the next pose's tiles
              pose: node.pose,     # the run-time pose selector (which pose to show)
              pose_count: node.poses.length, # how long one piece's row of the pose table is
              # Every pose trimmed the same way is the ordinary case — a walk cycle drawn
              # inside one outline — and it keeps the plain draw: one size in the sprite's
              # own entry, one stride between poses. Poses that came out different sizes, or
              # that are another pose mirrored, carry a table instead (#object_pose_table),
              # read once a frame.
              alike: alike,
              mirrors: mirrors, # which poses are drawn backwards or upside down, so the draw knows to mark it
              pose_table: alike ? nil : :"__poses_#{name}",
              pose_words: alike ? nil : object_pose_table(pictures, starts: starts, tile_unit: tile_index,
                                                                    piece_banks: piece_banks, blobs: blobs),
              piece_banks: piece_banks, # each piece's own bank, for a sprite whose pieces name their own
              # Where the first pose sits inside the canvas it was drawn on. The sprite is
              # drawn that much further along so the picture does not move; for poses that
              # differ it comes out of the table instead.
              offset_x: boxes.first.first[0], offset_y: boxes.first.first[1],
              width: pictures.width, height: pictures.height,
              x: node.x, y: node.y, active: node.active, # the live position/visibility operands
              angle: node.angle,   # the rotation operand (a constant 0 unless the sprite turns)
              scale: node.scale,   # the size operand (the "as drawn" constant unless it resizes)
              transformed: object_transformed?(node), # draw it through an affine group rather than upright?
              scales: object_scales?(node),           # ...and does that group need a size worked out?
              affine_slot: affine_slot,               # ...which group, or nothing for an upright one
              # A sprite in the see-through layer carries the blend in its own entry, so it
              # rides here rather than costing anything at draw time.
              # ...and so does being drawn in blocks, in a game that pixelates (see Pixelation).
              attr0_base: (place.narrow? ? 0 : OBJ_256_COLOR) | (shape << 14) |
                (see_through_object?(node) ? LayerBlend::OBJ_SEMI_TRANSPARENT : 0) |
                @pixelation.sprite_bit(name, over_picture: node.over_picture),
              attr1_base: size << 14,
              # attr2's top bits carry how deep the sprite sits, and — for a sprite stored
              # the small way — which bank of sixteen colors it draws from. The depth stays
              # 0 (the front) in every picture where the sprites are over all the scenery,
              # which is every picture that names no layers.
              # A sprite that can change layer leaves the depth out, since a frame decides it.
              attr2_base: (node.layers.nil? ? hardware_priority(name) << OBJ_PRIORITY_SHIFT : 0) |
                (place.narrow? && node.recolors.empty? && piece_banks.nil? ? place.bank << OBJ_BANK_SHIFT : 0),
              recolor: node.recolor, recolor_banks: sprite_recolor_bank_table(node),
              layer_pick: node.layer_pick && IR::Build.var_ref(node.layer_pick),
              layer_depths: sprite_layer_depth_table(node),
              see_through_picks: sprite_see_through_table(node),
            )
          end

          # +piece_banks+ (Sprite#piece_banks) follow the words in the table, one word each, so the
          # draw finds a piece's bank as far past its word as the words are long.
          def object_pose_table(pictures, starts:, tile_unit:, piece_banks:, blobs:)
            mirrors = pictures.mirrors
            words = (0...pictures.pieces).flat_map do |piece|
              pictures.boxes.each_with_index.map do |list, k|
                x0, y0, w, h = list[piece]
                shape, size = OBJ_SIZES.fetch([w, h])
                (tile_unit + starts[k][piece]) | (shape << 10) | (size << 12) | (x0 << 14) | (y0 << 22) |
                  (mirrors[k]&.across ? POSE_MIRRORED : 0) | (mirrors[k]&.down ? POSE_UPSIDE_DOWN : 0)
              end
            end
            # Kept unpacked: the draw reads one word straight out of the middle of this,
            # picked by the pose the game is showing, and there is no seeking into a
            # compressed stream.
            blobs.store_unpacked(:"__poses_#{pictures.name}", (words + (piece_banks || [])).pack("V*"))
            words
          end

          # The bank bits of attribute 2 for each piece of each pose (SpritePictures#piece_banks), in
          # the order of the pose table's words: a piece's poses one after another. nil for a sprite
          # whose pieces name no banks of their own.
          def object_piece_bank_bits(pictures)
            banks = pictures.piece_banks or return nil

            (0...pictures.pieces).flat_map { |piece| banks.map { |list| list.fetch(piece) << OBJ_BANK_SHIFT } }
          end

          # A pose that draws less than another has fewer pieces to draw it with, and the
          # frame must not have to test how many. So the short poses are filled out with a
          # piece that draws nothing: one blank tile the whole sprite shares, sitting in the
          # table like any other piece and composited by the console as nothing at all. That
          # costs one tile of picture memory once, against a test on every piece of every
          # frame — and it means the draw is the same code for every piece.
          def pad_object_pieces(boxes, starts, tiles, place, pieces)
            return unless boxes.any? { |list| list.size < pieces }

            blank = tiles.bytesize / 32
            tiles << ("\0" * (place.narrow? ? 32 : 64)).b
            # A pose's own list of pieces is the one every build of the same picture is handed
            # (see IR::Remembered), so the padded list is a new one in its place.
            boxes.each_with_index do |list, k|
              padding = pieces - list.size
              boxes[k] = list + Array.new(padding) { [0, 0, TILE_PX, TILE_PX].freeze } # one tile at the corner, drawing nothing
              padding.times { starts[k] << blank }
            end
          end

          # One piece's poses, as the map above. A sprite whose poses all trimmed alike was moved one
          # distance whatever it is showing and carries no words at all; one whose poses differ
          # carries a word each, with the distance in there among the rest of what changes (see
          # #object_pose_table).
          def pose_offsets(sprite, piece)
            words = sprite.pose_words&.slice(piece * sprite.pose_count, sprite.pose_count)
            alike = [sprite.offset_x, sprite.offset_y]
            (0...sprite.pose_count).to_h do |pose|
              word = words&.at(pose)
              [pose_key(sprite, pose, word), word ? decode_pose_offset(word) : alike]
            end
          end

          # One piece's keys (#pose_key) that poses moved different distances share, as a
          # PoseChoices holding a PoseChoice for every pose at each and where the game keeps the
          # pose it picked (#pose_source), which is what tells them apart; nil where it has none.
          #
          # Poses are stored once for each different picture after trimming, so two pictures that
          # are the same block at different places on their canvas keep one copy, and the row
          # holds the same tiles for both: only how far along the sprite stands differs, which is
          # the sprite's place added to the distance, and a row read back holds the sum.
          def pose_choices(node, sprite, piece)
            words = sprite.pose_words&.slice(piece * sprite.pose_count, sprite.pose_count)
            return nil if words.nil? || sprite.frames

            poses = (0...sprite.pose_count).group_by { |pose| pose_key(sprite, pose, words.fetch(pose)) }
            keys = poses.each_with_object({}) do |(key, sharing), choices|
              next if sharing.uniq { |pose| decode_pose_offset(words.fetch(pose)) }.size < 2

              choices[key] = sharing.map do |pose|
                dx, dy = decode_pose_offset(words.fetch(pose))
                VBlank::Cartridge::BuildRecord::PoseChoice.new(picture: piece.zero? ? node.poses.fetch(pose) : nil,
                                                               pose: pose, dx: dx, dy: dy)
              end
            end
            return nil if keys.empty?

            VBlank::Cartridge::BuildRecord::PoseChoices.new(pose_from: pose_source(node.pose), keys: keys)
          end

          # The pose node itself where a reader of the running cartridge can work it out from its
          # memory, or nil: numbers, variables, slots of a list at a fixed place (how a pool's
          # thing reads its own slot of the pool's copy), and sums and products of those, which is
          # every way the builder writes a sprite's pose (a facing times the steps of a walk, plus
          # the step).
          def pose_source(pose)
            pose if readable_pose?(pose)
          end

          # Operators a reader works a pose out with (see #pose_source).
          POSE_OPERATORS = %i[+ - *].freeze

          def readable_pose?(node)
            case node.kind
            when :int, :var_ref then true
            when :list_get then node.index.kind == :int
            when :binop then POSE_OPERATORS.include?(node.op) && readable_pose?(node.lhs) && readable_pose?(node.rhs)
            else false
            end
          end

          # A sprite's pictures by what tells its first piece's poses apart (#pose_key), the first
          # pose keeping a key two poses share.
          def pose_pictures(node, sprite)
            words = sprite.pose_words&.first(sprite.pose_count)
            (0...sprite.pose_count).each_with_object({}) do |pose, named|
              named[pose_key(sprite, pose, words&.at(pose))] ||= node.poses.fetch(pose)
            end
          end

          # What tells one pose from another once the cartridge is built, which has two answers.
          #
          # For nearly every sprite it is what the console's own row holds — the first tile it draws
          # and whether it is drawn backwards — because every pose has a place in sprite memory of
          # its own: poses that trimmed alike sit an even stride apart, so the tile is worked out,
          # and poses that differ carry their tile in their word. Two poses in one place answering
          # to the same tile and the same direction are the same stored picture and were moved the
          # same distance, so nothing is lost where those collapse together.
          #
          # A sprite kept to one frame at a time has no such place, and that is the whole of what
          # this used to get wrong. Every pose of one is copied into the same room, so the row holds
          # that one tile whichever pose is in it and all of them collapsed onto a single entry —
          # every pose then answered to whichever trim was written down last, and the position read
          # back was out by the difference for all the others. Right on most frames of a cycle and
          # wrong on a few, which is the worst way for a number to be wrong. So it is known by its
          # pose number instead; GBA#streamed_sprite_pose_vars returns where that number is read from.
          def pose_key(sprite, pose, word)
            return pose if sprite.frames
            return decode_pose_tile(word) if word

            [sprite.tile_index + (pose * sprite.per_pose), false, false]
          end

          def decode_pose_tile(word) = [word & 0x3FF, word.anybits?(POSE_MIRRORED), word.anybits?(POSE_UPSIDE_DOWN)]

          def decode_pose_offset(word) = [(word >> 14) & 0xFF, (word >> 22) & 0xFF]

          # What the sprites cost out of the 128 the console draws at once. Worth a line only
          # where it is not simply one each: a picture too big for a single object is drawn as
          # several, and a fade placed in the stack shadows a sprite with a window per object.
          def object_count_report
            return nil if @objects.empty?

            big = @picture.objects.filter_map do |node|
              pieces = @objects[node.name].pieces
              [node.poses.first, pieces] if pieces > 1
            end
            twins = twin_object_count
            return nil if big.empty? && twins.zero?

            # Past the console's 128, the rows are kept in a bigger copy (see SpriteDrawing::HeldTable),
            # and what they are counted against is what a game can keep.
            held = sprite_table_rows > MAX_SPRITES
            VBlank::Diagnostics::VideoMemory::Objects.new(used: @sprite_rows.count + twins,
                                                           capacity: held ? Console::ADVANCE.sprite_places : MAX_SPRITES,
                                                           big: big, twins: twins, held: held)
          end

          # +objects+ is every sprite's record: the finished ones, or, where the build stops on
          # sprite memory, the last try's (see #sprite_memory_full!), with each scene's least left
          # as what it used, since the build never got as far as working the least out.
          def sprite_memory_report(objects = @objects, least: @least_sprite_screens)
            return nil if objects.empty?

            small = objects.count { |name, _obj| @obj_pictures.fetch(name).place.narrow? }
            # A sprite that stores no pictures of its own is either showing another sprite's or
            # keeping one frame here at a time, and those are different savings to report.
            one_frame = objects.count { |_name, obj| obj.frames }
            shared = objects.count { |_name, obj| obj.tiles.nil? && obj.frames.nil? }
            VBlank::Diagnostics::VideoMemory::Area.new(used: @sprite_art.bytes, capacity: sprite_memory_capacity,
                                           small: small, big: objects.size - small,
                                           saved: sprite_memory_saved(objects), shared: shared,
                                           one_frame: one_frame, repeats: @sprite_art.repeats,
                                           screens: sprite_screens_report(objects, least),
                                           scene_pictures: @scene_pictures, scene_colors: @scene_colors,
                                           scene_sharing: (scenes_up_together_sharing if @scene_pictures || @scene_colors),
                                           start: SpriteDrawing::OBJ_TILE_BASE)
          end

          # What the same pictures would have cost stored the old way: a small one is exactly
          # half the size, so the saving is its own size again. A sprite sharing another's
          # pictures costs nothing either way and is not counted twice — what sharing saved
          # is its own number.
          def sprite_memory_saved(objects)
            objects.sum do |name, obj|
              # A sprite showing another's pictures costs nothing either way. One keeping a
              # frame at a time does take room here, and its room is half the size too.
              next 0 if (obj.tiles.nil? && obj.frames.nil?) || !@obj_pictures.fetch(name).place.narrow?

              obj.tile_units * 32
            end
          end

          # The tiles' half of the scenery's memory. What is LEFT is the number that matters
          # and it is not a fixed budget any more: the maps come down from the top of the
          # same 64K, so what a tileset has is what the maps did not take.
          def tile_memory_report
            return nil if @bg_shared.nil?

            used = @bg_shared.tile_bytes
            VBlank::Diagnostics::VideoMemory::Area.new(used: used, capacity: used + @vram.free_bytes,
                                           small: @bg_shared.small, big: @bg_shared.big,
                                           saved: @bg_shared.saved, shared: @bg_shared.shared, mirrored: @bg_shared.mirrored,
                                           skipped: @bg_shared.skipped)
          end
        end
      end
    end
  end
end
