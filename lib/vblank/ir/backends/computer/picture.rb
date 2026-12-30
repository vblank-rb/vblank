# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      module Computer
        # The picture, written as C: the drawing statements, a scene taking the screen over, and
        # the art they draw with. Mixed into Lowering, beside the logic.
        #
        # The drawing itself is done by runtime/rg_screen.c, a port of the interpreter's picture;
        # what this half does is lay it out in the interpreter's order and hand over the art. All of
        # the art is worked out here, in Ruby, with the interpreter's own readings of it — which
        # pixel of a tile shows what is behind, which color a pixel of a picture is — so the C
        # never has a second opinion about a pixel.
        module Picture
          # The kinds of screen, as rg_screen.h numbers them.
          SCREEN_KINDS = Ractor.make_shareable({ bitmap: 0, tiled: 1, rotozoom: 2 })

          # rg_screen.h's own numbers: whose a background is (RG_EVERY_SCENE, RG_NEVER_ARRIVES),
          # a background that named no layer, a pixel of a sprite's picture that is not drawn,
          # a cell of a map with no tile, and how many backgrounds there is room for.
          EVERY_SCENE = -1
          NEVER_ARRIVES = -2
          NO_LAYER = -1
          # A background that is not a status bar, and a status bar's level (RG_NOT_A_BAR).
          NOT_A_BAR = -1
          NOT_DRAWN = -1
          # The most a drawn pixel can be: fifteen bits of colour, so a picture's pixels fit in
          # sixteen signed bits beside NOT_DRAWN.
          MAX_COLOR = 0x7FFF
          CELL_EMPTY = -1
          # How many numbers describe one map (RG_MAP_FIELDS): where its cells start, its columns, its
          # rows, and the columns and rows of the grid it comes round at.
          MAP_FIELDS = 5
          MAX_BACKGROUNDS = 64
          # The runtimes' sprite tables (RG_MAX_SPRITES, handed to each runtime with the build's own
          # numbers, StateFile#values) hold a row for every sprite the game declares, each scene's
          # apart: where each was last drawn, and the sprites on screen this frame. A console counts
          # only the sprites a screen shows together
          # (Console::Description#sprite_places, held by the build checks), so a game whose scenes
          # take turns can declare more than any console's table and still be one it plays. The
          # tables are sized by the game, never smaller than LEAST_SPRITE_ROWS, so a game of fewer
          # sprites keeps the tables it always had.
          LEAST_SPRITE_ROWS = 512

          # How many rows the runtimes' sprite tables have for +program+: one for every sprite name it
          # declares, as #prepare_picture numbers them, and LEAST_SPRITE_ROWS at the fewest.
          def self.sprite_rows(program)
            declared = program.walk.select { |node| node.kind == :object }.map(&:name).uniq.size
            [declared, LEAST_SPRITE_ROWS].max
          end
          # A thing in no see-through layer (RG_SOLID), and how many of those layers there is
          # room for (RG_MAX_SEE_THROUGH).
          SOLID = -1
          MAX_SEE_THROUGH = 16

          # The kinds the interpreter's picture is rebuilt whole every frame for (see
          # Reference#collect_definitions and #run, and #rebuilt_every_frame? for the rest of the
          # rule).
          REBUILT_FOR = %i[tile_run scroll_background place_bar box_background scroll_rows affine_background set_tile show_map
                           show_held_tiles background_colors pixelate].freeze

          # A sprite the game leaves as drawn whatever size the picture's blocks are (RG_NOT_IN_BLOCKS).
          NOT_IN_BLOCKS = -1
          # A tile that is a picture and not one the game paints, and a background with no
          # painted tile (RG_NOT_PAINTED).
          NOT_PAINTED = -1
          # How many places a run's colors have: a painted pixel is four bits.
          PLACES_IN_RUN_COLORS = 16
          # A painted tile's side, and how many pixels that makes (Reference::RUN_TILE_BYTES is
          # half of them, two pixels to a byte).
          RUN_TILE_SIDE = 8
          RUN_TILE_PIXELS = RUN_TILE_SIDE * RUN_TILE_SIDE
          # A tile's pixel where the layer behind shows (RG_SEE_THROUGH).
          TILE_SEE_THROUGH = 0xFFFF
          # How many numbers describe one image (RG_IMAGE_FIELDS): where its pixels start, its width,
          # its height, and where the colours of its places start, or NO_IMAGE_COLORS for an image
          # whose pixels are its colours.
          IMAGE_FIELDS = 4
          NO_IMAGE_COLORS = -1

          private

          def prepare_picture
            @stacking = Stacking.picture(@program)
            @handover = SceneHandover.of(@program)
            @fading = Fading.resolve(@program)
            # A background's name -> the entry that keeps what the game does to it. That is the
            # last one declared by the name, in the order the program declares them, as the
            # interpreter's @bg_by_name keeps it; the stack's order can differ once layers are named.
            # One declared where no run reaches is on no screen (Stacking.scenery_reached), so it
            # has no entry.
            drawn = Set.new(@stacking.scenery).compare_by_identity
            @last_declared = @program.walk.select { |node| node.kind == :background && drawn.include?(node) }.to_h { |bg| [bg.name, bg] }
            @backgrounds = @last_declared.transform_values { |bg| entry_of(bg) }
            @objects = by_name(@program.walk, :object)
            @sprites = @objects.each_key.with_index.to_h # sprite name -> the number rg_screen.c knows it by
            @drawn_sprites = DrawnSprites.new(@program) # the names a run gives its sprites by
            @left_out_of_blocks = names_left_out_of_blocks
            @bar_in_blocks = Blocks.bar_in_blocks!(@program, LoweringError)
            # The runs of tiles and the pictures the game paints from lists as it runs, and the
            # number rg_screen.c knows each by.
            @runs_painted_from_lists = by_name(@program.walk, :tile_run)
            @tile_runs = @runs_painted_from_lists.dup
            # A pose drawn from sprite tiles the game loads is a painted picture here too: its
            # pixels are kept as places, and a load writes the tiles it changes into each pose
            # that draws them (rg_tile_pose_load).
            @sprite_tile_sets = by_name(@program.walk, :sprite_tiles)
            @tile_poses = by_name(@program.walk, :tile_pose)
            @tile_poses.each_value { |pose| @tile_runs[pose.name] = pose_run(pose) }
            @run_numbers = @tile_runs.each_key.with_index.to_h
            # The lists of sprite colors that hold other colors as the game runs.
            @color_lists = by_name(@program.walk, :color_list)
            # The layers the game can be seen through, and the number rg_screen.c knows each by.
            @see_through = SeeThrough.layers(@program)
            @see_through_numbers = @see_through.each_with_index.to_h { |layer, number| [layer.name, number] }
            # By name, the furthest forward anything of that name was declared (see #fade_place),
            # leaving out a sprite that changes layer: its place is the layer it is in as it is
            # drawn (#fade_place_drawn_at).
            settled = @stacking.objects.reject { |obj| changes_layer?(obj) }
            @fade_places = (@stacking.scenery + settled).group_by(&:name).transform_values do |named|
              named.filter_map { |thing| @stacking.stack.index(thing.layer) }.max || NO_LAYER
            end
            # The patches of picture saved under sprites on a painted screen, as the program
            # declared them, and the number rg_screen.c knows each by.
            @patches = by_name(@program.walk, :backing_buffer)
            @patch_numbers = @patches.each_key.with_index.to_h
            @images = {} # [picture name, the list of colors it is drawn with or nil] -> its number in rg_game_images
            @drawing_arrays = [] # constant arrays the drawing statements need, written before the routines
            refuse_unsupported_picture!
          end

          # --- what this backend cannot draw yet, refused before anything is written ---

          def refuse_unsupported_picture!
            refuse_picture!("more than #{MAX_SEE_THROUGH} see-through layers") if @see_through.size > MAX_SEE_THROUGH
            refuse_picture!("more than #{MAX_BACKGROUNDS} backgrounds") if @stacking.scenery.length > MAX_BACKGROUNDS
            refuse_first_color_solid_with_sprites!
          end

          # A sprite behind a background that keeps its first colour (Nodes::Background#first_color_solid)
          # shows where the background is at place 0, as a Game Boy Color draws it (Reference#with_first_color_phase).
          # The runtimes paint a background's tile whole, so they draw that sprite hidden: a part not made yet.
          # The same holds for its cells marked in front, which they repaint over sprites whole.
          def refuse_first_color_solid_with_sprites!
            solid = @stacking.scenery.select(&:first_color_solid)
            return if solid.empty?

            if solid.any?(&:cells_in_front?)
              raise NotMadeYet.new("This game has a background with both `first_color_solid: true` and `cells_in_front: true`. " \
                                   "#{build_name} does not make that yet. The cartridge build for the Game Boy Color does.",
                                   part: "a background that keeps its first colour and has cells in front")
            end
            return unless Stacking.scenery_over_objects?(@stacking.depths, scenery: @stacking.scenery, objects: @stacking.objects)

            raise NotMadeYet.new("This game puts a sprite behind a background that shows each bank's first colour " \
                                 "(`first_color_solid: true`). #{build_name} does not make that yet. The cartridge build for " \
                                 "the Game Boy Color does.", part: "a sprite behind a background that keeps its first colour")
          end

          # Reference#place_blocks: where this program's blocks stop. A program that pixelates
          # gets one place for them, and one that names two is refused in the words every backend
          # refuses it in. What comes back is the names of everything in the layer its statements
          # are placed under and in front of it, which stay as drawn whatever the size; no names
          # for a program that pixelates the whole picture; and nil for one that never pixelates.
          def names_left_out_of_blocks
            places = Blocks.places(@program)
            raise LoweringError, Blocks.several_places_message(places) if places.size > 1
            return nil if places.empty?

            places.first ? Stacking.at_or_above(@stacking, places.first).map(&:name) : []
          end

          # Reference#in_blocks?, all of it but the size: is this background or sprite drawn in
          # blocks while the picture is shown in them? By its name, as the interpreter asks.
          def shown_in_blocks?(thing) = !@left_out_of_blocks.nil? && !@left_out_of_blocks.include?(thing.name)

          # ...and for a background, which a status bar is only where the program puts its bar in
          # blocks too (Reference#paint_status_bar).
          def background_in_blocks?(bg)
            shown_in_blocks?(bg) && (!bg.bar? || @bar_in_blocks)
          end

          def refuse_picture!(what)
            raise LoweringError, "this program uses #{what}, which #{build_name} cannot draw yet. " \
                                 "The cartridge build can."
          end

          def constant?(node, value) = node.kind == :int && node.value == value

          # Reference#collect_definitions and #run: whether the whole view is rebuilt every
          # frame — for scenery that can look different next frame, a fade placed in the stack,
          # what is seen through a layer changing while nothing moves, or scenery a named layer
          # puts in front of a sprite — rather than sprites drawn straight onto a picture that
          # stays. A background held above a row needs it always: no stamp puts it back under a
          # sprite. Cells in front need it only for sprites to go under, on a screen of tiles: a
          # rebuild the game did not ask for clears a painted screen, where the sprites are shown
          # over the painting (`over_picture: true`) and marked cells are stamped like any other.
          def rebuilt_every_frame?
            tiles = @program.walk.any? { |node| node.kind == :screen && SceneHandover.tiles?(node.mode) }
            sprites = tiles && @program.walk.any? { |node| node.kind == :object }
            @program.walk.any? do |node|
              REBUILT_FOR.include?(node.kind) || (node.kind == :fade && node.under) ||
                (node.kind == :background && (node.above_row || (sprites && node.cells_in_front?)))
            end ||
              see_through_picture_changes? ||
              Stacking.scenery_over_objects?(@stacking.depths, scenery: @stacking.scenery, objects: @stacking.objects)
          end

          # Reference#see_through_picture_changes?: an amount the game works out, or a fade the
          # display itself does, which holds a see-through layer solid for as long as it is on.
          def see_through_picture_changes?
            return false if @see_through.empty?

            @program.walk.any? do |node|
              node.kind == :see_through || (node.kind == :fade && !@fading.palette_walk?(node))
            end
          end

          # --- the art, for rg_screen.c ---

          def picture_data
            [*image_arrays, *background_arrays, see_through_array, sprites_in_front_array,
             *sprite_block_arrays,
             *run_arrays, image_pieces_array,
             runtime_array("picture_sizes", "int32_t",
                    [@stacking.scenery.length, @stacking.depths.count, @handover.always_up.scenery.length,
                     rebuilt_every_frame? ? 1 : 0, @see_through.size,
                     Modes.resolve(@program).crosses_display_systems? ? 1 : 0, Blocks.largest_for(@program.pixel_size || 1),
                     @tile_runs.size, @tile_runs.each_value.sum { |run| run_pixels(run) }, @images.size,
                     sprites_over_picture? ? 1 : 0, early_bar_entry]),
             runtime_array("always_up", "int32_t", @handover.always_up.scenery.map { |bg| entry_of(bg) }),
             runtime_array("sines", "int32_t", (0...450).map { |degrees| Affine.sine(degrees) }),
             runtime_array("turn_rules", "int32_t", [Build::SCALE_ONE, Affine::ONE_TH, Affine::MAX, Affine::MIN_SCALE]),
             runtime_array("border_pixels", "int16_t", border_pixels)]
          end

          # Which background is the status bar shown before its own line runs
          # (IR::SceneHandover#bar_shown_early), or -1.
          def early_bar_entry
            bar = @handover.bar_shown_early
            bar ? entry_of(bar) : -1
          end

          # The border round the game's screen, where the console shows that screen in the middle of a
          # bigger one (Console::Description#bordered?): a picture of the whole screen, a colour a
          # pixel row by row, which the window shows with the game's screen over its middle
          # (rg_screen_framed). The game's own (`border`) or VBlank's, as the cartridge draws it
          # (GBA::BorderSprites). Nothing for a game shown whole.
          def border_pixels
            console = @program.described_console
            return [] unless console.bordered?

            whole = console.whole_screen_size
            pixels = if @program.border
                       width, height = @program.border_size
                       Graphics::Border.whole_picture(width: width, height: height, pixels: @program.border, whole: whole)
                     else
                       Graphics::Border.default(whole: whole, inner: console.screen_size)
                     end
            pixels.map { |color| color & MAX_COLOR }
          end

          # An array of numbers rg_screen.c reads by name (rg_game_ and +what+).
          # +writable+ is for one the routine that reads the start file writes into.
          # +grows+ is for one the runtime makes more room in as the game starts (StartFileFills#build_start_file_pixel_room).
          def runtime_array(what, type, values, writable: false, grows: false)
            Statements::ConstArray.new(name: @names.own(what), type: type, values: values, exported: true, writable: writable, grows: grows)
          end

          # Every picture a sprite can show, once for each list of colors it is drawn with. A pixel
          # is fifteen bits of colour or -1 for see-through, so sixteen signed bits hold it: a
          # game's pictures are most of its program, and four bytes a pixel doubled them.
          #
          # A picture read from the start file is not written at all: the routine reading the file
          # fills every pixel of it, once for each list it is drawn with, so what the program held
          # there would be thrown away. Written out, a title's poses each drawn in every set of
          # colours its lists hold are hundreds of megabytes of stand-ins. So those pictures come
          # after the pixels written, as room the game makes as it starts (StartFileFills#build_start_file_pixel_room).
          #
          # A pose read from the start file is held once, however many sets of colours draw it: its
          # pixels are the places of its frame, and each image of it is those pixels and a list of
          # the colours its set puts at each place, which the runtime looks each pixel up in as it
          # draws (rg_game_images' fourth number). A title's actors followed through sixty sets of
          # colours are then sixty short lists, not sixty copies of every pose.
          def image_arrays
            pixels = []
            info = []
            read_at_start = []
            @images.each_key do |name, colors|
              image = picture_named(name)
              from_start_file = picture_from_start_file(name)
              if from_start_file && colors != SHADING_PLACES
                read_at_start << [info.length, name, from_start_file, colors]
                info.push(nil, image.width, image.height, NO_IMAGE_COLORS)
                next
              end
              info.push(pixels.length, image.width, image.height, NO_IMAGE_COLORS)
              record_start_file_fill(:image, pixels.length, from_start_file, colors, image: (info.length / IMAGE_FIELDS) - 1) if from_start_file
              drawn = if colors == SHADING_PLACES
                        bitmap = @data.fetch(name)
                        bitmap.places_in_shading(bitmap.shading)
                      else
                        sprite_pixels(image, colors)
                      end
              if drawn.any? { |pixel| pixel > MAX_COLOR && !IR::StartFile.marker?(pixel) }
                raise LoweringError, "picture #{name.inspect} holds a pixel past the fifteen bits a colour has, " \
                                     "so #{build_name} cannot make it."
              end
              # A pixel in a colour read as the game starts is its marker until then (StartFileFills).
              record_marked_pixels(:image, pixels.length, drawn)
              pixels.concat(drawn.map { |pixel| image_pixel_kept(pixel) })
            end
            @image_pixels_held = pixels.length
            room_at = lay_out_images_read_at_start(read_at_start, info, pixels.length)
            @image_pixel_count = room_at # what the runtime copies them by, to fill an image read from the start file
            [runtime_array("image_pixels", "int16_t", pixels, grows: room_at > pixels.length), runtime_array("images", "int32_t", info),
             *sprite_name_arrays]
          end

          # The room for each image read from the start file, from +room_at+ in the image pixels,
          # written into its fields of +info+ (+read_at_start+ is each one's field, picture name, file
          # picture and colours). A picture is filled where its pixels are. A pose's places are laid
          # out once by its picture's name, and each of its images has the colours of its places
          # after them. Gives back where the room ends.
          def lay_out_images_read_at_start(read_at_start, info, room_at)
            places_at = {}
            read_at_start.each do |info_at, name, node, colors|
              image = info_at / IMAGE_FIELDS
              unless node.from_file.is_a?(IR::StartFile::Pose)
                info[info_at] = room_at
                record_start_file_fill(:image, room_at, node, colors, image: image)
                room_at += node.width * node.height
                next
              end

              unless places_at.key?(name)
                places_at[name] = room_at
                room_at += node.width * node.height
              end
              info[info_at] = places_at[name]
              info[info_at + 3] = room_at
              record_start_file_fill(:image, places_at[name], node, colors, image: image, place_colors_at: room_at)
              room_at += StartFileFills.pose_places(node.from_file)
            end
            room_at
          end

          # Reference#sprites names each sprite it drew by two names: the one the game declared it
          # under, and the one the author gave the picture it shows, whatever colors that is
          # drawn in. So each sprite and each picture has the number of its name (DrawnSprites),
          # for a run to report what it drew.
          def sprite_name_arrays
            [runtime_array("sprite_names", "int32_t", @objects.each_value.map { |obj| @drawn_sprites.name_number(obj.declared) }),
             runtime_array("image_pictures", "int32_t", @images.each_key.map { |name, _| @drawn_sprites.picture_number(name) })]
          end

          # For every sprite, where the boxes it is put into blocks by start, or NOT_IN_BLOCKS for
          # one the game leaves as drawn, every one of them in a game that pixelates its
          # backgrounds alone (Reference#sprite_in_blocks?); and the boxes themselves (see
          # rg_screen.h for the layout).
          def sprite_block_arrays
            boxes = []
            keeps_sprites = Blocks.keeps_sprites?(@program, LoweringError)
            starts = @objects.each_value.map do |obj|
              next NOT_IN_BLOCKS if keeps_sprites || !shown_in_blocks?(obj)

              boxes.length.tap { boxes.concat(boxes_by_picture(obj)) }
            end
            [runtime_array("sprite_blocks", "int32_t", starts), runtime_array("sprite_boxes", "int32_t", boxes)]
          end

          # Reference#paint_object_in_blocks and #object_boxes: one sprite's pictures, each with
          # the boxes a console draws it as, which is the cut every backend asks SpriteCut for. A
          # sprite that turns or resizes is put into blocks whole and lists none. The interpreter
          # finds a pose's boxes by the first place its picture has among the sprite's poses, so
          # a picture is listed once.
          def boxes_by_picture(obj)
            return [0] if turns_or_resizes?(obj)

            width, height = sprite_canvas(obj)
            whole = obj.poses.any? { |pose| painted_picture?(pose) }
            cut = SpriteCut.new(sprite_pictures).cut(obj.poses, width: width, height: height, whole: whole).boxes
            pictures = obj.poses.uniq
            [pictures.length, *pictures.flat_map do |pose|
              boxes = cut.fetch(obj.poses.index(pose))
              [@drawn_sprites.picture_number(pose), boxes.length, *boxes.flatten]
            end]
          end

          # Reference#sprite_piece_places, for a console that draws only so many pieces of sprites on
          # a line or on the screen: how many images, how far past the screen's edge a piece still
          # takes an entry of the table (SpriteLines.entry_reach, 0 for its own width or height),
          # then where each image's pieces start, then each image's pieces (see rg_screen.h for the
          # layout). Only two 0s where the console draws them all. A pose read from the start file
          # lists none here: the runtime lists its frame's pieces as the game starts
          # (StartFileFills#pose_piece_rules). A pose of sprite tiles whose pieces are a frame of the
          # file lists its stand-ins here, and the runtime lists the frame's pieces in their place as
          # it starts (StartFileFills#tile_pose_piece_rules).
          def image_pieces_array
            console = @program.described_console
            return runtime_array("image_pieces", "int32_t", [0, 0]) unless console.sprite_pieces_drawn_a_line || console.sprite_pieces_drawn_a_screen

            tall = (@program.sprite_piece_size_on(console.name) || [SpritePieces::SIZE] * 2).last
            lists = @images.each_key.map do |name, colors|
              next [] if picture_from_start_file(name)&.from_file.is_a?(IR::StartFile::Pose)

              sprite_piece_places(name, colors, tall, console.sprite_piece_shape)
            end
            values = [lists.length, SpriteLines.entry_reach(@program, piece_height: tall) || 0]
            start = 2 + lists.length
            lists.each do |places|
              values << start
              start += 1 + (4 * places.length)
            end
            lists.each { |places| values.push(places.length, *places.flatten) }
            runtime_array("image_pieces", "int32_t", values)
          end

          # Where the pieces of the picture +name+, drawn in +colors+, stand in it, and how big each
          # is, as the console's table holds them (Reference#sprite_piece_places).
          def sprite_piece_places(name, colors, tall, shape)
            return SpriteLines.tile_pose_places(@tile_poses.fetch(name).pieces, piece_height: tall) if @tile_poses.key?(name)

            run = @tile_runs.each_value.find { |r| r.picture == name }
            return SpriteLines.painted_places(run.width, run.height, piece_height: tall, shape: shape) if run

            SpriteLines.places_built(@program, name, colors == SHADING_PLACES ? nil : colors) ||
              SpriteLines.picture_places(sprite_pictures.fetch(name), piece_height: tall, shape: shape)
          end

          # Every picture the program defines, as SpriteCut reads one.
          def sprite_pictures
            @sprite_pictures ||= @data.select { |_, node| node.kind == :bitmap }.transform_values { |node| Assets::Image.of(node) }
          end

          # Reference#painted_picture?: is this picture one the game paints from a list as it runs?
          def painted_picture?(name) = @tile_runs.each_value.any? { |run| run.picture == name }

          # A pose drawn from a set of sprite tiles, as the fields of a painted picture's run.
          PoseRun = Data.define(:name, :picture, :width, :height, :colors, :colors_name) do
            def tiles = []
            def console_format = false
            def squares_per_tile = 1
          end

          def pose_run(pose)
            set = @sprite_tile_sets.fetch(pose.tiles)
            PoseRun.new(name: pose.name, picture: pose.name, width: pose.width, height: pose.height, colors: set.colors,
                        colors_name: set.colors_name)
          end

          # Reference#exec_load_sprite_tiles: each number worked out once, the load checked against
          # the ends of the table and the set (LoweringPlan.sprite_tile_load_bounds), then each pose
          # drawn from the set takes the tiles of the load it draws, and the picture is built again.
          def lower_load_sprite_tiles(node)
            set = @sprite_tile_sets.fetch(node.name)
            table = @tables.fetch(node.table)
            bounds = LoweringPlan.sprite_tile_load_bounds(node, table_bytes: table.entry_count, set_count: set.count)
            return [] unless bounds

            from, to = %w[load_from load_to].map { |what| local_name(what) }
            fits = [from, to].zip(bounds).map do |name, (_, most)|
              call("rg_both", call("rg_ge", name, Statements::Int.new(0)), call("rg_le", name, Statements::Int.new(most)))
            end.reduce { |both, each| call("rg_both", both, each) }
            kept = Lowering::TABLE_KEPT_AS.fetch(table_type(table))
            loads = @tile_poses.each_value.select { |pose| pose.tiles == node.name }.map do |pose|
              pieces = tile_pose_pieces_array(pose)
              eval_call("rg_tile_pose_load", Statements::Int.new(@run_numbers.fetch(pose.name)), pieces, Statements::Int.new(pose.pieces.length),
                        @names.of(:table, node.table), Statements::Int.new(kept), from, to, Statements::Int.new(node.count))
            end
            [Statements::Block.new([Statements::Local.new(name: from, value: value(node.at)), Statements::Local.new(name: to, value: value(node.to)),
                           Statements::If.new(condition: fits, body: [*loads, eval_call("rg_screen_request_rebuild")], otherwise: [])])]
          end

          # The array of a pose's pieces a load hands the runtime, three numbers a piece. A pose whose
          # pieces are a frame of the file the program is handed as it starts holds its stand-ins
          # where the routine reading the file can write them, and that routine writes the frame's
          # pieces over them (StartFileFills#record_start_file_tile_pose_fill).
          def tile_pose_pieces_array(pose)
            (@tile_pose_pieces_arrays ||= {})[pose.name] ||=
              if pose.from_file
                drawing_array("pose_pieces", "int32_t", pose.pieces.flatten, writable: true).tap do |array|
                  record_start_file_tile_pose_fill(array, pose)
                end
              else
                drawing_array("pose_pieces", "int32_t", pose.pieces.flatten)
              end
          end

          # A sprite picture's pixels as the interpreter draws them (Reference#blit_image): the
          # number the picture stores, the color +colors+ puts in its place when the sprite is
          # drawn with that list (Assets::Recolor), or NOT_DRAWN where it is see-through.
          def sprite_pixels(image, colors)
            recolor = colors && Assets::Recolor.of(image, colors)
            Array.new(image.width * image.height) do |at|
              next NOT_DRAWN unless image.drawn_at?(at)

              recolor ? recolor.color_for(at, image.raw_at(at)) : image.raw_at(at)
            end
          end

          # A picture the game paints from a list is see-through all over until its first copy
          # (Reference#collect_definitions), which is the picture written into the game for it.
          # The box every one of a sprite's pictures fits in (SpriteCut.canvas_of), a picture the
          # game paints included.
          def sprite_canvas(obj) = SpriteCut.canvas_of(obj.poses.to_h { |pose| [pose, picture_named(pose)] }, obj.poses)

          def picture_named(name)
            painted = @tile_runs.each_value.find { |run| run.picture == name }
            return painted_image(painted, Array.new(run_pixels(painted), 0), width: painted.width, height: painted.height) if painted

            Assets::Image.of(@data.fetch(name) { raise LoweringError, "a sprite shows the picture #{name.inspect}, which is not defined" })
          end

          # --- tiles and pictures the game paints from a list (Reference#copy_run_tiles) ---

          # How many pixels a run keeps: its picture's, or its tiles'.
          def run_pixels(run) = run.picture ? run.width * run.height : run.tiles.length * run.squares_per_tile * RUN_TILE_PIXELS

          # Reference#run_picture_from_places: a painted picture as everything that draws one
          # reads it, +places+ being each pixel's place in the run's colors. It keeps the run's
          # list as its own, which is how a swap of colors finds it.
          def painted_image(run, places, width:, height:)
            # A pose's run (PoseRun) is a sprite's, whose place 0 is always see-through.
            solid = run.respond_to?(:first_color_solid) && run.first_color_solid == true
            pixels = places.map { |place| place.zero? && !solid ? Graphics::Image::TRANSPARENT : run.colors.fetch(place, 0) }
            Assets::Image.new(width: width, height: height, transparent: Graphics::Image::TRANSPARENT,
                              pixels: pixels.pack("v*"), colors: run.colors, places: places.pack("C*"),
                              colors_name: run.colors_name, first_color_solid: solid)
          end

          # A strip with one pixel at each place a run's colors have. What a painted pixel shows
          # depends on its place and nothing else, so reading this strip the way a tile or a
          # sprite's picture is read gives the color of every place at once, by the same rules
          # as art that was drawn ahead of time.
          def every_place_of(run) = painted_image(run, (0...PLACES_IN_RUN_COLORS).to_a, width: PLACES_IN_RUN_COLORS, height: 1)

          # The runs whose list is +name+: one, or several that show the same bytes, or none. Only a
          # run of tiles is painted from a list: a pose drawn from sprite tiles (PoseRun) takes its
          # tiles from a load of its set (rg_tile_pose_load), has no list, and so no cell of the file
          # is ever pointed at it.
          def runs_painted_from(name) = @runs_painted_from_lists.each_value.select { |run| run.list == name }

          # The run that paints the tile +name+, or nil for a tile that is a picture.
          def run_painting(name) = @tile_runs.each_value.find { |run| run.tiles.include?(name) }

          # Each run as rg_screen.h's fields, and for each run that is a sprite's picture the
          # images that are that picture, one for each list of colors it is drawn with, with the
          # color each place shows in it (#sprite_pixels, asked of every place at once).
          def run_arrays
            pixels = 0
            images = []
            runs = @tile_runs.each_value.flat_map do |run|
              start = pixels
              pixels += run_pixels(run)
              planes = run.console_format ? @program.described_console.tile_planes.to_i : 0
              next [run.tiles.length * run.squares_per_tile, 0, 0, start, 0, 0, planes] unless run.picture

              first = images.length / (PLACES_IN_RUN_COLORS + 1)
              shown_as = @images.select { |(name, _), _| name == run.picture }
              shown_as.each do |(_, colors), number|
                shown = sprite_pixels(every_place_of(run), colors)
                # A place in a colour read as the game starts is its marker until then (StartFileFills).
                record_marked_numbers(:run_images, images.length + 1, shown)
                images.push(number, *shown)
              end
              [0, run.width, run.height, start, first, shown_as.size, planes]
            end
            [runtime_array("tile_runs", "int32_t", runs),
             runtime_array("run_images", "int32_t", images, writable: marked_numbers_in?(:run_images))]
          end

          # Reference#exec_copy_tiles and what a scene arriving does with each run it shows. A run that
          # shows only where a cell of the file is pointed at it is copied only once one is
          # (StartFileFills#made_where_run_pointed).
          def tile_copy(run)
            copy = eval_call("rg_tiles_copy", Statements::Int.new(@run_numbers.fetch(run.name)), Statements::AddressOf.new(list(run.list)))
            made_where_run_pointed(run.name, copy)
          end

          def lower_copy_tiles(node)
            [tile_copy(@tile_runs.fetch(node.name)), eval_call("rg_screen_request_rebuild")]
          end

          # Reference#exec_copy_owed_tiles: every run whose bit is set in the game's own
          # variables, in the order the statement lists them, and then the rebuild whether any
          # was or not.
          def lower_copy_owed_tiles(node)
            per = Nodes::CopyOwedTiles::RUNS_PER_MASK
            copies = node.runs.each_with_index.map do |name, i|
              bit = call("rg_and", call("rg_shr", variable(node.masks.fetch(i / per)), Statements::Int.new(i % per)), Statements::Int.new(1))
              Statements::If.new(condition: call("rg_eq", bit, Statements::Int.new(1)), body: [tile_copy(@tile_runs.fetch(name))])
            end
            [*copies, eval_call("rg_screen_request_rebuild")]
          end

          # Every background in the order the stack draws them, its tiles as colors with
          # RG_SEE_THROUGH where the layer behind shows (Reference#tile_colors), and every map
          # it can show, the one it starts with first. A background that can be drawn from other
          # lists of colors has its tiles written again for each step it can be told, after the
          # ones in the colors they were drawn in.
          def background_arrays
            tile_pixels = []
            cells = []
            maps = []
            painted_tiles = []
            run_colors = []
            tiles_in_front = []
            tiles_starts = lay_out_background_tiles(tile_pixels)
            fields = @stacking.scenery.flat_map do |bg|
              tiles_start = tiles_starts.fetch(bg)
              steps = color_swaps(bg)
              tile_count = bg.tiles.length + (bg.from_file ? bg.tiles_drawn_from_file : 0)
              painted_start, colors_start = painted_tiles_of(bg, steps, painted_tiles, run_colors)
              first_map = maps.length / MAP_FIELDS
              bg.every_map.each_with_index do |map, number|
                # A background that never comes round again has no grid to come round at.
                maps.push(cells.length, *TileMap.size_of(map), *(bg.streams? ? [0, 0] : TileMap.grid(map)))
                # Read from the start file, each cell's tile is written as the file is read, one of its
                # pool's (StartFileFills#record_start_file_background_fill).
                record_start_file_map_cells(bg, number, cells.length) if bg.from_file
                cells.concat(bg.from_file ? cell_tiles_from_file(bg, number) : map_cells(map))
              end
              [bg.tile_w, bg.tile_h, first_map, Array(bg.maps).length, @backgrounds.fetch(bg.name),
               bg.streams? ? 1 : 0, tiles_start,
               bg.scene ? @scenes.fetch(bg.scene, NEVER_ARRIVES) : EVERY_SCENE, bg.bar? ? NOT_A_BAR : @stacking.depths.of_scenery(bg),
               @handover.on_arrival?(bg) ? 1 : 0, stack_place(bg.layer),
               see_through_number(bg), @bends.bend_for(bg.name) ? 1 : 0, fade_place(bg),
               tile_count, steps.length, background_in_blocks?(bg) ? 1 : 0, bg.affine ? 1 : 0,
               painted_start, colors_start, bg.bar_top || NOT_A_BAR, bg.above_row || NOT_A_BAR, bg.shown_above_row,
               tiles_in_front_of(bg, tile_count, tiles_in_front), places_start_of(bg),
               bg.from_file ? bg.tiles.length : NOT_READ_AT_START]
            end
            [runtime_array("tile_pixels", "uint16_t", tile_pixels, grows: @tile_pixel_count > tile_pixels.length),
             runtime_array("backgrounds", "int32_t", fields),
             runtime_array("maps", "int32_t", maps), runtime_array("map_cells", "int16_t", cells, writable: writes_map_cells?),
             runtime_array("painted_tiles", "int32_t", painted_tiles, writable: paints_moving_cells?),
             runtime_array("run_colors", "uint16_t", run_colors, writable: marked_numbers_in?(:run_colors)),
             # Writable for a background read from the start file, whose cells' marks are read as it
             # starts (rg_start_file_fill_front_tiles); one entry at least, so the array is there.
             runtime_array("tiles_in_front", "uint8_t", tiles_in_front.empty? ? [0] : tiles_in_front, writable: true)]
          end

          # Which of a background's tiles are in front of the sprites (Nodes::Background#in_front): a
          # byte for each of its +tile_count+ tiles, 1 for one in front, added to +tiles_in_front+;
          # hands back where they start there, the background's RG_BG_FRONT, or NOT_IN_FRONT for a
          # background that did not ask for cells in front. The runtime paints the cells showing
          # those tiles again once every level is painted (Reference#paint_cells_in_front). Read
          # from the start file, the told cells' tiles are marked as it is read, and a map's cell keeps
          # its mark in its tile as drawn (StartFileFills#record_start_file_background_fill).
          def tiles_in_front_of(bg, tile_count, tiles_in_front)
            return NOT_IN_FRONT unless bg.cells_in_front?

            start = tiles_in_front.length
            tiles_in_front.concat(Array.new(tile_count) { |tile| bg.in_front.include?(tile) ? 1 : 0 })
            record_start_file_tiles_in_front(bg, start) if bg.from_file
            start
          end

          # The cells of map +number+ of +bg+, a background read from the start file, until the file
          # is read: each empty. The routine reading the file writes each cell's own, a tile as drawn
          # of the background's (StartFileFills#record_start_file_background_fill).
          def cell_tiles_from_file(bg, number)
            set = bg.map_sets ? bg.map_sets.fetch(number) : 0
            Array.new(bg.from_file.fetch(set).tiles_drawn, CELL_EMPTY)
          end

          # RG_BG_FRONT of a background with no cells in front of the sprites.
          NOT_IN_FRONT = -1

          # Every background's tiles, written into +tile_pixels+, and where each background's start
          # there, by background.
          #
          # A background whose map is read from the start file is not written at all. Its tiles are
          # the file's: its tables of colours, and after every set its slots' tiles as places, empty until
          # the routine reading the file fills them (StartFileFills#record_start_file_background_fill), and before them the
          # tiles the game holds, which are a tile the game paints (see-through until it does), a
          # picture read from the file, or a bank's stand-in that the map never names; all of it
          # again for each set of colours the background is drawn in. Written out, a title's screen
          # followed through every set of its banks is tens of megabytes of see-through pixels. So
          # such a background's tiles come after those written, as room the game makes as it starts
          # (StartFileFills#build_start_file_pixel_room), see-through, and only a held tile that draws
          # something the file does not fill is written, into that room, by the routine
          # (#record_start_file_tile_writes).
          def lay_out_background_tiles(tile_pixels)
            starts = {}.compare_by_identity
            read_at_start, written = @stacking.scenery.partition(&:from_file)
            written.each do |bg|
              starts[bg] = tile_pixels.length
              background_tile_chunks(bg, tile_pixels.length).each { |chunk| tile_pixels.concat(chunk.pixels) }
            end
            room_at = @tile_pixels_held = tile_pixels.length
            read_at_start.each do |bg|
              starts[bg] = room_at
              background_tile_chunks(bg, room_at).each do |chunk|
                record_start_file_tile_writes(chunk) unless chunk.filled_at_start
                room_at += chunk.pixels.length
              end
            end
            @tile_pixel_count = room_at # what the runtime copies them by, to fill a tile read from the start file
            starts
          end

          # A run of a background's tile pixels as #background_tile_chunks lays them out: +pixels+ from
          # +start+, and whether the routine reading the start file fills all of them.
          TileChunk = Data.define(:start, :pixels, :filled_at_start)

          # The tiles of +bg+ from +start+ in the tile pixels, a chunk a tile, and its tables of colours
          # read from the file as one chunk a set: the tiles the game holds and then those tables, once
          # for the colours it was drawn in and once for each step (#color_swaps). Each fill and each
          # pixel drawn in a colour read as the game starts is noted here, where its place is known.
          #
          # A background whose maps are read from the start file keeps, after its tiles in every set
          # of colours, the tiles of its slots once each as places (Nodes::Background#places_from_file),
          # which every set draws through its own tables (#places_start_of).
          def background_tile_chunks(bg, start)
            at = start
            steps = color_swaps(bg)
            # A background whose map is read from the start file has, after the tiles the game
            # holds for it, a table of colours for each bank of each of its pools
            # (Nodes::Background#cell_tile_pools), filled as the file is read
            # (StartFileFills#record_start_file_background_fill).
            cell_tiles = bg.from_file ? bg.tiles_drawn_from_file : 0
            sets_start = start
            chunks = [nil, *steps].flat_map do |swaps|
              held = bg.tiles.map do |tile|
                read_at_start = picture_from_start_file(tile)
                record_start_file_fill(:tile, at, read_at_start, swaps && swaps[Assets::Image.of(read_at_start).list_drawn_from]) if read_at_start
                drawn = tile_colors(tile, swaps)
                record_marked_pixels(:tile, at, drawn)
                chunk = TileChunk.new(start: at, pixels: drawn, filled_at_start: !read_at_start.nil?)
                at += drawn.length
                chunk
              end
              next held if cell_tiles.zero?

              cells = TileChunk.new(start: at, pixels: Array.new(cell_tiles * RUN_TILE_PIXELS, TILE_SEE_THROUGH), filled_at_start: true)
              at += cells.pixels.length
              [*held, cells]
            end
            return chunks unless bg.from_file

            (@places_starts ||= {}.compare_by_identity)[bg] = at
            record_start_file_background_fill(sets_start, at, bg, steps)
            [*chunks, TileChunk.new(start: at, pixels: Array.new(bg.places_from_file * RUN_TILE_PIXELS, 0), filled_at_start: true)]
          end

          # Where the places of +bg+'s slots start in the tile pixels (#background_tile_chunks), or
          # NOT_READ_AT_START for a background the program holds.
          def places_start_of(bg) = bg.from_file ? @places_starts.fetch(bg) : NOT_READ_AT_START

          # RG_BG_PLACES and RG_BG_TABLES of a background whose maps the program holds.
          NOT_READ_AT_START = -1

          # A background's tiles the game paints, added to the two arrays rg_screen.c finds them
          # by, and where each of its two parts starts there; NOT_PAINTED twice for a background
          # with none. First, for each of its tiles, the run that paints it and which of the
          # run's tiles it is. Then the color each place of each run shows on this background,
          # in the colors its tiles were drawn in and again for each step it can be told
          # (Reference#tile_colors, asked of every place at once).
          def painted_tiles_of(bg, steps, painted_tiles, run_colors)
            runs = bg.tiles.map { |tile| run_painting(tile) }
            return [NOT_PAINTED, NOT_PAINTED] if runs.none?

            starts = [painted_tiles.length, run_colors.length]
            bg.tiles.zip(runs) do |tile, run|
              painted_tiles.concat(run ? [@run_numbers.fetch(run.name), run.tiles.index(tile)] : [NOT_PAINTED, 0])
            end
            # A background read from the start file whose tiles take turns through pictures has
            # its tables of colours after the ones the game holds, never painted; a map's cell naming
            # such a tile is a tile as drawn showing the run (StartFileFills), and a told cell's tile is
            # pointed at the run as the file is read.
            if bg.from_file&.any? { |where| !where.moving.empty? }
              record_start_file_moving_cells(bg, starts.first)
              painted_tiles.concat(Array.new(bg.tiles_drawn_from_file * 2) { |at| at.even? ? NOT_PAINTED : 0 })
            end
            [nil, *steps].each do |swaps|
              @tile_runs.each_value do |run|
                shown = colors_as_tile(every_place_of(run), swaps)
                record_marked_numbers(:run_colors, run_colors.length, shown)
                run_colors.concat(shown)
              end
            end
            starts
          end

          # Each see-through layer as rg_screen.h's four flags (Reference#fixed_see_through?,
          # SeeThroughLayer#split, the half of Reference#layer_has_anything? that asks about
          # sprites, in any layer it can be in, and SeeThroughLayer#subtract). Which of them a
          # sprite is in is handed over as it is drawn (#see_through_drawn_at).
          def see_through_array
            flags = @see_through.flat_map do |layer|
              [layer.shows.kind == :int && layer.behind.kind == :int, layer.split,
               @objects.each_value.any? { |obj| layers_drawn_at(obj).include?(layer.name) },
               layer.subtract].map { |flag| flag ? 1 : 0 }
            end
            runtime_array("see_through", "int32_t", flags)
          end

          # Each sprite by its number: 1 for one drawn in front of the cells in front (Nodes::Object#in_front).
          def sprites_in_front_array
            runtime_array("sprites_in_front", "int32_t", @objects.each_value.map { |obj| obj.in_front ? 1 : 0 })
          end

          # How far forward a layer is among the layers the game declared, or NO_LAYER for a name
          # that is none of them, and for a thing that named no layer.
          def stack_place(layer) = @stacking.stack.index(layer) || NO_LAYER

          # IR::Stacking.at_or_above, asked of one thing ahead of time: the furthest forward a
          # placed fade's layer can be and still leave +thing+ as drawn, or NO_LAYER when every
          # placed fade reaches it.
          #
          # The interpreter takes the names of everything declared in the fade's layer or in
          # front of it, scenery and sprites in one list, and leaves a thing as drawn when its
          # name is among them (Reference#set_blend_for). So two things with one name are left or
          # reached together, by whichever of them was declared further forward, and that is the
          # place given here.
          def fade_place(thing) = @fade_places.fetch(thing.name, NO_LAYER)

          # Reference#see_through_layer_of: the see-through layer a background was declared in,
          # by its number, or SOLID. The interpreter asks by name, and a name is first the last
          # background declared by it, so two backgrounds of one name are both drawn as that
          # background's layer is. A sprite is asked by the layer it is in (#see_through_drawn_at).
          def see_through_number(thing)
            @see_through_numbers.fetch(@last_declared.fetch(thing.name, thing).layer, SOLID)
          end

          # The routine rg_screen.c calls for a see-through layer's two amounts as they are now
          # (Reference#live_see_through_weights), answering for the layer it is asked about.
          def see_through_amounts
            answers = @see_through.each_with_index.map do |layer, number|
              Statements::If.new(condition: call("rg_see_through_asked", Statements::Int.new(number)),
                        body: [eval_call("rg_see_through_answer", value(layer.shows), value(layer.behind))])
            end
            Statements::Function.new(name: @names.own("see_through_amounts"), body: answers, exported: true)
          end

          # Reference#exec_see_through
          def lower_see_through(node)
            [eval_call("rg_see_through_told", Statements::Int.new(@see_through_numbers.fetch(node.layer)))]
          end

          # The routine rg_screen.c calls for how far across one row of a bent background sits
          # (Reference#run_bend_for_row), answering for the background it is asked about: the row
          # goes into the bend's variable, what its block asks to run runs, and the offset is
          # worked out from there.
          def bend_offsets
            answers = @bends.bends.map do |bend|
              Statements::If.new(condition: call("rg_bend_asked", Statements::Int.new(@backgrounds.fetch(bend.background))),
                        body: [assign(bend.row, call("rg_bend_line")), *statements_of(bend.body),
                               eval_call("rg_bend_answer", value(bend.offset))])
            end
            Statements::Function.new(name: @names.own("bend_offsets"), body: answers, exported: true)
          end

          # Reference#work_out_bends, in the order every lowering works bends out in (BendSchedule).
          # Called last in every frame boundary (rg_screen_work_out_bends).
          def work_out_bends
            Statements::Function.new(name: @names.own("work_out_bends"), body: emit_bends_worked_out, exported: true)
          end

          # The game's bends, for the schedule.
          def bends = @bends.bends

          # The program's console's screen, whose rows the runtime works out.
          def bend_screen_height = @program.described_console.screen_height

          # The runtime asks #bend_offsets for each of the lines, which hands each its number in the
          # bend's variable; the last line asked leaves it there.
          def emit_bend_rows(bend, first, past) = work_out_bend_lines(bend.background, first, past)

          def emit_row_variable_set(bend, height) = assign(bend.row, Statements::Int.new(height))

          # The routines rg_screen.c calls to work the game's light out (Reference#work_out_shade):
          # where the lit span of one row starts and ends, the row going into the light's
          # variable first, and then how dark the rest of every row goes, or for a light that
          # shows nothing outside it, whether it is on. Empty for a game with no light, which
          # never calls them.
          def shade_span
            body = if @shade
                     [assign(@shade.row, call("rg_shade_line")), *body_of(@shade),
                      eval_call("rg_shade_left", value(@shade.left)),
                      eval_call("rg_shade_right", value(@shade.right))]
                   else
                     []
                   end
            Statements::Function.new(name: @names.own("shade_span"), body: body, exported: true)
          end

          def shade_amount
            amount_call = @shade&.shuts_out ? "rg_shade_shut_out" : "rg_shade_darkness"
            body = @shade ? [eval_call(amount_call, value(@shade.amount))] : []
            Statements::Function.new(name: @names.own("shade_amount"), body: body, exported: true)
          end

          def work_out_bend_lines(name, first, past)
            eval_call("rg_bend_work_out", Statements::Int.new(@backgrounds.fetch(name)), Statements::Int.new(first), Statements::Int.new(past))
          end

          # Reference#exec_scroll_rows: the bend stands from power-on, so where it is written
          # only asks for the picture to be built again — which is what shows the bend in a game
          # that never waits for the screen, whose lines are worked out as they are painted.
          def lower_scroll_rows(_node) = [eval_call("rg_screen_request_rebuild")]

          # A map's cells, row after row: the number of the tile, or CELL_EMPTY where the map
          # has none. A map is a rectangle (the builder refuses any other).
          def map_cells(map)
            cols, = TileMap.size_of(map)
            map.flat_map { |row| Array.new(cols) { |col| row[col] || CELL_EMPTY } }
          end

          # Reference#background_swap, for every step a background can be told: each of the lists
          # its tiles were drawn from, to the list that step draws it with instead, or to nil
          # where that list stays as drawn.
          def color_swaps(bg)
            return followed_color_swaps(bg) if bg.follows_several?

            Array(bg.recolors).each_index.map { |step| bg.list_swaps(step) }
          end

          # A background that follows several lists the game changes (Background#follows_each) has its
          # tiles written again for every set each of those lists can hold, list after list, the set
          # a list was declared with first, and every other list as declared in each. No set is a
          # pair of two lists' sets, which would be one list's sets times the other's. The picture is
          # drawn from the tiles as declared, and when a list is told what to hold, the tiles drawn
          # from it alone are copied over those from the set it names (#followed_tile_copies).
          def followed_color_swaps(bg)
            (@followed_color_swaps ||= {})[bg.object_id] ||= begin
              declared = bg.lists_followed.to_h { |list| [list, sets_held_by(list).first] }
              bg.lists_followed.flat_map do |list|
                sets_held_by(list).map { |set| bg.followed_list_swaps(declared.merge(list => set)) }
              end
            end
          end

          # Reference#followed_background_swap, for the list +name+: on each background that follows
          # it beside other lists, the tiles drawn from it are copied from the set it holds now.
          # The rules rg_background_follow reads are how many tile pixels the game has, the
          # background's entry, how many of its tiles are drawn from the list, and those tiles.
          #
          # Written where the list is told what to hold, and again where a state is read
          # (Lowering#visit_state).
          def followed_tile_copies(name)
            (@lists_copied_to_followers ||= []) << name
            @stacking.scenery.select { |bg| bg.lists_followed.include?(name) }.filter_map do |bg|
              rules = followed_tile_rules(bg, name) or next
              first = 1 + bg.lists_followed.take_while { |list| list != name }.sum { |list| sets_held_by(list).length }
              held = call("rg_place_of_choice", held_colors(name), Statements::Int.new(sets_held_by(name).length - 1))
              eval_call("rg_background_follow", rules, call("rg_add", Statements::Int.new(first), held))
            end
          end

          # The copies of every list a statement of the game tells what to hold, made again: their
          # rules are written already, so this adds no array after the arrays are written out.
          def followed_tile_copies_again = (@lists_copied_to_followers || []).uniq.flat_map { |name| followed_tile_copies(name) }

          # The rules for one background and one list it follows, made once, or nil where none of
          # its tiles is drawn from the list.
          #
          # A background read from the start file draws its maps' cells through a table of colours for
          # each bank, so the rules name the tables of the banks drawn from the list, and leave room
          # for the cells a slot told it, whose banks are in the file, where the routine reading the
          # file can write (StartFileFills#record_start_file_followed_tiles).
          def followed_tile_rules(bg, name)
            (@followed_tile_rules ||= {})[[bg.object_id, name]] ||= begin
              tiles = bg.tiles.each_index.select { |at| bg.list_followed_by(tile_image(bg.tiles[at]).list_drawn_from) == name }
              rules = [tile_pixel_total, entry_of(bg), tiles.length, *tiles]
              if bg.from_file
                record_start_file_followed_tiles(bg, tiles, rules)
              else
                tiles.empty? ? :none : drawing_array("followed_tiles", "int32_t", rules)
              end
            end
            @followed_tile_rules[[bg.object_id, name]].then { |rules| rules == :none ? nil : rules }
          end

          # How many pixels the tiles of every background take, each written once for the colors it
          # was drawn in and once for each step (#background_arrays).
          def tile_pixel_total
            @stacking.scenery.sum do |bg|
              tiles = bg.tiles.sum { |tile| tile_image(tile).then { |image| image.width * image.height } }
              tiles += bg.tiles_drawn_from_file * RUN_TILE_PIXELS if bg.from_file
              tiles * (color_swaps(bg).length + 1)
            end
          end

          # Reference#tile_colors: a tile's pixels as colors, or as the colors +swaps+ gives the
          # list it was drawn from. A swap goes by place, and is read off the pixel as drawn, so
          # what is see-through stays see-through whatever the other list holds there.
          def tile_colors(name, swaps = nil) = colors_as_tile(tile_image(name), swaps)

          # A tile's picture. One the game paints is see-through all over until its first copy
          # (Reference#blank_run_tile), and that is what is written into the game for it: the C
          # reads what was painted in its place.
          def tile_image(name)
            run = run_painting(name)
            return Assets::Image.of(@data.fetch(name)) unless run

            painted_image(run, Array.new(run.tile_side * run.tile_side, 0), width: run.tile_side, height: run.tile_side)
          end

          def colors_as_tile(image, swaps)
            swapped = swaps && swaps[image.list_drawn_from]
            recolor = swapped && Assets::Recolor.of(image, swapped)
            Array.new(image.width * image.height) do |i|
              next 0xFFFF if image.tile_see_through_at?(i)

              recolor ? recolor.color_for(i, tile_color_at(image, i)) : tile_color_at(image, i)
            end
          end

          # The colour a tile's pixel is drawn in: its fifteen bits, or, for a pixel in a colour
          # read as the game starts, the marker it is (IR::StartFile), which those bits are no part of.
          def tile_color_at(image, index)
            raw = image.raw_at(index)
            IR::StartFile.marker?(raw) ? raw : image.color_at(index)
          end

          # The number of the picture +name+ as drawn with the list +colors+, or with its own.
          def image_number(name, colors = nil) = @images[[name, colors]] ||= @images.size

          # --- the drawing statements ---

          # A tear-free screen is two pages. The list of colors one can be given changes nothing
          # that is drawn: a color is still named, and the build has already refused one the
          # list does not hold.
          # The colour shown wherever nothing is drawn goes with it (IR::SceneHandover#backdrop_of).
          #
          # On a game with a screen of its own size, the line's size shown goes to the window
          # (IR::Nodes::Screen#shown_size, rg_screen_show_size).
          def lower_screen(node)
            change = screen_change("rg_screen_set", node.mode, node.buffered, @handover.backdrop_of(node))
            return change unless node.shown_size

            [*change, eval_call("rg_screen_show_size", *node.shown_size.map { |side| Statements::Int.new(side) })]
          end

          # A change of screen, by `screen` or by a scene arriving on its own. The C decides when
          # that put the scenery every screen shows up again as declared, and what sets which
          # map each of those backgrounds shows then goes back to the first, and what every
          # screen shows that the game paints is copied in from its list as it is now, as
          # Reference#put_up_always_up does both. A tear-free screen is two pages only on a console
          # that has two to paint (Console::Description#painted_pages); on one that has one, it is
          # the one, as the interpreter has it.
          def screen_change(function, screen, two_pages, backdrop)
            two_pages &&= @program.described_console.painted_pages == 2
            # A backdrop that follows a list (nil) is left as the list has it, which rg_screen.c reads
            # as a colour below nought. One read from the start file is its entry of the colours
            # filled from it (StartFileFills#start_file_color), and so is the colour of a list read
            # from it, which is a marker here.
            shown = backdrop.is_a?(IR::StartFile::Color) ? start_file_color(backdrop) : color_or_start_file_entry(backdrop || -1)
            change = call(function, Statements::Int.new(SCREEN_KINDS.fetch(screen)), yes_or_no(two_pages), shown)
            always = @handover.always_up
            put_back = [*always.map_choices.map { |var| assign(var, Statements::Int.new(0)) },
                        *(always.painted_tiles + always.painted_pictures).map { |run| tile_copy(run) },
                        *always.scenery.flat_map { |bg| writes_on_put_up(bg) }]
            return [Statements::Eval.new(change)] if put_back.empty?

            [Statements::If.new(condition: change, body: put_back)]
          end

          def lower_clear_screen(node) = [eval_call("rg_screen_clear", color(node.color))]

          # Reference#exec_inside: the edges are numbers written in the program.
          def lower_inside(node)
            [eval_call("rg_screen_inside", *[node.x, node.y, node.w, node.h].map { |edge| Statements::Int.new(edge) }),
             *body_of(node), eval_call("rg_screen_inside_ended")]
          end

          def lower_camera(node) = [eval_call("rg_screen_camera", value(node.x), value(node.y))]

          def lower_blit(node)
            [eval_call("rg_screen_blit", Statements::Int.new(image_number(node.name)), value(node.x), value(node.y))]
          end

          def lower_blit_pose(node)
            pictures = drawing_array("poses", "int32_t", node.poses.map { |name| image_number(name) })
            [eval_call("rg_screen_blit_pose", pictures, Statements::Int.new(node.poses.length), value(node.index),
                       value(node.x), value(node.y))]
          end

          def lower_draw_column_at(node)
            [eval_call("rg_screen_column", Statements::Int.new(image_number(node.name)), value(node.slice), value(node.x),
                       value(node.top), value(node.height), Statements::Int.new(node.width || 1))]
          end

          # Reference#exec_draw_place: the statements under it, which hand the place's routine the
          # viewer and the view and call it.
          def lower_draw_place(node) = body_of(node)

          # Reference#exec_fill_face: the pictures it picks from and which, the list of corners and
          # how many, then the edges nothing outside is drawn, and where its fog starts, where it is
          # full and its colour (all nought for none).
          def lower_fill_face(node)
            pictures = drawing_array("pictures", "int32_t", node.pictures.map { |name| image_number(name) })
            [eval_call("rg_screen_face", pictures, Statements::Int.new(node.pictures.length), value(node.picture),
                       Statements::AddressOf.new(list(node.corners)), value(node.count),
                       *node.edges.map { |operand| value(operand) }, value(node.perspective), shading_array(node),
                       *(node.fog || [0, 0, 0]).map { |number| Statements::Int.new(number) },
                       face_mix_array(node))]
          end

          # A lit fill's shading as the runtime reads it: how many levels, how many colours, the
          # colours, then each level's places (Nodes::Shading), then for each of the fill's pictures
          # the image of its numbers into the shading's colours (Nodes::Bitmap#places_in_shading),
          # or -1 for a picture of colours; a fill that is not lit hands the one number nought.
          def shading_array(node)
            shading = node.shading && @shadings.fetch(node.shading)
            values = if shading
                       numbered = node.pictures.map do |name|
                         picture = @data[name]
                         picture&.kind == :bitmap && picture.places_in_shading(node.shading) ? image_number(name, SHADING_PLACES) : -1
                       end
                       [shading.levels.length, shading.colors.length, *shading.colors, *shading.levels.flatten, *numbered]
                     else
                       [0]
                     end
            return drawing_array("shading", "int32_t", values) unless shading&.from_file

            array = drawing_array("shading", "int32_t", values, writable: true)
            record_start_file_shading_fill(array, shading)
            array
          end

          # A fill's see-through pictures as the runtime reads them: 1, then for each of the
          # fill's pictures the two shares it is painted with over what is under it
          # (Nodes::Bitmap#shares), [16, 0] for a solid one; a fill of solid pictures alone
          # hands the one number nought.
          def face_mix_array(node)
            shares = node.pictures.map { |name| (picture = @data[name])&.kind == :bitmap ? picture.shares : nil }
            solid = [IR::SeeThrough::STEPS, 0]
            values = shares.any? ? [1, *shares.flat_map { |pair| pair || solid }] : [0]
            drawing_array("face_mixes", "int32_t", values)
          end

          # The key, in place of a list of colours, of an image whose pixels are a picture's numbers
          # into its shading's colours (#shading_array).
          SHADING_PLACES = :shading_places

          def lower_save_region(node) = [patch_statement("rg_patch_save", node)]
          def lower_restore_region(node) = [patch_statement("rg_patch_restore", node)]

          # Reference#backing_for: a patch is kept in the buffer the program declared for it,
          # which sets how big it is.
          def patch_statement(function, node)
            buffer = @patches.fetch(node.buffer) do
              raise LoweringError, "backing buffer #{node.buffer.inspect} is used and never declared"
            end
            eval_call(function, Statements::Int.new(@patch_numbers.fetch(node.buffer)), Statements::Int.new(buffer.width),
                      Statements::Int.new(buffer.height), value(node.x), value(node.y))
          end

          def lower_fill_rect(node)
            [eval_call("rg_screen_fill_rect", *[node.x, node.y, node.w, node.h].map { |n| value(n) }, color(node.color))]
          end

          alias lower_draw_rect_at lower_fill_rect

          def lower_pixel(node) = [eval_call("rg_screen_pixel", value(node.x), value(node.y), color(node.color))]

          # The pixels of a line of text are known when the game is built, so they are handed
          # over as points rather than worked out from the font as it runs.
          def lower_draw_text(node)
            points = node.fonts.get(node.font).enum_for(:each_pixel, node.text).flat_map { |dx, dy| [dx, dy] }
            name = drawing_array("text_points", "int16_t", points)
            ink = node.picked ? call("rg_pick_color", value(node.showing), color(node.color), color(node.picked)) : color(node.color)
            [eval_call("rg_screen_points", value(node.x), value(node.y), ink, name, Statements::Int.new(points.length / 2))]
          end

          # A live digit: the ten digits' points, and where each begins.
          def lower_draw_digit(node)
            font = node.fonts.get(node.font)
            per_digit = (0..9).map { |d| font.enum_for(:each_pixel, d.to_s).flat_map { |dx, dy| [dx, dy] } }
            starts = per_digit.each_with_object([0]) { |points, at| at << (at.last + (points.length / 2)) }
            [eval_call("rg_screen_digit", value(node.value), value(node.x), value(node.y), color(node.color),
                       drawing_array("digit_points", "int16_t", per_digit.flatten), drawing_array("digit_starts", "int32_t", starts))]
          end

          # Reference#exec_background: a scene's own scenery on a screen drawn from tiles goes up
          # as the scene arrives, not here; any other is put up (or, inside a scene, stamped into
          # the picture like any drawing) each time this runs.
          def lower_background(node)
            return [] if @handover.on_arrival?(node)

            id = Statements::Int.new(entry_of(node))
            paint = eval_call("rg_screen_paint_owed_rebuild")
            return [paint, eval_call("rg_background_stamp", id)] if node.scene

            [paint, *put_up(node)]
          end

          # A background put up (Reference#put_up_background), then told where the game left it.
          def put_up(background)
            [eval_call("rg_background_put_up", Statements::Int.new(entry_of(background))), *writes_on_put_up(background)]
          end

          # The writes of where the game left +background+ (IR::SceneHandover#writes_on_put_up),
          # and where it left the bar shown before its own line runs, which the runtime puts up
          # beside it (rg_put_up_early_bar) and leaves at its declared row. A game with no screen
          # of tiles has no layer to write.
          def writes_on_put_up(background)
            return [] unless Modes.draws_with_tiles?(@program)

            bar = @handover.bar_shown_early unless background.bar?
            [background, bar].compact.flat_map { |each| @handover.writes_on_put_up(each) }.flat_map { |write| lower(write) }
          end

          # Reference#exec_place_bar
          def lower_place_bar(node)
            return [] if @stacking.scenery.none? { |bg| bg.name == node.name && bg.bar? } # no top to place

            covers = node.covers && eval_call("rg_bar_covers", background_number(node), value(node.covers))
            [covers, eval_call("rg_place_bar", background_number(node), value(node.top))].compact
          end

          # Reference#exec_box_background
          def lower_box_background(node)
            [eval_call("rg_background_box", background_number(node), value(node.x), value(node.y),
                       value(node.width), value(node.height), value(node.held))]
          end

          def lower_scroll_background(node)
            [eval_call("rg_background_scroll", background_number(node), value(node.x), value(node.y))]
          end

          # Reference#exec_set_tile_block: its cells one by one, as its children write them. A block put
          # back on a background read from the data pack as the game starts has no children, since the
          # build does not hold its map: the runtime puts it back from the map it read.
          def lower_set_tile_block(node)
            return body_of(node) unless node.restore && node.children.empty?

            [eval_call("rg_background_restore_cells", background_number(node), value(node.col), value(node.row),
                       value(node.across), value(node.down))]
          end

          # A tile picked as the program runs is read from a table of the tiles the numbers stand for
          # (IR::PickedTile): the number, less the first, is a place in it, and a number past either
          # end, or standing for no tile, leaves the cell alone.
          def lower_set_tile(node)
            return lower_picked_tile(node) if node.picked?

            # A tile of nil is the empty cell, as the map keeps one (#map_cells).
            lower_tile_write(node, Statements::Int.new(node.tile || CELL_EMPTY))
          end

          # The step writing +tile+ (a statement's number) into the cell +node+ names, now or held for
          # the end of the pass.
          def lower_tile_write(node, tile)
            if node.held
              return [eval_call("rg_background_hold_tile", background_number(node), value(node.col), value(node.row),
                                tile, Statements::Int.new(Nodes::ShowHeldTiles::MOST_CELLS))]
            end

            [eval_call("rg_background_set_tile", background_number(node), value(node.col), value(node.row), tile)]
          end

          def lower_picked_tile(node)
            tiles = PickedTile.words(node) { |tile| tile } or return []

            table = picked_tile_table(tiles)
            which = local_name("which")
            tile = local_name("tile")
            in_range = call("rg_both", call("rg_ge", which, Statements::Int.new(0)), call("rg_lt", which, Statements::Int.new(tiles.length)))
            written = lower_tile_write(node, tile)
            [Statements::Block.new([Statements::Local.new(name: which, value: call("rg_sub", value(node.picked_by), Statements::Int.new(node.picks_from))),
                                    Statements::If.new(condition: in_range, body: [
                                      Statements::Local.new(name: tile, value: Statements::Index.new(table, which)),
                                      Statements::If.new(condition: call("rg_ne", tile, Statements::Int.new(PickedTile::NO_CELL)), body: written)
                                    ])])]
          end

          # The table of tiles +tiles+, made once however many lines pick from it: written with the
          # game's other arrays (#picked_tile_arrays).
          def picked_tile_table(tiles)
            (@picked_tile_tables ||= {})[tiles] ||= @names.own("picked_tiles_#{@picked_tile_tables.length}")
          end

          def picked_tile_arrays
            (@picked_tile_tables || {}).map { |tiles, name| Statements::ConstArray.new(name: name, type: "int32_t", values: tiles) }
          end

          # Reference#exec_show_held_tiles
          def lower_show_held_tiles(_node) = [eval_call("rg_show_held_tiles")]

          def lower_show_map(node) = [eval_call("rg_background_show_map", background_number(node), value(node.which))]

          # Reference#exec_background_colors
          def lower_background_colors(node)
            [eval_call("rg_background_draw_with", background_number(node), value(node.which))]
          end

          # The number rg_screen.c knows the background a statement names by: the entry that
          # keeps what the game does to that name (see #entry_of for one declaration's own).
          def background_number(node)
            Statements::Int.new(@backgrounds.fetch(node.name) do
              raise LoweringError, "#{node.kind} of undeclared background #{node.name.inspect}"
            end)
          end

          # Reference#exec_affine_background: a map whose named point sits at the pivot is first
          # moved that far from the screen's corner, as a scroll, which the turn is worked out over.
          def lower_affine_background(node)
            turn = eval_call("rg_background_turn", background_number(node), value(node.angle),
                             value(node.scale), Statements::Int.new(node.around_x), Statements::Int.new(node.around_y))
            return [turn] if node.map_shift == [0, 0]

            [eval_call("rg_background_scroll", background_number(node), *node.map_shift.map { |pixels| Statements::Int.new(pixels) }),
             turn]
          end

          # Reference#exec_present_objects: every sprite the frame draws is taken off the picture,
          # then each one that is shown is put where it is now.
          #
          # A frame the game asked to draw without sprites takes them all off and puts none back,
          # and forgets it was asked (Reference#exec_hide_sprites).
          def lower_present_objects(node)
            drawn = node.names.map { |name| presented_object(name) }
            placements = placements_in_draw_order(node)
            if hides_sprites?
              placements = [Statements::If.new(condition: sprites_hidden, body: [Statements::Assign.new(sprites_hidden, Statements::Int.new(0))],
                                      otherwise: placements)]
            end
            [eval_call("rg_objects_begin"), *drawn.map { |obj| sprite_removal(obj) },
             *placements, eval_call("rg_objects_end")]
          end

          # Does the game show sprites over a painted screen (`sprite ..., over_picture: true`)?
          def sprites_over_picture? = IR::SpritesOverPicture.any?(@program)

          # Reference#advance_frame: the routine the runtime calls as a two-page screen publishes
          # the page just finished, placing the sprites over the picture from the numbers then, as
          # the frame's own placing does after the wait. Empty in a game without such sprites.
          def sprites_over_picture_routine
            present = sprites_over_picture? && IR::SpritesOverPicture.frame_sprite_step(@program)
            Statements::Function.new(name: @names.own("sprites_over_picture"), body: present ? lower_present_objects(present) : [],
                            exported: true)
          end

          # Reference#exec_hide_sprites: noted, for the frame drawn after this pass.
          def lower_hide_sprites(_node) = [Statements::Assign.new(sprites_hidden, Statements::Int.new(1))]

          def hides_sprites? = (@hides_sprites ||= [@program.walk.any? { |node| node.kind == :hide_sprites }]).first

          def sprites_hidden = @names.own("sprites_hidden")

          def sprites_hidden_globals = hides_sprites? ? [Statements::Global.new(name: sprites_hidden)] : []

          def presented_object(name)
            @objects.fetch(name) { raise LoweringError, "present of undeclared object #{name.inspect}" }
          end

          # Reference#names_in_draw_order: the frame's sprites placed as listed, except that each
          # run the game puts in order is placed in the order its list holds now. A run stands
          # where its first sprite is listed and takes the place of as many names as it has.
          def placements_in_draw_order(node)
            runs = Array(node.orders)
            runs.each { |run| refuse_scattered_run!(node, run) }
            refuse_sprite_in_two_runs!(runs)
            starts = runs.to_h { |run| [run.objects.first, run] }
            inside_a_run = runs.flat_map(&:objects)
            node.names.flat_map do |name|
              next [ordered_run_placement(starts.fetch(name))] if starts.key?(name)
              next [] if inside_a_run.include?(name)

              [sprite_placement(presented_object(name))]
            end
          end

          # The interpreter swaps a run in by position: as many names as the run has, from where
          # its first is listed, and one run after another. In every program the builder makes
          # those names are the run's own sprites and no sprite is in two runs, and only then is
          # placing each run's sprites by name, as the C below does, the same thing. So a tree
          # that is not like that is refused, by this and by #refuse_sprite_in_two_runs!.
          def refuse_scattered_run!(node, run)
            first = node.names.index(run.objects.first)
            return if first && node.names[first, run.objects.length] == run.objects

            raise LoweringError, "a run of sprites drawn in a worked-out order (#{run.order.inspect}) is not " \
                                 "side by side in the frame's draw list"
          end

          def refuse_sprite_in_two_runs!(runs)
            shared, = runs.flat_map(&:objects).tally.find { |_, times| times > 1 }
            return unless shared

            raise LoweringError, "sprite #{shared.inspect} is in two runs drawn in a worked-out order"
          end

          # One run: for each place the order list holds, back to front, the sprite it names is
          # placed.
          def ordered_run_placement(run)
            order = Statements::AddressOf.new(list(run.order))
            count = local_name("count")
            index = local_name("index")
            place = local_name("place")
            placed = run.objects.each_with_index.map do |name, at|
              Statements::If.new(condition: call("rg_eq", place, Statements::Int.new(at)), body: [sprite_placement(presented_object(name))])
            end
            read_place = call("rg_place_in_ordered_run", call("rg_list_get", order, index), Statements::Int.new(run.objects.length))
            Statements::Block.new([Statements::Local.new(name: count, value: call("rg_list_length", order)),
                          Statements::Local.new(name: index, value: Statements::Int.new(0)),
                          Statements::While.new(condition: call("rg_lt", index, count),
                                       body: [Statements::Local.new(name: place, value: read_place), *placed,
                                              Statements::Assign.new(index, call("rg_add", index, Statements::Int.new(1)))])])
          end

          # A sprite covered the box all its pictures fit in (Reference#restore_scene_rect).
          # One that turns or resizes, whose pictures are one size, covered more, and how much
          # more depends on whether its size ever changes.
          def sprite_removal(obj)
            unless turns_or_resizes?(obj)
              width, height = sprite_canvas(obj)
              return eval_call("rg_object_take_off", sprite_number(obj), Statements::Int.new(width), Statements::Int.new(height))
            end

            eval_call("rg_object_take_off_turned", sprite_number(obj), Statements::Int.new(image_number(obj.poses.first)),
                      yes_or_no(!constant?(obj.scale, Build::SCALE_ONE)))
          end

          # Reference#objects_on_screen: a sprite is drawn when it is switched on and its pose
          # names one of its pictures.
          def sprite_placement(obj)
            pose = local_name("pose")
            in_range = call("rg_both", call("rg_ge", pose, Statements::Int.new(0)), call("rg_lt", pose, Statements::Int.new(obj.poses.length)))
            placed = [sprite_number(obj), picture_drawn(obj, pose), value(obj.x), value(obj.y), level_drawn_at(obj),
                      see_through_drawn_at(obj), fade_place_drawn_at(obj)]
            add = if turns_or_resizes?(obj)
                    eval_call("rg_objects_add_turned", *placed, value(obj.angle), value(obj.scale),
                              yes_or_no(!constant?(obj.scale, Build::SCALE_ONE)))
                  else
                    eval_call("rg_objects_add", *placed)
                  end
            Statements::If.new(condition: call("rg_eq", value(obj.active), Statements::Int.new(1)),
                      body: [Statements::Block.new([Statements::Local.new(name: pose, value: value(obj.pose)),
                                           Statements::If.new(condition: in_range, body: [add])])])
          end

          # Reference#object_transformed?: a sprite turns or resizes unless both its angle and
          # its size are still the numbers every sprite starts with.
          def turns_or_resizes?(obj) = !(constant?(obj.angle, 0) && constant?(obj.scale, Build::SCALE_ONE))

          def sprite_number(obj) = Statements::Int.new(@sprites.fetch(obj.name))

          # Reference#object_level: how deep a sprite sits now. One that can be put in other
          # layers has a level for each, after the one it was declared at, and the number its
          # layer variable holds picks among them.
          def level_drawn_at(obj)
            levels = Stacking.levels_of(@stacking.depths, obj)
            return Statements::Int.new(levels.first) if levels.one?

            pick = call("rg_place_of_choice", variable(obj.layer_pick), Statements::Int.new(levels.length - 1))
            Statements::Index.new(drawing_array("levels", "int32_t", levels), pick)
          end

          # Reference#set_see_through_for, for a sprite: the see-through layer it is in now, by its
          # number, or SOLID. One that can be put in other layers has a number for each, picked as
          # its level is (#level_drawn_at).
          def see_through_drawn_at(obj)
            pick_by_layer(obj, layers_drawn_at(obj).map { |layer| @see_through_numbers.fetch(layer, SOLID) }, "see_through")
          end

          # Reference#set_blend_for, for a sprite: the furthest forward a placed fade's layer can be
          # and still leave it as drawn (#fade_place). One that can be put in other layers is left
          # as drawn by the layer it is in now (Reference#kept_by_layer?), or by anything else of
          # its name that is kept.
          def fade_place_drawn_at(obj)
            return Statements::Int.new(fade_place(obj)) unless changes_layer?(obj)

            others = fade_place(obj)
            pick_by_layer(obj, layers_drawn_at(obj).map { |layer| [stack_place(layer), others].max }, "fade_places")
          end

          # The layers a sprite can be in, in the order its levels are counted: the one it was
          # declared in, then each it can be put in (Stacking.levels_of).
          def layers_drawn_at(obj) = [obj.layer, *obj.layers]

          # The one of +by_layer+ (a number for each of #layers_drawn_at) for the layer +obj+ is in
          # now, picked as #level_drawn_at picks its level.
          def pick_by_layer(obj, by_layer, what)
            return Statements::Int.new(by_layer.first) if by_layer.uniq.one?

            pick = call("rg_place_of_choice", variable(obj.layer_pick), Statements::Int.new(by_layer.length - 1))
            Statements::Index.new(drawing_array(what, "int32_t", by_layer), pick)
          end

          # Can the game put +obj+ in another layer as it runs (`put_in_layer`)?
          def changes_layer?(obj) = !obj.layers.nil? && !obj.layers.empty?

          # Which picture a sprite showing pose number +pose+ (one of its poses, already checked)
          # is drawn from, in the colors it is drawn with now. Its pictures are a row of poses in
          # its own colors, then a row for each list it can be drawn with
          # (Reference#object_recolor), and rg_place_of_choice returns which row it is on.
          #
          # A list that holds other colors as the game runs (a name where the colors would be)
          # has a row for every set it can hold, the ones it was declared with first, and the
          # set it holds now picks which of those rows (Reference#colors_held_by).
          def picture_drawn(obj, pose)
            return picture_following_pose_lists(obj, pose) if obj.follows_each

            lists = Array(obj.recolors)
            sets = [[nil], *lists.map { |colors| colors.is_a?(Symbol) ? sets_held_by(colors) : [colors] }]
            rows = sets.flatten(1).flat_map { |colors| obj.poses.map { |name| image_number(name, colors) } }
            pictures = drawing_array("pose_rows", "int32_t", rows)
            return Statements::Index.new(pictures, pose) if lists.empty?

            row = row_drawn_with(obj, lists, sets)
            Statements::Index.new(pictures, call("rg_add", call("rg_mul", row, Statements::Int.new(obj.poses.length)), pose))
          end

          # The same for a sprite whose poses are drawn from several lists, some of which it follows
          # (Object#follows_each, Reference#object_color_list). A pose drawn from a list it follows
          # has a picture for every set that list can hold, the declared one first; any other pose
          # has its one picture. They are kept one pose after another, so the picture drawn is
          # where the pose's pictures start plus the set its own list holds now, which is nothing
          # for a pose that follows no list.
          def picture_following_pose_lists(obj, pose)
            chosen = obj.poses.map { |name| lists_chosen_by_frame(obj, name) }
            followed = obj.poses.zip(chosen).map { |name, banks| obj.list_followed_by_pose(picture_named(name).colors_name) unless banks }
            pictures = obj.poses.zip(followed, chosen).map do |name, list, banks|
              next [image_number(name), *banks.compact.flat_map { |each| pictures_held_by(name, each) }] if banks

              list ? pictures_held_by(name, list) : [image_number(name)]
            end
            starts = pictures.each_with_object([0]) { |held, so_far| so_far << (so_far.last + held.length) }.first(pictures.length)
            lists = (followed + chosen.compact.flatten).compact.uniq
            writable = chosen.any? { |banks| banks&.any? }
            pose_lists = drawing_array("pose_lists", "int32_t", followed.map { |list| lists.index(list) || -1 }, writable: writable)
            pose_starts = drawing_array("pose_starts", "int32_t", starts, writable: writable)
            record_pose_lists_chosen_by_frames(obj, chosen, starts, lists, pose_lists, pose_starts) if writable
            list_of_pose = Statements::Index.new(pose_lists, pose)
            at = lists.each_with_index.reduce(Statements::Index.new(pose_starts, pose)) do |so_far, (list, number)|
              held = call("rg_place_of_choice", held_colors(list), Statements::Int.new(sets_held_by(list).length - 1))
              call("rg_add", so_far, call("rg_mul", call("rg_eq", list_of_pose, Statements::Int.new(number)), held))
            end
            Statements::Index.new(drawing_array("pose_pictures", "int32_t", pictures.flatten), at)
          end

          # The pictures of the pose +name+ in every set of colours the list +list+ can hold, the
          # declared one first.
          def pictures_held_by(name, list) = sets_held_by(list).map { |colors| image_number(name, colors) }

          # A pose whose list its frame picks as the game starts (IR::StartFile::Pose#bank_lists): for
          # each bank, the list of that bank where +obj+ follows it, or nil; nil for any other pose.
          # Such a pose has its own picture, in its frame's bank's colours, and then the pictures of
          # each followed bank's list; which of them it starts at, and which list it follows, are
          # written as the game starts (StartFileFills#record_pose_lists_chosen_by_frames).
          def lists_chosen_by_frame(obj, name)
            where = picture_from_start_file(name)&.from_file
            return nil unless where.is_a?(IR::StartFile::Pose) && where.bank_lists

            where.bank_lists.map { |list| list if obj.follows_each.include?(list) }
          end

          # Which row of its pictures a sprite is on: the first row of the list it is drawn with
          # now, and for a list that holds other colors, as many rows further as the set it holds.
          def row_drawn_with(obj, lists, sets)
            choice = call("rg_place_of_choice", value(obj.recolor), Statements::Int.new(lists.length))
            return choice if lists.none?(Symbol)

            first_rows = sets.each_with_object([0]) { |held, starts| starts << (starts.last + held.length) }
            row = Statements::Index.new(drawing_array("first_rows", "int32_t", first_rows.first(sets.length)), choice)
            lists.each_with_index.select { |colors, _| colors.is_a?(Symbol) }.reduce(row) do |so_far, (name, at)|
              held = call("rg_place_of_choice", held_colors(name), Statements::Int.new(sets_held_by(name).length - 1))
              call("rg_add", so_far, call("rg_mul", call("rg_eq", choice, Statements::Int.new(at + 1)), held))
            end
          end

          # Reference#colors_held_by: every set of colors a named list can hold, the ones it was
          # declared with first, which is also what a number naming none of the others means.
          def sets_held_by(name)
            list = @color_lists.fetch(name) { raise LoweringError, "a sprite is drawn with the list of colors #{name.inspect}, which is not declared" }
            [list.colors, *list.recolors]
          end

          # Which of its other sets each such list holds now (Reference @held_colors): a number
          # of the game's own for each, starting at the one that means the colors it was
          # declared with.
          def held_colors(name) = @names.of(:colors, name)

          def held_colors_globals
            @color_lists.each_key.map { |name| Statements::Global.new(name: held_colors(name), value: Build::NO_RECOLOR) }
          end

          # Reference#exec_color_list_holds. Nothing is painted here: everything drawn with the
          # list reads what it holds as it is next drawn. A backdrop that follows the list
          # (ColorList#backdrop_place) is given its colour in the set held now, from a table of the
          # one colour in each set, the declared set first as rg_place_of_choice counts them.
          def lower_color_list_holds(node)
            held = Statements::Assign.new(held_colors(node.name), value(node.which))
            followers = followed_tile_copies(node.name)
            place = @color_lists.fetch(node.name).backdrop_place
            return [held, *followers] unless place

            sets = sets_held_by(node.name)
            shown = sets.map { |set| set.fetch(place) }
            # A set read from the start file has a marker there, which the runtime reads as the
            # colour filled from the file (StartFileFills).
            marked = shown.any? { |color| IR::StartFile.marker?(color) }
            colors = drawing_array("backdrop_colors", "int32_t", shown.map { |color| IR::StartFile.marker?(color) ? color : color & 0x7FFF })
            choice = call("rg_place_of_choice", held_colors(node.name), Statements::Int.new(sets.length - 1))
            color = Statements::Index.new(colors, choice)
            color = call("rg_start_file_marked_color", start_file_colors_name, color) if marked
            [held, eval_call("rg_screen_show_backdrop", color), *followers]
          end

          # Reference#pixels_overlap?: each side's picture now, and where it is.
          def value_of_pixels_overlap(node)
            call("rg_pixels_overlap", picture_collided(node.a_poses, node.a_pose), value(node.a_x), value(node.a_y),
                 picture_collided(node.b_poses, node.b_pose), value(node.b_x), value(node.b_y))
          end

          # Which picture a sprite collides as: the one of +poses+ its pose names, in its own
          # colors whatever it is drawn with, since a swap of colors moves no pixel. The pose is
          # not checked first here; rg_pose_image reads it the way the interpreter does.
          def picture_collided(poses, pose)
            pictures = drawing_array("poses", "int32_t", poses.map { |name| image_number(name) })
            call("rg_pose_image", pictures, Statements::Int.new(poses.length), value(pose))
          end

          # Reference#exec_fade: over the whole screen, or placed in the stack under a layer, which
          # rg_screen.c knows by how far forward it is (IR::Stacking.at_or_above).
          def lower_fade(node)
            return [lower_channel_fade(node)] if node.channel_direction

            fade = [Statements::Int.new(node.toward == :white ? 1 : 0), fade_steps(node), walks_colors(node)]
            return [eval_call("rg_screen_fade_in_area", *fade_area(node), *fade.first(2))] if node.reaches
            return [eval_call("rg_screen_fade", *fade)] unless node.under

            [eval_call("rg_screen_fade_under", Statements::Int.new(stack_place(node.under)), *fade)]
          end

          # Reference#fade_by_channel: toward black or white, how many of a channel's steps, and 1
          # for `back_by:`, which the runtime holds to their range.
          def lower_channel_fade(node)
            eval_call("rg_screen_fade_channels", Statements::Int.new(node.toward == :white ? 1 : 0), value(node.amount),
                      Statements::Int.new(node.channel_direction == :back_by ? 1 : 0))
          end

          # Which side of its rectangle a fade reaches, then the rectangle's four edges, as
          # rg_screen_fade_in_area takes them.
          def fade_area(node)
            side = node.reaches == :inside ? "RG_FADE_INSIDE" : "RG_FADE_OUTSIDE"
            [Statements::Name.new(side), *node.area.map { |edge| Statements::Int.new(edge) }]
          end

          # Reference#exec_pixelate. Where the blocks stop is not this statement's to set: a
          # program has one place for them, settled before it runs (#names_left_out_of_blocks).
          def lower_pixelate(node) = [eval_call("rg_screen_pixelate", value(node.size))]

          # Reference#exec_tint: counted in 256ths however it reaches the screen. Which way
          # it is mixed follows the screen up, which rg_screen.c knows.
          def lower_tint(node)
            steps = call("rg_fade_steps", value(node.amount), Statements::Int.new(node.fraction_bits || -1), Statements::Int.new(1))
            [eval_call("rg_screen_tint", color(node.color), steps)]
          end

          # 1 where this fade or tint walks the colors in 256ths rather than having the
          # display blend in sixteenths, which the whole program decides (see IR::Fading).
          def walks_colors(node) = Statements::Int.new(@fading.palette_walk?(node) ? 1 : 0)

          def fade_steps(node)
            call("rg_fade_steps", value(node.amount), Statements::Int.new(node.fraction_bits || -1), walks_colors(node))
          end

          # --- a scene taking the screen over (Reference#take_over) ---

          def scene_arrival(scene)
            arrival = @handover.arrival(scene)
            screen = if arrival.screen
                       lower_screen(arrival.screen)
                     else
                       screen_change("rg_screen_cross_to", Modes::SCREEN_OF_MODE.fetch(arrival.mode),
                                     arrival.mode == Modes::BUFFERED, arrival.backdrop)
                     end
            [eval_call("rg_scene_enter", Statements::Int.new(@scenes.fetch(scene))),
             *arrival.scenery.map { |bg| eval_call("rg_background_forget_cells", Statements::Int.new(entry_of(bg))) },
             *screen,
             eval_call("rg_scene_take_down", Statements::Int.new(arrival.scenery.empty? ? 0 : 1)),
             *arrival.map_choices.map { |var| assign(var, Statements::Int.new(0)) },
             *(arrival.painted_tiles + arrival.painted_pictures).map { |run| tile_copy(run) },
             *arrival.scenery.flat_map { |bg| put_up(bg) }]
          end

          # The number rg_screen.c knows this one declaration by. A name gives the entry that
          # keeps what the game does to it (RG_BG_KEPT_BY), which is another declaration's when
          # two scenes declare a background by one name, so a declaration is found by itself.
          def entry_of(bg)
            @stacking.scenery.index { |entry| entry.equal?(bg) } or
              raise LoweringError, "background #{bg.name.inspect} is not among the backgrounds the picture draws"
          end

          # --- small pieces ---

          def color(name) = Statements::Int.new(Graphics::Color.resolve(name))

          # 1 or 0, which is how a yes or a no is handed to the C.
          def yes_or_no(answer) = Statements::Int.new(answer ? 1 : 0)

          # A constant array for one drawing statement, kept to be written before the routines.
          # +writable+ is for one the routine that reads the start file writes into.
          def drawing_array(what, type, values, writable: false)
            name = @names.own("#{what}_#{@drawing_arrays.length + 1}")
            @drawing_arrays << Statements::ConstArray.new(name: name, type: type, values: values, writable: writable)
            name
          end
        end
      end
    end
  end
end
