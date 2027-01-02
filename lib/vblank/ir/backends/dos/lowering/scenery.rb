# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        class Lowering
          # A SCREEN MADE OF TILES, laid out for the runtime to draw (Runtime::Scenery, which says how the picture
          # is built). Mixed into Lowering.
          #
          # Each background is given a number, in the order the stack lists them (IR::Stacking.picture), its
          # tiles and its map are put in the art segment with its record, and the view is built from the records
          # in the order the interpreter paints them: by their level in the stack, and in that order inside one.
          #
          # WHAT IS MADE SO FAR is backgrounds every screen shows, put up and scrolled, over a backdrop, in the
          # stack's order with the sprites at their levels; their cells changed one at a time, held to the frame's
          # end, or a whole other map at once; tiles the game paints from a list; a background drawn from another
          # list of colours; a status bar, a background held above a row or to a box (Runtime::Scenery's clip);
          # text; backgrounds bent row by row (worked out at each wait, #emit_bend_routine) and turned and resized
          # (Runtime::Scenery#emit_turned_window); a scene's own scenery, which goes up as the scene takes over and
          # comes down as the next one does (#emit_scene_arrival); and a game that moves between a painted screen and
          # one drawn from tiles (#emit_screen). A background or a stack that needs more is refused by name (PART),
          # until the slice that makes it.
          module Scenery
            STATEMENT_KINDS = %i[background scroll_background set_tile show_held_tiles show_map copy_tiles copy_owed_tiles
                                 background_colors place_bar box_background scroll_rows affine_background].freeze

            # The kinds that move a background or change its cells, which the interpreter answers by building the view
            # again every pass (Reference#collect_definitions, @repaints), as it does for a scroll.
            REBUILT_EACH_PASS = %i[scroll_background place_bar box_background scroll_rows affine_background set_tile show_map tile_run background_colors].freeze

            # The part of the build a game with such a screen waits for, for a test run to count skips by.
            PART = "a screen of tiles with other colours, or a sprite turning in blocks; sprites painted from a list"

            # Whether +program+ shows a screen made of tiles.
            def self.tiled?(program) = program.walk.any? { |node| node.kind == :screen && tiles_mode?(node.mode) }

            # Whether +program+ has scenery: a screen made of tiles, or a background stamped onto a painted one,
            # which the interpreter draws into the picture as it draws any (Reference#exec_background).
            def self.used_in?(program) = tiled?(program) || program.walk.any? { |node| node.kind == :background }

            def self.tiles_mode?(mode) = SceneHandover::DISPLAYS.key?(mode) && SceneHandover.tiles?(mode)

            # Every background +program+ declares, numbered by where it is in this list.
            def self.backgrounds_in(program) = Stacking.picture(program).scenery

            def self.reserve(memory, program)
              return unless used_in?(program)

              backgrounds = backgrounds_in(program)
              Runtime::Scenery.reserve(memory, backgrounds.size, held: holds_cells?(program), runs: paints_tiles?(program),
                                                                 blocks: blocks_in?(program), covers: !covering(program).empty?)
              Runtime::SpriteBlocks.reserve(memory) if sprites_in_blocks?(program)
              bends_in(program).each_key { |name| memory.reserve(bend_rows_place(name), memory.screen.height * 4) }
            end

            # The numbers of +program+'s backgrounds that can cover the screen, so that the backdrop
            # need not be filled under them (Runtime::ViewCover): on a screen of tiles with no
            # status bar and no background shown alone, which leave rows to the backdrop. Such a one
            # has a map that comes round and is drawn whole across the screen (not turned, held
            # above a row nor bent), with a tile in every cell of its grid.
            def self.covering(program)
              return [] unless tiled?(program)

              backgrounds = backgrounds_in(program)
              return [] if backgrounds.any? { |bg| bg.bar? || bg.alone }

              bent = bends_in(program)
              backgrounds.each_index.select do |number|
                bg = backgrounds[number]
                next false if bg.streams? || bg.affine || bg.above_row || bent.key?(bg.name)

                [bg.map, *bg.maps].any? { |map| every_cell_filled?(map) }
              end
            end

            def self.every_cell_filled?(map)
              cols, rows = TileMap.grid(map)
              (0...rows).all? do |r|
                row = map.fetch(r, [])
                (0...cols).all? { |c| row[c] }
              end
            end
            private_class_method :every_cell_filled?

            # The game's bends (`scroll_rows`), by the name of the background each bends: the last it is given, in
            # the order the backgrounds were first bent, and only for a background on a screen (Reference
            # #collect_definitions, #work_out_bends): one declared only in a routine no run calls bends nothing
            # (Stacking.scenery_reached).
            def self.bends_in(program)
              named = Stacking.scenery_reached(program).to_set(&:name)
              program.walk.select { |node| node.kind == :scroll_rows && named.include?(node.name) }
                     .group_by(&:name).transform_values(&:last)
            end

            # Where a bent background's rows are kept in the data segment: how far along each row of the screen sits,
            # a double word a row, as the last wait worked them out.
            def self.bend_rows_place(name) = [:bend_rows, name]

            # Whether +program+ shows a screen of tiles that can be in blocks (Runtime::Scenery#emit_blocked_window).
            def self.blocks_in?(program) = tiled?(program) && program.walk.any? { |node| node.kind == :pixelate }

            # Whether a sprite of +program+ can be shown in blocks on a screen of tiles (Reference#sprite_in_blocks?):
            # one that can be in blocks, whose `pixelate` leaves the sprites in them. Which ones are, the build says
            # sprite by sprite (Lowering::Sprites#make_sprite_block_table).
            def self.sprites_in_blocks?(program)
              blocks_in?(program) && program.walk.any? { |node| node.kind == :object } &&
                !Blocks.keeps_sprites?(program, LoweringError)
            end

            # The steps that work on the game's picture with whatever was painted into it.
            PICTURE_WITH_SPRITES = %i[camera pixelate save_region].freeze

            # Whether +program+ paints tiles of a background from a list.
            def self.paints_tiles?(program) = program.walk.any? { |node| node.kind == :tile_run && node.picture.nil? }

            def self.holds_cells?(program) = program.walk.any? { |node| node.kind == :set_tile && node.held }

            # Whether +program+'s sprites are drawn into the view at their levels (Runtime::Sprites::LEVELS) rather than
            # over it: a screen of tiles whose layers put a background in front of a sprite, or its sprites at
            # different levels, which a picture drawn over the view in the table's order would not keep.
            def self.stacks_sprites?(program)
              return false unless tiled?(program)

              picture = Stacking.picture(program)
              levels = picture.objects.flat_map { |object| Stacking.levels_of(picture.depths, object) }.uniq
              return false if levels.empty?

              levels.size > 1 || Stacking.scenery_over_objects?(picture.depths, scenery: picture.scenery, objects: picture.objects) ||
                covers_sprites?(program)
            end

            # ### The sprites that are part of the view
            #
            # A sprite with a background in front of it has to be painted into the view as it is
            # built, under that background, and moving it lays the view again. A sprite in front of
            # every background is drawn over the picture shown instead, as a game with no layers
            # draws all of its sprites, so it moves with nothing behind it laid again.
            #
            # Gives the level in the stack from which +program+'s sprites are in front of every
            # background (IR::Stacking), or nil where every sprite drawn at its level goes into the
            # view: where something is painted over the sprites, where a step moves, breaks into
            # blocks or keeps the game's picture and the sprites with it (PICTURE_WITH_SPRITES), and
            # in a game that also shows a painted screen.
            def self.front_sprite_level(program)
              return unless stacks_sprites?(program)
              return if covers_sprites?(program) || Modes.resolve(program).crosses_display_systems?
              return if program.walk.any? { |node| PICTURE_WITH_SPRITES.include?(node.kind) }

              picture = Stacking.picture(program)
              picture.scenery.reject(&:bar?).map { |bg| picture.depths.of_scenery(bg) }.max
            end

            # Whether something of +program+'s scenery is painted over its sprites as the view is built: a status bar
            # that can be told to cover them, or a background shown alone above its row without them.
            def self.covers_sprites?(program)
              program.walk.any? do |node|
                (node.kind == :place_bar && node.covers) || (node.kind == :background && node.hides_sprites)
              end
            end

            # What Runtime::Scenery.emit is handed: the levels the view is built from, and how many backgrounds there
            # are; nil for a game with no screen of tiles.
            def scenery_plan
              return unless scenery_used?

              { levels: scenery_levels, backgrounds: scenery_backgrounds.size, bars: scenery_bars, alone: scenery_alone,
                live_bends: live_bends.empty? ? nil : "game bends live", turned: scenery_turned,
                cells: scenery_kinds.include?(:set_tile), held: Scenery.holds_cells?(@program),
                maps: scenery_kinds.include?(:show_map) || scenery_backgrounds.any? { |bg| put_back_on_arrival?(bg) },
                scene_at: (place_of(@scene) if @scene), crosses: crosses_screens?, up_only: tiled_screen?,
                runs: Scenery.paints_tiles?(@program), tiles_at: tiles_at, cells_at: (tiles_at if @memory.far_art),
                covers: Scenery.covering(@program).map { |number| @art_places.fetch([:background, number]) } }
            end

            private

            def tiled_screen? = @tiled_screen.nil? ? (@tiled_screen = Scenery.tiled?(@program)) : @tiled_screen
            def scenery_used? = @scenery_used.nil? ? (@scenery_used = Scenery.used_in?(@program)) : @scenery_used

            def scenery_backgrounds = (@scenery_backgrounds ||= Scenery.backgrounds_in(@program))

            def stacked_picture = (@stacked_picture ||= Stacking.picture(@program))

            # Whether the picture is built again whenever the sprites are placed, as the interpreter builds it in
            # a game that scrolls (Reference @repaints).
            def scenery_rebuilt_each_pass? = scenery_kinds.intersect?(REBUILT_EACH_PASS)

            def scenery_kinds = (@scenery_kinds ||= @program.walk.to_set(&:kind))

            def refuse_unmade_scenery!
              if @program.walk.any? { |node| node.kind == :tile_run && node.picture }
                raise NotMadeYet.new("This game paints a sprite's picture from a list. The #{CONSOLE.title} build does not " \
                                     "make that yet. To fix this, leave it out for now.", part: PART)
              end
              return unless scenery_used?

              what = unmade_in_scenery or return
              raise NotMadeYet.new("This game shows a screen of tiles with #{what}. The #{CONSOLE.title} build does not " \
                                   "make that yet. To fix this, leave it out for now.", part: PART)
            end

            # What about the game's screen of tiles the build does not make yet, in words, or nil.
            def unmade_in_scenery
              return "a backdrop that follows a list of colours" if @plan.handover.backdrop_follows_list?
              return "a layer that shows through" if @program.walk.any? { |node| node.kind == :layers && !node.see_through.empty? }

              scenery_backgrounds.each do |bg|
                what = unmade_in_background(bg) and return what
              end
              return "a sprite that turns or changes size, in blocks (`pixelate`)" if turned_sprites_in_blocks?

              nil
            end

            # THE THINGS LEFT AS DRAWN WHILE THE GAME PIXELATES (Reference#place_blocks): everything in the layer its
            # `pixelate` statements are placed under and in front of it, by name; nothing for one that pixelates the
            # whole picture. One place for the whole game, settled before it runs.
            def kept_from_blocks
              @kept_from_blocks ||= begin
                places = Blocks.places(@program)
                raise LoweringError, Blocks.several_places_message(places) if places.size > 1

                places.first ? Stacking.at_or_above(stacked_picture, places.first).to_set(&:name) : Set.new
              end
            end

            # What a background's record says of blocks (Runtime::Scenery::RECORD's +blocks+): whether the interpreter
            # shows it in them (Reference#in_blocks?, #paint_status_bar), and whether it can turn.
            def blocks_of(bg)
              return 0 unless Scenery.blocks_in?(@program)
              return 0 if kept_from_blocks.include?(bg.name)
              return 0 if bg.bar? && !Blocks.bar_in_blocks!(@program, LoweringError)

              bg.affine ? Runtime::Scenery::TURNS_IN_BLOCKS : Runtime::Scenery::IN_BLOCKS
            end

            # How tall a status bar's grid is in pixels, which a block starting above it reads from
            # (Reference#paint_status_bar_rows); nought for the rest.
            def bar_grid_height(bg) = bg.bar? ? TileMap.grid(bg.map)[1].to_i * bg.tile_h : 0

            # Whether a sprite that turns or changes size can be shown in blocks (Reference::SpriteBlocks#paint_turned),
            # which the build does not make yet.
            def turned_sprites_in_blocks?
              return false unless Scenery.sprites_in_blocks?(@program)

              sprite_objects.each_value.any? { |sprite| Sprites.turns?(sprite) && !kept_from_blocks.include?(sprite.name) }
            end

            # The view's levels from the back (Runtime::Scenery#emit_view): at each, the places of the records of the
            # backgrounds there, in the order the stack draws them, and whether a sprite drawn into the view can be
            # there, which one in front of every background is not (.front_sprite_level).
            def scenery_levels
              depths = stacked_picture.depths
              order = scenery_backgrounds.each_index.reject { |number| scenery_backgrounds[number].bar? }
                                         .sort_by { |number| [depths.of_scenery(scenery_backgrounds[number]), number] }
              by_level = order.group_by { |number| depths.of_scenery(scenery_backgrounds[number]) }
              sprite_levels = sprites_stacked? ? stacked_picture.objects.flat_map { |object| Stacking.levels_of(depths, object) } : []
              front = front_sprite_level || depths.count
              (0...depths.count).map do |level|
                records = by_level.fetch(level, []).map { |number| @art_places.fetch([:background, number]) }
                [records, level < front && sprite_levels.include?(level)]
              end
            end

            def sprites_stacked? = @sprites_stacked.nil? ? (@sprites_stacked = Scenery.stacks_sprites?(@program)) : @sprites_stacked

            def front_sprite_level
              return @front_sprite_level if defined?(@front_sprite_level)

              @front_sprite_level = Scenery.front_sprite_level(@program)
            end

            # Whether +bg+ can turn: declared on a screen that turns, or named by a turn.
            def turns?(bg) = bg.affine || turned_names.include?(bg.name)

            def turned_names = (@turned_names ||= @program.walk.select { |node| node.kind == :affine_background }.to_set(&:name))

            # Whether a tile of +bg+ is a power of two across and down, which a turned background's drawing masks by.
            def square_tiles?(bg) = [bg.tile_w, bg.tile_h].all? { |side| side.positive? && (side & (side - 1)).zero? }

            # Each background that can turn, as its drawing is written (Runtime::Scenery::Turned).
            def scenery_turned
              scenery_backgrounds.each_index.select { |number| turns?(scenery_backgrounds[number]) }.map do |number|
                bg = scenery_backgrounds[number]
                record = @scenery_records.fetch(number)
                field = ->(name) { record.fetch(Runtime::Scenery::RECORD.index(name)) }
                Runtime::Scenery::Turned.new(record: @art_places.fetch([:background, number]), tile_w: bg.tile_w, tile_h: bg.tile_h,
                                             cols: field.call(:cols), rows: field.call(:rows), cells: cells_place(field.call(:cells)),
                                             mixed: field.call(:mixed), mask_delta: field.call(:mask_delta), tiles_at: tiles_at)
              end
            end

            # Where a turning background's cells are, from the word its record holds.
            def cells_place(word) = @memory.far_art ? tiles_at + (word * Runtime::Scenery::TILE_UNIT) : word

            # Reference#exec_affine_background: the angle and the size worked out, kept with the point it turns about,
            # and the map moved from the screen's corner where the game named a point of the map; the background then
            # turns from now on, and the view is built again.
            def emit_affine_background(node) = for_background(node) { |number| emit_affine_background_of(node, number) }

            def emit_affine_background_of(node, number)
              state = Runtime::Scenery.state_at(@memory, number)
              part = ->(at) { X86.mem(nil, state + at, size: 32) }
              emit_values_into(%i[eax ecx], [value_node(node.angle), value_node(node.scale)])
              @asm.mov(part.call(Runtime::Scenery::ANGLE), :eax)
              @asm.mov(part.call(Runtime::Scenery::SIZE), :ecx)
              @asm.mov(part.call(Runtime::Scenery::PIVOT_X), node.around_x)
              @asm.mov(part.call(Runtime::Scenery::PIVOT_Y), node.around_y)
              @asm.mov(part.call(Runtime::Scenery::TURNED), 1)
              unless node.map_shift == [0, 0]
                @asm.mov(part.call(Runtime::Scenery::SCROLL_X), node.map_shift[0] & 0xFFFF_FFFF)
                @asm.mov(part.call(Runtime::Scenery::SCROLL_Y), node.map_shift[1] & 0xFFFF_FFFF)
              end
              @asm.call("rt_scenery_rebuild")
            end

            # The records of the status bars, which the view is built over first (Runtime::Scenery#emit_view_bar).
            def scenery_bars
              scenery_backgrounds.each_index.select { |number| scenery_backgrounds[number].bar? }
                                 .map { |number| @art_places.fetch([:background, number]) }
            end

            # Each background shown alone above its row: its record, its row, and whether it keeps the sprites out too.
            def scenery_alone
              scenery_backgrounds.each_index.select { |number| scenery_backgrounds[number].alone }.map do |number|
                bg = scenery_backgrounds[number]
                [@art_places.fetch([:background, number]), bg.above_row, bg.hides_sprites ? true : false]
              end
            end

            def unmade_in_background(bg)
              return "a background that turns with a map too big for a grid" if turns?(bg) && !TileMap.fits?(bg.map)
              return "a background that turns with tiles not a power of two across or down" if turns?(bg) && !square_tiles?(bg)
              return "a background drawn from several lists of colours the game changes" if bg.follows_several?
              return "a background drawn in other colours with tiles the game paints" if recolored?(bg) && bg.tiles.any? { |name| painted_tiles.key?(name) }
              return "a background whose tiles come in sets" if bg.several_sets?

              nil
            end

            # Every colour a background's tiles draw, and every backdrop a screen shows, for the palette.
            def scenery_colors
              return [] unless scenery_used?

              tiles = background_tile_colors(scenery_backgrounds)
              (tiles + scenery_backdrop_colors).uniq
            end

            # Every colour the tiles of +backgrounds+ draw, in their own lists and in each list they follow.
            def background_tile_colors(backgrounds)
              tiles = backgrounds.flat_map do |bg|
                [nil, *bg.recolors.to_a.each_index].flat_map do |set|
                  swaps = set && bg.list_swaps(set)
                  bg.tiles.uniq.reject { |name| painted_tiles.key?(name) }.flat_map { |name| tile_colors(name, swaps).compact }
                end
              end
              tiles.map { |color| Graphics::Color.resolve(color) }.uniq
            end

            # Every backdrop a screen shows, and the colours of the runs of tiles the game paints, which no
            # one background owns.
            def scenery_backdrop_colors
              return [] unless scenery_used?

              backdrops = @program.walk.select { |node| node.kind == :screen }.filter_map { |node| @plan.handover.backdrop_of(node) }
              runs = painted_tiles.values.map(&:first).uniq.flat_map { |run| run.colors.drop(1).map { |color| color || 0 } }
              (backdrops + runs).map { |color| Graphics::Color.resolve(color) }.uniq
            end

            # Each background's tiles, map and record in the art segment.
            def make_scenery_art
              return unless scenery_used?

              @scenery_tile_places = []
              @tile_art = "".b # a flat build's tile pixels, laid after everything else (see #tile_sink)
              @art_places[:no_picture] = @art.bytesize # a picture of nothing, which a sprite that is off shows
              @art << [0, 0].pack("v2")
              records = make_background_records
              @scenery_records = records
              records.each_with_index do |fields, number|
                @art_places[[:background, number]] = @art.bytesize
                @art << fields.pack("v*").ljust(Runtime::Scenery::RECORD_BYTES, "\0")
              end
              @picks_at = {}
              make_run_art
              @program.walk.select { |node| node.kind == :set_tile && node.picked? }.each do |node|
                scenery_backgrounds.each_index.select { |number| scenery_backgrounds[number].name == node.name }.each do |number|
                  @picks_at[[node, number]] = @art.bytesize
                  @art << node.picks.map { |tile| picked_place(tile, @scenery_tile_places.fetch(number)) }.pack("v*")
                end
              end
            end

            # One background's record (Runtime::Scenery::RECORD), its tiles and cells put in the art segment first, and
            # the row lengths of each map, and each map's cells as declared where the game shows another.
            def scenery_record(bg, number)
              places, mixed, mask_delta, block = put_tiles(bg)
              @scenery_tile_places[number] = places
              (@scenery_mask_deltas ||= [])[number] = mask_delta
              (@scenery_color_blocks ||= [])[number] = block
              map = bg.map
              maps = bg.maps.empty? ? [map] : bg.maps
              wraps = !bg.streams? && !bg.bar? # a status bar's map starts at its top-left corner and never comes round
              grid_cols, grid_rows = TileMap.grid(map) if TileMap.fits?(map)
              cols = wraps ? grid_cols : maps.map { |each| each.map(&:length).max || 0 }.max
              rows = wraps ? grid_rows : maps.map(&:length).max
              cells = put_cells(map, cols, rows, places)
              copies = maps.map do |each|
                lengths = @art.bytesize
                @art << Array.new(rows) { |r| each.fetch(r, []).length }.pack("v*")
                [shows_other_maps?(bg) ? put_map_rows(each, places) : cells, lengths]
              end
              table = @art.bytesize
              @art << copies.flatten.pack("v*")
              wrap_w, wrap_h = wraps ? [grid_cols * bg.tile_w, grid_rows * bg.tile_h] : [0, 0]
              across, down = stamp_repeats(bg, map)
              step_x, step_y = grid_cols ? [grid_cols * bg.tile_w, grid_rows * bg.tile_h] : [0, 0]
              [cells, cols, rows, bg.tile_w, bg.tile_h, wrap_w, wrap_h, wraps ? 1 : 0, across, down, step_x, step_y,
               maps.map(&:length).max * bg.tile_h, Runtime::Scenery.state_at(@memory, number), mixed, mask_delta,
               copies.first.last, table, copies.size, 0,
               bg.above_row || 0, Scenery.bends_in(@program).key?(bg.name) ? @memory[Scenery.bend_rows_place(bg.name)] : 0,
               bg.scene ? @plan.scenes.fetch(bg.scene) + 1 : 0, blocks_of(bg), bar_grid_height(bg)]
            end

            # +map+'s cells, +cols+ across and +rows+ down, into the art segment: a word a cell, where its tile's pixels
            # are in +places+, and NO_TILE where the map has none. Answers where they start.
            def put_cells(map, cols, rows, places)
              put_cell_bytes(Array.new(rows) do |r|
                Array.new(cols) { |c| (tile = map.fetch(r, [])[c]) ? places.fetch(tile) : Runtime::Scenery::NO_TILE }
              end.flatten.pack("v*"))
            end

            # +map+'s own cells into the art segment as declared, each row as long as the map's row and no longer, for
            # rt_scenery_show_map to lay out. Answers where they start.
            #
            # Cells the same as some put before are not put again: rt_scenery_show_map only
            # reads them, and keeps each map's row lengths apart. They are matched by their
            # bytes, since the same map over another background's tiles holds other places.
            def put_map_rows(map, places)
              none = Runtime::Scenery::NO_TILE
              cells = map.flatten.map { |tile| tile ? places.fetch(tile) : none }.pack("v*")
              (@map_rows_at ||= {})[cells] ||= put_cell_bytes(cells)
            end

            # A map's cells put in the art, and the word that names where: its place in the art
            # segment, or, with the cells past its first 64K (Memory#far_art), among the tile
            # pixels, from a unit of its own and counted in them as a tile's place is.
            def put_cell_bytes(bytes)
              return @art.bytesize.tap { @art << bytes } unless @memory.far_art

              unit = Runtime::Scenery::TILE_UNIT
              @tile_art << ("\0".b * (-@tile_art.bytesize % unit))
              (@tile_art.bytesize / unit).tap { @tile_art << bytes << ("\0".b * (-bytes.bytesize % unit)) }
            end

            # Whether the game hands +bg+ another of its maps (Reference#exec_show_map), so each is kept as declared.
            def shows_other_maps?(bg)
              (bg.maps.size > 1 && @program.walk.any? { |node| node.kind == :show_map && node.name == bg.name }) || put_back_on_arrival?(bg)
            end

            # Whether +bg+, a scene's own, goes up as declared each time its scene takes over and the game can change its
            # cells or its map while it is up: its declared cells are kept to be laid out again (#emit_scene_arrival).
            def put_back_on_arrival?(bg)
              put_up_again = @plan.handover.on_arrival?(bg) || (bg.scene.nil? && crosses_screens?)
              put_up_again && @program.walk.any? { |node| %i[set_tile show_map].include?(node.kind) && node.name == bg.name }
            end

            # A background's tiles into the art segment as Runtime::Scenery keeps them: the solid ones, then those with
            # see-through pixels, then those ones' masks. Answers where each tile's pixels went (NO_TILE for a tile with
            # nothing but see-through pixels), where the ones with see-through pixels start, and how far each one's
            # mask is from its pixels.
            #
            # A tile a run paints (#painted_tiles) is see-through all over until the game first paints it, and is kept
            # with the ones that have see-through pixels, since any of its pixels can be.
            #
            # A background drawn from other lists of colours has the whole of that kept again for each list, laid out
            # the same, one after the other (Runtime::Scenery::RECORD's +colors_offset+); answers too how long one is.
            def put_tiles(bg)
              blank = Runtime::TRANSPARENT.chr * (bg.tile_w * bg.tile_h)
              painted = bg.tiles.map { |name| painted_tiles.key?(name) }
              pixels = bg.tiles.each_with_index.map { |name, i| painted[i] ? blank : tile_bytes(bg, name) }
              start = tile_sink.bytesize
              places, mixed_start, mask_delta = put_tile_pixels(pixels, painted)
              block = (tile_sink.bytesize - start) / tile_unit
              bg.recolors.to_a.each_index do |set|
                swaps = bg.list_swaps(set)
                put_tile_pixels(bg.tiles.map { |name| tile_bytes(bg, name, swaps) }, painted)
              end
              [places, mixed_start, mask_delta, block]
            end

            # Tiles' +pixels+ into the art segment: the solid ones, then those with see-through pixels, then those
            # ones' masks; a tile with nothing but see-through pixels is not kept, unless it is +painted+.
            def put_tile_pixels(pixels, painted)
              see_through = pixels.map { |tile| tile.bytes.count(Runtime::TRANSPARENT) }
              shown = pixels.each_index.reject { |i| see_through[i] == pixels[i].bytesize && !painted[i] }
              solid, mixed = shown.partition { |i| see_through[i].zero? }
              places = Array.new(pixels.size, Runtime::Scenery::NO_TILE)
              sink = tile_sink
              solid.each do |i|
                places[i] = sink.bytesize / tile_unit
                sink << padded_to_unit(pixels[i])
              end
              mixed_start = sink.bytesize
              mixed.each do |i|
                places[i] = sink.bytesize / tile_unit
                sink << padded_to_unit(pixels[i].tr("\xFF".b, "\0"))
              end
              mask_delta = (sink.bytesize - mixed_start) / tile_unit
              refuse_mask_too_far!(mask_delta)
              mixed.each { |i| sink << padded_to_unit(pixels[i].bytes.map { |byte| byte == Runtime::TRANSPARENT ? 0xFF : 0 }.pack("C*")) }
              [places, mixed_start / tile_unit, mask_delta]
            end

            # Where the tiles' pixels are put as they are made. A 16-bit build keeps them in the art
            # as they come, a cell holding where its tile is in bytes. A flat build keeps them in a
            # string of their own that is laid after the rest of the art, since they may be more
            # than the 64K a place of 16 bits reaches. A cell then holds where its tile is in units
            # of #tile_unit bytes from the start of that string, which every tile starts on (a tile
            # is padded to a whole number of them), and the code adds where the string starts
            # (Runtime::Scenery's +tiles_at+).
            def tile_sink = flat? ? @tile_art : @art

            def tile_unit = flat? ? Runtime::Scenery::TILE_UNIT : 1

            # +bytes+ made a whole number of units with noughts, so the next tile (or mask) starts on one. A tile 3 by 3 is nine
            # bytes, and a 16-bit build, which counts places in bytes, needs none.
            def padded_to_unit(bytes) = bytes.ljust((bytes.bytesize + tile_unit - 1) / tile_unit * tile_unit, "\0")

            # A mask is read from the place of its tile's pixels and a distance on, and a record keeps that distance in
            # 16 bits: bytes in a 16-bit build, units in a flat one.
            def refuse_mask_too_far!(distance)
              return if distance <= 0xFFFF
              bytes = distance * tile_unit

              raise NotMadeYet.new("This game's tiles with see-through pixels take #{bytes} bytes. The DOS build keeps the distance from " \
                                   "a tile to its mask in 16 bits. To fix this, use fewer tiles with see-through pixels.",
                                   part: "tiles with see-through pixels past 64K")
            end

            # Each tile of a background a run paints from a list, by name: the run, and which of its tiles it is.
            def painted_tiles
              @painted_tiles ||= @program.walk.select { |node| node.kind == :tile_run && node.picture.nil? }
                                         .flat_map { |run| run.tiles.each_with_index.map { |name, k| [name, [run, k]] } }.to_h
            end

            # Each run's header and tiles (Runtime::Scenery::RUN_COUNT and the rest) in the art segment, with its
            # colours and where each byte of a tile goes, by run.
            def make_run_art
              runs = painted_tiles.values.map(&:first).uniq
              runs.each do |run|
                side = run.tile_side
                per_row = side / 8
                tile_bytes = run.squares_per_tile * Reference::RUN_TILE_BYTES
                colors = @art.bytesize
                @art << Array.new(16) { |place| place.zero? ? 0 : palette_entry(run.colors[place] || 0) }.pack("C*")
                places = @art.bytesize
                @art << Array.new(tile_bytes) do |byte|
                  square, at = byte.divmod(Reference::RUN_TILE_BYTES)
                  top = (square / per_row * 8) + (at / 4)
                  (top * side) + (square % per_row * 8) + (at % 4 * 2)
                end.pack("v*")
                entries = scenery_backgrounds.each_with_index.flat_map do |bg, number|
                  bg.tiles.each_with_index.filter_map do |name, i|
                    k = run.tiles.index(name) if painted_tiles[name]&.first.equal?(run)
                    k && [[k * tile_bytes, 0x7FFF].min, @scenery_tile_places[number].fetch(i), @scenery_mask_deltas[number]]
                  end
                end
                @art_places[[:run, run.name]] = @art.bytesize
                @art << [entries.size, colors, places, tile_bytes, *entries.flatten].pack("v*")
              end
            end

            # Reference#exec_background_colors: the copy of the tiles in the list of colours
            # numbered +which+ shown from now on, or the colours they were drawn in where it names
            # none of the background's lists. The number is kept by the background's name, so every
            # scene's declaration of it takes the number: one put up later shows it, as a status bar
            # does whose field is up in another scene.
            def emit_background_colors(node)
              numbers = (0...scenery_backgrounds.size).select { |at| scenery_backgrounds[at].name == node.name }
              return if numbers.empty?

              emit_value(node.which) # worked out once, however many declarations take it
              numbers.each do |number|
                @asm.push(:eax)
                emit_background_colors_of(number)
                @asm.pop(:eax)
              end
              @asm.call("rt_scenery_rebuild")
            end

            # Background number +number+ in the colours of its own that the number in EAX picks.
            def emit_background_colors_of(number)
              sets = scenery_backgrounds[number].recolors.to_a.size
              drawn = fresh_label("colors_as_drawn")
              chosen = fresh_label("colors_chosen")
              @asm.cmp(:eax, sets)
              @asm.jae(drawn) # with no sign: a number below nought names none either
              @asm.inc(:eax)
              @asm.mov(:ecx, @scenery_color_blocks.fetch(number))
              @asm.imul(:eax, :ecx)
              @asm.jmp(chosen)
              @asm.label(drawn)
              @asm.xor(:eax, :eax)
              @asm.label(chosen)
              @asm.push(:ds)
              @asm.mov_segment(:bx, :art)
              @asm.mov(:ds, :bx)
              @asm.mov(X86.mem(nil, @art_places.fetch([:background, number]) + Runtime::Scenery.field(:colors_offset), size: 16), :ax)
              @asm.pop(:ds)
            end

            # Reference#exec_copy_tiles
            def emit_copy_tiles(node)
              emit_paint_run(node.name)
              @asm.call("rt_scenery_rebuild") if scenery_used?
            end

            # Reference#exec_copy_owed_tiles: every run whose bit is set in its mask painted, in order.
            def emit_copy_owed_tiles(node)
              per = Nodes::CopyOwedTiles::RUNS_PER_MASK
              node.runs.each_with_index do |name, i|
                skip = fresh_label("run_not_owed")
                @asm.test(number_at(node.masks.fetch(i / per)), 1 << (i % per))
                @asm.je(skip)
                emit_paint_run(name)
                @asm.label(skip)
              end
              @asm.call("rt_scenery_rebuild") if scenery_used?
            end

            # The run +name+ painted, where it paints any background's tiles.
            def emit_paint_run(name)
              header = scenery_used? && @art_places[[:run, name]] or return

              run = painted_tiles.values.map(&:first).find { |each| each.name == name } # the declaration its art was made from
              @asm.mov(:bx, list_place(run.list))
              @asm.mov(:si, header)
              @asm.call("rt_scenery_paint_run")
            end

            # Reference#grid_repeats: how many times the grid is seen across the screen and down it.
            def stamp_repeats(bg, map)
              return [1, 1] if bg.streams? || !TileMap.fits?(map) || bg.tile_w != 8 || bg.tile_h != 8

              cols, rows = TileMap.grid(map)
              [(@memory.screen.width.to_f / (cols * 8)).ceil, (@memory.screen.height.to_f / (rows * 8)).ceil]
            end

            # A tile's pixels as palette entries, TRANSPARENT where it is see-through (Reference#tile_colors).
            def tile_bytes(bg, name, swaps = nil)
              image = picture_image(name)
              unless [image.width, image.height] == [bg.tile_w, bg.tile_h]
                raise LoweringError, "the tile #{name.inspect} of the background #{bg.name.inspect} is not #{bg.tile_w} by #{bg.tile_h}"
              end

              tile_colors(name, swaps).map { |color| color.nil? ? Runtime::TRANSPARENT : palette_entry(color) }.pack("C*")
            end

            # Each pixel's colour of the tile +name+, nil where it is see-through, drawn from the lists +swaps+ gives
            # for the one each of its pixels was drawn from (Reference#tile_colors); in the colours it was drawn in
            # where +swaps+ is nil. A swap goes by a pixel's place, so what is see-through stays so.
            def tile_colors(name, swaps = nil)
              image = picture_image(name)
              swapped = swaps && swaps[image.list_drawn_from]
              recolor = swapped && Assets::Recolor.of(image, swapped)
              Array.new(image.width * image.height) do |at|
                next if image.tile_see_through_at?(at)

                recolor.nil? ? image.color_at(at) : recolor.color_for(at, image.color_at(at))
              end
            end

            def recolored?(bg) = !bg.recolors.to_a.empty?

            def background_number(node)
              scenery_backgrounds.index { |bg| bg.equal?(node) } or raise LoweringError, "the background #{node.name.inspect} is not in the stack"
            end

            # The number of the background +node+ (a scroll, a changed cell, a map handed over...) means, yielded to the
            # block: the one by its name, or, where several scenes each declare one by that name, the one of the scene
            # whose routine is being written, or the one every screen shows (SceneHandover#background_named). Where
            # which it is cannot be told as the game is built, the block is written once for each scene that has one,
            # each run while that scene is up.
            def for_background(node)
              declared = @plan.handover.background_named(node, scene: @lowering_scene, error: LoweringError)
              return yield(background_number(declared)) if declared

              @plan.scenes.each do |scene, number|
                own = @plan.handover.arrival(scene).scenery.find { |bg| bg.name == node.name } or next
                other = fresh_label("next_scene")
                jump_unless(Build.binop(:==, Build.var_ref(@scene), Build.int(number)), other)
                yield background_number(own)
                @asm.label(other)
              end
            end

            # Reference#exec_background: what is owed painted first, then the background put up.
            def emit_background(node)
              # A scene's own scenery goes up as the scene takes over (#emit_scene_arrival), not where its statement is,
              # which runs every pass the scene does; on a painted screen it is drawing like any other, stamped each
              # time (Reference#exec_background).
              return if @plan.handover.on_arrival?(node)

              number = background_number(node)
              @asm.call("rt_scenery_paint_owed")
              return emit_scene_stamp(number) if node.scene

              emit_put_up(node, number)
              emit_bar_beside(node)
            end

            # A STATUS BAR SHOWN BEFORE ITS OWN LINE RUNS (IR::SceneHandover#bar_shown_early) goes
            # up beside every background put up until it has gone up once, as the interpreter's
            # picture shows it from the first. The bar's own line notes that it is up; any other
            # background puts it up unless the note is set. Called after +node+ is put up, by a line
            # or as a scene takes over (nil there). Nothing in a game with no such bar. (The other
            # cartridges write this in Backends::SceneryWrites#emit_bar_beside.)
            def emit_bar_beside(node)
              bar = @plan.handover.bar_shown_early or return
              note = X86.mem(nil, bar_shown_early_note, size: 32)
              return @asm.mov(note, 1) if node.equal?(bar)
              return if node&.bar?

              up = fresh_label("bar_up")
              @asm.cmp(note, 0)
              @asm.jne(up)
              emit_put_up(bar, background_number(bar))
              @asm.mov(note, 1)
              @asm.label(up)
            end

            # Where the note #emit_bar_beside keeps is: a word of the data segment, nought as the program starts.
            def bar_shown_early_note = (@bar_shown_early_note ||= @memory.reserve(:"__bar_shown_early", 4, what: "the note that the status bar is up"))

            # A scene's own background on a painted screen, stamped onto the picture where its statement is
            # (Reference#stamp_background).
            def emit_scene_stamp(number)
              @asm.mov(:si, @art_places.fetch([:background, number]))
              @asm.mov(:bx, Runtime::Scenery.state_at(@memory, number))
              @asm.call("rt_scenery_restamp")
            end

            # Background number +number+ (+node+) put up (Reference#put_up_background), where the
            # game left it. A status bar goes up at the row it was declared at, and where the game
            # has moved it, the writes after put it there.
            def emit_put_up(node, number)
              note = up_note(node)
              @asm.mov(X86.mem(nil, note, size: 32), 1) if note
              state = Runtime::Scenery.state_at(@memory, number)
              @asm.mov(:si, @art_places.fetch([:background, number]))
              @asm.mov(:bx, state)
              if node.bar?
                top = node.bar_top.clamp(0, @memory.screen.height)
                @asm.mov(X86.mem(nil, state + Runtime::Scenery::SCROLL_Y, size: 32), -top & 0xFFFF_FFFF)
              end
              if node.bar? || node.above_row
                emit_built_put_up(node)
              else
                @asm.call("rt_scenery_put_up")
                emit_stamps_in_front(node) if painted_screen_possible?
              end
              emit_writes_on_put_up(node, number)
              emit_sprites_shown_again_on_tiles
            end

            # Where the note that +node+ has been put up is kept: a word of the data segment,
            # nought as the program starts. Only a background a change of screen can find still down
            # has one: nil for a scene's own, for one whose line is in the game block, and in a game
            # with one kind of screen.
            def up_note(node)
              return if node.scene || !crosses_screens?
              return unless @plan.handover.line_can_run_late?(node)

              number = background_number(node)
              (@up_notes ||= {})[number] ||=
                @memory.reserve(:"__background_up_#{number}", 4,
                                what: "the note that background #{node.name.inspect} is up")
            end

            # +bg+ put up again after a screen of another kind, if it has been put up: by its line, or for
            # a status bar beside another background (#emit_bar_beside).
            def emit_put_up_again(bg)
              note = up_note(bg) or return emit_put_up_beside(bg)

              down = fresh_label("background_still_down")
              @asm.cmp(X86.mem(nil, note, size: 32), 0)
              @asm.je(down)
              emit_put_up_beside(bg)
              @asm.label(down)
            end

            # A background put up, and the status bar shown early with it (#emit_bar_beside).
            def emit_put_up_beside(bg)
              emit_put_up(bg, background_number(bg))
              emit_bar_beside(bg)
            end

            # The writes of where the game left background number +number+
            # (IR::SceneHandover#writes_on_put_up). A game with no screen of tiles has nothing built
            # from them.
            def emit_writes_on_put_up(node, number)
              return unless tiled_screen?

              @plan.handover.writes_on_put_up(node).each do |write|
                write.kind == :place_bar ? emit_place_bar_of(write, number) : emit_scroll_background_of(write, number)
              end
            end

            # A status bar or a background held above a row put up, and built into the view rather than stamped, as the
            # interpreter does (Reference#put_up_background). Once a bar is up, every background put up is.
            def emit_built_put_up(node)
              @asm.call("rt_scenery_put_up_built")
              @asm.mov(runtime_at(Runtime::Scenery::BAR_SHOWN), 1) if node.bar?
              @asm.mov(runtime_at(Runtime::Scenery::ALONE_SHOWN), 1) if node.alone
            end

            # Reference#work_out_bends, as a routine the wait calls before the picture is shown (Runtime#emit_frame):
            # each bend's top row, then the rest of each in turn, its row's number in the bend's variable, the bend's
            # own steps, and where the row sits kept in its rows; the variable left at the screen's height. The view is
            # built again, but not at the game's first wait, as the interpreter has nothing up to build then. Nil for a
            # game that bends nothing.
            def emit_bend_routine
              bends = Scenery.bends_in(@program)
              return if bends.empty?

              height = @memory.screen.height
              label = "game bends"
              emit_own_routine(label) do
                # The game can be waiting inside a routine a bend calls (LoweringPlan#routines_reentered_at_frame_boundary).
                with_numbers_kept(bends.values) do
                  bends.each_value { |bend| emit_bend_row(bend, 0) }
                  bends.each_value do |bend|
                    emit_bend_rows(bend, height)
                    @asm.mov(number_at(bend.row), height)
                  end
                end
                @asm.cmp(runtime_at(Runtime::Frame::PASSES), 1)
                @asm.je("game_bends_first_wait")
                @asm.call("rt_scenery_rebuild")
                @asm.label("game_bends_first_wait")
              end
              label
            end

            # Reference#exec_scroll_rows: a standing declaration, its rows worked out at each wait (#emit_bend_routine);
            # reached, it owes the view, so a game that never waits still shows the bend.
            def emit_scroll_rows = @asm.call("rt_scenery_rebuild")

            # The bends worked out as the view is built (#emit_live_bend_routine): none in a game
            # that waits for the screen, whose rows sit flat until its first wait works them out
            # (Reference#bend_offset_at).
            def live_bends
              @program.walk.any? { |node| node.kind == :wait_vblank } ? {} : Scenery.bends_in(@program)
            end

            # Reference#bend_offset_at in a game that never waits, where nothing is worked out
            # ahead: each bend's rows worked out as the view is built, every row of one bend and
            # then the next, the variable left at the last row (Runtime::Scenery#emit_view calls
            # it). Nil for a game with none.
            def emit_live_bend_routine
              bends = live_bends
              return if bends.empty?

              label = "game bends live"
              emit_own_routine(label) do
                bends.each_value do |bend|
                  emit_bend_row(bend, 0)
                  emit_bend_rows(bend, @memory.screen.height)
                  @asm.mov(number_at(bend.row), @memory.screen.height - 1)
                end
              end
              label
            end

            # Row +row+ of +bend+: its number in the bend's variable, the steps, and the answer kept.
            def emit_bend_row(bend, row)
              @asm.mov(number_at(bend.row), row)
              bend.children.each { |child| emit_statement(child) }
              emit_value(bend.offset)
              @asm.mov(X86.mem(nil, @memory[Scenery.bend_rows_place(bend.name)] + (row * 4), size: 32), :eax)
            end

            # Rows 1 to +height+ of +bend+, counted in a place of their own, since the steps can change the variable.
            def emit_bend_rows(bend, height)
              counter = runtime_at(Runtime::Scenery::BEND_ROW)
              again = fresh_label("bend_row")
              @asm.mov(counter, 1)
              @asm.label(again)
              @asm.mov(:eax, counter)
              @asm.mov(number_at(bend.row), :eax)
              bend.children.each { |child| emit_statement(child) }
              emit_value(bend.offset)
              @asm.mov(:ebx, counter)
              @asm.shl(:ebx, 2)
              @asm.mov(X86.mem(:bx, @memory[Scenery.bend_rows_place(bend.name)], size: 32), :eax)
              @asm.inc(counter)
              @asm.cmp(counter, height)
              @asm.jl(again)
            end

            # Reference#exec_place_bar: the status bar's top worked out and kept to the screen, and whether it covers
            # the sprites where the game says, then kept as its scroll (Runtime::Scenery::STATE). Placing a background
            # that is not a status bar changes nothing.
            def emit_place_bar(node) = for_background(node) { |number| emit_place_bar_of(node, number) }

            def emit_place_bar_of(node, number)
              return unless scenery_backgrounds[number].bar?

              state = Runtime::Scenery.state_at(@memory, number)
              emit_value(node.top)
              emit_clamped_eax(0, @memory.screen.height)
              if node.covers
                @asm.push(:eax)
                emit_value(node.covers)
                @asm.test(:eax, :eax)
                @asm.setne(:al)
                @asm.movzx(:eax, :al)
                @asm.mov(X86.mem(nil, state + Runtime::Scenery::COVERS, size: 32), :eax)
                @asm.mov(runtime_at(Runtime::Scenery::BUILT), 0) # the view does not show whether the bar covers
                @asm.pop(:eax)
              end
              @asm.mov(:ecx, :eax)
              @asm.neg(:ecx)
              @asm.xor(:eax, :eax)
              @asm.mov(:bx, state)
              @asm.call("rt_scenery_scroll")
            end

            # EAX held between +low+ and +high+.
            def emit_clamped_eax(low, high)
              above = fresh_label("not_below")
              below = fresh_label("not_above")
              @asm.cmp(:eax, low)
              @asm.jge(above)
              @asm.mov(:eax, low)
              @asm.label(above)
              @asm.cmp(:eax, high)
              @asm.jle(below)
              @asm.mov(:eax, high)
              @asm.label(below)
            end

            # Reference#exec_box_background: whether the background is held to a box worked out first, and where held,
            # the box's x, y, width and height, kept to the screen (Reference#screen_box) and laid in its STATE. The view
            # is built again, since what it shows of the background has changed.
            def emit_box_background(node) = for_background(node) { |number| emit_box_background_of(node, number) }

            def emit_box_background_of(node, number)
              scenery = Runtime::Scenery
              state = scenery.state_at(@memory, number)
              part = ->(at) { X86.mem(nil, state + at, size: 32) }
              done = fresh_label("box_done")
              empty = fresh_label("box_empty")
              emit_value(node.held)
              @asm.mov(part.call(scenery::BOXED), 0)
              @asm.test(:eax, :eax)
              @asm.je(done)
              emit_values_into(%i[eax ecx edx ebx], [node.x, node.y, node.width, node.height].map { |operand| value_node(operand) })
              @asm.mov(part.call(scenery::BOXED), 1)
              { BOX_LEFT: :eax, BOX_TOP: :ecx, BOX_RIGHT: :edx, BOX_BOTTOM: :ebx }.each { |side, register| @asm.mov(part.call(scenery.const_get(side)), register) }
              @asm.cmp(:edx, 0)
              @asm.jle(empty)
              @asm.cmp(:ebx, 0)
              @asm.jle(empty)
              [[scenery::BOX_LEFT, scenery::BOX_RIGHT, @memory.screen.width], [scenery::BOX_TOP, scenery::BOX_BOTTOM, @memory.screen.height]].each do |first, last, most|
                summed = fresh_label("box_end_summed")
                @asm.mov(:eax, part.call(first))
                @asm.mov(:edx, :eax)
                @asm.add(:edx, part.call(last)) # the end just past it; a sum past the biggest number is past the screen
                @asm.jno(summed)
                @asm.mov(:edx, most)
                @asm.label(summed)
                emit_clamped_eax(0, most)
                @asm.mov(part.call(first), :eax)
                @asm.mov(:eax, :edx)
                emit_clamped_eax(0, most)
                @asm.mov(part.call(last), :eax)
                @asm.cmp(:eax, part.call(first))
                @asm.jle(empty)
              end
              @asm.jmp(done)
              # Nothing of it on the screen: the empty box at the corner, which shows nothing.
              @asm.label(empty)
              %i[BOX_LEFT BOX_TOP BOX_RIGHT BOX_BOTTOM].each { |side| @asm.mov(part.call(scenery.const_get(side)), 0) }
              @asm.label(done)
              @asm.call("rt_scenery_rebuild")
            end

            # A SCENE TAKING OVER (Reference#take_over, IR::SceneHandover): the view owed is built
            # first where any scenery comes or goes; the last scene's own scenery down
            # (#emit_stamps_kept); what records which map each of this scene's own shows back at the
            # first, with its box and its cells as declared; the tiles its scenery paints copied in
            # from their lists as they are now; its own scenery put up.
            def emit_scene_arrival(scene)
              return unless scenery_used?

              arrival = @plan.handover.arrival(scene)
              emit_arrival_screen(arrival)
              own = scenery_backgrounds.each_index.select { |number| scenery_backgrounds[number].scene }
              return if own.empty?

              took = runtime_at(Runtime::Scenery::TOOK_DOWN)
              emit_paint_owed_before_arrival(arrival, own)
              @asm.mov(took, 0)
              own.each do |number|
                state = Runtime::Scenery.state_at(@memory, number)
                up = X86.mem(nil, state + Runtime::Scenery::SHOWN, size: 32)
                down = fresh_label("not_up")
                @asm.cmp(up, 0)
                @asm.je(down)
                @asm.mov(up, 0)
                @asm.mov(took, 1)
                @asm.label(down)
              end
              emit_stamps_kept(own)
              emit_level_read(scene)
              arrival.map_choices.each { |var| @asm.mov(number_at(var), 0) }
              arrival.scenery.each { |bg| emit_put_back(bg) }
              arrival.painted_tiles.each { |run| emit_paint_run(run.name) }
              arrival.scenery.each { |bg| emit_put_up(bg, background_number(bg)) }
              emit_bar_beside(nil) if @plan.handover.bar_put_up_on_arrival?(arrival)
            end

            # Whether a background can ever be stamped: not in a game whose every screen is made of
            # tiles, where the view is built again from the backgrounds up.
            def painted_screen_possible? = !tiled_screen? || crosses_screens?

            # Reference#take_over: the scene's own screen first, since changing the kind wipes what went up before it; or,
            # for a scene that names none, the kind it draws on, which crosses only from the other kind
            # (Reference#cross_to_scene_screen), and otherwise its backdrop.
            def emit_arrival_screen(arrival)
              return emit_screen(arrival.screen, arrival.backdrop) if arrival.screen

              screen = Build.screen(Modes::SCREEN_OF_MODE.fetch(arrival.mode), buffered: arrival.mode == Modes::BUFFERED)
              return emit_screen(screen, arrival.backdrop) if crosses_screens?

              emit_backdrop_shown(arrival.backdrop)
            end

            # Reference#take_over: what is owed painted where this scene has scenery of its own, or the last one's is up.
            def emit_paint_owed_before_arrival(arrival, own)
              return @asm.call("rt_scenery_paint_owed") if arrival.scenery.any?

              paint = fresh_label("paint_before_arrival")
              done = fresh_label("arrival_painted")
              own.each do |number|
                @asm.cmp(X86.mem(nil, Runtime::Scenery.state_at(@memory, number) + Runtime::Scenery::SHOWN, size: 32), 0)
                @asm.jne(paint)
              end
              @asm.jmp(done)
              @asm.label(paint)
              @asm.call("rt_scenery_paint_owed")
              @asm.label(done)
            end

            # Reference#take_down_scenery: where any was taken down, the picture the backdrop again,
            # and the view built again on a screen of tiles, or every background still up stamped
            # back onto a painted one.
            def emit_stamps_kept(own)
              done = fresh_label("none_taken_down")
              @asm.cmp(runtime_at(Runtime::Scenery::TOOK_DOWN), 0)
              @asm.je(done)
              @asm.call("rt_scenery_wipe")
              emit_restamps_kept(own) if painted_screen_possible?
              @asm.call("rt_scenery_request") if tiled_screen? # does nothing while a painted screen is up
              @asm.label(done)
            end

            def emit_restamps_kept(own)
              # In the stack's order, as the backgrounds are numbered (Stacking.order_by_stack, Reference#in_stack_order).
              kept = scenery_backgrounds.each_index.reject { |number| own.include?(number) && @plan.handover.on_arrival?(scenery_backgrounds[number]) }
              kept.each do |number|
                state = Runtime::Scenery.state_at(@memory, number)
                not_up = fresh_label("kept_not_up")
                @asm.cmp(X86.mem(nil, state + Runtime::Scenery::SHOWN, size: 32), 0)
                @asm.je(not_up)
                @asm.mov(:si, @art_places.fetch([:background, number]))
                @asm.mov(:bx, state)
                @asm.call("rt_scenery_restamp")
                @asm.label(not_up)
              end
            end

            # +bg+ as declared again: no box, and where the game changes its cells or map, its first map laid out.
            def emit_put_back(bg)
              number = background_number(bg)
              @asm.mov(X86.mem(nil, Runtime::Scenery.state_at(@memory, number) + Runtime::Scenery::BOXED, size: 32), 0) if bg.scene
              return unless put_back_on_arrival?(bg)

              @asm.xor(:eax, :eax)
              @asm.mov(:si, @art_places.fetch([:background, number]))
              @asm.call("rt_scenery_show_map")
            end

            # On a painted screen a layer can put a background behind one already up, and a stamp
            # covers wherever it has solid pixels, so each background up in front of +node+ is
            # stamped again over it, back to front, which settles the stack
            # (Reference#put_up_background). A game whose backgrounds go up in the order they are
            # drawn stamps nothing more.
            def emit_stamps_in_front(node)
              stack = stacked_picture.stack
              depth = stack.index(node.layer) or return
              in_front = scenery_backgrounds.each_index.select do |number|
                other = stack.index(scenery_backgrounds[number].layer)
                other && other > depth
              end
              in_front.sort_by { |number| [stack.index(scenery_backgrounds[number].layer), number] }.each do |number|
                state = Runtime::Scenery.state_at(@memory, number)
                down = fresh_label("background_not_up")
                @asm.cmp(X86.mem(nil, state + Runtime::Scenery::SHOWN, size: 32), 0)
                @asm.je(down)
                @asm.mov(:si, @art_places.fetch([:background, number]))
                @asm.mov(:bx, state)
                @asm.call(scenery_backgrounds[number].above_row ? "rt_scenery_request" : "rt_scenery_restamp")
                @asm.label(down)
              end
            end

            # In a list of the tiles a set_tile picks from, a number that names none of the background's tiles.
            PICKS_NOTHING = Runtime::Scenery::NO_TILE - 1

            # Where the pixels of a tile a set_tile can pick are, in the list of them it picks from (#make_scenery_art).
            def picked_place(tile, places) = tile.nil? || tile >= places.size ? PICKS_NOTHING : places.fetch(tile)

            # Reference#exec_set_tile: the tile worked out first, and nothing more where it names none of the
            # background's tiles; then its column and row, and the change made or held.
            def emit_set_tile(node) = for_background_change(node) { |number| emit_set_tile_of(node, number) }

            def emit_set_tile_of(node, number)
              places = @scenery_tile_places.fetch(number)
              done = fresh_label("no_tile_set")
              if node.picked?
                emit_picked_tile(node, number, done)
              else
                return unless node.tile.nil? || node.tile < places.size

                @asm.mov(:dx, node.tile.nil? ? Runtime::Scenery::NO_TILE : places.fetch(node.tile))
              end
              @asm.push(:dx)
              emit_values_into(%i[eax ecx], [value_node(node.col), value_node(node.row)])
              @asm.pop(:dx)
              @asm.mov(:si, @art_places.fetch([:background, number]))
              @asm.call(node.held ? "rt_scenery_hold_cell" : "rt_scenery_set_cell")
              @asm.label(done)
            end

            # The place of the pixels of the tile +node+ picks by a number the game works out, into DX, from a list of
            # them in the art segment; to +done+ where the number names none (Reference#tile_picked).
            def emit_picked_tile(node, number, done)
              table = @picks_at.fetch([node, number])
              emit_value(node.picked_by)
              @asm.sub(:eax, node.picks_from) unless node.picks_from.zero?
              @asm.cmp(:eax, node.picks.size)
              @asm.jae(done) # with no sign: a number below the first is past them too
              @asm.mov(:bx, :ax)
              @asm.add(:bx, :bx)
              @asm.push(:ds)
              @asm.mov_segment(:ax, :art)
              @asm.mov(:ds, :ax)
              @asm.mov(:dx, X86.mem(:bx, table, size: 16))
              @asm.pop(:ds)
              @asm.cmp(:dx, PICKS_NOTHING)
              @asm.je(done)
            end

            def emit_show_held_tiles(_node) = @asm.call("rt_scenery_show_held")

            # Reference#exec_show_map
            def emit_show_map(node) = for_background_change(node) { |number| emit_show_map_of(node, number) }

            def emit_show_map_of(node, number)
              emit_value(node.which)
              @asm.mov(:si, @art_places.fetch([:background, number]))
              @asm.call("rt_scenery_show_map")
            end

            # Reference#exec_scroll_background
            def emit_scroll_background(node) = for_background(node) { |number| emit_scroll_background_of(node, number) }

            # A status bar never scrolls, and keeps its top row where another background keeps its
            # scroll (Runtime::Scenery::STATE). One with maps of different sizes still has a scroll
            # written, as a background with a big map does, so nothing is kept of it: the view is
            # owed, as for any scroll.
            def emit_scroll_background_of(node, number)
              return @asm.call("rt_scenery_request") if scenery_backgrounds[number].bar?

              emit_values_into(%i[eax ecx], [value_node(node.x), value_node(node.y)])
              @asm.mov(:bx, Runtime::Scenery.state_at(@memory, number))
              @asm.call("rt_scenery_scroll")
            end

            # Whether the game shows more than one kind of screen (Reference @changes_screen_kind).
            def crosses_screens? = @crosses_screens.nil? ? (@crosses_screens = Modes.resolve(@program).crosses_display_systems?) : @crosses_screens

            # Reference#exec_screen: in a game that shows both kinds, a screen of the other kind than the one up wipes
            # the display (#emit_screen_crossing); otherwise the backdrop it means shown, where it means one.
            def emit_screen(node, backdrop = @plan.handover.backdrop_of(node))
              return emit_backdrop_shown(backdrop) unless crosses_screens?

              kind = Runtime::Scenery::KINDS.fetch(SceneHandover::DISPLAYS.fetch(node.mode))
              up = runtime_at(Runtime::Scenery::SCREEN_KIND)
              same = fresh_label("same_kind_of_screen")
              done = fresh_label("screen_done")
              @asm.cmp(up, Runtime::Scenery::NO_SCREEN)
              @asm.je(same)
              @asm.cmp(up, kind)
              @asm.je(same)
              emit_screen_crossing(kind, backdrop)
              @asm.jmp(done)
              @asm.label(same)
              @asm.mov(up, kind)
              emit_backdrop_shown(backdrop)
              @asm.label(done)
              emit_screen_blocks(kind)
            end

            # The size of a block outlasts the screen it was set on (Reference#exec_screen): a painted screen up goes into
            # blocks of it whole, and a screen of tiles is built in them a thing at a time, so the picture is not.
            def emit_screen_blocks(kind)
              return unless Scenery.blocks_in?(@program)

              shown = runtime_at(Runtime::View::BLOCK)
              return @asm.mov(shown, 1) unless kind == Runtime::Scenery::PAINTED

              @asm.mov(:eax, runtime_at(Runtime::Scenery::BLOCK))
              @asm.mov(shown, :eax)
            end

            # Reference#show_backdrop: +color+ the backdrop, nil leaving it as it is.
            def emit_backdrop_shown(color)
              return if color.nil?

              @asm.mov(:al, palette_entry(color))
              @asm.call("rt_scenery_backdrop")
            end

            # A SCREEN OF THE OTHER KIND (Reference#exec_screen crossing, #reset_scenery_state, #put_up_always_up): the
            # display wiped to the backdrop, nothing up any more, the kind noted, and on a screen of tiles or one that turns what
            # every screen shows put up again as declared, which nothing else would put up after power-on.
            def emit_screen_crossing(kind, backdrop)
              if backdrop
                @asm.mov(:al, palette_entry(backdrop))
                @asm.mov(X86.mem(nil, @memory[Runtime::Scenery::BACKDROP], size: 8), :al)
              end
              @asm.call("rt_scenery_wipe")
              scenery_backgrounds.each_index do |number|
                @asm.mov(X86.mem(nil, Runtime::Scenery.state_at(@memory, number) + Runtime::Scenery::SHOWN, size: 32), 0)
              end
              %w[BAR_SHOWN ALONE_SHOWN UP].each { |word| @asm.mov(runtime_at(Runtime::Scenery.const_get(word)), 0) }
              @asm.mov(runtime_at(Runtime::Scenery::SCREEN_KIND), kind)
              return if kind == Runtime::Scenery::PAINTED

              always = @plan.handover.always_up
              always.scenery.each { |bg| emit_put_back(bg) }
              always.map_choices.each { |var| @asm.mov(number_at(var), 0) }
              always.painted_tiles.each { |run| emit_paint_run(run.name) }
              always.scenery.each { |bg| emit_put_up_again(bg) }
            end

            # The drawing steps that leave the game's picture as it is: sprites are drawn over a
            # copy of it as a frame is sent, a sprite's declaration (`object`, which a line of text
            # on a screen of tiles is too) writes nothing where it stands, hiding the sprites and
            # showing a group of pictures only note it, a fade and a tint change the card's colours,
            # a camera where later drawing goes, a list of colours what sprites are drawn in, a
            # screen of tiles shows its backdrop by building the view, blocks are made as the view
            # is built, and a light darkens the picture shown.
            LEAVES_PICTURE = %i[present_objects object hide_sprites show_picture_group save_region fade tint camera pixelate
                                color_list_holds screen shade_outside show_light_now].freeze

            # Anything else drawn into the picture: it is no longer the view as last built, so the next build that is
            # owed is made, as the interpreter makes it, over what was drawn (Runtime::Scenery::BUILT).
            def emit_picture_drawn_over(node)
              return unless scenery_used? && node.category == :draw
              return if STATEMENT_KINDS.include?(node.kind) || LEAVES_PICTURE.include?(node.kind)

              @asm.mov(runtime_at(Runtime::Scenery::BUILT), 0)
            end

            # Reference#exec: an owed view built before any step that does not leave it owed.
            def emit_owed_scenery_paint(node)
              return unless scenery_used?
              return if Reference.defers_repaint?(node)

              done = fresh_label("view_not_owed")
              @asm.cmp(runtime_at(Runtime::Scenery::OWED), 0)
              @asm.je(done)
              @asm.call("rt_scenery_paint_owed")
              @asm.label(done)
            end
          end
        end
      end
    end
  end
end
