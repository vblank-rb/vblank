# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        class Lowering
          # SPRITES, PLACED FOR THE RUNTIME TO DRAW (Runtime::Sprites, which says how they reach the screen).
          # Mixed into Lowering.
          #
          # The game's step that places its sprites (`present_objects`, which the game loop runs each pass
          # where the console wants it) becomes, for each sprite in the order they are drawn: is it shown, which
          # of its pictures does its pose pick, and where is it, then a call that puts it in the runtime's
          # table. A sprite switched off, or one whose pose picks no picture, is not placed, which is what
          # "not drawn" means (Reference#objects_on_screen).
          #
          # WHAT IS MADE SO FAR is a sprite shown over a painted picture (`over_picture: true`), or over a screen
          # of tiles in front of all its scenery (Runtime::Scenery), in its own colours or another list's,
          # upright or turned and resized (Runtime::Turning). The plain sprite of a painted screen is no sprite
          # of this kind at all: the game paints it into the picture itself, keeping and putting back the patch
          # under it (Lowering#emit_save_region).
          #
          # SPRITES A LIST PUTS IN ORDER (`draw_in_order`) are placed by number: each one's placing
          # steps are a routine, reached through a table of one jump a sprite, and the list is
          # walked calling the routine for each place it holds (#emit_ordered_run). The sprites are
          # otherwise the same, and the table of sprites placed is in the order the list holds,
          # which is the order they are drawn in.
          #
          # A SPRITE DRAWN WITH ANOTHER LIST OF COLOURS (`draw_with`, `recolor`). The card has one palette
          # for the whole screen and a sprite's pixels are entries of it, so there is no list of a sprite's
          # own to swap. Each of the sprite's pictures is kept once more for every set of colours it can be
          # drawn in, made as the game is built by the rule every build shares (Assets::Recolor), and
          # placing the sprite picks which: its own, one of the lists it is told to draw with, or, for a
          # list the game changes (`recolor`), whichever set that list holds now (SET_HELD). Drawing one
          # costs what drawing any picture costs.
          module Sprites
            include Backends::DrawOrderWalk

            STATEMENT_KINDS = %i[present_objects color_list_holds hide_sprites load_sprite_tiles show_picture_group].freeze

            # Whether the next placing of the sprites places none (`hide_sprites`, Reference @sprites_hidden).
            HIDDEN = "sprites hidden"

            # What a refusal of a sprite on a painted screen that is not over the picture is counted
            # by. The builder makes no such sprite (it paints it into the picture), so no page lists
            # it.
            PART = "a sprite on a painted screen that is not over the picture"

            # Where a list of colours the game changes keeps which set it holds: nought for the colours it
            # was declared with, and one more than the set's number for each other.
            SET_HELD = "color list set held"

            def self.set_held_place(name) = [SET_HELD, name]

            # The lists of colours +program+ changes as it runs, by name.
            def self.color_lists_in(program) = program.walk.select { |node| node.kind == :color_list }.to_h { |node| [node.name, node] }

            # What each sprite placed showed before it was made to show nothing on a painted screen
            # (#emit_sprite_off_while_painted): two words for its picture (Runtime::Sprites::ART)
            # and one for whether it turns.
            OFF_SHOWN = "sprites off while painted"
            OFF_SHOWN_BYTES = 6

            # A place for each such list's number. +sprite_places+ is how many the sprite table has.
            def self.reserve(memory, program, sprite_places:)
              if sprite_places.positive? && Modes.resolve(program).crosses_display_systems?
                memory.reserve(OFF_SHOWN, sprite_places * OFF_SHOWN_BYTES)
              end
              color_lists_in(program).each_key { |name| memory.reserve(set_held_place(name), 4) }
              memory.reserve(HIDDEN, 4) if program.walk.any? { |node| node.kind == :hide_sprites }
            end

            # How many places the sprite table needs: one for each sprite +program+ has, and for a
            # run whose list is walked as it is (Backends::DrawOrderWalk), as many more as that list
            # can hold past the run's own, since each entry places a sprite. None for a game that
            # needs none of the runtime's sprites.
            def self.count_in(program)
              program.walk.select { |node| node.kind == :object }.map(&:name).uniq.size + entries_past_runs(program)
            end

            # How many places the sprite table needs for a game where #count_in's do not fit the
            # data segment (DOS#build): as many as the sprites of the pass that shows the most
            # (IR::ShownTogether, as the consoles that hand out sprite rows on every pass count
            # them). Nil where that is not known: a run whose list is walked as it is places a
            # sprite for each entry, and one sprite can be in the list more than once.
            def self.most_shown_together(program)
              dropped = lists_dropped_from_front(program)
              runs = program.walk.select { |node| node.kind == :present_objects }.flat_map { |node| node.orders.to_a }
              return unless runs.all? { |run| DrawOrderWalk.read_by_slots?(run, dropped) }

              SpriteRows.plan_shown_together(program) { 1 }.count
            end

            def self.entries_past_runs(program)
              dropped = lists_dropped_from_front(program)
              capacities = program.walk.select { |node| node.kind == :list_new }.to_h { |node| [node.name, node.capacity] }
              program.walk.select { |node| node.kind == :present_objects }.map do |present|
                present.orders.to_a.sum do |run|
                  next 0 if DrawOrderWalk.read_by_slots?(run, dropped)

                  [capacities.fetch(run.order) - run.objects.length, 0].max
                end
              end.max.to_i
            end

            def self.lists_dropped_from_front(program)
              program.walk.filter_map { |node| node.name if node.kind == :list_drop && node.from == :front }.uniq
            end

            def sprite_count = sprite_objects.size

            def sprite_objects = (@sprite_objects ||= @program.walk.select { |node| node.kind == :object }.to_h { |node| [node.name, node] })

            private

            def sprite_names = (@sprite_names ||= SpriteNames.new(@program))

            def refuse_unmade_sprites!
              sprite_objects.each_value do |sprite|
                what = unmade_in_sprite(sprite) or next
                raise NotMadeYet.new("This game has a sprite #{what}. The #{CONSOLE.title} build does not make that yet. " \
                                     "To fix this, show the sprite over a painted picture (`over_picture: true`), " \
                                     "upright and in its own colours, for now.", part: PART)
              end
            end

            # What about +sprite+ the build does not make yet, in words, or nil.
            def unmade_in_sprite(sprite)
              return "that is not over a painted picture" unless sprite.over_picture || tiled_screen?

              nil
            end

            def color_lists = (@color_lists ||= Sprites.color_lists_in(@program))

            # THE SETS OF COLOURS +sprite+ CAN BE DRAWN IN, in the order its table keeps them: nil for its
            # own, then for each list it can be told to draw with, that list's colours, or for a list the
            # game changes its declared colours and then each set it can hold.
            def color_sets(sprite) = [nil] + sprite.recolors.to_a.flat_map { |list| color_sets_of_list(list) }

            def color_sets_of_list(list)
              return [list] unless list.is_a?(Symbol)

              declared = color_lists.fetch(list) { raise LoweringError, "a sprite is drawn with the list #{list.inspect}, which is never declared" }
              [declared.colors, *declared.recolors]
            end

            # The 15-bit colour each pixel of the picture +name+ is drawn in with +set+ (Assets::Recolor), or
            # nil where it draws nothing.
            def recolored_pixels(name, set)
              image = picture_image(name)
              recolor = set && Assets::Recolor.of(image, set)
              (0...(image.width * image.height)).map do |at|
                next unless image.drawn_at?(at)

                color = image.color_at(at)
                Graphics::Color.resolve(recolor ? recolor.color_for(at, color) : color) & 0x7FFF
              end
            end

            # Every colour a sprite's pictures show in a set other than their own, for the palette.
            def recolored_sprite_colors
              sprite_objects.each_value.flat_map { |sprite| recolored_colors_of(sprite) }.uniq
            end

            def recolored_colors_of(sprite)
              color_sets(sprite).compact.flat_map do |set|
                sprite.poses.flat_map { |name| recolored_pixels(name, set).compact }
              end.uniq
            end

            # Where the picture +name+ drawn in +set+ is in the art segment, made the first time it is asked for.
            def recolored_place(name, set)
              return @art_places.fetch(name) if set.nil?

              key = [:recolored, name, set]
              unless @art_places.key?(key)
                image = picture_image(name)
                pixels = recolored_pixels(name, set).map { |color| color ? palette_entry(color) : Runtime::TRANSPARENT }
                keep_in_picture_art(key) { put_picture(image.width, image.height, pixels) }
              end
              @art_places.fetch(key)
            end

            def constant_number?(node, number) = Sprites.constant_number?(node, number)

            def self.constant_number?(node, number) = node.is_a?(Node) && node.kind == :int && node.value == number

            # Whether +sprite+ turns or changes size as the game runs (Reference#object_transformed?), and whether
            # its size changes at all (#object_scales?): one that only turns reaches less of its patch.
            def self.turns?(sprite) = !(constant_number?(sprite.angle, 0) && constant_number?(sprite.scale, Build::SCALE_ONE))
            def self.scales?(sprite) = !constant_number?(sprite.scale, Build::SCALE_ONE)

            # Whether any sprite of +program+ does, so that the runtime carries the routine that draws one.
            def self.turned_in?(program) = program.walk.any? { |node| node.kind == :object && turns?(node) }

            # For each sprite, a table in the art segment of its pictures, for each set of colours
            # it can be drawn in (#color_sets) in the order its pose counts them: a row of the
            # picture's place (#put_picture_place) and its number as SpriteNames gives it, each as
            # wide as a place, so that a row is a power of two bytes. The number is the picture's
            # whatever colours it is in.
            def make_sprite_tables
              sprite_objects.each_value do |sprite|
                rows = color_sets(sprite).flat_map do |set|
                  sprite.poses.map { |name| [recolored_place(name, set), sprite_names.picture_number(name)] }
                end
                keep_in_picture_art(sprite_key(sprite)) do
                  rows.each do |place, number|
                    put_picture_place(place)
                    @picture_art << [number].pack(flat? ? "V" : "v")
                  end
                end
              end
            end

            # The bytes of one row of a sprite's table.
            def sprite_row_bytes = flat? ? 8 : 4

            # THE BOXES EACH SPRITE IS PUT INTO BLOCKS BY (Runtime::SpriteBlocks), for a game whose
            # sprites can be in them: a place (#put_picture_place) for each sprite and picture, that
            # of its boxes, or nought for a sprite left as drawn, and at each place how many boxes
            # and each box's left, top, width and height, the front one first. The boxes are the cut
            # every backend asks SpriteCut for (Reference#object_boxes), a picture's being those of
            # the first of the sprite's poses that shows it.
            def make_sprite_block_table
              return unless Runtime::SpriteBlocks.used?(@memory)

              pictures = sprite_names.picture_count
              places = Array.new(sprite_names.name_count * pictures, 0)
              sprite_objects.each_value do |sprite|
                next if sprite.declared.nil? || kept_from_blocks.include?(sprite.name)

                boxes = sprite_boxes(sprite)
                sprite.poses.uniq.each do |pose|
                  places[(sprite_names.name_number(sprite.declared) * pictures) + sprite_names.picture_number(pose)] = @picture_art.bytesize
                  cut = boxes.fetch(sprite.poses.index(pose))
                  @picture_art << [cut.size, *cut.flatten].pack("v*")
                end
              end
              # Where the table is, which a flat build's picture art moves on by as it is laid
              # (#lay_picture_art).
              @block_table_start = [@memory[Runtime::SpriteBlocks::TABLE], @picture_art.bytesize]
              @starts << @block_table_start << [@memory[Runtime::SpriteBlocks::PICTURES], pictures]
              places.each { |place| put_picture_place(place.zero? ? nil : place) }
            end

            # Reference#object_boxes: the boxes each of +sprite+'s poses is drawn as, one picture for one painted from
            # sprite tiles.
            def sprite_boxes(sprite)
              images = sprite.poses.uniq.to_h { |pose| [pose, picture_image(pose)] }
              width, height = SpriteCut.canvas_of(images, sprite.poses)
              whole = sprite.poses.any? { |pose| tile_poses.key?(pose) }
              SpriteCut.new(images).cut(sprite.poses, width: width, height: height, whole: whole).boxes
            end

            # The bytes of one set's rows in a sprite's table.
            def color_set_bytes(sprite) = sprite.poses.size * sprite_row_bytes

            # Reference#exec_color_list_holds: the set a list holds from now on, kept as SET_HELD keeps it. A
            # number that names no set is the colours the list was declared with.
            def emit_color_list_holds(node)
              sets = color_lists.fetch(node.name).recolors.size
              inside = fresh_label("color_set_named")
              emit_value(node.which)
              @asm.cmp(:eax, sets) # as numbers with no sign, so one below nought names none either
              @asm.jb(inside)
              @asm.mov(:eax, -1)
              @asm.label(inside)
              @asm.inc(:eax)
              @asm.mov(runtime_at(Sprites.set_held_place(node.name)), :eax)
            end

            # Reference#object_color_list, for a sprite that can be drawn in more than its own colours: how
            # far into its table, in bytes, the rows of the set it is drawn in now begin, into EAX. A number that
            # picks none of its lists is its own colours. Changes EDX.
            def emit_color_set_offset(sprite)
              chosen = fresh_label("color_set_chosen")
              emit_value(sprite.recolor)
              first = 1 # the set after the sprite's own
              sprite.recolors.each_with_index do |list, which|
                other = fresh_label("color_set_other")
                @asm.cmp(:eax, which)
                @asm.jne(other)
                if list.is_a?(Symbol)
                  @asm.mov(:eax, runtime_at(Sprites.set_held_place(list)))
                  @asm.add(:eax, first)
                else
                  @asm.mov(:eax, first)
                end
                @asm.jmp(chosen)
                @asm.label(other)
                first += color_sets_of_list(list).size
              end
              @asm.xor(:eax, :eax)
              @asm.label(chosen)
              @asm.mov(:edx, color_set_bytes(sprite))
              @asm.imul(:eax, :edx)
            end

            def sprite_key(sprite) = [:sprite, sprite.name]

            # Every picture a sprite can show, so each is in the art and its colours in the palette.
            def sprite_pictures = sprite_objects.each_value.flat_map(&:poses)

            # Reference#exec_present_objects, for sprites over a painted picture: the table emptied, and each
            # sprite on the screen put in it. (`hide_sprites`, which makes a placing place none, is refused on
            # a painted screen before any build, so nothing here answers it.)
            def emit_present_objects(node)
              # In a game that scrolls the interpreter builds the view again as the sprites are placed (Reference
              # @repaints); Runtime::Scenery leaves a build that would make the picture it shows.
              if front_sprite_level
                # Asked once the sprites are placed (below): only the ones behind a background are
                # in the view.
              elsif sprites_stacked?
                @asm.call("rt_scenery_rebuild") # the view holds the sprites as they were placed
              elsif scenery_used? && scenery_rebuilt_each_pass?
                @asm.call("rt_scenery_request")
              end
              return if sprite_objects.empty? # a pass ends by placing the sprites in a game with none too

              @asm.mov(runtime_at(Runtime::Sprites::PLACED), 0)
              sprites = IR::Stacking.items_in_draw_order(node).map do |item|
                item.is_a?(Build::DrawOrder) ? item : sprite_objects.fetch(item)
              end
              placed = fresh_label("sprites_placed")
              if @memory.places.key?(HIDDEN)
                shown = fresh_label("sprites_shown")
                @asm.cmp(runtime_at(HIDDEN), 0)
                @asm.je(shown)
                @asm.mov(runtime_at(HIDDEN), 0) # this one placing, and the next places them all again
                @asm.jmp(placed)
                @asm.label(shown)
              end
              emit_sprites_placed(sprites)
              @asm.label(placed)
              @asm.call("rt_sprites_view_request") if front_sprite_level
            end

            # --- sprites drawn from tiles the game loads, and picture groups ---
            #
            # PICTURE GROUPS change nothing here: they say which of a game's pictures a console keeps in its sprite
            # memory, and a DOS program keeps every picture in reach all the time. A picture shown while its group is
            # not up stops the interpreter, which the checked run plays beside this, as on the builds for a computer.
            #
            # A POSE DRAWN FROM SPRITE TILES THE GAME LOADS (`sprite_tiles`, `tile_pose`) is a picture in the art
            # segment like any other, see-through all over until the first load (Reference#store_tile_pose_picture),
            # and a load writes the tiles it brings into each pose that draws them, a palette entry a pixel through the
            # set's colours (rt_paint_sprite_tile), as the C build's rg_tile_pose_load does.

            def sprite_tile_sets = (@sprite_tile_sets ||= @program.walk.select { |node| node.kind == :sprite_tiles }.to_h { |node| [node.name, node] })
            def tile_poses = (@tile_poses ||= @program.walk.select { |node| node.kind == :tile_pose }.to_h { |node| [node.name, node] })

            # A tile pose's picture before any load: see-through all over, in its set's colours, every pixel at place nought.
            def tile_pose_image(name)
              pose = tile_poses[name] or return
              set = sprite_tile_sets.fetch(pose.tiles)
              pixels = pose.width * pose.height
              Assets::Image.new(width: pose.width, height: pose.height, transparent: Graphics::Image::TRANSPARENT,
                                pixels: Array.new(pixels, Graphics::Image::TRANSPARENT).pack("v*"),
                                colors: set.colors, places: Array.new(pixels, 0).pack("C*"), colors_name: set.colors_name)
            end

            # The colours a loaded tile of +set+ shows by place in a pose drawn with +swapped+ (nil for its own): the
            # swapped list's colour at the place, or the set's own where it has none (Assets::Recolor, by place).
            def tile_colors_by_place(set, swapped) = Array.new(16) { |place| (swapped && swapped[place]) || set.colors[place] }

            # Every colour a loaded tile can draw, in its set's colours and in every list a sprite showing one of its poses
            # is drawn with, for the palette.
            def sprite_tile_colors
              own = sprite_tile_sets.each_value.flat_map { |set| set.colors.drop(1).compact }
              swapped = sprite_objects.each_value.flat_map do |sprite|
                sprite.poses.filter_map { |name| tile_poses[name] }.flat_map do |pose|
                  color_sets(sprite).compact.flat_map { |list| tile_colors_by_place(sprite_tile_sets.fetch(pose.tiles), list).drop(1).compact }
                end
              end
              own + swapped
            end

            # Each copy of +pose+'s picture, as its key in the art, with where the colours its tiles
            # are painted in are: its own, and one for each list a sprite showing it is drawn with
            # (Lowering::Sprites#recolored_place). None for a pose no sprite shows, which has no
            # picture.
            def tile_pose_copies(pose)
              return [] unless @art_places.key?(pose.name)

              recolored = @art_places.each_key.select { |key| key.is_a?(Array) && key.first == :recolored && key[1] == pose.name }
              [[pose.name, nil], *recolored.map { |key| [key, key[2]] }].map do |key, swapped|
                [key, tile_colors_place(pose.tiles, swapped)]
              end
            end

            # Where a set's colours drawn with +swapped+ are, as palette entries by place, place nought see-through: made the
            # first time they are asked for.
            def tile_colors_place(set_name, swapped)
              @art_places[[:sprite_tile_colors, set_name, swapped]] ||= begin
                colors = tile_colors_by_place(sprite_tile_sets.fetch(set_name), swapped)
                place = @art.bytesize
                @art << Array.new(16) { |at| at.zero? || colors[at].nil? ? Runtime::TRANSPARENT : palette_entry(colors[at]) }.pack("C*")
                place
              end
            end

            # Each table a load reads, laid with the pictures, since its tiles are read by a place
            # as wide as a picture's; and the colours every copy of every pose a load paints is
            # painted in.
            def make_sprite_tile_art
              @program.walk.select { |node| node.kind == :load_sprite_tiles }.map(&:table).uniq.each do |name|
                next if @art_places.key?(table_key(name))

                table = @plan.tables.fetch(name)
                bytes, = @plan.table_keeping(table)
                keep_in_picture_art(table_key(name)) { @picture_art << table_bytes(table, bytes) }
              end
              @tile_pose_copies = tile_poses.transform_values { |pose| tile_pose_copies(pose) }
            end

            # Reference#exec_load_sprite_tiles: where from and where to worked out, and nothing loaded unless the load
            # fits the table and the set (LoweringPlan.sprite_tile_load_bounds); then each piece of each copy of each pose
            # drawn from the set whose tile the load brings painted again, and every sprite drawn again.
            def emit_load_sprite_tiles(node)
              set = sprite_tile_sets.fetch(node.name)
              table = @plan.tables.fetch(node.table)
              bounds = LoweringPlan.sprite_tile_load_bounds(node, table_bytes: table.values.length, set_count: set.count) or return
              bytes, = @plan.table_keeping(table)
              from = keep_local(:load_from)
              to = keep_local(:load_to)
              done = fresh_label("tiles_not_loaded")
              emit_values_into(%i[eax ecx], [value_node(node.at), value_node(node.to)])
              @asm.cmp(:eax, bounds[0][1])
              @asm.ja(done) # with no sign: below nought is past the end too
              @asm.cmp(:ecx, bounds[1][1])
              @asm.ja(done)
              @asm.mov(number_at(from), :eax)
              @asm.mov(number_at(to), :ecx)
              load = TileLoad.new(node: node, table: table, bytes: bytes, from: from, to: to)
              tile_poses.each_value.select { |pose| pose.tiles == node.name }.each do |pose|
                @tile_pose_copies.fetch(pose.name).each do |key, colors|
                  picture = @art_places.fetch(key)
                  pose.pieces.each { |dx, dy, tile| emit_tile_piece_loaded(load, picture + 4 + (dy * pose.width) + dx, pose.width, colors, tile) }
                end
              end
              @asm.mov(X86.mem(nil, @memory[Runtime::Sprites::PLACED_BEFORE], size: 16), 0xFFFF) if sprite_count.positive?
              @asm.call("rt_scenery_rebuild") if scenery_used?
              @asm.label(done)
            end

            # One load of sprite tiles as it is written: the step, its table, the bytes an entry of the table takes, and the
            # numbers that hold where it loads from and to.
            TileLoad = Data.define(:node, :table, :bytes, :from, :to)

            # One piece of a pose's picture painted from the table, its top left at +at+ in a picture +width+ pixels wide,
            # through the colours at +colors+, where the load brings its tile.
            def emit_tile_piece_loaded(load, at, width, colors, tile)
              skip = fresh_label("piece_not_loaded")
              @asm.mov(:eax, tile)
              @asm.sub(:eax, number_at(load.to))
              @asm.cmp(:eax, load.node.count)
              @asm.jae(skip)
              @asm.add(:eax, number_at(load.from))
              @asm.mov(:ebx, Nodes::LoadSpriteTiles::TILE_BYTES * load.bytes)
              @asm.imul(:eax, :ebx)
              place = @art_places.fetch(table_key(load.table.name))
              if flat?
                @asm.add(:eax, place)
                @asm.mov(:esi, :eax)
                @asm.mov(:edi, at)
                @asm.mov(:bx, colors)
                @asm.mov(:edx, width)
                @asm.mov(:ecx, load.bytes)
              else
                @asm.add(:ax, place)
                @asm.mov(:si, :ax)
                @asm.mov(:di, at)
                @asm.mov(:bx, colors)
                @asm.mov(:dx, width)
                @asm.mov(:cx, load.bytes)
              end
              @asm.call("rt_paint_sprite_tile")
              @asm.label(skip)
            end

            # Reference#exec_hide_sprites: the next placing places none.
            def emit_hide_sprites = @asm.mov(runtime_at(HIDDEN), 1)

            # Each of +items+ put in the table, in the order they are drawn, or a level at a time in
            # a game whose sprites are drawn at their levels. An item is a sprite, or a run put in
            # order as the game runs (Build::DrawOrder), whose sprites are placed in the order its
            # list holds.
            def emit_sprites_placed(items)
              return emit_sprites_by_level(items) if sprites_stacked?

              emit_placings_by_level(items) do |item|
                item.is_a?(Build::DrawOrder) ? emit_ordered_run(item) : emit_sprite_placed(item)
              end
            end

            # Sprites drawn into the view at their levels, placed a level at a time from the back, in the order they
            # are drawn inside each: the table is then back to front, as the interpreter counts the sprites drawn
            # (Reference#sprites_by_depth). A sprite that can be put in other layers is placed at the level its
            # variable picks now.
            def emit_sprites_by_level(items)
              depths = stacked_picture.depths
              sprites = items.flat_map { |item| item.is_a?(Build::DrawOrder) ? run_sprites(item) : item }
              sprites.flat_map { |sprite| Stacking.levels_of(depths, sprite) }.uniq.sort.each do |level|
                there = items.select do |item|
                  item.is_a?(Build::DrawOrder) ? run_sprites(item).any? { |sprite| at_level?(sprite, level) } : at_level?(item, level)
                end
                emit_placings_by_level(there) do |item|
                  item.is_a?(Build::DrawOrder) ? emit_ordered_run(item, level) : emit_sprite_at_level(item, level)
                end
              end
            end

            # +sprite+ put in the table if it can be at +level+ and is there now.
            def emit_sprite_at_level(sprite, level)
              return unless at_level?(sprite, level)
              return emit_sprite_placed(sprite, level) if Stacking.levels_of(stacked_picture.depths, sprite).uniq.size == 1

              elsewhere = fresh_label("sprite_at_another_level")
              emit_sprite_level(sprite)
              @asm.cmp(:dl, level)
              @asm.jne(elsewhere)
              emit_sprite_placed(sprite, level)
              @asm.label(elsewhere)
            end

            def at_level?(sprite, level) = level.nil? || Stacking.levels_of(stacked_picture.depths, sprite).include?(level)

            # --- a run of sprites in the order a list holds ---

            def run_sprites(run) = run.objects.map { |name| sprite_objects.fetch(name) }

            def lists_dropped_from_front = (@lists_dropped_from_front ||= Sprites.lists_dropped_from_front(@program))

            # +run+'s sprites placed in the order its list holds, at +level+ only where one is
            # named. Each sprite's placing is a routine, and the table of one jump a sprite reaches
            # it by its place.
            def emit_ordered_run(run, level = nil)
              sprites = run_sprites(run)
              return if sprites.none? { |sprite| at_level?(sprite, level) }

              table = fresh_label("ordered_placings")
              past = fresh_label("past_ordered_placings")
              nothing = fresh_label("ordered_placing_none")
              placings = sprites.map { |sprite| at_level?(sprite, level) ? fresh_label("ordered_placing") : nothing }
              @asm.jmp(past)
              @asm.label(table)
              placings.each { |placing| @asm.jmp(placing) }
              sprites.zip(placings).each do |sprite, placing|
                next if placing == nothing

                @asm.label(placing)
                level ? emit_sprite_at_level(sprite, level) : emit_sprite_placed(sprite)
                @asm.ret
              end
              @asm.label(nothing)
              @asm.ret
              @asm.label(past)
              emit_ordered_walk(run, table)
            end

            # The list walked, the routine of +table+ called for each place it holds. The builder's
            # own list holds every place of its run once (Build::DrawOrder#permutation), so it is
            # read a slot an entry with nothing asked of it; any other is read as the interpreter
            # reads a list.
            def emit_ordered_walk(run, table)
              unless order_read_by_slots?(run, lists_dropped_from_front)
                return emit_draw_order_walk(run) do |place|
                  @asm.mov(:eax, number_at(place))
                  emit_sprite_dispatch(table)
                end
              end

              index = keep_local(:draw_order_index)
              next_entry = fresh_label("next_ordered_sprite")
              walked = fresh_label("ordered_sprites_walked")
              if shown_sorted_lists.include?(run.order)
                # The places not showing are the list's first (the builder sorts it just before
                # the sprites are placed), and placing one would place nothing, so the walk starts
                # past them.
                @asm.mov(:eax, X86.mem(nil, hidden_count_at(run.order), size: 32))
                emit_store(index)
                places = Build.int(run.objects.length)
                jump_unless(Build.binop(:<, Build.var_ref(index), places), walked)
              else
                statement(Build.set(index, Build.int(0)))
              end
              place_label(next_entry)
              @asm.mov(:eax, number_at(index))
              @asm.mov(flat? ? :ebx : :bx, list_place(run.order))
              @asm.call("rt_list_slot")
              @asm.call("rt_list_read_slot")
              emit_sprite_dispatch(table)
              emit_increment(index)
              jump_unless(Build.binop(:>=, Build.var_ref(index), Build.int(run.objects.length)), next_entry)
              place_label(walked)
            end

            # The lists a sort leaves what is not showing at the front of (IR ListSort's +shown+).
            def shown_sorted_lists
              @shown_sorted_lists ||= begin
                sorts = @program.walk.select { |node| node.kind == :list_sort && node.shown }
                sorts.map(&:name).uniq
              end
            end

            # The routine of a run's +table+ for the place in EAX called: the table is one jump a
            # sprite, so the jump for a place is that many jumps along (three bytes each, five in
            # 32-bit code), and the routine it goes to returns here.
            def emit_sprite_dispatch(table)
              back = fresh_label("ordered_sprite_placed")
              if flat?
                @asm.mov(:ebx, :eax)
                @asm.shl(:ebx, 2)
                @asm.add(:ebx, :eax)
                @asm.mov_offset(:cx, table)
                @asm.add(:ebx, :ecx)
                @asm.mov_offset(:cx, back)
                @asm.push(:ecx)
                @asm.push(:ebx)
              else
                @asm.mov(:bx, :ax)
                @asm.add(:bx, :ax)
                @asm.add(:bx, :ax)
                @asm.mov_offset(:cx, table)
                @asm.add(:bx, :cx)
                @asm.mov_offset(:cx, back)
                @asm.push(:cx)
                @asm.push(:bx)
              end
              @asm.ret
              @asm.label(back)
            end

            # DrawOrderWalk's: the place the variable +name+ holds and the run's +count+, the
            # fault's two numbers.
            def emit_draw_order_fault(name, count)
              emit_value(Build.var_ref(name))
              emit_fault(CartridgeFaults::DRAW_ORDER_NAMES_NONE, first: :eax, second: count)
            end

            # One sprite put in the table, if it is shown and its pose picks one of its pictures; with its +level+
            # in the stack, in a game whose sprites are drawn at their levels.
            def emit_sprite_placed(sprite, level = nil)
              skip = fresh_label("sprite_not_drawn")
              recolored = !sprite.recolors.to_a.empty?
              emit_value(sprite.active)
              @asm.cmp(:eax, 1)
              @asm.jne(skip)
              emit_pictures_read(sprite.scene) if sprite.scene
              if recolored
                emit_color_set_offset(sprite)
                @asm.push(flat? ? :eax : :ax)
              end
              emit_value(sprite.pose)
              @asm.pop(flat? ? :edx : :dx) if recolored # before the test, so the stack is the same either way out
              @asm.cmp(:eax, sprite.poses.size) # as numbers with no sign, so one below nought is too big as well
              @asm.jae(skip)
              emit_sprite_row_read(sprite, recolored)
              registers = flat? ? %i[esi edi] : %i[si di]
              registers.each { |register| @asm.push(register) }
              emit_values_into(%i[eax ecx], [value_node(sprite.x), value_node(sprite.y)])
              registers.reverse_each { |register| @asm.pop(register) }
              @asm.mov(:dx, sprite_names.name_number(sprite.declared))
              @asm.call("rt_sprite_place")
              @asm.jb(skip) if @memory.most_sprites_placed # the table was full
              emit_sprite_turned(sprite) if Sprites.turns?(sprite)
              emit_sprite_off_while_painted(sprite)
              if level
                # The level of the sprite just placed (Runtime::Sprites::LEVELS).
                @asm.mov(:bx, X86.mem(nil, @memory[Runtime::Sprites::PLACED], size: 16))
                @asm.mov(X86.mem(:bx, @memory[Runtime::Sprites::LEVELS] - 1, size: 8), level)
              end
              @asm.label(skip)
            end

            # The picture's place into SI and its number into DI, from the row of +sprite+'s table
            # the pose in EAX picks, past the rows of the set of colours DX holds the offset of
            # where it is +recolored+. A flat build reads the row by whole registers through GS,
            # which names the art, and its place is ESI.
            def emit_sprite_row_read(sprite, recolored)
              table = @art_places.fetch(sprite_key(sprite))
              if flat?
                @asm.shl(:eax, 3) # sprite_row_bytes
                @asm.add(:eax, :edx) if recolored
                @asm.mov(:esi, X86.mem(:eax, table, seg: :gs, size: 32))
                @asm.mov(:di, X86.mem(:eax, table + 4, seg: :gs, size: 16))
                return
              end

              @asm.mov(:bx, :ax)
              @asm.shl(:bx, 2) # sprite_row_bytes
              @asm.add(:bx, :dx) if recolored
              @asm.add(:bx, table)
              @asm.mov_segment(:cx, :art)
              @asm.push(:ds)
              @asm.mov(:ds, :cx)
              @asm.mov(:si, X86.mem(:bx, 0))
              @asm.mov(:di, X86.mem(:bx, 2))
              @asm.pop(:ds)
            end

            # DL the level in the stack of a sprite that can be put in other layers, as Reference#object_level works
            # it out: the one its variable picks, where it picks one of them, or the one it was declared at.
            def emit_sprite_level(sprite)
              levels = Stacking.levels_of(stacked_picture.depths, sprite)
              emit_value(sprite.layer_pick)
              @asm.mov(:dl, levels.first)
              levels.drop(1).each_with_index do |level, pick|
                other = fresh_label("sprite_layer_other")
                @asm.cmp(:eax, pick)
                @asm.jne(other)
                @asm.mov(:dl, level)
                @asm.label(other)
              end
            end

            # A game that shows both kinds of screen has the sprites of its tiles off while a
            # painted screen is up (Reference#exec_present_objects): the sprite just placed is
            # still in the table, which is what the game has drawn as the interpreter counts it,
            # but shows a picture of nothing and takes no rows. A sprite over the picture
            # (`over_picture: true`) is the painted screen's own and shows, and in a game with one
            # every sprite shows there.
            def emit_sprite_off_while_painted(sprite)
              return if sprite.over_picture || IR::SpritesOverPicture.any?(@program)
              return unless scenery_used? && crosses_screens?

              shows = fresh_label("sprite_shows")
              entry = ->(part, size) { X86.mem(:bx, part, size: size) }
              @asm.cmp(runtime_at(Runtime::Scenery::SCREEN_KIND), Runtime::Scenery::PAINTED)
              @asm.jne(shows)
              @asm.mov(:bx, X86.mem(nil, @memory[Runtime::Sprites::PLACED], size: 16))
              @asm.dec(:bx)
              emit_keep_off_shown(entry)
              @asm.mov(:bx, X86.mem(nil, @memory[Runtime::Sprites::PLACED], size: 16))
              @asm.dec(:bx)
              @asm.shl(:bx, Runtime::Sprites.entry_shift(@memory))
              @asm.add(:bx, @memory[Runtime::Sprites::TABLE])
              @asm.mov(entry.call(Runtime::Sprites::ART, flat? ? 32 : 16), @art_places.fetch(:no_picture))
              @asm.mov(entry.call(Runtime::Sprites::HEIGHT, 16), 0) unless flat? # a flat build reads it from the picture
              @asm.mov(entry.call(Runtime::Sprites::TURNS, 16), 0) if Runtime::Sprites.turned?(@memory)
              @asm.label(shows)
            end

            # What the sprite just placed, the one BX counts from nought, shows: kept before it is
            # made to show nothing, for a screen of tiles that takes over before the sprites are
            # placed again.
            def emit_keep_off_shown(entry)
              @asm.mov(:si, :bx)
              @asm.shl(:si, 1)
              @asm.add(:si, :bx)
              @asm.shl(:si, 1) # OFF_SHOWN_BYTES to a sprite
              @asm.add(:si, @memory[OFF_SHOWN])
              @asm.shl(:bx, Runtime::Sprites.entry_shift(@memory))
              @asm.add(:bx, @memory[Runtime::Sprites::TABLE])
              off_shown_parts.each_with_index do |part, at|
                @asm.mov(:ax, entry.call(part, 16))
                @asm.mov(X86.mem(:si, at * 2, size: 16), :ax)
              end
            end

            def off_shown_parts
              art = Runtime::Sprites::ART
              parts = flat? ? [art, art + 2] : [art, Runtime::Sprites::HEIGHT]
              parts << Runtime::Sprites::TURNS if Runtime::Sprites.turned?(@memory)
              parts
            end

            # A background has gone up on a screen of tiles: each sprite made to show nothing on the
            # painted screen shows its picture again, as the interpreter's view built for the
            # background has them (Reference#put_up_background). On a painted screen, nothing.
            def emit_sprites_shown_again_on_tiles
              return if sprite_count.zero? || !crosses_screens?

              each = fresh_label("sprite_again")
              passed = fresh_label("sprite_again_passed")
              done = fresh_label("sprites_again_done")
              entry = ->(part, size = 16) { X86.mem(:bx, part, size: size) }
              @asm.cmp(runtime_at(Runtime::Scenery::SCREEN_KIND), Runtime::Scenery::PAINTED)
              @asm.je(done)
              @asm.mov(:cx, X86.mem(nil, @memory[Runtime::Sprites::PLACED], size: 16))
              @asm.test(:cx, :cx)
              @asm.je(done)
              @asm.mov(:bx, @memory[Runtime::Sprites::TABLE])
              @asm.mov(:si, @memory[OFF_SHOWN])
              @asm.label(each)
              @asm.cmp(entry.call(Runtime::Sprites::ART, flat? ? 32 : 16), @art_places.fetch(:no_picture))
              @asm.jne(passed)
              off_shown_parts.each_with_index do |part, at|
                @asm.mov(:ax, X86.mem(:si, at * 2, size: 16))
                @asm.mov(entry.call(part), :ax)
              end
              @asm.label(passed)
              @asm.add(:bx, Runtime::Sprites.entry_bytes(@memory))
              @asm.add(:si, OFF_SHOWN_BYTES)
              @asm.dec(:cx)
              @asm.jne(each)
              @asm.label(done)
            end

            # The sprite just placed turns (Runtime::Turning): its angle and its size as they are now, and what
            # is settled as the game is built, its picture's width and the rows of its patch it can reach.
            def emit_sprite_turned(sprite)
              image = picture_image(sprite.poses.first)
              reached = Affine.rows_reached(image.width, image.height, scales: Sprites.scales?(sprite))
              emit_values_into(%i[eax ecx], [value_node(sprite.angle), value_node(sprite.scale)])
              @asm.mov(:dx, image.width)
              @asm.mov(:bx, reached.begin)
              @asm.mov(:si, reached.end)
              @asm.call("rt_sprite_turned")
            end
          end
        end
      end
    end
  end
end
