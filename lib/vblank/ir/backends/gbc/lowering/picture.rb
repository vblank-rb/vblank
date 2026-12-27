# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        class Lowering
          # The picture, lowered for a Game Boy Color: the statements that draw, as calls into
          # Runtime::Picture and Runtime::Paint, and the art they draw with, made into tiles and
          # palettes (GBC::Art). Mixed into Lowering.
          #
          # On the Advance's desktop build the runtime paints every pixel; on the Color the console
          # does. So little here is painted: a sprite is entries in the console's sprite table, a
          # background is its grid of cells, and what the game does to either changes those. A
          # painted screen (`screen :bitmap`) is the one exception, 360 tiles the runtime paints
          # into (Runtime::Paint).
          module Picture
            STATEMENT_KINDS = %i[
              screen clear_screen fill_rect draw_rect_at pixel draw_text draw_digit inside blit
              blit_pose draw_column_at save_region restore_region background scroll_background place_bar
              show_map set_tile set_tile_block background_colors scroll_rows camera present_objects hide_sprites
              show_picture_group color_list_holds fade tint
            ].freeze

            def emit_picture_statement(node)
              case node.kind
              when :screen then emit_screen(node)
              when :clear_screen then emit_clear_screen(node)
              when :fill_rect then emit_fill_rect(node)
              when :draw_rect_at then emit_fill_rect(node)
              when :pixel then emit_pixel(node)
              when :draw_text then emit_draw_text(node)
              when :draw_digit then emit_draw_digit(node)
              when :inside then emit_inside(node)
              when :blit then emit_blit(node)
              when :blit_pose then emit_blit_pose(node)
              when :draw_column_at then emit_draw_column_at(node)
              when :save_region then emit_save_region(node)
              when :restore_region then emit_restore_region(node)
              when :background then emit_background(node)
              when :scroll_background then emit_scroll_background(node)
              when :place_bar then emit_place_bar(node)
              when :show_map then emit_show_map(node)
              when :set_tile then emit_set_tile(node)
              when :set_tile_block then emit_set_tile_block(node)
              when :background_colors then emit_background_colors(node)
              when :scroll_rows then emit_scroll_rows(node)
              when :camera then emit_camera(node)
              when :present_objects then emit_present_objects(node)
              when :hide_sprites then emit_hide_sprites(node)
              when :show_picture_group then emit_show_picture_group(node)
              when :color_list_holds then emit_color_list_holds(node)
              when :fade then emit_fade(node)
              when :tint then emit_tint(node)
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            VALUE_KINDS = %i[pixels_overlap].freeze

            def value_of_picture_kind(node)
              case node.kind
              when :pixels_overlap then value_of_pixels_overlap(node)
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            # What a column of a picture is handed over in (#emit_draw_column_at), the height first.
            COLUMN = %i[height slice x top width].freeze

            # One table of the drawing's numbers, as #drawing_table keeps it for the data.
            DrawingTable = Data.define(:label, :bytes, :entries, :banked)

            # A pose's entry in a sprite's table of the group holding each of its pictures
            # (#emit_held_group_check) when no one group holds it. A group's number is always less
            # (Runtime::PictureGroups::MOST_GROUPS).
            IN_NO_ONE_GROUP = 0xFF

            # The art the program's pictures were made into, for the cartridge to keep.
            attr_reader :art

            # How many rows of the window's grid the game's status bars fill, the most of any of
            # them, or nil for a game with none (Runtime::Picture#emit_bar).
            def bar_rows
              bars = @backgrounds.each_value.select(&:bar?)
              bars.flat_map(&:every_map).map { |map| TileMap.size_of(map).last }.max unless bars.empty?
            end

            # Does the game tell a status bar to cover sprites (Runtime::Picture#emit_bar_covers)?
            def bar_covers_sprites? = @reachable.any? { |node| node.kind == :place_bar && node.covers }

            # Does the game ask for a cell on the frame being drawn (`now: true`)?
            def cells_shown_now? = @reachable.any? { |node| node.kind == :set_tile && node.now }

            # Does the game move a view (a scroll or a camera)?
            def scrolls_view? = @reachable.any? { |node| node.kind == :scroll_background || node.kind == :camera }

            # Does the game move a view down the screen? One whose every scroll and camera has a
            # place down that is always 0 never does.
            def scrolls_view_down?
              @reachable.any? do |node|
                next false unless node.kind == :scroll_background || node.kind == :camera

                @plan.number_ranges.range_of_value(node.y) != (0..0)
              end
            end

            # Did a big map go up where its scroll follows at once (#big_put_up_routine)?
            def holds_big_views? = !@holds_big_views.nil?

            # Does the game keep a shadow copy of its background map in work memory, and copy the
            # changed rows to video memory in the blank, instead of queueing each cell it changes?
            # It is for a game that sets cells from a loop, where a cell costs a store and a mark
            # and not a queue entry. It is decided when the game is built. A game that writes the
            # grid some other way stays on the far list of cells: a map bigger than the grid
            # (Runtime::BigMaps), screens that bring their own tiles in (GBC::Art::Room), or a
            # painted screen in any scene (Runtime::Paint). A shadow that missed one of those
            # writes would put an old tile back on the screen.
            def shadow_map?
              return @shadow_map unless @shadow_map.nil?

              @shadow_map = sets_cells_in_loop? && !@art.painting? && @art.rooms.empty? &&
                            @backgrounds.each_value.none? { |bg| big?(bg) }
            end

            # Can a grid be put up with cells of the one it replaces still to write? That is a game
            # that changes cells and can put up more than one grid: backgrounds of more than one
            # name, a background with more than one map (`show_map`), the empty grid a scene with
            # no background puts up, the one a painted screen's scene change puts up when it takes
            # the tiled screen down (rt_picture_take_down), or scenes that declare one name and can
            # leave each other cells (#cells_left_over_at_take_over?). A scene or a map can take
            # over after a pass that changed some (Runtime::Picture, rt_picture_cells_drop), as the
            # interpreter forgets the changes of a grid put up (Reference#put_up_background).
            def drops_cells_on_put_up?
              return false unless sets_cells?

              @backgrounds.size > 1 || @art.painting? || puts_up_empty_grid_on_arrival? ||
                background_declarations.any? { |bg| bg.every_map.size > 1 } || cells_left_over_at_take_over?
            end

            # The same for the window, which holds a status bar's grid: can it be given another
            # with cells of the one it holds still to write? That is a game that changes a bar's
            # cells and has another map to show there, a second bar outside every scene, or scenes
            # that can leave each other cells with a bar among them.
            def drops_bar_cells_on_put_up?
              bars = background_declarations.select(&:bar?)
              return false unless @reachable.any? { |node| node.kind == :set_tile && bars.any? { |bar| bar.name == node.name } }

              bars.any? { |bar| bar.every_map.size > 1 } || (bars.size > 1 && !bars.all?(&:scene)) ||
                (bars.any?(&:scene) && cells_left_over_at_take_over?)
            end

            # Can cells of one scene's background still be waiting for the blank as another scene's
            # grid goes up (IR::DownSceneChanges#cells_left_by_other_scenes?)? A game that changes a
            # scene's cells only from that scene, and picks a scene once between blanks, has none.
            def cells_left_over_at_take_over?
              @plan.scenes.keys.any? { |scene| @plan.handover.cells_left_by_other_scenes?(scene) }
            end

            # Every background the game declares, a line at a time: two scenes can each declare one
            # of the same name.
            def background_declarations
              @background_declarations ||= @program.walk.select { |node| node.kind == :background }
            end

            # Does a scene with no background, in a game where none is shown on every screen, take
            # over by putting up the empty grid (#emit_scene_arrival)? That replaces the grid the
            # scene before it changed cells of.
            def puts_up_empty_grid_on_arrival?
              return false unless @handover.always_up.scenery.reject(&:bar?).all? { |bg| put_up_again?(bg) }

              @scenes.each_key.any? { |scene| @handover.arrival(scene).scenery.reject(&:bar?).empty? }
            end

            # Does the game change a cell of a background anywhere (`set_tile`)? Then the list of
            # cells to write in the blank has room for a full pass's, whether or not another scene
            # paints its screen (Runtime::Picture::PAINTED_CELLS_ROOM).
            def sets_cells? = @reachable.any? { |node| node.kind == :set_tile }

            # The steps that put a map up: a background's line, another of its maps handed to it,
            # and a change of the kind of screen.
            PUTS_A_MAP_UP_KINDS = %i[background show_map screen].freeze
            # The steps that change cells of a map.
            CHANGES_CELLS_KINDS = %i[set_tile set_tile_block].freeze
            # The steps after which more of a big map is worked out: a view moved, or cells changed.
            CHANGES_BIG_VIEW_KINDS = [:scroll_background, :camera, *CHANGES_CELLS_KINDS].freeze

            # Can the display be switched off once the game has shown its first frame?
            # Two copies can outlast a blank and switch it off for that: a map copied whole
            # (Runtime::Picture#emit_map_rows) and a screen's tiles brought in
            # (#emit_rooms). The sound timer's code is chosen by this answer alone
            # (Runtime.sections), so a new way to queue either copy goes here.
            #
            # The setting up runs with the display off until its first wait, so a line of the
            # program's own above that wait does not count. Any other line can run at any
            # time. Whether a copy asked for later needs the display off depends on what else
            # its blank holds, which is known only as the game runs.
            def switches_display_off_after_start?
              return false unless own_maps? # a game with none copies nothing

              after_start?(PUTS_A_MAP_UP_KINDS) || rebuilds_screen_as_scene_arrives? ||
                copies_big_view_after_start?
            end

            # Has the game a map or tiles of its own, past the empty grid every game has?
            private def own_maps? = @art.rooms.any? || @art.grids.size > 1 || !big_map_places.nil?

            # Is there a line of one of these +kinds+ that runs once the first frame is up?
            private def after_start?(kinds)
              @reachable.any? do |node|
                next false unless kinds.include?(node.kind)

                node.parent&.kind != :program || @handover.after_wait?(node)
              end
            end

            # A scene taking over puts a map up again where the game has changed its cells, and
            # brings in tiles of its own.
            private def rebuilds_screen_as_scene_arrives?
              return false unless @reachable.any? { |node| node.kind == :case }

              @art.rooms.any? || @reachable.any? { |node| CHANGES_CELLS_KINDS.include?(node.kind) }
            end

            # A big map's view is worked out whole, and copied as a grid is, where it moves further
            # than the cells listed for the blank hold, or more of its cells change than the list
            # holds (Runtime::BigMaps's rt_big_prepare and rt_big_set). Both go by numbers the game
            # works out, so the build cannot tell a view that steps from one that jumps.
            private def copies_big_view_after_start?
              !big_map_places.nil? && after_start?(CHANGES_BIG_VIEW_KINDS)
            end

            # Does a reachable `set_tile` sit inside a counted loop of the same routine?
            def sets_cells_in_loop?
              @reachable.any? do |node|
                next false unless node.kind == :set_tile

                ancestor = node.parent
                ancestor = ancestor.parent until ancestor.nil? || ancestor.kind == :repeat
                !ancestor.nil?
              end
            end

            # Does the runtime keep GRID_KEPT, for a put-up that keeps the cells its layer holds: a background
            # every screen shows going up from a line that can run more than once (#put_up_again?), or put back
            # as a scene takes over with the cells the game changed (#puts_changed_cells_back?).
            def reserves_grid_kept?
              puts_changed_cells_back? || (shows_tiles? && noted_backgrounds.any?) || @reachable.any? do |node|
                node.kind == :background && !@handover.on_arrival?(node) && !painted_screen_for?(node) && put_up_again?(node)
              end
            end

            # Does a scene with no scenery of its own put back, as it takes over (#emit_scene_arrival), a background
            # every screen shows whose cells the game changes (#keeps_cells_on_arrival?)?
            def puts_changed_cells_back?
              return false unless @handover.always_up.scenery.any? { |bg| keeps_cells_on_arrival?(bg) }

              @scenes.each_key.any? { |scene| @handover.arrival(scene).scenery.all?(&:bar?) }
            end

            # Whether +bg+, put back as a scene with no scenery of its own takes over, keeps the cells the game
            # changed, as the interpreter never takes that scenery down (Reference#take_over): a background on a
            # screen drawn from tiles that a reachable `set_tile` changes.
            def keeps_cells_on_arrival?(bg) = !bg.bar? && !painted_screen_for?(bg) && cells_changed?(bg)

            # Has a status bar of the game more than one map to show (Runtime::Picture#emit_bar_show)?
            def bar_shows_maps? = @backgrounds.each_value.any? { |bg| bg.bar? && bg.every_map.length > 1 }

            # Where a game that draws a background with other colours keeps the colours its pictures
            # are drawn in now, every palette's (Runtime::Picture#emit_background_colors), or nil for
            # a game that never does.
            attr_reader :drawn_palettes

            # Where a game with a map bigger than the grid keeps its copy of the grid and its list of
            # cells for the blank, [copy, list] (Runtime::BigMaps), or nil for a game with none.
            attr_reader :big_map_places

            # How many sprites the lending keeps a record for (Runtime::Picture::LENT_COUNTS), in a
            # game whose scenes number their lists in pages: one for each sprite number Art gives
            # out (Art#number_lent_sprites), as many as the screen that declares the most.
            def lent_sprite_records
              return 0 unless @art.lists_paged?

              count = IR::SpriteRows.names_by_screen(@program).map(&:size).max.to_i
              return count if count <= Runtime::Picture::LENT_MOST_RECORDS

              raise LoweringError,
                    "One screen of this game has #{count} sprites. Its scenes use more than 254 lists of colors. " \
                    "With that many lists, a screen can have #{Runtime::Picture::LENT_MOST_RECORDS} sprites. " \
                    "To fix this, use fewer sprites on that screen, or fewer lists of colors. Each letter of text " \
                    "is a sprite."
            end

            # Has the game a set of picture groups with more than one slot, whose groups up together
            # the runtime asks about (Runtime::Frame#emit_groups_together)?
            def groups_up_together? = sets_of_many_slots.any?

            # Each set #emit_refuse_groups_not_together asks of, by its number (GBC::TogetherCheck).
            def together_checks
              @together_checks.map do |groups, named, slots|
                TogetherCheck.new(groups: groups, group_numbers: named, said_at: slots.map { |slot| place_of(slot) })
              end
            end

            # What each check of #emit_refuse_pictures_not_up asks, by its number (GBC::PictureCheck).
            def picture_checks
              @picture_checks.map do |sprite, groups, poses, holdings, named, slots|
                PictureCheck.new(sprite: sprite, groups: groups, poses: poses, holdings: holdings, group_numbers: named,
                                 said_at: slots.map { |slot| place_of(slot) })
              end
            end

            # Are any sprites left as they were when nothing they are placed from changed? Asked by
            # the build, to keep the runtime's room for it. A sprite is kept so when each number it is
            # placed from is a variable, or a number written in the program, since a write of a
            # variable is where it is marked changed (Lowering#store); one placed from a number worked
            # out as the pass goes is placed every pass. Not in a game whose pictures come and go in
            # groups, whose placing checks the picture is up.
            def keeps_unchanged_sprites? = @picture_sets.empty? && !kept_sprites.empty?

            private

            # The colour the game shows wherever nothing is drawn (IR::SceneHandover#game_backdrop).
            # The Color has no one backdrop colour: each of its background palettes keeps its own
            # first colour, which the see-through pixels of the tiles drawn from it show, and an
            # empty cell shows the first palette's. So the backdrop is built into every palette, and
            # a `screen` that names another (#refuse_backdrops_of_its_own!) is refused.
            def color_backdrop = @handover.game_backdrop

            # How tall the console draws every sprite piece: 16 where the game named the Color's 8×16
            # (`sprite_piece_size: { gbc: [8, 16] }`), 8 otherwise (Art#initialize).
            def piece_height = (@program.sprite_piece_size_on(Console::COLOR.name) || [8, 8]).last

            # A `screen` other than the game's own that sets a backdrop the game's does not: a scene's
            # would have every palette written again as it takes over. Named by its scene.
            def refuse_backdrops_of_its_own!
              @program.walk.each do |node|
                next unless node.kind == :screen && node.backdrop && node.backdrop != @handover.game_backdrop

                scene = @handover.scene_of_screen(node)
                where = scene ? "the scene #{Modes.strip_scene_prefix(scene).to_sym.inspect}" : "a `screen` in a routine"
                raise LoweringError, "#{where} says a backdrop of its own. A Game Boy Color keeps the backdrop in " \
                                     "each of its colour lists, so a game shows one backdrop on the Color. To fix " \
                                     "this, say backdrop: on the game's own `screen` alone."
              end
            end

            # A backdrop that follows a list of colours (IR::SceneHandover#backdrop_follows_list?). The Color
            # could show one: it is the first colour of each of the eight background palettes, written in
            # the blank. This build keeps that colour in every palette it makes and in every table that
            # changes a palette as the game runs, and does not write it on its own yet.
            def refuse_backdrop_following_list!
              return unless @handover.backdrop_follows_list?

              raise NotMadeYet.new("The backdrop of this game takes its color from a list (`screen ... backdrop:` names " \
                                   "a list). The Game Boy Color build does not make this yet. To fix this, give backdrop: " \
                                   "a color, or build the game for the Game Boy Advance only (`consoles: %i[gba]`).",
                                   part: "the picture")
            end

            def prepare_picture
              refuse_backdrops_of_its_own!
              refuse_backdrop_following_list!
              @stacking = @cache.stacking
              @objects = by_name(@program.walk, :object)
              @color_lists = by_name(@program.walk, :color_list)
              @pictures = by_name(@program.walk, :data, :bitmap)
              @square_colors = square_colors
              @picture_sets = by_name(@program.walk, :picture_groups)
              @art = Art.new(square_colors: @square_colors&.refusal ? nil : @square_colors, lends: @lends_sprite_colors,
                             grouped: grouped_pictures, room_colors: @plans_room_colors,
                             first_cleared_to: @program.walk.find { |node| node.kind == :clear_screen }&.color,
                             backdrop: color_backdrop, piece_height: piece_height,
                             scene_pictures: (scene_pictures if @plans_scene_pictures),
                             indexes_in_banks: @indexes_in_banks, tile_facts: @cache.facts.tile_facts,
                             sprite_slots: sprite_slots, blank_first_held: @blank_first_held)
              @grids = {} # a background declaration -> its grid's number
              @backgrounds = by_name(@program.walk, :background)
              @drawn_sprites = SpriteNames.new(@program) # the numbers a run names its sprites by
              @patches = by_name(@program.walk, :backing_buffer) # what sprites on a painted screen cover
              @column_routines = {} # a picture drawn a column at a time -> its routine's label
              @drawing_tables = [] # DrawingTable each, for the data
              @picture_checks = [] # what each check asks, by its number (#picture_checks)
              @together_checks = [] # [set, the numbers naming a group, the slots] each (#together_checks)
              @art.keep_split_lists_by_place(drawn_background_tile_images)
              plan_tile_rooms if @plans_tile_rooms
            end

            # The picture of every tile a background is declared with, painted ones left out.
            def drawn_background_tile_images
              tiled_scenery.flat_map { |bg| bg.tiles.compact }.uniq.reject { |name| run_painting(name) }.map { |name| tile_image(name) }
            end

            # --- the tiles each screen brings in ---

            # Which tiles each screen brings in as it comes up (GBC::Art::Room), for a game whose
            # backgrounds need more tiles than the Color holds at once (GBC#build). The tiles every
            # screen shows are kept from power-on: those of the backgrounds declared in no scene, and
            # the tiles the game paints from lists, which it may paint while any screen is up. Each
            # scene's own backgrounds' tiles are a room of that scene's, numbered from past those, so
            # two scenes' rooms take turns with the same picture memory. A background that walks
            # between areas has a room for each area, past its scene's own tiles, and the room of the
            # area a map is in comes in as that map is shown.
            #
            # A background counts the tiles its maps show and the ones `set_tile` puts in its cells, as
            # a game whose tiles all fit counts them (a tile is numbered as something first names it),
            # not every tile of its tileset.
            #
            # A game whose backgrounds fit, and whose scenes bring only their sprite pictures in, keeps
            # every background's tiles from power-on, as a game with no rooms does: each scene's room
            # is its pictures alone. Its screens then come up as they would with every picture already
            # in, a grid put up as the blank holds it (Runtime::Picture#emit_rooms, #emit_map_rows).
            def plan_tile_rooms
              # Where screens bring their own colours in, a painted tile's list is its screen's, so
              # only its number is settled here.
              tile_runs.each_value do |run|
                next if run.picture

                run.tiles.each { |tile| @art.room_colors? ? @art.run_tile_number(tile) : painted_tile(tile, run) }
              end
              if @plans_background_rooms
                every = tiled_scenery.reject(&:scene)
                every.reject(&:several_sets?).each { |bg| tiles_shown(bg).each { |name| background_tile_named(name, bg) } }
              else
                every = tiled_scenery
                every.each { |bg| bg.tiles.compact.uniq.each { |name| background_tile_named(name, bg) } }
              end
              @art.keep_art_asked_so_far
              @tile_rooms = {} # [scene, area] -> the Room brought in for a screen of that scene, at that area
              @scene_rooms = {} # a scene -> the Room its own tiles are numbered in
              @room_scenes = {} # a Room's id -> the scene it is brought in for, :every for every screen
              if @plans_background_rooms
                tiled_scenery.filter_map(&:scene).uniq.each { |scene| plan_scene_room(scene) }
                plan_rooms_for_bare_scenes
              end
              plan_rooms_for_scene_pictures
              walking = every.find(&:several_sets?)
              return unless walking && @plans_background_rooms

              refuse_rooms_of_two_kinds!(walking)
              plan_area_rooms(walking, nil)
            end

            # A scene's own tiles: a room brought in as it arrives, or, where it has a background that
            # walks between areas, the tiles each of its areas' rooms brings in first.
            def plan_scene_room(scene)
              own = tiled_scenery.select { |bg| bg.scene == scene }
              walking = own.find(&:several_sets?)
              room = @art.add_room(scene_words(scene), brought_in: walking.nil?)
              @room_scenes[room.id] = scene
              own.reject(&:several_sets?).each { |bg| tiles_shown(bg).each { |name| background_tile_named(name, bg, room) } }
              @scene_rooms[scene] = room
              walking ? plan_area_rooms(walking, room) : @tile_rooms[[scene, nil]] = room
            end

            # A room for each area of +bg+, which walks between areas, past +parent+'s tiles.
            def plan_area_rooms(bg, parent)
              bg.sets.each_with_index do |set, area|
                whose = "the area #{set.inspect} of the background #{bg.name.inspect}"
                room = @art.add_room(bg.scene ? "#{whose} in #{scene_words(bg.scene)}" : whose, parent: parent)
                @room_scenes[room.id] = bg.scene || :every
                tiles_shown(bg, area).each { |name| background_tile_named(name, bg, room) }
                @tile_rooms[[bg.scene, area]] = room
              end
            end

            def scene_words(scene) = "the scene :#{Modes.strip_scene_prefix(scene)}"

            # --- empty cells ---

            # Whether an empty cell can show while +room+'s colours are in (nil for the colours every
            # screen keeps). An empty cell — one a map leaves empty, or past a map's edge — is drawn
            # from the first palette and shows its first colour, black, as the interpreter shows the
            # backdrop there. So the first palette has to keep black first wherever one can show; on
            # screens that never show one, any palette can be first, one drawn with other lists
            # included (GBC::Art#background_palette_number). A room's colours are in only while its
            # scene is up, in a game whose screens bring their colours in — and every scene of such a
            # game puts its own first palette in as it arrives (#plan_rooms_for_bare_scenes); any
            # other colours, on every screen.
            def empty_cells_shown_with?(room)
              scene = @art.room_colors? && room ? @room_scenes.fetch(room.id) : :every
              @empty_cells_shown ||= {}
              return @empty_cells_shown[scene] if @empty_cells_shown.key?(scene)

              @empty_cells_shown[scene] = scene == :every ? empty_cells_shown_anywhere? : screen_shows_empty_cell?(scene)
            end

            # The colours every screen keeps are in from power-on, and until a scene has taken over
            # the console's grid is nothing but empty cells. So only a game with no scenes, whose
            # backgrounds all go up before its first frame shows, can be one that never shows one.
            def empty_cells_shown_anywhere?
              !(@scenes.empty? && scenery_up_before_first_frame?) || screen_shows_empty_cell?(nil)
            end

            # Whether every background is a statement of the game's own, written before anything that
            # can wait for a frame — a loop, a call, a wait, or a statement holding others.
            def scenery_up_before_first_frame?
              statements = @program.children
              first_wait = statements.index { |node| WAITING_KINDS.include?(node.kind) || node.children.any? } || statements.length
              tiled_scenery.all? { |bg| (at = statements.index { |node| node.equal?(bg) }) && at < first_wait }
            end

            WAITING_KINDS = %i[wait_vblank call loop halt].freeze

            # In a game whose screens bring their colours in, where each puts its own first: every scene on
            # a screen of tiles has a room, one of nothing for a scene with no background of its own, so
            # each arrival puts its first palette in — black alone, for a room with none — and a scene
            # never shows its empty cells in the colours the scene before it put first.
            def plan_rooms_for_bare_scenes
              return unless @art.first_palette_per_room?

              tiled_scenes.compact.reject { |scene| @scene_rooms.key?(scene) }.each do |scene|
                room = @art.add_room(scene_words(scene))
                @scene_rooms[scene] = room
                @room_scenes[room.id] = scene
                @tile_rooms[[scene, nil]] = room
              end
            end

            # In a game whose scenes bring their own sprite pictures in: each such scene's room brings
            # them, and a scene with no room yet has one of nothing but its pictures.
            def plan_rooms_for_scene_pictures
              @art.scenes_with_own_pictures.each do |scene|
                room = @scene_rooms[scene] || begin
                  made = @art.add_room(scene_words(scene))
                  @room_scenes[made.id] = scene
                  @tile_rooms[[scene, nil]] = made
                end
                @art.bring_scene_pictures_in(room, scene)
              end
            end

            # Which sprite pictures are one scene's own, in a game whose scenes bring their own in
            # (Art::TooManySpriteTiles): the picture's name to the scene, for a picture every sprite
            # showing it is that scene's. One a sprite in no scene or of two scenes shows, one in a
            # picture group, and one the game paints, is in sprite memory the whole time.
            def scene_pictures
              grouped = grouped_pictures
              scenes = Hash.new { |all, picture| all[picture] = [] }
              @objects.each_value { |obj| Array(obj.poses).each { |picture| scenes[picture] << obj.scene } }
              scenes.filter_map do |picture, shown_in|
                next if grouped.key?(picture) || picture_painting(picture) || tile_pose_named(picture)

                only = shown_in.uniq
                [picture, only.first] if only.length == 1 && only.first
              end.to_h
            end

            # The scenes that show a screen drawn from tiles, or the one screen of a game with none.
            def tiled_scenes
              return [nil] if @scenes.empty?

              @scenes.keys.reject { |scene| Modes::SCREEN_OF_MODE.fetch(screen_modes.mode_of(scene)) == :bitmap }
            end

            # What +scene+ shows (nil for a game with no scenes) is put up as it arrives
            # (#emit_scene_arrival): its own background, or else every screen's, and every status bar.
            def screen_shows_empty_cell?(scene)
              own = tiled_scenery.select { |bg| bg.scene == scene }
              every = tiled_scenery.select { |bg| bg.scene.nil? }
              ground = own.reject(&:bar?)
              ground = every.reject(&:bar?) if ground.empty?
              ground.empty? || (ground + (own + every).select(&:bar?)).uniq.any? { |bg| background_shows_empty_cell?(bg) }
            end

            # Whether +bg+ can show an empty cell: it moves, a map of it leaves a cell of the screen
            # empty, or `set_tile` can empty one.
            def background_shows_empty_cell?(bg)
              return true if background_moves?(bg)

              h = Console::GBCHardware
              cols = (h::SCREEN_WIDTH + bg.tile_w - 1) / bg.tile_w
              rows = ((bg.bar? ? h::SCREEN_HEIGHT - bg.bar_top : h::SCREEN_HEIGHT) + bg.tile_h - 1) / bg.tile_h
              bg.every_map.any? do |map|
                map.length < rows || map.first(rows).any? do |row|
                  cells = Array(row)
                  cells.length < cols || cells.first(cols).any? { |tile| tile.nil? || tile.negative? }
                end
              end || @reachable.any? do |node|
                node.kind == :set_tile && node.name == bg.name && !node.tiles_named.all? { |tile| tile_index_known?(tile) }
              end
            end

            # Whether a background's view moves, or a status bar's top: any of them past the screen's
            # edge shows the cells beyond it.
            def background_moves?(bg)
              @reachable.any? do |node|
                node.kind == :camera || (%i[scroll_background scroll_rows place_bar].include?(node.kind) && node.name == bg.name)
              end
            end

            # Whether a tile `set_tile` puts in a cell is one the build knows is a tile, never an empty cell.
            def tile_index_known?(tile) = tile.is_a?(Integer) && !tile.negative?

            # The tile pictures +bg+ shows: the ones its maps name — the maps of area number +area+ alone,
            # for a background that walks between areas — and the ones `set_tile` puts in its cells.
            # Worked out once a declaration and area, for every attempt at the build (BuildCache).
            def tiles_shown(bg, area = nil)
              @cache.facts.tiles_shown[[bg.object_id, area]] ||= begin
                maps = bg.every_map.each_index.select { |which| area.nil? || bg.map_sets.fetch(which) == area }
                named = maps.flat_map { |which| bg.every_map.fetch(which).flat_map { |row| Array(row) } }
                named += @cache.facts.tiles_set_in.fetch(bg.name, [])
                named.compact.reject(&:negative?).uniq.map { |index| bg.tiles.fetch(index) }
              end
            end

            # A background that walks between areas on every screen has its areas' rooms numbered past
            # the tiles every screen keeps, where a scene's own tiles would be too.
            def refuse_rooms_of_two_kinds!(walking)
              owning = @scene_rooms.find { |_, room| room.tiles.any? }
              return unless owning

              raise LoweringError, "the background #{walking.name.inspect} walks between areas on every screen, and " \
                                   "#{scene_words(owning.first)} has backgrounds of its own. Together they need more " \
                                   "tiles than a Game Boy Color holds at one time. To fix this, declare " \
                                   "#{walking.name.inspect} in each scene that shows it."
            end

            # The backgrounds drawn from tiles, every declaration of each: what a screen of tiles shows.
            def tiled_scenery = @tiled_scenery ||= @program.walk.select { |node| node.kind == :background && !painted_screen_for?(node) }

            # The room +bg+'s tiles are numbered in when it shows its map number +which+: its area's, its
            # scene's own, or none, for the tiles every screen keeps. None in a game whose tiles all fit.
            def tile_room(bg, which = 0)
              return unless @tile_rooms
              return @tile_rooms[[bg.scene, bg.map_sets.fetch(which)]] if bg.several_sets?

              @scene_rooms[bg.scene] if bg.scene
            end

            # The room +scene+ brings in as it arrives: its own, or its first area's, or nil for a scene
            # whose tiles are all ones every screen keeps.
            def arrival_room(scene)
              return unless @tile_rooms

              @tile_rooms[[scene, nil]] || @tile_rooms[[scene, 0]]
            end

            # The room of the area +bg+'s map number +which+ is in, brought in before that map's grid
            # goes up; a number naming no map brings nothing in, as it shows nothing new.
            def emit_area_room(bg, which)
              known = folded(which)
              if known
                emit_tile_room(tile_room(bg, known)) if known.between?(0, bg.every_map.length - 1)
                return
              end

              chosen = keep_step_local(:map)
              value(which)
              store(chosen)
              bg.every_map.each_index do |at|
                other = fresh("not_area_of_map")
                jump_unless(Build.binop(:==, Build.var_ref(chosen), Build.int(at)), other)
                emit_tile_room(tile_room(bg, at))
                @asm.label(other)
              end
            end

            # Bring +room+ in, from the blank after this pass (Runtime::Picture#emit_rooms): its tiles,
            # and its colours where the screens bring theirs in.
            def emit_tile_room(room)
              return unless room&.number && (room.brings_in? || @art.brings_pictures_in?(room) || @art.first_palette_per_room?)

              runtime_call("rt_tiles_put_up", [Build.int(room.number)])
            end

            # Each colour list's own number, saying which of its sets it holds now (Reference
            # @held_colors), from power-on the one it was declared with.
            def keep_held_colors
              @held_colors = @color_lists.keys.to_h { |name| [name, keep_local(:"held_#{name}", start: Build::NO_RECOLOR)] }
            end

            def by_name(nodes, *kinds) = nodes.select { |node| kinds.include?(node.kind) }.to_h { |node| [node.name, node] }

            # --- pictures grouped by room ---

            # Which pictures are copied in as a room comes up (Runtime::PictureGroups), each with
            # the set of groups that copies it in. A picture is grouped when a set holds it in a group
            # and every sprite showing it answers to that set — the set of its own scene, or one of
            # every screen — as the interpreter asks (Reference#refuse_pictures_not_up!). One a sprite
            # of another scene shows, or one the game paints, is in sprite memory the whole time.
            def grouped_pictures
              return {} if @picture_sets.empty?

              refuse_too_many_groups!
              scenes = Hash.new { |all, picture| all[picture] = [] }
              @objects.each_value { |obj| Array(obj.poses).each { |picture| scenes[picture] << obj.scene } }
              scenes.filter_map do |picture, shown_in|
                next if picture_painting(picture) || tile_pose_named(picture)

                set = @picture_sets.each_value.find do |each|
                  each.groups_holding(picture).any? && shown_in.all? { |scene| each.scene.nil? || each.scene == scene }
                end
                [picture, set] if set
              end.to_h
            end

            # A slot's group is kept in a byte, with three numbers left over (Runtime::PictureGroups).
            def refuse_too_many_groups!
              most = Runtime::PictureGroups::MOST_GROUPS
              set = @picture_sets.each_value.find { |each| each.groups.length > most }
              return unless set

              raise LoweringError, "the picture groups #{set.name.inspect} number their groups up to " \
                                   "#{set.groups.length - 1}, and #{build_name} numbers them up to #{most - 1}. To fix " \
                                   "this, use fewer groups."
            end

            # Each set's slots, three numbers of the lowering's own each: the group the game set as
            # up (Reference @groups_up), the one the sprites placed last need — a byte, NONE for none
            # — and the one in sprite memory now, which the blank keeps (Runtime::PictureGroups).
            GroupSlot = Data.define(:shown, :wanted, :up)

            def keep_group_numbers
              @group_slots = @picture_sets.transform_values do |set|
                Array.new(set.slots) do
                  GroupSlot.new(shown: keep_local(:groups_shown, start: Nodes::PictureGroups::NONE),
                                wanted: keep_local(:groups_wanted, start: Runtime::PictureGroups::NONE),
                                up: keep_local(:groups_up, start: Runtime::PictureGroups::NOTHING_YET))
                end
              end
            end

            # Reference#exec_show_picture_group. Nothing is copied here: the sprites placed next note
            # the groups they need (#emit_groups_wanted), and the blank after copies them in.
            def emit_show_picture_group(node)
              statement(Build.set(@group_slots.fetch(node.name).fetch(node.slot).shown, node.which))
            end

            # The groups up now, as the sprites about to be placed need them: each slot's, or NONE
            # for a number naming no group — or, for a set of a scene not up yet, FOLLOW, the group
            # the game sets by the blank.
            def emit_groups_wanted
              @group_slots.each do |name, slots|
                set = @picture_sets.fetch(name)
                slots.each do |slot|
                  done = fresh("groups_wanted")
                  if set.scene && @scene
                    up = fresh("groups_scene_up")
                    jump_unless(Build.binop(:!=, Build.var_ref(@scene), Build.int(@scenes.fetch(set.scene))), up)
                    statement(Build.set(slot.wanted, Build.int(Runtime::PictureGroups::FOLLOW)))
                    @asm.jump(done)
                    @asm.label(up)
                  end
                  shown = Build.var_ref(slot.shown)
                  statement(Build.set(slot.wanted, Build.int(Runtime::PictureGroups::NONE)))
                  named = Build.binop(:and, Build.binop(:>=, shown, Build.int(0)), Build.binop(:<, shown, Build.int(set.groups.length)))
                  jump_unless(named, done)
                  statement(Build.set(slot.wanted, shown))
                  @asm.label(done)
                end
              end
            end

            # A sprite showing a picture none of whose groups is up stops the game, as the interpreter
            # stops it (Reference#refuse_pictures_not_up!): on the console it would show whatever the
            # groups up put where that picture goes in sprite memory. Asked as the sprite is placed,
            # of every set of its own scene or of every screen that holds the picture in a group,
            # whether the game names one of those groups as up in one of the set's slots. +pose+ is
            # the pose the sprite shows, and +said+ that pose when the program never changes it.
            #
            # A sprite of many pictures is asked by a table of the group holding each, a byte a
            # pose, so the question costs the same whichever it shows; a picture held in several
            # groups of the set is asked of all of them, a question of its own. A sprite that fails
            # is noted as one of #picture_checks, by its number, with the pose, and the game stops
            # once the pass's sprites are placed (rt_picture_not_up), so the reader of the run can
            # say it in the interpreter's words, naming the sprite the interpreter names.
            #
            # A sprite of a scene that has not taken over yet is asked nothing, as the interpreter
            # asks nothing of it (Reference#scene_up?): its scene sets which groups are up
            # as it takes over (#emit_groups_wanted).
            def emit_refuse_pictures_not_up(obj, said, pose)
              asked = fresh("pictures_asked")
              if obj.scene && @scene
                jump_unless(Build.binop(:==, Build.var_ref(@scene), Build.int(@scenes.fetch(obj.scene))), asked)
              end
              emit_picture_up_checks(obj, said, pose, asked)
              @asm.label(asked)
            end

            # Every set's checks of the sprite, in the interpreter's order; the first that finds its
            # picture not up notes it and goes to +asked+, past the rest, as the interpreter stops at
            # the first.
            def emit_picture_up_checks(obj, said, pose, asked)
              @picture_sets.each_value do |set|
                next unless set.scene.nil? || set.scene == obj.scene

                holdings = obj.poses.map { |picture| set.groups_holding(picture) }
                next if holdings.all?(&:empty?)

                slots = @group_slots.fetch(set.name).map(&:shown)
                named = group_numbers(set)
                check = Build.int(register_picture_check([obj.declared || obj.name, set.name, obj.poses, holdings, named, slots]))
                ints = ->(groups) { groups.map { |group| Build.int(group) } }
                if said
                  holding = said.negative? ? [] : holdings.fetch(said, [])
                  emit_group_up_check(slots, ints.call(holding), check, pose, asked) unless holding.empty?
                else
                  emit_held_group_check(slots, holdings, check, pose, asked)
                  holdings.each_with_index do |holding, i|
                    next unless holding.length > 1

                    another = fresh("next_pose")
                    jump_unless(Build.binop(:==, pose, Build.int(i)), another)
                    emit_group_up_check(slots, ints.call(holding), check, pose, asked, fine: another)
                  end
                end
              end
            end

            # The poses held in one group of the set, by the table: +pose+'s entry is its group, or
            # IN_NO_ONE_GROUP for a pose held in none of the set's groups or in several.
            def emit_held_group_check(slots, holdings, check, pose, asked)
              held_in = holdings.map { |holding| holding.length == 1 ? holding.first : IN_NO_ONE_GROUP }
              return if held_in.all?(IN_NO_ONE_GROUP)

              fine = fresh("held_group_up")
              in_table = Build.binop(:and, Build.binop(:>=, pose, Build.int(0)), Build.binop(:<, pose, Build.int(held_in.length)))
              jump_unless(in_table, fine)
              group = Build.var_ref(keep_step_local(:held_in))
              value(Entry.new(drawing_table("held_in", 1, held_in), 1, false, pose))
              store(group.name)
              jump_if(Build.binop(:==, group, Build.int(IN_NO_ONE_GROUP)), fine)
              emit_group_up_check(slots, [group], check, pose, asked, fine: fine)
            end

            # Notes the sprite and goes to +asked+ unless one of the set's +slots+ names one of
            # +groups+ (nodes) is up; goes on at +fine+ when one does.
            def emit_group_up_check(slots, groups, check, pose, asked, fine: fresh("group_up"))
              up = slots.product(groups).map { |slot, group| Build.binop(:==, Build.var_ref(slot), group) }
              jump_if(up.reduce { |either, other| Build.binop(:or, either, other) }, fine)
              runtime_call("rt_picture_not_up", [check, pose])
              @asm.jump(asked)
              @asm.label(fine)
            end

            # Two groups up together that up_together does not allow stop the game, asked of
            # every set of a scene up, or of every screen, as the sprites are about to be placed —
            # before any sprite's picture is asked about, as the interpreter asks
            # (Reference#refuse_pictures_not_up!). A set of one slot can have only one group up.
            #
            # Each set's record for rt_groups_together lists the lists of groups that can be up at
            # once: up_together's, and on its own each group no list of up_together's holds, so a
            # slot holding the same group as another is fine. A number naming no group — none the
            # set has, or a gap in its numbering — is no group up to the interpreter, so every list
            # holds the gaps.
            def emit_refuse_groups_not_together
              sets_of_many_slots.each do |set|
                asked = fresh("groups_together_asked")
                jump_unless(Build.binop(:==, Build.var_ref(@scene), Build.int(@scenes.fetch(set.scene))), asked) if set.scene && @scene
                runtime_call("rt_groups_together", [Address.new(together_label(set)), Build.int(register_together_check(set))])
                @asm.label(asked)
              end
            end

            # Each set's record, once, with the game's data (Lowering#data_section), however many
            # places the sprites are presented from.
            def emit_together_records(asm)
              sets_of_many_slots.each do |set|
                asm.label(together_label(set))
                asm.data_bytes(together_record(set))
              end
            end

            def together_label(set) = "game_groups_together_#{set.name}"

            # A list holds fewer groups than a byte counts, since a set has fewer than MOST_GROUPS
            # (#refuse_too_many_groups!); how many lists there are takes two bytes.
            def together_record(set)
              gaps = set.groups.each_index.to_a - group_numbers(set)
              alone = group_numbers(set).reject { |number| set.together.any? { |list| list.include?(number) } }
              lists = (set.together + alone.map { |number| [number] }).map { |list| list | gaps }
              slots = @group_slots.fetch(set.name).flat_map { |slot| little_endian(place_of(slot.wanted), 2) }
              [@group_slots.fetch(set.name).length, *slots, *little_endian(lists.length, 2),
               *lists.flat_map { |list| [list.length, *list] }]
            end

            # The number of +set+'s check, for the reader of a run it stops (GBC::Places#together_checks).
            def register_together_check(set)
              check = [set.name, group_numbers(set), @group_slots.fetch(set.name).map(&:shown)]
              @together_checks.index(check) || (@together_checks << check).length - 1
            end

            # The numbers of +set+'s groups: every number from nought up to its last, but a gap in its
            # numbering (IR::Nodes::PictureGroups#names_group?).
            def group_numbers(set) = set.groups.each_index.select { |number| set.names_group?(number) }

            # The sets that can have more than one group up at once, which are the ones whose groups
            # up together are asked about.
            def sets_of_many_slots = @picture_sets.each_value.select { |set| set.slots > 1 }

            # The number of the check +check+ asks, a new one if no other check asks it yet:
            # [sprite, set, its poses, the groups holding each, the numbers naming a group, the slots].
            def register_picture_check(check) = @picture_checks.index(check) || (@picture_checks << check).length - 1

            # The table of slots the blank walks (Runtime::PictureGroups), for a game with groups.
            def emit_group_slots(asm)
              return unless @art.groups?

              asm.label("game_group_slots")
              @art.group_rooms.each_value do |room|
                @group_slots.fetch(room.set.name).each do |slot|
                  Runtime::PictureGroups.emit_slot(asm, wanted: place_of(slot.wanted), up: place_of(slot.up),
                                                        shown: place_of(slot.shown), tiles: "art_group_#{room.number}_tiles",
                                                        groups: "art_group_#{room.number}_groups",
                                                        count: room.set.groups.length)
                end
              end
              asm.data_words(0)
            end

            def build_name = "the Game Boy Color build"

            # --- refusals ---

            # The sets given to `colors_in_use` have to fit in the eight. The lists a set names are
            # shown together, so each takes turns in a list of its own (IR::Nodes::ColorList
            # .shared_name), and the sprites of a scene and the sprites every scene shows are drawn
            # through as many of those as its biggest set has lists. More than eight of them cannot
            # all borrow one of the console's eight at once, and some of the set's things would be
            # drawn in another list's colours, so it is refused, naming that set.
            def refuse_lists_in_use_past_eight!
              @objects.each_value.map(&:scene).uniq.each do |scene|
                shared = @objects.each_value.select { |obj| obj.scene.nil? || obj.scene == scene }
                                 .flat_map { |obj| Array(obj.recolors).grep(Symbol) }
                                 .select { |name| Nodes::ColorList.shared?(name) }.uniq
                next if shared.length <= Art::PALETTES

                whose = scene ? "The sprites of the scene #{scene.inspect}" : "The game's sprites"
                raise LoweringError, "#{whose} draw with the sets given to `colors_in_use`, and the biggest set " \
                                     "needs #{shared.length} lists of colours at once. A Game Boy Color holds " \
                                     "#{Art::PALETTES} lists for sprites. The biggest set is " \
                                     "#{@color_lists.fetch(shared.first).busiest_set}. To fix this, give that " \
                                     "set #{Art::PALETTES} lists or fewer."
              end
            end

            # --- the screen ---

            # A screen drawn from tiles is what a Color has. A turning screen is shown as one that
            # does not turn (Console::Answers::Color), which the interpreter shows the same way when
            # it plays the game for a Color. A painted screen is 360 tiles of the background's
            # (Runtime::Paint). A change between the two replaces the display (rt_screen), and what
            # every tiled screen shows is put up again then (Reference#put_up_always_up). A
            # tear-free screen is the same one page: a Color only ever shows a picture whole, and
            # the interpreter keeps one page for it too (Console::Description's painted_pages).
            def emit_screen(node) = emit_screen_change(node.mode)

            def emit_screen_change(mode)
              painted = mode == :bitmap
              runtime_call("rt_screen", [Build.int(painted ? Runtime::Paint::PAINTED : Runtime::Paint::TILED)])
              return emit_bends_shown(nil) if painted # a painted screen has no background to bend

              emit_put_up_again_where_changed
            end

            # After rt_screen: where it changed the display, what every screen shows goes up again,
            # if it has been put up (Reference#put_up_always_up).
            def emit_put_up_again_where_changed
              always = @handover.always_up
              return if always.map_choices.empty? && always.scenery.empty?

              unchanged = fresh("screen_unchanged")
              @asm.call("rt_test32")
              @asm.jump(:z, unchanged)
              always.map_choices.each do |var|
                load_constant(0)
                store(var)
              end
              always.scenery.each do |bg|
                emit_forget_kept_cells(bg)
                emit_where_up(bg) do
                  background_put_up(bg)
                  emit_sprites_shown_after_put_up
                end
              end
              emit_bar_shown_early_noted
              @asm.label(unchanged)
            end

            # A screen of tiles can take over with sprites already placed, whose layer the painted
            # screen switched off (rt_screen). A background put up there shows them from the next
            # blank, as the interpreter's view built for it has them (Reference#put_up_background).
            def emit_sprites_shown_after_put_up
              @asm.call("rt_sprites_on") if screen_modes.crosses_display_systems? && !@objects.empty?
            end

            # The scene's screen, then its scenery: what it shows goes up as it arrives, and what the
            # scene before it showed of its own comes down — leaving what every screen shows, or
            # nothing (Reference#take_over).
            def emit_scene_arrival(scene)
              # The map of the painted screen's squares this scene shows (GBC::SquareColors).
              runtime_call("rt_paint_map", [Build.int(@art.square_map_of(scene))]) if @art.square_maps.length > 1
              arrival = @handover.arrival(scene)
              screen = arrival_screen(arrival)
              emit_screen_change(screen)
              emit_tile_room(arrival_room(scene)) # its own tiles, before its grids name them
              emit_lend_scene(scene)
              arrival.scenery.each { |bg| emit_held_background_colors(bg) }
              arrival.map_choices.each do |var|
                load_constant(0)
                store(var)
              end
              # Tiles its scenery and its sprites paint from a list show the list as it is now, changed
              # or not.
              arrival.painted_pictures.each { |run| emit_run_copy(run) }
              # A status bar is the window, beside the one background: the scene's own goes up there,
              # and one every screen shows stays as it is, as the interpreter leaves it.
              emit_bar_off_unless_shown(arrival)
              arrival.scenery.select(&:bar?).each { |bar| bar_put_up(bar) }
              own = arrival.scenery.reject(&:bar?)
              scenery = own.empty? ? @handover.always_up.scenery.reject(&:bar?) : own
              if scenery.empty?
                emit_bends_shown(nil)
                return runtime_call("rt_background_put_up", [Build.int(0)])
              end

              own.empty? ? emit_put_back(scenery.first) : own.each { |bg| background_put_up(bg) }
              emit_bar_beside_arrival(arrival)
              painted = arrival.scenery.empty? ? @handover.always_up.painted_tiles : arrival.painted_tiles
              painted.each { |run| emit_run_copy(run) }
              # The sprites this pass placed, in front of the scenery the scene brought of its own,
              # on a screen drawn from tiles, as the interpreter builds its view again
              # (Reference#put_up_background).
              @asm.call("rt_sprites_on") if arrival.scenery.any? && SceneHandover.tiles?(screen)
            end

            # In a game whose scenes number their own sprite lists (Art::TooManyLentLists), the lending
            # is told the arriving scene's: from here a number past the lists every scene keeps means
            # one of this scene's.
            def emit_lend_scene(scene)
              return unless @art.lists_by_scene?

              record = if @art.indexes_in_banks?
                         colors, families = @art.lent_scene_record(scene)
                         routine_data_label([[:word, colors], [:word, families], [:bank, colors]])
                       else
                         @art.lent_scene_label(scene)
                       end
              @asm.load(:hl, record)
              @asm.call("rt_lend_scene")
            end

            # A screen with no status bar has the window off, in a game with a bar somewhere; one
            # with a bar switches it on as the bar goes up.
            def emit_bar_off_unless_shown(arrival)
              return unless bar_rows
              return if (arrival.scenery + @handover.always_up.scenery).any?(&:bar?)

              @asm.call("rt_bar_off")
            end

            # The screen a scene arrives on (:bitmap, :tiled…): the one it names, or the one its
            # drawing is for.
            def arrival_screen(arrival) = arrival.screen ? arrival.screen.mode : Modes::SCREEN_OF_MODE.fetch(arrival.mode)

            # --- painting ---

            def emit_clear_screen(node) = runtime_call("rt_paint_clear", [paint_place_of(node.color)])

            # Reference#exec_inside: what the block paints is held to the edges, which are numbers
            # written in the program, and the area held to before is put back after it — a routine
            # with an area of its own can be called from inside another's. A program that paints
            # nothing has no area to hold.
            def emit_inside(node)
              return node.children.each { |child| statement(child) } unless @square_colors

              outer = keep_local(:area)
              edges = [node.x, node.y, node.x + node.w, node.y + node.h]
              limits = Runtime::Paint::WHOLE_SCREEN.values_at(2, 3, 2, 3)
              area = edges.zip(limits).each_with_index.sum { |(edge, limit), at| edge.clamp(0, limit) << (8 * at) }
              runtime_call("rt_paint_area", [Build.int(Int32.wrap(area))])
              store(outer)
              node.children.each { |child| statement(child) }
              runtime_call("rt_paint_area", [outer])
            end

            # Framebuffer#fill_rect: from the corner up to the corner past the far edge.
            def emit_fill_rect(node)
              emit_paint_rect(node.x, node.y, node.w, node.h, paint_place_of(node.color))
            end

            # The most a rectangle's width or height can be for the far edge to be added here. A sum
            # passes the top of the range only from a corner past the screen's edge, so it wraps to
            # a rectangle that is empty, as the true sum is.
            LARGEST_INLINE_SIZE = 0xFFFFFF

            # A rectangle from (+x+, +y+) +w+ across and +h+ down. Where ranges prove the width and
            # height are whole numbers up to LARGEST_INLINE_SIZE, the far edges are added here, as
            # cheaply as any sum the lowering makes (rt_paint_rect_edges). Otherwise the runtime
            # works the edges out itself (rt_paint_far_edge), which costs more on every rectangle.
            def emit_paint_rect(x, y, w, h, colour)
              ranges = @cache.plan.number_ranges
              small = ->(size) { NumberRanges.inside?(ranges.range_of_value(size), 0..LARGEST_INLINE_SIZE) }
              if small.call(w) && small.call(h)
                @paints_rects_by_edges = true
                runtime_call("rt_paint_rect_edges", [x, y, Build.binop(:+, x, w), Build.binop(:+, y, h), colour])
              else
                @paints_rects_by_size = true
                runtime_call("rt_paint_rect", [x, y, w, h, colour])
              end
            end

            def emit_pixel(node) = paint_bits(node.x, node.y, paint_place_of(node.color), [[0, 0]])

            # The pixels of a line of text are known when the game is built, so they are handed over
            # as a picture rather than worked out from the font as it runs (Reference#exec_draw_text).
            def emit_draw_text(node)
              points = node.fonts.get(node.font).enum_for(:each_pixel, node.text).to_a
              return if points.empty?

              color = node.picked ? picked_ink(node.showing, node.color, node.picked) : paint_place_of(node.color)
              paint_bits(node.x, node.y, color, points)
            end

            # Reference#exec_draw_digit: each digit's picture, the one the value names drawn; a value
            # outside 0..9 draws nothing.
            def emit_draw_digit(node)
              font = node.fonts.get(node.font)
              digit = keep_step_local(:digit)
              value(node.value)
              store(digit)
              (0..9).each do |d|
                points = font.enum_for(:each_pixel, d.to_s).to_a
                next if points.empty?

                other = fresh("not_digit")
                jump_unless(Build.binop(:==, Build.var_ref(digit), Build.int(d)), other)
                paint_bits(node.x, node.y, paint_place_of(node.color), points)
                @asm.label(other)
              end
            end

            # The call that paints +points+ (pairs across and down from (x, y)) in +color+, as a
            # picture of a bit a pixel (Runtime::Paint's rt_paint_bits): rows of bytes, the
            # leftmost pixel in the top bit, with a byte of nothing either side of each row. A
            # picture whose first pixel is not at its corner is drawn that much further on.
            #
            # A picture at a column written in the program is laid out already lined up with the
            # screen's tiles — moved right within its first byte by as much as it stands past a
            # multiple of eight — so the runtime has no shifting to do.
            def paint_bits(x, y, color, points)
              rows = bit_rows(points, folded(x))
              runtime_call("rt_paint_bits", [place_plus(x, rows.left), place_plus(y, rows.top), color,
                                                 BankedAddress.new(drawing_table("bits", 1, rows.bytes, banked: true)),
                                                 Build.int(rows.stride), Build.int(rows.height)])
            end

            # A picture of a bit a pixel: how far from the point it is drawn at its top left is, the
            # bytes a row takes, how many rows it has, and the bytes.
            BitRows = Data.define(:left, :top, :stride, :height, :bytes)

            # +points+ as rows of bytes, for a picture drawn at column +column+ of the screen, or nil
            # where the program does not give the column.
            def bit_rows(points, column)
              left = points.map(&:first).min
              top = points.map(&:last).min
              lined_up = column ? (column + left) % 8 : 0
              width = points.map(&:first).max - left + 1 + lined_up
              height = points.map(&:last).max - top + 1
              stride = ((width + 7) / 8) + 2
              bytes = Array.new(stride * height, 0)
              points.each do |dx, dy|
                col = dx - left + lined_up
                bytes[((dy - top) * stride) + 1 + (col / 8)] |= 0x80 >> (col % 8)
              end
              BitRows.new(left: left - lined_up, top: top, stride: stride, height: height, bytes: bytes)
            end

            def place_plus(place, by) = by.zero? ? place : Build.binop(:+, place, Build.int(by))

            # Reference#blit_image: a picture with its top left at (x, y), its see-through pixels
            # leaving the screen as it was. A pixel of a painted screen is one of four colours, so
            # the picture goes down as one picture of a bit a pixel for each colour it draws.
            def emit_blit(node) = picture_put_down(picture_named(node.name), node.x, node.y)

            def picture_put_down(image, x, y)
              points = Hash.new { |by_color, color| by_color[color] = [] }
              (image.width * image.height).times do |at|
                points[image.color_at(at)] << at.divmod(image.width).reverse if image.drawn_at?(at)
              end
              points.each { |color, drawn| paint_bits(x, y, Build.int(@art.paint_place(color)), drawn) }
            end

            # Reference#exec_blit_pose: the one of the pictures the number names, and none for a
            # number outside them.
            def emit_blit_pose(node)
              which = keep_step_local(:pose)
              value(node.index)
              store(which)
              node.poses.each_with_index do |name, at|
                other = fresh("not_pose")
                jump_unless(Build.binop(:==, Build.var_ref(which), Build.int(at)), other)
                picture_put_down(picture_named(name), node.x, node.y)
                @asm.label(other)
              end
            end

            # Reference#exec_draw_column_at: one column of a picture stretched to a height worked out
            # as the game runs. What is drawn is handed over in numbers the program keeps once
            # (COLUMN), the height first — a height of nought or less draws nothing, and the others
            # are not worked out — and the picture's own routine walks it (#emit_column_routines).
            def emit_draw_column_at(node)
              column = column_numbers
              label = @column_routines[node.name] ||= "column of #{node.name}"
              value(node.height)
              store(column.fetch(:height))
              done = fresh("no_height")
              jump_unless(Build.binop(:>, Build.var_ref(column.fetch(:height)), Build.int(0)), done)
              [[node.slice, :slice], [node.x, :x], [node.top, :top]].each do |part, what|
                value(part)
                store(column.fetch(what))
              end
              load_constant(node.width || 1)
              store(column.fetch(:width))
              call_routine(label)
              @asm.label(done)
            end

            def column_numbers = @column_numbers

            # The numbers a column is handed over in, kept before any routine is made — not the first
            # time one is drawn, which may be in code made only to be measured.
            def keep_column_numbers
              return unless @reachable.any? { |node| node.kind == :draw_column_at }

              @column_numbers = COLUMN.to_h { |what| [what, keep_local(:"column_#{what}")] }
            end

            # The routine that draws a column of each picture drawn so: walked down the screen a row
            # at a time, each row the picture's row the step in 65536ths lands it on, painted across
            # the strip's width, a see-through one left as it was. Only the rows on the screen are
            # walked.
            def column_sections
              @column_routines.map do |name, label|
                image = picture_named(name)
                places = Array.new(image.width * image.height) do |at|
                  image.drawn_at?(at) ? @art.paint_place(image.color_at(at)) : -1
                end
                table = drawing_table("column_places", 2, places)
                routine_section(label, [], routine: "#{name.inspect} drawn a column at a time") { emit_column_walk(image, table) }
              end
            end

            def emit_column_walk(image, table)
              height, x, top, width = column_numbers.values_at(:height, :x, :top, :width).map { |name| Build.var_ref(name) }
              slice, step, row, last, place = %i[slice step row last place].map { |what| keep_local(what) }
              fixed = Build.int(Reference::FIXED)
              value(Build.clamped(Build.var_ref(column_numbers.fetch(:slice)), Build.int(0), Build.int(image.width - 1)))
              store(slice)
              value(Build.binop(:/, Build.int(image.height << Reference::FIXED), height))
              store(step)
              value(Build.clamped(Build.neg(top), Build.int(0), Build.int(Int32::MAX)))
              store(row)
              value(Build.clamped(height, Build.int(Int32::MIN), Build.binop(:-, Build.int(Console::GBCHardware::SCREEN_HEIGHT), top)))
              store(last)
              walk = fresh("row")
              done = fresh("rows_done")
              @asm.label(walk)
              jump_unless(Build.binop(:<, Build.var_ref(row), Build.var_ref(last)), done)
              source = Build.clamped(Build.binop(:>>, Build.binop(:*, Build.var_ref(row), Build.var_ref(step)), fixed),
                                     Build.int(0), Build.int(image.height - 1))
              value(Entry.new(table, 2, true, Build.binop(:+, Build.binop(:*, source, Build.int(image.width)), Build.var_ref(slice))))
              store(place)
              see_through = fresh("see_through")
              jump_unless(Build.binop(:!=, Build.var_ref(place), Build.int(-1)), see_through)
              down = Build.binop(:+, top, Build.var_ref(row))
              emit_paint_rect(x, down, width, Build.int(1), Build.var_ref(place))
              @asm.label(see_through)
              add_in_place(place_of(row), 1)
              @asm.jump(walk)
              @asm.label(done)
            end

            # Reference#exec_save_region and #exec_restore_region: a patch of the picture kept in the
            # memory set aside for it, and painted back (Runtime::Paint's rt_paint_save and
            # rt_paint_restore).
            def emit_save_region(node) = patch_call("rt_paint_save", node)
            def emit_restore_region(node) = patch_call("rt_paint_restore", node)

            def patch_call(routine, node)
              buffer = @patches.fetch(node.buffer) { raise LoweringError, "backing buffer #{node.buffer.inspect} is used and never declared" }
              runtime_call(routine, [Build.int(@patch_places.fetch(node.buffer)), Build.int(buffer.width), Build.int(buffer.height),
                                     node.x, node.y])
            end

            # The memory each patch is kept in, a byte a pixel after a header's room (the runtime
            # takes its patches as it takes a list's storage), starting cleared: nothing kept.
            def keep_patches
              @patch_places = @patches.values.to_h do |buffer|
                [buffer.name, @memory.reserve("the patch #{buffer.name.inspect}", Runtime::Lists::HEADER + (buffer.width * buffer.height))]
              end
            end

            # The place a painted colour is kept at (GBC::Art#paint_place).
            def paint_place_of(name) = Build.int(@art.paint_place(Graphics::Color.resolve(name)))

            # +picked+ while +showing+ is not nought, +color+ otherwise.
            def picked_ink(showing, color, picked)
              plain = @art.paint_place(Graphics::Color.resolve(color))
              other = @art.paint_place(Graphics::Color.resolve(picked))
              Build.binop(:+, Build.int(plain), Build.binop(:*, Build.binop(:!=, showing, Build.int(0)), Build.int(other - plain)))
            end

            # --- backgrounds ---

            # Reference#exec_background: a scene's own scenery goes up as the scene arrives, not here;
            # any other is put up each time this runs. On a painted screen it is painted into the
            # picture here instead, as the interpreter stamps it (#paint_background).
            def emit_background(node)
              return emit_background_by_screen_up(node) if painted_screen_for?(node) && @up_notes[node] && shows_tiles?
              return emit_background_painted(node) if painted_screen_for?(node)

              return if @handover.on_arrival?(node)

              background_put_up(node, again: put_up_again?(node))
              emit_replay_kept_cells(node)
              emit_background_up_note(node)
              emit_bar_beside(node)
              emit_sprites_shown_after_put_up
            end

            # A line in a routine of a game whose own screen is painted, or that names none: it can
            # still run with a scene's tiles up, and the interpreter looks at the screen up as it
            # runs (Reference#exec_background).
            def emit_background_by_screen_up(node)
              if @handover.runs_only_on_tiles?(node) # the screen is never a painted one here
                emit_background_over_tiles(node)
              else
                tiles = fresh("line_on_tiles")
                done = fresh("line_done")
                @asm.load(:a, [@memory[Runtime::Paint::SCREEN_KIND]])
                @asm.cp_a(Runtime::Paint::PAINTED)
                @asm.jump(:nz, tiles)
                emit_background_painted(node)
                @asm.jump(done)
                @asm.label(tiles)
                emit_background_over_tiles(node)
                @asm.label(done)
              end
              emit_background_up_note(node)
            end

            def emit_background_over_tiles(node)
              background_put_up(node, again: true)
              emit_sprites_shown_after_put_up
              emit_replay_kept_cells(node)
            end

            # Does any `screen` of the game put tiles up?
            def shows_tiles? = @reachable.any? { |node| node.kind == :screen && SceneHandover.tiles?(node.mode) }

            def noted_backgrounds = @handover.always_up.scenery.reject(&:bar?).select { |bg| put_up_again?(bg) }

            # The backgrounds every screen shows whose lines can run after the setting up. Each is
            # up only once its line has run (Reference#exec_background), so a byte each says it has.
            def keep_background_up_notes
              @up_notes = {}.compare_by_identity
              noted_backgrounds.each_with_index do |bg, index|
                @up_notes[bg] = @memory.reserve("whether background #{index}, #{bg.name.inspect}, is up", 1)
              end
              keep_cells_before_line_places
            end

            # Where the cells changed before a background's line runs are kept, for those the game
            # can change before it (#keep_cell_before_line). A line the setting up runs ahead of
            # every change needs no place (IR::SceneHandover#cell_change_can_precede_line?). A map
            # bigger than the grid is kept whole already (#changed_big_place), so it takes a flag
            # that says the copy is made. Any other takes two bytes a cell of its own.
            def keep_cells_before_line_places
              @kept_before_line = {}.compare_by_identity
              noted_backgrounds.select { |bg| cells_changed?(bg) && @handover.cell_change_can_precede_line?(bg) }.each do |bg|
                @memory.reserve(Runtime::Picture::KEPT_BEFORE_LINE, 1)
                @kept_before_line[bg] =
                  if big?(bg)
                    @memory.reserve("whether the changed map of #{bg.name.inspect} is made before its line", 1)
                  else
                    @memory.reserve("the cells of #{bg.name.inspect} changed before its line", kept_cells_bytes(bg))
                  end
              end
            end

            def kept_cells_bytes(bg) = bg.every_map.map { |map| TileMap.size_of(map).reduce(:*) * 2 }.max

            def emit_flag_set(address)
              @asm.load(:a, 1)
              @asm.load([address], :a)
            end

            # Jumps to +label+ where the byte at +address+ is nought (:z) or is not (:nz).
            def emit_jump_on_flag(address, condition, label)
              @asm.load(:a, [address])
              @asm.or_a(:a)
              @asm.jump(condition, label)
            end

            def emit_background_up_note(bg)
              emit_flag_set(@up_notes.fetch(bg)) if @up_notes[bg]
            end

            # A change of +bg+: the block's where the background is up, and +before_line+'s where
            # its line has not run. A change made before the line shows nothing and is kept for the
            # line, as the interpreter keeps it (Reference#change_cell): the console's grid is what
            # is on the screen, so it cannot hold it.
            def emit_change_where_up(bg, before_line)
              note = @up_notes[bg] or return yield

              before = fresh("before_line")
              done = fresh("change_done")
              emit_jump_on_flag(note, :z, before)
              yield
              @asm.jump(done)
              @asm.label(before)
              before_line.call
              @asm.label(done)
            end

            # Writes +cell+ at +col+, +row+ where +bg+'s cells changed before its line are kept. A
            # map bigger than the grid is changed in its copy in memory, made from the map the game
            # named at the first such change. Any other is changed in a place of its own, each cell
            # marked (#emit_replay_kept_cells).
            def keep_cell_before_line(bg, col, row, cell)
              return unless @kept_before_line[bg] # no change can run before the line
              return keep_big_cell_before_line(bg, col, row, cell) if big?(bg)

              marked = Build.binop(:|, cell, Build.int(0x1000))
              each_shown_map_size(bg) do |cols, rows|
                emit_cell_numbers(col, row, cols | (rows << 8), marked)
                @asm.load(:hl, @kept_before_line.fetch(bg))
                @asm.call("rt_cells_keep_taken")
              end
            end

            def keep_big_cell_before_line(bg, col, row, cell)
              made = @kept_before_line.fetch(bg)
              ready = fresh("copy_made")
              emit_jump_on_flag(made, :nz, ready)
              emit_for_map_shown(bg) do |which|
                runtime_call("rt_big_copy_in", [Build.int(big_map_of(bg, which)), Build.int(changed_big_place(bg))])
              end
              emit_flag_set(made)
              @asm.label(ready)
              each_shown_map_size(bg) do |cols, rows|
                emit_cell_numbers(col, row, cols | (rows << 8), cell)
                @asm.load(:hl, changed_big_place(bg))
                @asm.call("rt_cells_keep_taken")
              end
            end

            # The cells changed before +bg+'s line, put on the grid as the line first puts it up.
            def emit_replay_kept_cells(bg)
              place = @kept_before_line[bg]
              return if place.nil? || big?(bg) # a big map goes up from its changed copy (#big_put_up_again)

              done = fresh("cells_replayed")
              emit_jump_on_flag(@up_notes.fetch(bg), :nz, done)
              emit_for_map_shown(bg) do |which|
                cols, rows = TileMap.size_of(bg.every_map.fetch(which))
                @asm.load(:bc, (rows << 8) | cols)
                @asm.load(:hl, place)
                @asm.call("rt_cells_replay")
              end
              @asm.label(done)
            end

            # The cells kept before +bg+'s line, dropped: for a map named before the line, which
            # replaces them, and for a change of screen, which puts the declared map back
            # (Reference#put_up_always_up).
            def emit_forget_kept_cells(bg)
              place = @kept_before_line[bg] or return

              done = fresh("cells_kept_none")
              emit_jump_on_flag(@up_notes.fetch(bg), :nz, done)
              if big?(bg)
                @asm.xor_a(:a)
                @asm.load([place], :a)
              else
                @asm.load(:bc, kept_cells_bytes(bg))
                @asm.load(:hl, place)
                @asm.call("rt_cells_forget")
              end
              @asm.label(done)
            end

            # Skips the block for a background whose line has not run.
            def emit_where_up(bg)
              note = @up_notes[bg] or return yield

              skip = fresh("not_up_yet")
              emit_jump_on_flag(note, :z, skip)
              yield
              @asm.label(skip)
            end

            # A scene with no scenery of its own shows what the game put up: +bg+, the one
            # background with no scene, where it is up, and the empty grid where it is not
            # (Reference#take_over).
            def emit_put_back(bg)
              note = @up_notes[bg] or return background_put_up(bg, as_shown: true)

              none = fresh("none_up")
              done = fresh("put_back_done")
              emit_jump_on_flag(note, :z, none)
              background_put_up(bg, as_shown: true)
              @asm.jump(done)
              @asm.label(none)
              emit_bends_shown(nil)
              runtime_call("rt_background_put_up", [Build.int(0)])
              @asm.label(done)
            end

            # WHETHER +bg+'S line can run more than once (one in a routine, or in the game loop). Put up the second
            # time, it keeps the cells the game changed, as the interpreter keeps them (Reference#put_up_background).
            # The Color already copies nothing for a grid that is up, and a changed cell marks its grid as not
            # up (GRID_UP), so a scene's arrival puts the declared map back; a put-up that keeps the cells is
            # told apart by a second number, the grid whose cells the layer holds (Runtime::Picture::GRID_KEPT),
            # rather than by a note of the lowering's own (SceneryWrites#emit_put_up_keeping_cells).
            def put_up_again?(bg) = @handover.line_can_run_late?(bg)

            # Whether a background is declared where the screen is painted: its scene's screen, or the
            # game's for one in no scene.
            def painted_screen_for?(bg) = Modes::SCREEN_OF_MODE.fetch(screen_modes.mode_of(bg.scene)) == :bitmap

            # Which screen each scene shows (IR::Modes), worked out once a build.
            def screen_modes = @cache.facts.screen_modes

            # A background's line on a painted screen. A line that can run after the setting up
            # paints the map the game named last, as the interpreter does (#emit_for_map_shown).
            def emit_background_painted(bg)
              return if @handover.runs_only_on_tiles?(bg)
              return paint_background(bg, bg.map) unless put_up_again?(bg)

              emit_for_map_shown(bg) { |which| paint_background(bg, bg.every_map.fetch(which)) }
            end

            # Reference#stamp_background on a painted screen: each cell's tile painted where the cell
            # is, its see-through pixels leaving what is there, and nothing past the screen's edge.
            #
            # The cells are data, one record for each colour of each cell, and one routine of the
            # runtime walks them (rt_paint_records). Code written out for each cell would fill a
            # bank of the cartridge with a map the size of the screen.
            def paint_background(bg, map)
              paint_record_tables(cell_paints(bg, map)).each do |count, table|
                runtime_call("rt_paint_records", [Build.int(count), BankedAddress.new(table)])
                @paints_records = true
              end
            end

            # One picture of a bit a pixel to put down: where its top left goes, the colour's place
            # in the square, and its rows.
            CellPaint = Data.define(:x, :y, :color, :rows)

            # What +map+ paints on the screen, a CellPaint for each colour of each cell's tile.
            def cell_paints(bg, map)
              tiles = {}
              paints = map.each_with_index.flat_map do |row, r|
                Array(row).each_with_index.flat_map do |tile, c|
                  next [] if tile.nil? || tile.negative?

                  x = c * bg.tile_w
                  tiles[[tile, x % 8]] ||= tile_rows(bg, tile, x % 8)
                  tiles[[tile, x % 8]].map do |color, rows|
                    CellPaint.new(x: x + rows.left, y: (r * bg.tile_h) + rows.top, color: color, rows: rows)
                  end
                end
              end
              paints.select { |paint| paint.x < Console::GBCHardware::SCREEN_WIDTH && paint.y < Console::GBCHardware::SCREEN_HEIGHT }
            end

            # The colours +tile+ of +bg+ draws, each with its rows, for a cell +column+ pixels past
            # a tile of the screen.
            def tile_rows(bg, tile, column)
              image = @cache.image(@pictures.fetch(bg.tiles.fetch(tile)))
              points = Hash.new { |by_color, color| by_color[color] = [] }
              (image.width * image.height).times do |at|
                points[image.color_at(at)] << at.divmod(image.width).reverse unless image.tile_see_through_at?(at)
              end
              points.map { |color, drawn| [@art.paint_place(color), bit_rows(drawn, column)] }
            end

            # The bytes of one record of a table of cells: where across and down, the colour's
            # place, where its rows are from the table's start (two bytes), and the rows' stride
            # and height.
            PAINT_RECORD_BYTES = 7
            # The most bytes one table of cells holds: it is read with one bank of the cartridge in
            # view, and a bank holds 16384 bytes.
            PAINT_TABLE_BYTES = 8192

            # +paints+ as the tables rt_paint_records reads, a list of [how many records, the table].
            def paint_record_tables(paints)
              tables = [[]]
              bytes = 0
              held = {}
              paints.each do |paint|
                added = PAINT_RECORD_BYTES + (held.key?(paint.rows.bytes) ? 0 : paint.rows.bytes.length)
                if bytes + added > PAINT_TABLE_BYTES
                  tables << []
                  held = {}
                  bytes = 0
                  added = PAINT_RECORD_BYTES + paint.rows.bytes.length
                end
                held[paint.rows.bytes] = true
                tables.last << paint
                bytes += added
              end
              tables.reject(&:empty?).map { |table| [table.length, paint_record_table(table)] }
            end

            # The records of +paints+, then their rows, each picture of rows kept once.
            def paint_record_table(paints)
              rows = []
              rows_at = {}
              records = paints.flat_map do |paint|
                at = rows_at[paint.rows.bytes] ||= ((paints.length * PAINT_RECORD_BYTES) + rows.length).tap do
                  rows.concat(paint.rows.bytes)
                end
                [paint.x, paint.y, paint.color, at & 0xFF, at >> 8, paint.rows.stride, paint.rows.height]
              end
              drawing_table("paint records", 1, records + rows, banked: true)
            end

            # The Color's one background layer, numbered for SceneryWrites#emit_put_up_keeping_cells
            BACKGROUND_LAYER = 0

            # A background goes up as its grid, or as a map bigger than the grid (Runtime::BigMaps),
            # with the view at its corner even when its grid is up already (Runtime::Picture's
            # rt_background_put_up_unscrolled), and then where the game has it scrolled
            # (#emit_writes_on_put_up). A big map that is then scrolled goes up with no view worked
            # out (#big_put_up_routine).
            #
            # +again+ for a line that can run more than once (#put_up_again?): the cells the game changed stay,
            # through rt_background_put_up_kept, or for a big map the game changes, its copy in memory
            # (#changed_big_place) copied in the first time alone (SceneryWrites#emit_put_up_keeping_cells).
            #
            # +as_shown+ for the scenery every screen shows put back as a scene takes over: it shows the map the
            # game last handed it, and the cells the game changed, as the interpreter's picture never stopped
            # showing them (#emit_for_map_shown, #keeps_cells_on_arrival?).
            def background_put_up(bg, again: false, as_shown: false)
              return bar_put_up(bg, again: again) if bg.bar?

              emit_tile_room(tile_room(bg)) if bg.several_sets? # up as declared: its first area

              emit_bends_shown(bg)
              if big?(bg)
                big_put_up_again(bg, again, as_shown)
              elsif again || as_shown
                kept = again || keeps_cells_on_arrival?(bg)
                emit_for_map_shown(bg) do |which|
                  emit_tile_room(tile_room(bg, which)) if bg.several_sets? && which.positive? # ...or the shown map's
                  runtime_call(kept ? "rt_background_put_up_kept" : "rt_background_put_up_unscrolled", [Build.int(grid_of(bg, which))])
                end
              else
                runtime_call("rt_background_put_up_unscrolled", [Build.int(grid_of(bg))])
              end
              emit_writes_on_put_up(bg)
            end

            # A background of several maps put up again keeps the map the game handed it, as the interpreter keeps
            # it (Reference#put_up_background). Which map that is, is the number the game's own frame boundary
            # writes as it hands the map over (the second of Nodes::Background#choice, the map really in the
            # cells), so the put-up asks that and not the runtime: the runtime keeps only the grid its layer holds,
            # and grids are shared between backgrounds and not numbered by map. The block writes the put-up of map
            # number +which+; a background of one map writes its first alone.
            def emit_for_map_shown(bg)
              return yield(0) if bg.every_map.one?

              shown = Nodes::Background.map_in_cells_var(bg.name)
              done = fresh("map_shown")
              (1...bg.every_map.length).each do |which|
                other = fresh("not_map_shown")
                jump_unless(Build.binop(:==, Build.var_ref(shown), Build.int(which)), other)
                yield which
                @asm.jump(done)
                @asm.label(other)
              end
              yield 0
              @asm.label(done)
            end

            # A big map put up: as declared, or as the map shown for a line that runs again or one put back as a
            # scene takes over (+as_shown+); its copy in memory kept from the first put-up of a line that runs
            # again, for one the game changes.
            def big_put_up_again(bg, again, as_shown)
              return big_put_up(bg, 0, "rt_big_put_up") unless again || as_shown
              return emit_for_map_shown(bg) { |which| big_put_up(bg, which, "rt_big_put_up") } unless cells_changed?(bg)
              # Written once in the program's own lines, it went up and was copied in as the game started, so put
              # back as a scene takes over its copy already holds the cells the game changed. A line that runs
              # again notes its first copy (SceneryWrites#emit_put_up_keeping_cells).
              return emit_big_put_up_from_memory(bg) if bg.parent&.kind == :program

              emit_put_up_keeping_cells(bg, BACKGROUND_LAYER) do |kept|
                kept ? emit_big_put_up_from_memory(bg) : emit_big_first_put_up(bg)
              end
            end

            # The first put up of a big map the game changes: as the map shown, or from its copy
            # where a change before the line made one (#keep_big_cell_before_line).
            def emit_big_first_put_up(bg)
              made = @kept_before_line[bg] or return emit_big_put_up_as_shown(bg)

              plain = fresh("no_copy_made")
              done = fresh("first_put_up_done")
              emit_jump_on_flag(made, :z, plain)
              emit_big_put_up_from_memory(bg)
              @asm.jump(done)
              @asm.label(plain)
              emit_big_put_up_as_shown(bg)
              @asm.label(done)
            end

            def emit_big_put_up_as_shown(bg) = emit_for_map_shown(bg) { |which| big_put_up(bg, which, "rt_big_put_up") }

            # A big map the game changes put up from its copy in memory, as the map shown.
            def emit_big_put_up_from_memory(bg)
              emit_for_map_shown(bg) do |which|
                runtime_call(big_put_up_routine(bg), [Build.int(changed_big_map(bg, which))])
              end
            end

            # Whether any of a background's maps is bigger than the Color's grid of 32×32 cells.
            def big?(bg)
              bg.every_map.any? do |map|
                cols, rows = TileMap.size_of(map)
                cols > Art::GRID_CELLS || rows > Art::GRID_CELLS
              end
            end

            # A row bent no further than this shows the screen's own columns of a big map and no
            # other, wherever the view is: not a pixel before its first, and at most a pixel past
            # its last.
            BENDS_IN_SCREEN_COLUMNS = 0..1

            # Does a row of the background bend (RowBends) past the columns the screen can show?
            # A bend the build cannot prove stays in them counts.
            def bent?(bg)
              bend = @plan.row_bends.bend_for(bg.name)
              return false unless bend

              rows = 0..(Console::GBCHardware::SCREEN_HEIGHT - 1)
              offsets = bend_ranges.range_of_value(bend.offset) { |name| rows if name == bend.row }
              !NumberRanges.inside?(offsets, BENDS_IN_SCREEN_COLUMNS)
            end

            # The plan's ranges (LoweringPlan#number_ranges), with nothing proved of a bend's row:
            # the lowering writes it, and no statement of the program does.
            def bend_ranges
              @program.cached(:gbc_bend_ranges) do
                written = @plan.game_loops.flat_map { |node| @plan.console_loop(node).variables }
                NumberRanges.new(@program, also_whole: written + @plan.row_bends.bends.map(&:row))
              end
            end

            # The number of a big map the game changes, kept at its place in work memory.
            def changed_big_map(bg, which)
              cols, rows = TileMap.size_of(bg.every_map.fetch(which))
              @art.big_map_in_memory(cols, rows, changed_big_place(bg), repeats: !bg.streams?, bent: bent?(bg))
            end

            # A background's map number +which+ kept whole, for a background one of whose maps is
            # bigger than the grid (GBC::Art#big_map): every map of it is kept that way. A background
            # whose maps all fit a grid of 64 cells and are of one size comes round past its edges, as
            # the interpreter's grid does (Reference#paint_background_window); any other stops at
            # its own edge (IR::TileMap.streams?).
            def big_map_of(bg, which = 0)
              @big_maps ||= {}
              @big_maps[[bg, which]] ||= begin
                refuse_background!(bg)
                cells = bg.every_map.fetch(which).map do |row|
                  Array(row).map { |tile| tile.nil? || tile.negative? ? nil : placed_cell_of(bg, tile, tile_room(bg, which)) }
                end
                @art.big_map(cells, repeats: !bg.streams?, bent: bent?(bg))
              end
            end

            # A status bar goes up into the console's window (Runtime::Picture#emit_bar), at the row
            # it was declared with until it is placed (Reference#bar_top_shown), and covering sprites
            # as that bar was last set to (IR::SceneHandover#bar_covers_on_put_up). The setting is kept
            # only where a reachable `covers_sprites =` sets it (#bar_covers_sprites?).
            #
            # +again+ for a line that can run more than once: the cells the game changed stay (rt_bar_put_up_kept).
            def bar_put_up(bar, again: false)
              top = bar.bar_top.clamp(0, Console::GBCHardware::SCREEN_HEIGHT)
              if again
                emit_for_map_shown(bar) { |which| runtime_call("rt_bar_put_up_kept", [Build.int(grid_of(bar, which)), Build.int(top)]) }
              else
                runtime_call("rt_bar_put_up", [Build.int(grid_of(bar)), Build.int(top)])
              end
              covers = @handover.bar_covers_on_put_up(bar)
              emit_store_bar_covers(covers) if covers && bar_covers_sprites?
              emit_writes_on_put_up(bar)
            end

            # Reference#exec_place_bar.
            def emit_place_bar(node)
              return unless declared_background!(node).bar? # one that is not a status bar has no top to place

              emit_store_bar_covers(node.covers) if node.covers
              emit_bar_placed_on(node, nil)
            end

            # The window's top row (there is one window, whichever bar it shows).
            def emit_bar_placed_on(node, _bar) = runtime_call("rt_place_bar", [node.top])

            # The runtime's one setting for whether the bar shown covers sprites, set to +covers+.
            def emit_store_bar_covers(covers)
              emit_low_byte_in_a(covers)
              @asm.load([@memory[Runtime::Picture::BAR_COVERS]], :a)
            end

            def emit_scroll_background(node)
              declared_background!(node)
              emit_scroll_background_on(node, nil)
            end

            # The one background's view (there is one layer, whichever background it holds).
            def emit_scroll_background_on(node, _bg)
              unless_painted_screen_up { runtime_call("rt_background_scroll", [node.x, node.y]) }
            end

            # The console has one pair of scroll registers, which a painted screen is shown
            # through too. So while one is up, a background's scroll is left alone: the background
            # goes up again at the place the game holds for it when its screen comes back
            # (IR::SceneHandover#writes_on_put_up).
            def unless_painted_screen_up
              return yield unless screen_modes.crosses_display_systems?

              skip = fresh("scroll_painted")
              @asm.load(:a, [@memory[Runtime::Paint::SCREEN_KIND]])
              @asm.cp_a(Runtime::Paint::PAINTED)
              @asm.jump(:z, skip)
              yield
              @asm.label(skip)
            end

            def declared_background!(node)
              @backgrounds.fetch(node.name) { raise LoweringError, "#{node.kind} of undeclared background #{node.name.inspect}" }
            end

            # A line that changes a background by name, for a name declared in several scenes: each
            # declaration has tiles, maps and colours of its own, and the line means the one on the
            # screen up (Reference#background_up). So the line's code is written once for each
            # declaration, each part run only while its scene is the one running — a compare a
            # declaration. Every other background gets its one declaration and no compare.
            def each_declaration(node)
              declared = declarations_in_several_scenes[node.name]
              return yield(declared_background!(node)) unless declared

              declared.each do |bg|
                next yield(bg) unless bg.scene
                next unless @scenes.key?(bg.scene) # a scene nothing hands over to is never up

                other = fresh("next_scene")
                jump_unless(Build.binop(:==, Build.var_ref(@scene), Build.int(@scenes.fetch(bg.scene))), other)
                yield bg
                @asm.label(other)
              end
            end

            # #each_declaration for a change to the cells or the map, which is made only while the
            # background's scene is up where the line can run with another up
            # (SceneryWrites#emit_while_change_shows). A name of several declarations is tested
            # already, one scene at a time.
            def each_declaration_changed(node, &)
              return each_declaration(node, &) if declarations_in_several_scenes[node.name]

              bg = declared_background!(node)
              emit_while_change_shows(bg) { yield bg }
            end

            # Each background name declared in several scenes, and its declarations, worked out once.
            def declarations_in_several_scenes
              @declarations_in_several_scenes ||= Stacking.names_in_several_scenes(background_declarations).to_h do |name|
                [name, background_declarations.select { |bg| bg.name == name }]
              end
            end

            # The most scenes one byte tells apart: they are numbered from nought, and "no scene"
            # is -1, whose low byte is 255.
            MOST_SCENES_A_BYTE_TELLS = 255

            # SceneryWrites#emit_while_scene_up comparing one byte of the scene's number, the low
            # one, which is first in memory whether the variable is kept whole or narrow.
            def emit_while_scene_up(scene)
              number = @plan.scenes[scene] or return
              return super if @plan.scenes.size > MOST_SCENES_A_BYTE_TELLS

              down = fresh("scene_down")
              @asm.load(:a, [kept_place_of(@scene)])
              @asm.cp_a(number)
              @asm.jump(:nz, down)
              yield
              @asm.label(down)
            end

            # Reference#exec_show_map: the background handed map number +which+ whole, as it was
            # declared — its grid put up — and a number naming no map leaves it as it is. A number
            # written in the program is looked up here; one worked out as the game runs, in a table
            # of the maps' grids.
            #
            # A background bigger than the grid hands over its map kept whole (#big_map_of) and keeps
            # its view where it is (Runtime::BigMaps's rt_big_show).
            def emit_show_map(node) = each_declaration_changed(node) { |bg| emit_show_map_for_declaration(bg, node) }

            def emit_show_map_for_declaration(bg, node)
              forget = -> { emit_forget_kept_cells(bg) } # the map named replaces the cells changed
              # The line puts up the map named last (#emit_for_map_shown): nothing shows before it.
              emit_change_where_up(bg, forget) do
                next emit_show_changed_big_map(bg, node) if big?(bg) && cells_changed?(bg)

                emit_show_map_call(bg, node)
              end
            end

            def emit_show_map_call(bg, node)
              emit_area_room(bg, node.which) if bg.several_sets? && @plans_background_rooms

              routine = if bg.bar? then "rt_bar_show"
                        elsif big?(bg) then "rt_big_show"
                        else "rt_background_put_up"
                        end
              grids = bg.every_map.each_index.map { |which| big?(bg) ? big_map_of(bg, which) : grid_of(bg, which) }
              known = folded(node.which)
              return (runtime_call(routine, [Build.int(grids.fetch(known))]) if known.between?(0, grids.length - 1)) if known

              table = drawing_table("map_grids", 1, grids)
              past = fresh("past_the_map")
              value(node.which)
              @asm.load(:a, :b)
              @asm.or_a(:c)
              @asm.or_a(:d)
              @asm.jump(:nz, past) # below nought, or far past the maps
              @asm.load(:a, :e)
              @asm.cp_a(grids.length)
              @asm.jump(:nc, past)
              @asm.load(:hl, table)
              @asm.load(:d, 0)
              @asm.add_hl(:de)
              @asm.load(:a, [:hl])
              @asm.load(:e, :a)
              2.times { @asm.push(:de) } # the grid's number, as a four-byte argument
              @asm.call(routine)
              @asm.add_sp(4)
              @asm.label(past)
            end

            # ...a big background the game changes: the map named copied in as declared and handed
            # over, by number, and a number naming none leaves it as it is.
            def emit_show_changed_big_map(bg, node)
              which = keep_step_local(:map)
              value(node.which)
              store(which)
              bg.every_map.each_index do |at|
                other = fresh("not_map")
                jump_unless(Build.binop(:==, Build.var_ref(which), Build.int(at)), other)
                big_put_up(bg, at, "rt_big_show")
                @asm.label(other)
              end
            end

            # Reference#exec_camera: the view moved over the painted picture. The picture is the
            # screen's size, the console's grid of tiles holding it with nothing past its edge, so
            # the grid is scrolled (Runtime::Picture's rt_background_scroll), and black shows past
            # the picture, as the interpreter shows it.
            def emit_camera(node) = runtime_call("rt_background_scroll", [node.x, node.y])

            # A background bent row by row (Reference#exec_scroll_rows): a standing declaration,
            # gathered up front (#bends). Its rows are worked out at every frame boundary
            # (#emit_bends), and shown while its background is up (#emit_bends_shown).
            def emit_scroll_rows(_node) = nil

            # Reference#work_out_bends, where the pass's wait ends: every bend's, whichever
            # background is up, as the interpreter works every one out, in the order every lowering
            # works them out in (BendSchedule). Each row of the screen, its number in the bend's
            # variable, the bend's own steps, and how far along it sits kept in the bend's table for
            # the frame after (#bend_table). +painting+ is the interpreter painting a game that never
            # waits, row by row (Reference#bend_offset_at), which leaves each variable at the last row
            # painted rather than past it.
            def emit_bends(painting: false)
              @painting_bends = painting
              emit_bends_worked_out
            ensure
              @painting_bends = false
            end

            # Rows +first+ to +past+ - 1 of +bend+: the first in its variable, its steps, the row
            # kept, and on to the next until the last, leaving the variable at +past+. A single row
            # leaves it at that row.
            #
            # The row is a loop's variable below +past+, which the game's block reads and never
            # writes (`row += 3` there works on a copy), so what reads it is worked a byte wide
            # (SmallNumbers) and it steps in one.
            def emit_bend_rows(bend, first, past)
              row = fresh("bend_row")
              statement(Build.set(bend.row, first))
              @asm.label(row)
              with_index_below(bend.row, past) do
                bend.body.each { |child| statement(child) }
                emit_store_row_offset(bend)
              end
              return if past - first == 1

              @asm.load(:hl, kept_place_of(bend.row))
              @asm.inc([:hl])
              @asm.load(:a, [:hl])
              @asm.cp_a(past)
              @asm.jump(:c, row)
              emit_note_bend_worked(bend)
            end

            # The rows' loop stops with the variable at the height; a game that never waits leaves
            # it at the last row painted.
            def emit_row_variable_set(bend, height)
              statement(Build.set(bend.row, height - 1)) if @painting_bends
            end

            def bend_screen_height = Console::GBCHardware::SCREEN_HEIGHT

            # The game's bends (RowBends): the last a background is given, in the order the
            # backgrounds were first bent.
            def bends = @plan.row_bends.bends

            # The line interrupt reads a bend's table with whatever bank it finds in view, so in a
            # game that switches banks the tables are asked for before the game's own variables and
            # lists, which could push them out of the half always in view.
            def keep_bend_tables
              bends.each { |bend| bend_table(bend) } if @memory.switches_banks?
            end

            # Where a bend's rows are kept as a pass works them out: a byte for each row of the screen.
            def bend_table(bend)
              @bend_tables ||= {}
              @bends_may_differ ||= @memory.reserve(Runtime::Picture::BENDS_MAY_DIFFER, 1, always_in_view: true) if notes_bend_worked?(bend)
              @bend_tables[bend.background] ||= @memory.reserve("the bend of #{bend.background.inspect}", Console::GBCHardware::SCREEN_HEIGHT,
                                                            always_in_view: true)
            end

            # Whether a pass notes that it worked +bend+ out (BENDS_MAY_DIFFER): its rows can
            # differ from the pass before's, and the game changes cells, which alone can hold the
            # upload past the blank.
            def notes_bend_worked?(bend) = sets_cells? && !@plan.row_bends.same_every_pass?(bend)

            # The row in the bend's variable kept in its table: the low byte of how far along, which
            # is all of the answer that is shown, so the offset is worked out that wide.
            def emit_store_row_offset(bend)
              emit_low_byte_in_a(bend.offset)
              @asm.load(:e, :a)
              @asm.load(:a, [kept_place_of(bend.row)]) # its low byte: rows are below the screen's height
              @asm.load(:l, :a)
              @asm.load(:h, 0)
              @asm.load(:bc, bend_table(bend))
              @asm.add_hl(:bc)
              @asm.load([:hl], :e)
            end

            # Once a pass for a bend that can differ, after its rows.
            def emit_note_bend_worked(bend)
              return unless notes_bend_worked?(bend)

              @asm.load(:a, 1)
              @asm.load([@memory[Runtime::Picture::BENDS_MAY_DIFFER]], :a)
            end

            # Reference#bend_offset_at: a background is drawn with its own bend, or flat when it has
            # none, so the background going up sets which table the rows are shown from
            # (Runtime::Picture's rt_bends_on), or that none is (rt_bends_off) — +bg+ nil for no
            # background at all. A game that bends nothing sets neither.
            def emit_bends_shown(bg)
              return if bends.empty?

              bend = bg && @plan.row_bends.bend_for(bg.name)
              return @asm.call("rt_bends_off") unless bend

              @asm.load(:hl, bend_table(bend))
              @asm.call("rt_bends_on")
            end

            # Reference#exec_set_tile_block: its cells one by one, as its children write them.
            def emit_set_tile_block(node)
              bg = declared_background!(node) unless declarations_in_several_scenes[node.name]
              emit_block_while_change_shows(bg) { node.children.each { |child| statement(child) } }
            end

            # A counted loop of cells at a column and a row it steps (IR::StepsBesideTurn, from
            # `360.times { |i| field.set_tile i % 20, i / 20, "." }`), for a game on the shadow of
            # its map (#shadow_map?): the cells it changes, as #emit_stepped_cells writes them.
            SteppedCells = Data.define(:grid, :tile_byte, :colour_byte, :size, :turns, :up, :column, :row)

            # The cells +node+, a loop counted down for +turns+ turns, changes as a place stepped
            # through the shadow, or nil when it is not that loop. It is that loop where each of its
            # statements but the two that step the column and the row changes a cell of one
            # background, a plain tile, at the stepped column and row, and nothing else in a turn
            # could move the grid or call anything: a scroll, a layer, a call or a wait is a
            # statement of its own, and so is a cell shown now, one held or one picked as the game
            # runs. The cells must all be on the map, so none is written to a place it does not
            # have. Any other loop changes each cell where its place is worked out.
            def stepped_cells_in(node, turns)
              return unless shadow_map? && node.count.kind == :int
              # A loop that stops itself or jumps out writes only some of its cells.
              return unless node.stop_when.kind == :int && node.stop_when.value.zero?
              return if LoopJumps.jumps_in?(node)

              stepped = StepsBesideTurn.stepped_by(node)
              cells = node.children[0...-2] if stepped
              if stepped.nil? && (size = power_of_two_width_of(node))
                stepped = StepsBesideTurn::Stepped.new(column: nil, row: nil, size: size)
                cells = node.children
              end
              return unless cells&.any? && cells.all? { |cell| stepped_cell?(cell, stepped, node.index) }
              return unless cells.map(&:name).uniq.one? && !declarations_in_several_scenes[cells.first.name]

              bg = declared_background!(cells.first)
              return if bg.bar? || big?(bg) || !maps_of_one_size?(bg)

              refuse_background!(bg, as_grid: true)
              return unless cells.all? { |cell| cell.tile && cell.tile >= 0 && cell.tile < bg.tiles.length }

              columns, rows = map_size_of(bg)
              return unless stepped.size <= columns && (turns - 1) / stepped.size < rows

              cell = grid_cell_of(bg, cells.last.tile)
              SteppedCells.new(grid: Console::GBCHardware::TILE_MAP0, tile_byte: cell & 0xFF, colour_byte: cell >> 8,
                               size: stepped.size, turns: turns, up: @memory[Runtime::Picture::GRID_UP],
                               column: stepped.column, row: stepped.row)
            end

            # The width of a loop whose cells are written at `i % n` and `i / n` (or the mask
            # `i & (n - 1)` and shift `i >> k`) for a power of two n, which IR::StepsBesideTurn
            # leaves to the lowerings: the first cell's, or nil.
            def power_of_two_width_of(node)
              first = node.children.first
              return unless first&.kind == :set_tile && first.col.kind == :binop && first.col.rhs.kind == :int

              width = first.col.op == :% ? first.col.rhs.value : first.col.rhs.value + 1
              width if %i[% &].include?(first.col.op) && width >= 2 && ConstantDivisor.shift_bits(width)
            end

            # A cell of the stepped loop at its column and row: the variables it steps, or, for a
            # width that is a power of two, the turn number taken as a remainder and a quotient.
            def stepped_cell?(cell, stepped, index)
              return false unless cell.kind == :set_tile && !cell.picked? && !cell.now && !cell.held

              if stepped.column
                cell.col.kind == :var_ref && cell.col.name == stepped.column &&
                  cell.row.kind == :var_ref && cell.row.name == stepped.row
              else
                power_of_two_place?(cell.col, cell.row, index, stepped.size)
              end
            end

            def power_of_two_place?(col, row, index, size)
              turn = ->(node) { node.kind == :var_ref && node.name == index }
              bits = ConstantDivisor.shift_bits(size)
              column = col.kind == :binop && turn.(col.lhs) && col.rhs.kind == :int &&
                       ((col.op == :% && col.rhs.value == size) || (col.op == :& && col.rhs.value == size - 1))
              shifted = row.kind == :binop && turn.(row.lhs) && row.rhs.kind == :int &&
                        ((row.op == :>> && row.rhs.value == bits) || (row.op == :/ && row.rhs.value == size))
              column && shifted
            end

            # The cells of a stepped loop (SteppedCells), stored straight into the shadow of the
            # map with its place kept in HL for the whole loop, so a cell is a few stores and a step
            # and no queue entry. Nothing else runs between the loop's turns, so no register is
            # needed for anything but the loop, and no variable is read while the shadow's bank is
            # in view in place of the game's.
            #
            # A row is a run of cells from column nought to the wrap (`size`), and a half row of 16
            # cells is what the blank's copy takes (Runtime::Picture#emit_shadow_dirty), so a run is
            # marked as it ends: its first half row, and its last when that is another. The marks
            # are made after the run's stores, so a blank taken between two turns copies only whole
            # runs. The last run is shorter than the rest where the turns do not fill the last row.
            def emit_stepped_cells(cells)
              h = Console::GBCHardware
              picture = Runtime::Picture
              full_rows, tail = cells.turns.divmod(cells.size)
              @asm.load(:a, 0xFF)
              @asm.load([cells.up], :a) # the grid is no longer the one declared
              @asm.load(:a, picture::SHADOW_BANK)
              @asm.load_high(h::SVBK, :a)
              @asm.load(:hl, cells.grid + picture::SHADOW_OFFSET)
              @asm.load(:b, cells.tile_byte)
              @asm.load(:c, cells.colour_byte)
              emit_stepped_full_rows(cells, full_rows) if full_rows.positive?
              if tail.positive?
                if full_rows.positive? && cells.size < 32
                  @asm.load(:de, 32 - cells.size)
                  @asm.add_hl(:de)
                end
                emit_stepped_run(cells, tail)
              end
              @asm.load(:a, 1)
              @asm.load_high(h::SVBK, :a) # the game's bank back
            end

            def emit_stepped_full_rows(cells, rows)
              again = fresh("stepped_row")
              next_row = fresh("stepped_next_row")
              last_run_end = cells.grid + Runtime::Picture::SHADOW_OFFSET + ((rows - 1) * 32) + cells.size
              @asm.label(again)
              emit_stepped_run(cells, cells.size)
              @asm.load(:a, :l)
              @asm.cp_a(last_run_end & 0xFF)
              @asm.jump_relative(:nz, next_row)
              @asm.load(:a, :h)
              @asm.cp_a(last_run_end >> 8)
              done = fresh("stepped_rows_done")
              @asm.jump_relative(:z, done)
              @asm.label(next_row)
              if cells.size < 32
                @asm.load(:de, 32 - cells.size)
                @asm.add_hl(:de)
              end
              @asm.jump(again)
              @asm.label(done)
            end

            # +length+ cells from the one HL is at, the first at column nought, stored and marked.
            # Leaves HL just past the last.
            def emit_stepped_run(cells, length)
              store = fresh("stepped_cell")
              @asm.label(store)
              @asm.load([:hl], :b) # the tile
              @asm.set(3, :h) # the colours are 0x800 on from the tiles
              @asm.load([:hl], :c)
              @asm.res(3, :h)
              @asm.inc(:hl)
              @asm.load(:a, :l)
              @asm.and_a(31)
              @asm.cp_a(length) unless length == 32 # a whole row ends where the low five bits wrap to nought
              @asm.jump_relative(:nz, store)
              @asm.push(:hl)
              @asm.load(:de, (0x10000 - length) & 0xFFFF)
              @asm.add_hl(:de)
              @asm.call("rt_shadow_mark")
              @asm.pop(:hl)
              if (length - 1) >= 16
                @asm.push(:hl)
                @asm.dec(:hl)
                @asm.call("rt_shadow_mark")
                @asm.pop(:hl)
              end
              @asm.load(:c, cells.colour_byte) # the mark used C
            end

            # Reference#exec_set_tile: one cell of the background given another of its tiles — or
            # none, the backdrop — written into the console's grid (Runtime::Picture's
            # rt_background_cell), and a cell off the map changing nothing. Its maps must be one size,
            # so the edge is the same whichever is showing.
            #
            # A big map's cell is changed where the map is kept while it is up (Runtime::BigMaps's
            # rt_big_set).
            #
            # A tile picked as the program runs is a cell read from a table by the number
            # (#emit_set_picked_tile_on), and one picked by a number known now is that tile
            # (IR::PickedTile.written).
            def emit_set_tile(node)
              if node.picked? && (number = folded(node.picked_by))
                written = PickedTile.written(node, number)
                return written && emit_set_tile(written)
              end
              if node.picked?
                return each_declaration_changed(node) { |bg| emit_set_picked_tile_on(bg, node) }
              end

              each_declaration_changed(node) do |bg|
                # A tile only another scene's declaration of this name has, from a line written for
                # that scene: this declaration's part of the line writes nothing.
                next unless node.tile.nil? || node.tile.negative? || node.tile < bg.tiles.length

                tile = node.tile
                cell = tile.nil? || tile.negative? ? 0 : grid_cell_of(bg, tile)
                keep = -> { keep_cell_before_line(bg, node.col, node.row, Build.int(cell)) }
                emit_change_where_up(bg, keep) { emit_set_tile_for_declaration(bg, node) }
              end
            end

            def emit_set_tile_for_declaration(bg, node)
              tile = node.tile
              cell = Build.int(tile.nil? || tile.negative? ? 0 : grid_cell_of(bg, tile))
              return runtime_call("rt_big_set", [node.col, node.row, cell]) if big?(bg)

              refuse_background!(bg, as_grid: true)
              return emit_cell_change(node, bg, cell) unless node.now

              shown = @memory[Runtime::Picture::CELL_SHOWN_NOW]
              @asm.load(:hl, shown)
              @asm.inc([:hl])
              emit_cell_change(node, bg, cell)
              @asm.load(:hl, shown)
              @asm.dec([:hl])
            end

            # The two bytes the console's grid holds for a cell of +bg+ showing its tile +tile+: the
            # tile's number in video memory, low byte, then its colours and its bank of video memory.
            def grid_cell_of(bg, tile)
              number, palette = background_tile_named(bg.tiles.fetch(tile), bg, tile_room(bg))
              colours = palette | (number >= 256 ? Console::GBCHardware::ATTR_TILE_BANK : 0)
              colours |= Console::GBCHardware::ATTR_IN_FRONT if cell_in_front?(bg, tile)
              (number & 0xFF) | (colours << 8)
            end

            # The cell of +bg+'s map showing tile +tile+, [tile number, palette, in front]: the third true where
            # the tile is one of the background's in front of the sprites (Nodes::Background#in_front).
            def placed_cell_of(bg, tile, room) = [*background_tile_named(bg.tiles.fetch(tile), bg, room), cell_in_front?(bg, tile)]

            def cell_in_front?(bg, tile) = bg.in_front&.include?(tile) || false

            # A tile picked as the game runs (Nodes::SetTile#picked_by) is a cell read from a table, as a
            # console's own game writes its text: the number, less the one the list starts at, is a
            # place in a table of the cells those tiles show, kept in a bank of the cartridge of its
            # own. So the cost of a cell is the same however many tiles the number can pick, where the
            # tests IR::PickedTile writes cost a test for each halving and a change of its own for each
            # tile, in the code. A number that stands for no tile reads PickedTile::NO_CELL, and the cell is
            # left alone, as is a tile only another scene's background of the name has.
            #
            # A status bar's text is many such cells a pass, so the cell is worked out in the
            # registers: the place checked against the table's length a byte or two at a time where
            # the number is proven that small, the cell read into DE, and, where the column and row
            # are written in the program or the row is and the column is a byte, the cell's place in
            # the grid known now, as a cell given a tile by name is (#emit_cell_change).
            def emit_set_picked_tile_on(bg, node)
              cells = PickedTile.words(node) { |tile| grid_cell_of(bg, tile) if !tile.negative? && tile < bg.tiles.length } or return

              table = picked_cells_table(cells)
              outside = fresh("picked_cell_outside")
              emit_picked_place_in_de(node, cells.length, outside)
              emit_banked_word_at_de(table)
              if cells.include?(PickedTile::NO_CELL)
                @asm.load(:a, :e)
                @asm.and_a(:d)
                @asm.inc(:a) # 0xFF in both bytes, NO_CELL, comes round to nought
                @asm.jump(:z, outside)
              end
              keep = lambda do
                cell = Build.var_ref(keep_step_local(:picked_cell_kept))
                store(cell.name)
                keep_cell_before_line(bg, node.col, node.row, cell)
              end
              emit_change_where_up(bg, keep) { emit_picked_cell_change(bg, node) }
              @asm.label(outside)
            end

            # DE = +node+'s number less the one its list starts at, and a jump to +outside+ when that
            # is not a place in a list of +count+. A number proven to be a byte or two is read and
            # checked that wide; any other is checked whole, a place below nought being a number
            # above the list's length once its sign is not counted.
            def emit_picked_place_in_de(node, count, outside)
              from = node.picks_from
              if proven_within?(node.picked_by, 0..0xFF) && from.between?(0, 0xFF)
                emit_low_byte_in_a(node.picked_by)
                unless from.zero?
                  @asm.sub_a(from)
                  @asm.jump(:c, outside)
                end
                # A byte's place is in a list of more than 255 whatever it is.
                if count <= 0xFF && !proven_within?(node.picked_by, from..(from + count - 1))
                  @asm.cp_a(count)
                  @asm.jump(:nc, outside)
                end
                @asm.load(:e, :a)
                return @asm.load(:d, 0)
              end

              value(node.picked_by)
              unless from.zero?
                [[:e, 0], [:d, 1], [:c, 2], [:b, 3]].each do |register, i|
                  @asm.load(:a, register)
                  i.zero? ? @asm.sub_a((from >> (8 * i)) & 0xFF) : @asm.sbc_a((from >> (8 * i)) & 0xFF)
                  @asm.load(register, :a)
                end
              end
              @asm.load(:a, :b)
              @asm.or_a(:c)
              @asm.jump(:nz, outside)
              @asm.load(:a, :e)
              @asm.sub_a(count & 0xFF)
              @asm.load(:a, :d)
              @asm.sbc_a((count >> 8) & 0xFF)
              @asm.jump(:nc, outside)
            end

            # DE = the two-byte entry DE places into +table+, kept in a bank of its own (rt_far_word).
            def emit_banked_word_at_de(table)
              @asm.sla(:e)
              @asm.rl(:d)
              @asm.load(:hl, table)
              @asm.add_hl(:de)
              @asm.load_bank_of(:a, table)
              @asm.call("rt_far_word")
              @reads_far_words = true
            end

            # A cell of +bg+ given the grid cell in DE, where +node+ says. A place written in the program
            # is found as #emit_cell_change finds it; any other is worked out by the routine, the cell
            # kept while it is (#emit_worked_out_cell_change).
            def emit_picked_cell_change(bg, node)
              unless big?(bg)
                refuse_background!(bg, as_grid: true)
                row = folded(node.row)
                col = folded(node.col)
                # On maps of different sizes the cell is kept while the map up is asked (#emit_worked_out_cell_change).
                if (row && (col || byte_column?(node.col)) || byte_place?(node)) && maps_of_one_size?(bg)
                  return emit_cell_shown_when(node) do
                    cols, rows = map_size_of(bg)
                    routine = bg.bar? ? "rt_bar_cell" : "rt_background_cell"
                    grid = bg.bar? ? Console::GBCHardware::TILE_MAP1 : Console::GBCHardware::TILE_MAP0
                    next emit_cell_at_known_place(routine, grid, col, row, [cols, rows], :de) if row && col
                    next emit_cell_at_known_row(routine, grid, node.col, row, [cols, rows], :de) if row

                    emit_cell_at_byte_place(routine, grid, node, [cols, rows], :de)
                  end
                end
              end

              cell = Build.var_ref(keep_step_local(:picked_cell))
              store(cell.name)
              emit_worked_out_cell_change(bg, node, cell)
            end

            # The cell change the block writes, shown on the frame being drawn where +node+ asks for it.
            def emit_cell_shown_when(node)
              shown = (@memory[Runtime::Picture::CELL_SHOWN_NOW] if node.now)
              if shown
                @asm.load(:hl, shown)
                @asm.inc([:hl])
              end
              yield
              return unless shown

              @asm.load(:hl, shown)
              @asm.dec([:hl])
            end

            # The label of a banked table of +cells+, one kept for every line that picks from the same
            # cells. A game writes a line of text from a line of Ruby for each letter, or a port's
            # screen changes many cells told by one slot, so a table for each line would be a table of
            # every told cell for each: a few hundred bytes of the banks a line. The tables are only
            # read, so two lines can read one. It is looked for among the tables this try still holds,
            # since a routine measured and thrown away (Lowering#bytes_of) takes its tables with it.
            def picked_cells_table(cells)
              kept = @drawing_tables.find { |table| table.banked && table.bytes == 2 && table.label.start_with?("picked_cells ") && table.entries == cells }
              kept ? kept.label : drawing_table("picked_cells", 2, cells, banked: true)
            end

            # A cell of +bg+ given the grid cell +cell+, a number the game worked out, where +node+ says.
            def emit_worked_out_cell_change(bg, node, cell)
              return runtime_call("rt_big_set", [node.col, node.row, cell]) if big?(bg)

              refuse_background!(bg, as_grid: true)
              shown = (@memory[Runtime::Picture::CELL_SHOWN_NOW] if node.now)
              if shown
                @asm.load(:hl, shown)
                @asm.inc([:hl])
              end
              each_shown_map_size(bg) do |cols, rows|
                emit_cell_numbers(node.col, node.row, cols | (rows << 8), cell)
                @asm.call("#{bg.bar? ? 'rt_bar_cell' : 'rt_background_cell'}_taken")
              end
              return unless shown

              @asm.load(:hl, shown)
              @asm.dec([:hl])
            end

            def emit_cell_change(node, bg, cell)
              each_shown_map_size(bg) do |cols, rows|
                routine = bg.bar? ? "rt_bar_cell" : "rt_background_cell" # a status bar's is in the window's grid
                row = folded(node.row)
                grid = bg.bar? ? Console::GBCHardware::TILE_MAP1 : Console::GBCHardware::TILE_MAP0
                col = folded(node.col)
                next emit_cell_at_known_place(routine, grid, col, row, [cols, rows], cell.value) if row && col
                next emit_cell_at_known_row(routine, grid, node.col, row, [cols, rows], cell.value) if row && byte_column?(node.col)
                next emit_cell_at_byte_place(routine, grid, node, [cols, rows], cell.value) if byte_place?(node)

                emit_cell_numbers(node.col, node.row, cols | (rows << 8), cell.value)
                @asm.call("#{routine}_taken")
              end
            end

            # A cell whose column, row and tile are all written in the program: its place in the
            # grid is known now, so nothing of it is worked out or checked as the game runs. A game's
            # lights and arrows are many such cells in one frame. Off the map, it writes nothing.
            # +cell+ is the two bytes, or :de for a cell worked out and held in DE.
            def emit_cell_at_known_place(routine, grid, col, row, (cols, rows), cell)
              return unless col.between?(0, cols - 1) && row.between?(0, rows - 1)

              @asm.load(:hl, grid + (row * 32) + col)
              emit_cell_in_bc(cell)
              @asm.call("#{routine}_at_hl")
            end

            def emit_cell_in_bc(cell)
              return @asm.load(:bc, cell) unless cell == :de

              @asm.load(:b, :d)
              @asm.load(:c, :e)
            end

            # Whether a cell's column can only be a byte from 0 to 255: a number ANDed with a byte, a
            # byte of a table, or a number the build proves stays there (a scrolling text's column the
            # game keeps in a variable), so only its low byte is read and compared with the map's width.
            def byte_column?(col) = byte_valued?(col) || proven_within?(col, 0..0xFF)

            # A cell whose row and tile are written in the program and whose column can only be a
            # byte — a status bar's text, written a cell at a time — has its place worked out here:
            # the row's start in the grid, 32 cells a row, is known now, so only the column is
            # added as the game runs, and the routine is handed the place and the cell. A row off
            # the map writes nothing, and so does a column off it. A cell held in DE (+cell+ :de) is
            # kept on the stack while the column is worked out.
            def emit_cell_at_known_row(routine, grid, col, row, (cols, rows), cell)
              return unless row.between?(0, rows - 1)

              off = fresh("cell_off_the_map")
              @asm.push(:de) if cell == :de
              emit_low_byte_in_a(col)
              @asm.pop(:bc) if cell == :de # a pop moves no flag and leaves A
              @asm.cp_a(cols)
              @asm.jump_relative(:nc, off)
              @asm.load(:e, :a)
              @asm.load(:d, 0)
              @asm.load(:hl, grid + (row * 32))
              @asm.add_hl(:de)
              @asm.load(:bc, cell) unless cell == :de
              @asm.call("#{routine}_at_hl")
              @asm.label(off)
            end

            # Can the column and the row of +node+ only be bytes, both worked out as the game runs
            # (a loop's cells, a column and a row counted from a number)? Where either is written
            # in the program the cases above are cheaper.
            def byte_place?(node) = byte_column?(node.col) && byte_column?(node.row)

            # A cell whose column and row are bytes the game works out: its place in the grid, 32
            # cells a row, is added up in registers, each checked against the map's size, and the
            # routine is handed the place and the cell, as for a place known now
            # (#emit_cell_at_known_row). The 32-bit numbers rt_background_cell reads from quick
            # memory are never written. A cell held in DE (+cell+ :de) is kept on the stack while
            # the place is worked out.
            def emit_cell_at_byte_place(routine, grid, node, (cols, rows), cell)
              off_the_map = fresh("cell_off_the_map")
              dropped_place = fresh("cell_place_dropped")
              @asm.push(:de) if cell == :de
              emit_low_byte_in_a(node.row)
              @asm.cp_a(rows)
              @asm.jump(:nc, off_the_map)
              @asm.load(:l, :a)
              @asm.load(:h, 0)
              5.times { @asm.add_hl(:hl) }
              @asm.push(:hl)
              emit_low_byte_in_a(node.col)
              @asm.cp_a(cols)
              @asm.jump(:nc, dropped_place)
              @asm.load(:e, :a)
              @asm.load(:d, 0)
              @asm.pop(:hl)
              @asm.add_hl(:de)
              @asm.load(:de, grid)
              @asm.add_hl(:de)
              @asm.pop(:bc) if cell == :de
              @asm.load(:bc, cell) unless cell == :de
              @asm.call("#{routine}_at_hl")
              done = fresh("cell_written")
              @asm.jump(done)
              @asm.label(dropped_place)
              @asm.pop(:hl)
              @asm.label(off_the_map)
              @asm.pop(:bc) if cell == :de
              @asm.label(done)
            end

            # A cell's four numbers written where rt_background_cell reads them once it has taken
            # them off the stack, rather than pushed for it to copy: a status bar's text is written
            # a cell at a time, many cells a pass. The column and the row are written whole, the
            # row first if it is worked out, since working one out may use the same quick memory;
            # of the map's size and the cell, numbers written in the program, only the two low
            # bytes are read.
            def emit_cell_numbers(col, row, size, cell)
              at = ->(i) { Runtime::Calls.arg(@memory, i, 4) }
              row_known = folded(row)
              unless row_known
                value(row)
                @asm.push(:bc)
                @asm.push(:de)
              end
              if byte_valued?(col)
                # A column that can only be a byte: that byte, and nought above it.
                emit_low_byte_in_a(col)
                @asm.load_high(at.call(0), :a)
                emit_number_at_high(at.call(0) + 1, 0, 3)
              else
                value(col)
                emit_bcde_at_high(at.call(0))
              end
              if row_known
                emit_number_at_high(at.call(1), row_known, 4)
              else
                @asm.pop(:de)
                @asm.pop(:bc)
                emit_bcde_at_high(at.call(1))
              end
              emit_number_at_high(at.call(2), size, 2)
              return emit_number_at_high(at.call(3), cell, 2) if cell.is_a?(Integer)

              # A cell the game worked out (#emit_set_picked_tile_on), read last, since reading it
              # uses no quick memory.
              value(cell)
              emit_bcde_at_high(at.call(3))
            end

            # BCDE's four bytes into quick memory from +address+ up, lowest first.
            def emit_bcde_at_high(address)
              BCDE_LOW_FIRST.each_with_index do |register, i|
                @asm.load(:a, register)
                @asm.load_high(address + i, :a)
              end
            end

            # The low +bytes+ bytes of +number+, written in the program, into quick memory from
            # +address+ up; A is loaded only when the byte differs from the one before.
            def emit_number_at_high(address, number, bytes)
              held = nil
              bytes.times do |i|
                byte = (number >> (8 * i)) & 0xFF
                (byte.zero? ? @asm.xor_a(:a) : @asm.load(:a, byte)) unless byte == held
                held = byte
                @asm.load_high(address + i, :a)
              end
            end

            # Whether the game changes a background's cells as it runs: a big one is then kept in work memory
            # while it is up, and one every screen shows keeps them as a scene puts it back.
            def cells_changed?(bg) = @reachable.any? { |node| node.kind == :set_tile && node.name == bg.name }

            # A big background put up — or handed map number +which+ (+routine+ rt_big_show) — from its
            # map kept whole; one the game changes copied into work memory first.
            def big_put_up(bg, which, routine)
              routine = big_put_up_routine(bg) if routine == "rt_big_put_up"
              return runtime_call(routine, [Build.int(big_map_of(bg, which))]) unless cells_changed?(bg)

              runtime_call("rt_big_copy_in", [Build.int(big_map_of(bg, which)), Build.int(changed_big_place(bg))])
              runtime_call(routine, [Build.int(changed_big_map(bg, which))])
            end

            # A big map whose scroll is written straight after it goes up
            # (#emit_writes_on_put_up) goes up with no view worked out: the scroll works it out,
            # once.
            def big_put_up_routine(bg)
              return "rt_big_put_up" unless @handover.writes_on_put_up(bg).any? { |write| write.kind == :scroll_background }

              @holds_big_views = true
              "rt_big_put_up_held"
            end

            # Where a big background the game changes is kept: room for the biggest of its maps.
            def changed_big_place(bg)
              @changed_big_places ||= {}
              @changed_big_places[bg] ||= begin
                bytes = bg.every_map.map { |map| TileMap.size_of(map).reduce(:*) * 2 }.max
                @memory.reserve("the changed map of #{bg.name.inspect}", bytes)
              end
            end

            # Room for every palette's colours as drawn now, in a game that draws a background in
            # other colours anywhere a run can reach, whose sprites' lists borrow the eight, or whose
            # screens bring their own colours in.
            def keep_drawn_palettes
              return unless @art.lends? || @art.room_colors? || @reachable.any? { |node| node.kind == :background_colors }

              @drawn_palettes = @memory.reserve(Runtime::Picture::DRAWN_COLORS, 128)
            end

            # The copy of the grid a map bigger than it is worked out into — at an address that is a
            # multiple of 32 (Runtime::BigMaps::BUFFER_ALIGN) — and the list for the blank.
            def keep_big_map_places
              big = @backgrounds.each_value.select { |bg| big?(bg) }
              return if big.empty?

              align = Runtime::BigMaps::BUFFER_ALIGN
              copy = @memory.reserve("the copy of a big map's grid", Runtime::BigMaps::BUFFER_BYTES + align - 1)
              staged = @memory.reserve(Runtime::BigMaps::STAGED, Runtime::BigMaps::STAGED_BYTES)
              @big_map_places = [(copy + align - 1) & -align, staged]
              return unless big.any? { |bg| bent?(bg) }

              @memory.reserve(Runtime::BigMaps::BEND_VIEW, Runtime::BigMaps::BEND_BYTES)
              @art.keep_big_map_margins!
            end

            # Reference#exec_background_colors: the background's tiles drawn from another of its lists
            # of colours, by a number the game works out — or its own, for a number naming none. The
            # Color draws a tile in one of its palettes, so the background's palettes are written
            # with the colours its tiles show now (#background_colors_table), into the colours the
            # pictures are drawn in now, and the fade in force moves them from there.
            #
            # In a game whose screens bring their own colours in, a scene's background keeps the
            # number it was told, since its scene's colours come in again each time it arrives
            # (#emit_held_background_colors).
            def emit_background_colors(node)
              which = node.which
              held = @background_colors_held[node.name]
              if held
                statement(Build.set(held, which))
                which = Build.var_ref(held)
              end
              each_declaration(node) do |bg|
                # A declaration of a sharer's name in a scene where it does not share has no steps.
                next if node.beside && Array(bg.recolors).empty?

                emit_background_colors_for_declaration(bg, which, beside: node.beside)
              end
            end

            # Each background a scene of a game whose screens bring their own colours in shows and
            # draws with other colours: the number it was told last, by its name, from power-on the
            # one naming none — as the interpreter keeps it by name (Reference @bg_colors).
            def keep_background_colors_held
              recolored = @art.room_colors? ? recolored_scenery.select(&:scene) : []
              @background_colors_held = recolored.map(&:name).uniq.to_h do |name|
                [name, keep_local(:"colors_of_#{name}", start: Build::NO_RECOLOR)]
              end
            end

            # Where each area brings its own colours in, one area's list of colours can be in a palette
            # another area's list is in, so a background that walks between areas cannot be drawn
            # with other colours.
            def refuse_walking_recolor!(bg)
              return unless bg.several_sets? && @art.room_colors?

              raise LoweringError, "the background #{bg.name.inspect} walks between areas and is told `draw_with`. " \
                                   "This game uses more lists of colours than a Game Boy Color holds at once, so each " \
                                   "area brings its own lists in. Then #{build_name} cannot draw such a background " \
                                   "with other colours. To fix this, remove `draw_with`, or use fewer lists of colours."
            end

            # The colours +bg+ was told to draw with, set again as its scene's own colours arrive.
            def emit_held_background_colors(bg)
              held = @background_colors_held[bg.name]
              emit_background_colors_for_declaration(bg, Build.var_ref(held)) if held
            end

            # In a game too big for the part of the cartridge always in view, the tables are kept in
            # its banks (GBC#roomier_view), each table's bank in C beside its place in HL, and
            # rt_background_colors_far puts that bank in view to read it.
            def emit_background_colors_for_declaration(bg, which, beside: nil)
              refuse_walking_recolor!(bg)
              banked = @bank_background_colors
              palettes = [nil, *Array(bg.recolors).each_index].map { |step| background_colors_table(bg, step) }
              changed = recolored_palettes(bg, palettes)
              changed -= palettes_written_beside(bg, palettes, beside) if beside
              return if changed.empty?

              own, *tables = palettes.map do |table|
                drawing_table("background_colors", 1, background_colors_bytes(table.slice(*changed)), banked: banked)
              end
              chosen = fresh("background_colors_chosen")
              own_chosen = fresh("background_colors_own") if banked
              value(which)
              # The bank goes in C, which holds part of the number until it is tested, so a banked
              # table's own is pointed at after the tests, and one in view before them.
              emit_colors_address(own, false) unless banked
              @asm.load(:a, :b)
              @asm.or_a(:c)
              @asm.or_a(:d)
              @asm.jump(:nz, banked ? own_chosen : chosen) # below nought, or far past the lists
              @asm.load(:a, :e)
              tables.each_with_index do |table, step|
                other = fresh("not_colors_#{step}")
                @asm.cp_a(step)
                @asm.jump(:nz, other)
                emit_colors_address(table, banked)
                @asm.jump(chosen)
                @asm.label(other)
              end
              if banked
                @asm.label(own_chosen)
                emit_colors_address(own, banked)
              end
              @asm.label(chosen)
              @asm.call(banked ? "rt_background_colors_far" : "rt_background_colors")
            end

            # HL at a table of colours, and C at its bank where it is +banked+. A and the flags are kept.
            def emit_colors_address(table, banked)
              @asm.load(:hl, table)
              @asm.load_bank_of(:c, table) if banked
            end

            # The palettes a background's tiles are drawn in with its lists of colours number +step+
            # (nil for its own): each palette's number to its four colours, which
            # #background_colors_bytes writes as rt_background_colors reads them. Each tile's list swaps its colours by place
            # (Assets::Recolor), and two tiles are drawn from one palette only when they show the same
            # colours with every list (#recolor_steps_of). Where each screen brings its own tiles in,
            # the tiles counted are the ones the background shows, as its screen's tiles and colours
            # were planned (#plan_tile_rooms).
            #
            # Worked out once a declaration and step. What it reads — the tiles shown, their numbers
            # and palettes in the art — a measuring of a statement's size does not take back
            # (Lowering#bytes_of), and the table holds no label.
            def background_colors_table(bg, step)
              (@background_colors_tables ||= {})[[bg.object_id, step]] ||= build_background_colors_table(bg, step)
            end

            def build_background_colors_table(bg, step)
              swaps = step && swaps_for(bg, step)
              palettes = {}
              (@plans_background_rooms ? tiles_shown(bg) : bg.tiles.compact.uniq).each do |name|
                # A tile that draws nothing is drawn from a palette other tiles fill (GBC::Art#blank_tile).
                next if !run_painting(name) && @art.draws_nothing?(tile_image(name))

                _, palette = background_tile_named(name, bg, tile_room(bg))
                colors = tile_colors_with(name, swaps)
                if palettes.key?(palette) && palettes[palette] != colors
                  raise LoweringError, "#{build_name} drew two tiles of the background #{bg.name.inspect} from one list " \
                                       "of colours, and the two show other colours. This is a fault in the build, not " \
                                       "in the game."
                end

                palettes[palette] = colors
              end
              palettes
            end

            # The table rt_background_colors reads for +palettes+ (number to its four colours): how
            # many, a bit for each number, then each number and its colours.
            def background_colors_bytes(palettes)
              bits = palettes.keys.sum { |palette| 1 << palette }
              [palettes.size, bits, *palettes.flat_map { |palette, colors| [palette, *colors.flat_map { |c| [c & 0xFF, c >> 8] }] }]
            end

            # Whether one of the two is told to share the other's colours, or both take them from
            # the same leader or changing list, and the two are always up together
            # (#colors_picked_by). Their tiles then draw from one palette only where they show the
            # same colours at every step, so neither has to write what the other leaves as it was.
            def changes_together?(bg, other)
              return false unless bg.follows || bg.shares_colors_with || other.shares_colors_with

              colors_picked_by(bg) == colors_picked_by(other)
            end

            # The palettes of +bg+, whose steps are +tables+, that the write of the background
            # +leader+, made just before this one, leaves holding the same colours at every step.
            def palettes_written_beside(bg, tables, leader)
              written = tiled_scenery.select do |other|
                other.name == leader && changes_together?(bg, other) && (other.scene.nil? || other.scene == bg.scene)
              end
              written = written.reject { |other| Array(other.recolors).empty? }.map do |other|
                [nil, *other.recolors.each_index].map { |step| background_colors_table(other, step) }
              end
              tables.flat_map(&:keys).uniq.select do |palette|
                written.any? { |theirs| theirs.zip(tables).all? { |their, own| their[palette] == own[palette] } }
              end
            end

            # The palettes of +bg+ that its lists of colours change: those whose colours differ
            # between its own and one of its steps. One that shows the same colours at every step
            # holds what it held at power-on, so writing it again would only have the pass's end walk
            # it and the blank send it for nothing. Kept whole, in case another writes those
            # palettes, where a screen brings its own colours in or another background drawn with
            # other colours names one of them.
            def recolored_palettes(bg, tables)
              every = tables.flat_map(&:keys).uniq
              return every if @art.room_colors?

              others = recolored_scenery.reject { |other| other.equal?(bg) || changes_together?(bg, other) }.flat_map do |other|
                [nil, *Array(other.recolors).each_index].flat_map { |step| background_colors_table(other, step).keys }
              end
              every.select { |palette| others.include?(palette) || tables.map { |table| table[palette] }.uniq.length > 1 }
            end

            # The four colours tile +name+'s palette holds when drawn with +swaps+ (the list each of
            # the layer's own lists is drawn with, or nil for its own): the backdrop, then the colour
            # each of its own shows. A tile drawn by place from its list (GBC::Art#list_order, and
            # GBC::Art#drawn_places for one drawn with other lists) has a colour of the palette for
            # each place instead, so it swaps place for place.
            #
            # It reads the program alone, so it is worked out once a build (BuildCache). +swaps+ comes
            # from #swaps_for, one object for each declaration and step, so it is kept by which
            # object it is rather than hashed through every list it holds.
            def tile_colors_with(name, swaps)
              by_swaps = @cache.facts.tile_colors_with
              known = by_swaps[swaps]
              return known[name] if known.key?(name)

              known[name] = tile_colors_made_with(name, swaps).freeze
            end

            def tile_colors_made_with(name, swaps)
              run = run_painting(name)
              if run
                swapped = swaps && swaps[run.list_drawn_from]
                if run.first_color_solid
                  return @art.first_color_palette(run.colors.each_with_index.map { |color, place| swapped && swapped[place] || color })
                end

                own = run_colors_shown(run).drop(1).first(solid_run?(run) ? Art::PLACES : Art::OWN_COLORS)
                places = run_places_drawn(run) || (1..own.length).to_a
                shown = own.each_with_index.map { |color, i| swapped && swapped[places[i]] || color }
                return solid_run?(run) ? shown.map { |color| color & 0x7FFF } : padded_colors(shown)
              end

              image = tile_image(name)
              swapped = swaps && swaps[image.list_drawn_from]
              return @art.kept_colors(image) { |place| (swapped && swapped[place]) || image.colors[place] } if @art.places_kept?(image)

              order = @art.list_order(image)
              if order
                shown = order.map { |place| ((swapped && swapped[place]) || image.colors[place]) & 0x7FFF }
                return shown.fill(Art::BACKDROP, shown.length...Art::PLACES)
              end

              placed = @art.drawn_places(image)
              return @art.placed_colors(image, placed) { |place| (swapped && swapped[place]) || image.colors[place] } if placed

              drawn = @art.tile_colors(image)
              return padded_colors(drawn) unless swapped

              recolor = Assets::Recolor.of(image, swapped)
              shown = drawn.map do |color|
                at = (0...64).select { |i| !image.tile_see_through_at?(i) && (image.color_at(i) & 0x7FFF) == color }
                ways = at.map { |i| recolor.color_for(i, image.color_at(i)) & 0x7FFF }.uniq
                # Only a tile that draws more places than its palette holds gets here
                # (GBC::Art#drawn_places): each of its places is a colour of its own then.
                refuse_too_many_places!(name, image) unless ways.one?

                ways.first
              end
              padded_colors(shown)
            end

            def refuse_too_many_places!(name, image)
              drawn = (0...64).reject { |i| image.tile_see_through_at?(i) }.map { |i| image.place_at(i) }.uniq.length
              holds = @art.see_through_tile?(image) ? "#{Art::OWN_COLORS} colours and the backdrop" : "#{Art::PLACES} colours"
              raise LoweringError, "the tile #{name.inspect} draws #{drawn} places of its list. With another list of " \
                                   "colours, each place shows a colour of its own. A Game Boy Color tile holds #{holds}. " \
                                   "To fix this, draw the tile from fewer places."
            end

            # The colours tile +name+'s palette shows with each list of colours background +bg+ is
            # drawn with, in order: what its palette is written with as the game runs
            # (GBC::Art#background_tile), with what picks +bg+'s colours (#colors_picked_by), since
            # two backgrounds can be told theirs at different times and then need a palette each.
            # Nil for a background never drawn with other colours, and for a tile none of its lists
            # changes, so a tile it shows beside one that is has a palette apart only where the two
            # show it differently — as the interpreter swaps each background's colours on its own.
            #
            # Everything it reads is the program's alone, so it is worked out once a build, not once a
            # try (BuildCache). Kept by which declaration it is: a node's own hash walks everything under
            # it. And two that are equal are one object, so GBC::Art keeps a tile by which steps it
            # was handed (Art#background_tile) without hashing them on every ask.
            def recolor_steps_of(name, bg)
              return nil if Array(bg.recolors).empty?

              known = @cache.facts.recolor_steps
              key = [name, bg.object_id]
              return known[key] if known.key?(key)

              own = tile_colors_with(name, nil)
              steps = bg.recolors.each_index.map { |step| tile_colors_with(name, swaps_for(bg, step)) }
              known[key] = steps.all?(own) ? nil : one_of_equal_steps([colors_picked_by(bg), steps])
            end

            # What the colours +bg+ shows are picked by, so two backgrounds picked by the same one
            # can draw equal steps from one palette: the changing list it follows; else the
            # background whose number it takes, or its own name, since the interpreter keeps the
            # list each background is drawn with by its name. And the scenes its name is up in: a
            # name's colours are written only while one of its scenes is up, and it keeps what it
            # wrote last by that name. Two names up in different scenes would each read that its
            # colours are in a palette the other has written since, so each takes its own.
            def colors_picked_by(bg)
              picked = bg.follows ? [:list, bg.follows] : [:background, bg.shares_colors_with || bg.name]
              [*picked, scenes_up(bg.name)]
            end

            # The scenes the declarations of the background +name+ are in, nil among them for one
            # outside every scene. None for one of a scene nobody calls in a game whose own screen
            # is painted: no screen drawn from tiles puts it up.
            def scenes_up(name)
              @scenes_up ||= tiled_scenery.group_by(&:name)
                                          .transform_values { |declared| declared.map(&:scene).uniq.sort_by(&:to_s) }
              @scenes_up.fetch(name, [])
            end

            # +steps+, or the equal steps #recolor_steps_of handed out first.
            def one_of_equal_steps(steps)
              made = @cache.facts.recolor_steps_made
              made[steps] ||= steps
            end

            # The backgrounds drawn with other lists of colours.
            def recolored_scenery = @recolored_scenery ||= tiled_scenery.reject { |bg| Array(bg.recolors).empty? }

            # Each of +bg+'s own lists to the list it is drawn with at its step +step+, worked out
            # once a build for each declaration and step: every tile it draws asks.
            def swaps_for(bg, step)
              @cache.facts.list_swaps[[bg.object_id, step]] ||= bg.list_swaps(step)
            end

            # The picture a background's tile +name+ draws (Assets::Image), made once a build: every
            # cell and every step of its colours asks.
            def tile_image(name)
              @cache.image(@pictures.fetch(name))
            end

            def padded_colors(colors) = [@art.backdrop, *colors.map { |color| color & 0x7FFF }].fill(Art::BACKDROP, colors.length + 1...Art::PLACES)

            def map_size_of(bg)
              sizes = bg.every_map.map { |map| TileMap.size_of(map) }.uniq
              return sizes.first if sizes.one?

              raise LoweringError, "the background #{bg.name.inspect} has maps of different sizes and a cell changed with " \
                                   "`set_tile`, which #{build_name} cannot make yet."
            end

            # Whether every map of +bg+ is one size, so a cell change tests one edge whichever is up.
            def maps_of_one_size?(bg) = bg.every_map.map { |map| TileMap.size_of(map) }.uniq.one?

            # A cell change on maps of different sizes, each held whole in the grid: the edge it is
            # tested against is the map's in the cells now (Reference#change_cell), so the block is
            # written for each map's size, and the map in the cells picks which runs (#emit_for_map_shown).
            def each_shown_map_size(bg)
              return yield(map_size_of(bg)) if maps_of_one_size?(bg)

              emit_for_map_shown(bg) { |which| yield TileMap.size_of(bg.every_map.fetch(which)) }
            end

            # A background's cells as the Color's grid of 32×32 holds them, for its map number
            # +which+: each cell's tile and palette, and nothing — the backdrop — where the map has
            # no tile or does not reach.
            def grid_of(bg, which = 0)
              @grids[[bg, which]] ||= begin
                refuse_background!(bg, as_grid: true)
                map = bg.every_map.fetch(which)
                cells = Array.new(Art::GRID_CELLS) do |row|
                  Array.new(Art::GRID_CELLS) do |col|
                    tile = map[row] && map[row][col]
                    next nil if tile.nil? || tile.negative?

                    placed_cell_of(bg, tile, tile_room(bg, which))
                  end
                end
                # A cell the game changes is on one of its maps, so no row past the tallest holds one.
                @art.grid(cells, rows: bg.every_map.map { |tile_map| TileMap.size_of(tile_map).last }.max)
              end
            end

            # What a background has that this build does not make yet: tiles other than 8×8, and — as a
            # grid, for a step that changes the grid (`set_tile`, `show_map`) — a map bigger than it.
            def refuse_background!(bg, as_grid: false)
              sizes = bg.every_map.map { |map| TileMap.size_of(map) }
              cols, rows = sizes.max
              what = if bg.tile_w != 8 || bg.tile_h != 8 then "tiles of #{bg.tile_w}×#{bg.tile_h}"
                     elsif as_grid && big?(bg) then "a map of #{cols}×#{rows} cells changed as the game runs"
                     end
              return unless what

              raise LoweringError, "the background #{bg.name.inspect} has #{what}, which #{build_name} cannot make yet."
            end

            # --- sprites ---

            # Reference#exec_present_objects: every sprite the frame draws, written into the console's
            # sprite table front-most first — the order the Color draws them in, where the
            # interpreter paints the back-most first.
            #
            # A run the game puts in order as it runs (`draw_in_order`, Reference#names_in_draw_order)
            # stands at its place among the rest, and its sprites are placed in the order its list
            # holds them, read from the front: each sprite's placing is a routine of the frame's own,
            # called by the number the list holds. That routine leaves a sprite as it is when it was
            # placed as it was on the pass before (#emit_placing_unless_unchanged), as the rest of the
            # frame's sprites are: a sprite whose place in the order is the same begins where it began
            # in the table, and one whose place changed does not, so is placed afresh. This holds
            # because the order's list holds each of its sprites' numbers once, every pass (the
            # framework sorts it; the game never writes it), so each sprite that shows is placed
            # every pass and what it keeps of its last placing is still what the table holds; one
            # passed over while hidden is placed afresh (#passed_over_while_hidden?). A run whose
            # list is walked as the interpreter reads it keeps nothing (#kept_sprites).
            def emit_present_objects(node)
              return emit_layer_changing_sprites(node, presented_objects(node)) if layer_changing?(node)

              placings = {}
              found_showing = []
              emit_groups_wanted
              emit_refuse_groups_not_together
              @asm.call("rt_sprites_begin")
              emit_unless_sprites_hidden do
                placed_in_order(node).each do |item|
                  next emit_flag_run(item) if item.is_a?(ShownRun)
                  next emit_placing_unless_unchanged(item) unless item.is_a?(Build::DrawOrder)

                  item.objects.each { |name| placings[name] ||= fresh("place_sprite") }
                  found_showing.concat(found_showing_by_sort(item))
                  emit_ordered_run(item, placings)
                end
              end
              @asm.call("rt_sprites_end")
              return if placings.empty?

              past = fresh("past_the_placings")
              @asm.jump(past)
              placings.each do |name, label|
                @asm.label(label)
                emit_placing_unless_unchanged(@objects.fetch(name), shown_known: found_showing.include?(name))
                @asm.ret
              end
              @asm.label(past)
            end

            # The sprites +node+ presents, in its order.
            def presented_objects(node)
              node.names.map { |name| presented_object(name) }
            end

            def presented_object(name)
              @objects.fetch(name) { raise LoweringError, "present of undeclared object #{name.inspect}" }
            end

            def layer_changing?(node)
              presented_objects(node).any? { |obj| Stacking.levels_of(@stacking.depths, obj).uniq.length > 1 }
            end

            # What a frame whose sprites keep their layers places, front-most first: its sprites
            # and draw orders, and in place of sprites side by side that show by one flag a ShownRun
            # of them.
            def placed_in_order(node)
              items = IR::Stacking.items_in_draw_order(node).map do |item|
                item.is_a?(Build::DrawOrder) ? item : presented_object(item)
              end
              object = ->(name) { presented_object(name) }
              front_first = items.each_with_index.sort_by { |item, at| [item_level(item, object), at] }
                                 .map(&:first).reverse
              ShownWhen.flag_runs(front_first) { |obj| ShownWhen.of(obj.active.copy) { |part| folded(part) } }
            end

            # Sprites that show by one flag (ShownWhen.flag_runs): a line of words, asked once
            # before its letters, so a hidden line leaves before any letter asks whether it is as
            # it was placed. Passed over, a letter keeps its last placing, which the write that hid
            # the line marked changed, its place too (#passed_over_while_hidden?): so it is placed
            # afresh when the line shows again.
            def emit_flag_run(run)
              past = fresh("flag_run_off")
              run.tests.each { |test| jump_unless(test, past) }
              run.members.each { |obj, _| emit_placing_unless_unchanged(obj) }
              @asm.label(past)
            end

            # A frame with sprites that change layer as the game runs (`put_in_layer`,
            # Reference#object_level): every depth any of them can be at, front-most first, and at
            # each, every sprite that can be there, placed when the layer it is in now is that one —
            # so a sprite is placed once, among the sprites of its layer now, behind the background
            # or not as that layer is. A run the game orders is walked at each depth, for those of its
            # sprites that are there: the order holds inside each layer, and a table with a sprite
            # behind the background in front of one before it would hide that one where they cross.
            def emit_layer_changing_sprites(node, objects)
              placings = {}
              items = IR::Stacking.items_in_draw_order(node)
              emit_groups_wanted
              emit_refuse_groups_not_together
              @asm.call("rt_sprites_begin")
              emit_unless_sprites_hidden do
                objects.flat_map { |obj| Stacking.levels_of(@stacking.depths, obj) }.uniq.sort.reverse_each do |level|
                  items.reverse_each do |item|
                    next emit_ordered_run_at_level(item, level, placings) if item.is_a?(Build::DrawOrder)

                    emit_sprite_placed_at_level(@objects.fetch(item), level)
                  end
                end
              end
              @asm.call("rt_sprites_end")
              return if placings.empty?

              past = fresh("past_the_placings")
              @asm.jump(past)
              placings.each do |(name, level), label|
                @asm.label(label)
                emit_sprite_placed_at_level(@objects.fetch(name), level)
                @asm.ret
              end
              @asm.label(past)
            end

            # +obj+ placed, if depth +level+ is where it is now.
            def emit_sprite_placed_at_level(obj, level)
              there = at_level(obj, level)
              return if there.nil?

              return sprite_placement(obj, level) if there == true

              elsewhere = fresh("sprite_elsewhere")
              jump_unless(there, elsewhere)
              sprite_placement(obj, level)
              @asm.label(elsewhere)
            end

            # The sprites of +run+ that can be at depth +level+, front-most first, each by a routine of
            # that depth's kept in +placings+.
            def emit_ordered_run_at_level(run, level, placings)
              here = run.objects.reject { |name| at_level(@objects.fetch(name), level).nil? }
              return if here.empty?

              labels = here.to_h { |name| [name, placings[[name, level]] ||= fresh("place_sprite")] }
              emit_ordered_run(run, labels)
            end

            # A frame without sprites (`hide_sprites`, Reference#exec_hide_sprites). The pass that
            # asks only notes it; the next placing of the frame's sprites places none and forgets
            # it was asked. rt_sprites_end then moves every entry of the sprite table above the
            # screen, so nothing of any sprite shows on that frame, and the placing after puts each
            # one back where it is by then. The game's own numbers for each sprite are not
            # touched, so nothing has to be put back. A game that never asks emits nothing for it.
            #
            # In a game whose sprites borrow the eight lists, the empty pass counts as a pass, so on
            # the one after every list looks free and a sprite may borrow one another still holds.
            # That costs nothing in the picture: the one it was taken from borrows another in turn,
            # and each borrowing copies its colours in, so every sprite is drawn in its own. Only a
            # pass wearing more than eight lists at once misses one, as it would without the gap.
            def keep_sprites_hidden_flag
              @sprites_hidden = keep_local(:sprites_hidden) if @reachable.any? { |node| node.kind == :hide_sprites }
            end

            def emit_hide_sprites(_node)
              statement(Build.set(@sprites_hidden, 1))
            end

            # The sprites the block places, placed unless the pass before asked for a frame without them.
            def emit_unless_sprites_hidden
              return yield unless @sprites_hidden

              shown = fresh("sprites_shown")
              placed = fresh("sprites_placed")
              jump_unless(Build.var_ref(@sprites_hidden), shown)
              statement(Build.set(@sprites_hidden, 0))
              if keeps_unchanged_sprites? # every entry moves: no sprite's is where it left it (Runtime::KeptSprites)
                @asm.load(:hl, @memory[Runtime::KeptSprites::ROUND])
                @asm.inc([:hl])
              end
              @asm.jump(placed)
              @asm.label(shown)
              yield
              @asm.label(placed)
            end

            # When a sprite is at depth +level+: always (true), never (nil), or a test of the number
            # that picks its layer — one naming a layer at that depth, or, for its own layer's depth,
            # one naming none of them.
            def at_level(obj, level)
              own = @stacking.depths[obj.name] == level
              layers = Array(obj.layers)
              return (own ? true : nil) if layers.empty?

              pick = Build.var_ref(obj.layer_pick)
              tests = layers.each_index.select { |i| @stacking.depths[Stacking.choice_name(obj, layers[i])] == level }
                            .map { |i| Build.binop(:==, pick, Build.int(i)) }
              if own
                tests << Build.binop(:or, Build.binop(:<, pick, Build.int(0)), Build.binop(:>=, pick, Build.int(layers.length)))
              end
              tests.reduce { |either, test| Build.binop(:or, either, test) }
            end

            # How deep an item sits: a sprite's level, and a run's, which its sprites share: `draw_in_order`
            # refuses sprites of different layers, and one that changes layer goes by
            # #emit_layer_changing_sprites.
            def item_level(item, object)
              sprite_level(item.is_a?(Build::DrawOrder) ? object.call(item.objects.first) : item)
            end

            # A run's sprites front-most first: the list's last entry first, each the number of the
            # sprite of the run to place. A sprite of the run with no routine in +placings+ (one not
            # at this depth) is placed by none.
            #
            # The number picks the routine from a table, as the Genesis's does: a routine address for
            # each sprite of the run, read by one dispatch the run shares, so the code grows with the
            # run's length and not its square.
            #
            # The framework's own list (Build::DrawOrder#permutation) is filled at power-on and only
            # sorted or copied over after, so it is always as long as the run and its every slot holds
            # a place of the run, a byte a sprite (the Color keeps places for forty): each is read
            # where it is, with nothing tested. Any other list — one written by hand, or one something
            # takes items from the front of, whose slots move round — is walked as the interpreter
            # reads it (DrawOrderWalk), last entry first.
            #
            # A sorted run keeps its entries not showing at its front (ShownSort), and the last of them
            # holds a mark while the run is walked: the number past the run's last sprite, which the
            # table sends to a stop. So the walk ends at the first entry not showing, and a run of many
            # declared and a few showing places the few.
            def emit_ordered_run(run, placings)
              place, _capacity, width = @lists.fetch(run.order)
              slots = order_read_by_slots?(run, front_dropped_lists) && width == 1
              walked = fresh("ordered_run_walked")
              stop = (walked if slots && @shown_sorts&.fetch(run.order, nil)&.marked)
              dispatch = emit_ordered_dispatch(run, placings, stop: stop)
              unless slots
                return emit_draw_order_walk(run, from_back: true) do |entry|
                  value(Build.var_ref(entry))
                  @asm.load(:a, :e)
                  @asm.call(dispatch)
                end
              end

              (run.objects.length - 1).downto(0) do |k|
                @asm.load(:a, [place + Runtime::Lists::HEADER + k])
                @asm.call(dispatch)
              end
              @asm.label(walked)
            end

            # DrawOrderWalk's: the place the variable +name+ holds and the run's +count+, the fault's two
            # numbers, low byte first as a variable keeps them, and no list, as the interpreter words it
            # (Faults.draw_order_names_none).
            def emit_draw_order_fault(name, count)
              fault = @memory[Runtime::Frame::FAULT]
              value(Build.var_ref(name))
              @asm.load(:hl, fault + 1)
              @asm.xor_a(:a)
              2.times { @asm.load([:hli], :a) }
              BCDE_LOW_FIRST.each do |register|
                @asm.load(:a, register)
                @asm.load([:hli], :a)
              end
              [count & 0xFF, count >> 8, 0, 0].each do |byte|
                @asm.load(:a, byte)
                @asm.load([:hli], :a)
              end
              @asm.load(:a, Runtime::Frame::DRAW_ORDER_NAMES_NONE)
              @asm.jump("rt_fault")
            end

            # The routine #emit_ordered_run calls with A the number of a sprite of +run+: it goes on to
            # that sprite's placing in +placings+ (whose return is the call's), through a table of
            # their addresses. Written in place, with a jump over it, so the table and the placings are
            # in one section; a placing the table names in another bank is refused as the cartridge is
            # built (SM83#data_jump_targets). Returns its label.
            #
            # With +stop+, the label past the walk, the number past the run's last sprite (a stop mark,
            # ShownSort) goes there instead, the call's return taken off the stack.
            def emit_ordered_dispatch(run, placings, stop: nil)
              dispatch = fresh("ordered_dispatch")
              table = fresh("ordered_placings")
              none = fresh("placed_by_none")
              stopped = fresh("ordered_walk_stopped")
              past = fresh("past_ordered_dispatch")
              @asm.jump(past)
              @asm.label(dispatch)
              @asm.load(:l, :a)
              @asm.load(:h, 0)
              @asm.add_hl(:hl)
              @asm.load(:de, table)
              @asm.add_hl(:de)
              @asm.load(:a, [:hli])
              @asm.load(:h, [:hl])
              @asm.load(:l, :a)
              @asm.jump(:hl)
              @asm.label(none)
              @asm.ret
              if stop
                @asm.label(stopped)
                @asm.pop(:hl)
                @asm.jump(stop)
              end
              @asm.label(table)
              @asm.data_jump_targets(run.objects.map { |name| placings.fetch(name, none) } + (stop ? [stopped] : []))
              @asm.label(past)
              dispatch
            end

            # How deep a sprite sits: the one level it is declared at, for a sprite that never changes
            # layer (one that does is placed by #emit_layer_changing_sprites).
            def sprite_level(obj)
              levels = Stacking.levels_of(@stacking.depths, obj).uniq
              return levels.first if levels.one?

              raise LoweringError, "the sprite #{obj.declared.inspect} changes layer as the game runs, and #{build_name} " \
                                   "places it only among the sprites of a frame."
            end

            # A sprite placed as it was on the pass before is left as it is (Runtime::KeptSprites says
            # how). A sprite with a block (#posed_sprite_block) is placed by rt_place_kept_sprite alone,
            # its code three loads and a call: left as it is, changed where it is in the table, or
            # placed afresh. One not drawn and unchanged since is passed over before the call
            # (Runtime::KeptSprites::NOT_DRAWN). Any other kept sprite asks rt_sprite_kept, which answers Z for one no
            # write has changed since it was placed and whose place in the table is where it was, and
            # is otherwise placed by its own code and noted by rt_sprite_placed.
            #
            # +shown_known+ for a sprite its draw order's sort found showing on this pass
            # (ShownSort#found_showing_by_sort): its own code places it without asking again.
            def emit_placing_unless_unchanged(obj, shown_known: false)
              return sprite_placement(obj, shown_known: shown_known) unless keeps_unchanged_sprites? && kept_sprites.include?(obj.name)

              block = posed_sprite_block(obj)
              if block
                passed = fresh("sprite_not_drawn")
                @asm.load(:a, [sprite_kept_at(obj) + Runtime::KeptSprites::PLACED])
                @asm.cp_a(Runtime::KeptSprites::NOT_DRAWN_AS_PLACED)
                @asm.jump_relative(:z, passed)
                emit_note_lending_sprite(obj)
                @asm.load(:hl, sprite_kept_at(obj))
                @asm.load(:de, block)
                @bank_pose_tables ? @asm.load_bank_of(:a, block) : @asm.xor_a(:a)
                @asm.call("rt_place_kept_sprite")
                return @asm.label(passed)
              end
              # A sprite left as it is asks for its list from inside rt_sprite_kept.
              emit_note_lending_sprite(obj)
              @asm.load(:hl, sprite_kept_at(obj))

              done = fresh("sprite_left")
              @asm.call("rt_sprite_kept")
              @asm.jump(:z, done)
              sprite_placement(obj, shown_known: shown_known)
              @asm.load(:hl, sprite_kept_at(obj))
              @asm.call("rt_sprite_placed")
              @asm.label(done)
            end

            # A sprite kept as it was is placed afresh, when a number of it changed, by rt_sprite_posed
            # (Runtime::KeptSprites) from a block in the cartridge saying where its numbers are, with
            # its rows after it, rather than by code of its own working each out in 32 bits: the
            # label of the block, or nil for a sprite a block cannot describe (a list that holds other
            # colours as the game runs, a sprite switched off for good, a place or a list written in
            # the program, more than a byte of poses or lists). Its rows are what its tables hold
            # (#pose_tables), side by side, so the block is read in one bank: the banks, in a game
            # that keeps its pose tables there.
            def posed_sprite_block(obj)
              lists = Array(obj.recolors)
              on, scene = showing_parts(obj)
              return nil if on.nil? || lists.any?(Symbol) || obj.poses.length > 0xFF || lists.length > 0xFF
              return nil if (folded(on) && folded(on) != 1) ||
                            [obj.pose, obj.x, obj.y, *(obj.recolor unless lists.empty?)].any? { |number| folded(number) }
              # The runtime reads each number the block names as many bytes as the proof leaves it
              # (NarrowVariables::Roles: whole for the colours), and a place as its low two bytes.
              # One list, so the test and the block cannot name different numbers. Each is
              # [number, what it is].
              read = [[(on unless folded(on)), :on], [(Build.var_ref(scene.first) if scene), :scene], [obj.pose, :pose],
                      [obj.x, :place], [obj.y, :place], [(obj.recolor unless lists.empty?), :recolor]]
                     .reject { |number, _| number.nil? }.map { |number, what| [value_node(number), what] }
              return nil if read.any? { |number, what| kept_narrower_than_read?(number, what) }
              # A byte of pose or scene is told from a number in range by comparing it alone
              # (Runtime::KeptSprites#emit_upper_bytes_or), which holds while the numbers stay in 0..127.
              return nil if sprite_roles.pose == :byte && obj.poses.length > 0x80
              return nil if scene && sprite_roles.scene == :byte && scene.last > 0x7F

              pieces = single_pieces(obj)
              rows = pose_rows(obj, sprite_level(obj)).each_slice(obj.poses.length).flat_map do |list_rows|
                list_rows.each_with_index.flat_map do |row, pose|
                  # Runtime::KeptSprites::ROW_BYTES, in its order.
                  [*little_endian(row.picture, 2), *little_endian(Int32.wrap(row.attributes), 4),
                   @art.lends? ? row.palette : 0, *(pieces ? @art.piece_entry(pieces[pose]) : [0, 0])]
                end
              end
              places = read.map do |number, what|
                little_endian(what == :recolor ? place_of(variable_named(number)) : kept_place_of(any_variable_named(number)), 2)
              end
              on_place = folded(on) ? [0, 0] : places.shift
              scene_place = scene ? [*places.shift, scene.last] : [0, 0, 0]
              pose_place, x_place, y_place = places.shift(3)
              head = [pieces ? 1 : 0, *(pieces ? [pieces.first.dx, pieces.first.dy] : [0, 0]), *on_place, *scene_place,
                      *pose_place, obj.poses.length, *x_place, *y_place, *(lists.empty? ? [0, 0] : places.shift), lists.length]
              drawing_table("posed_sprite", 1, head + rows, banked: @bank_pose_tables)
            end

            # Whether a number of a sprite's block is kept in fewer bytes than the runtime reads of
            # it: a place is read as two, the colours whole, and the rest as many as the role leaves
            # (NarrowVariables::Roles). A number the game wrote in the program is kept in none.
            def kept_narrower_than_read?(number, what)
              kept = kept_bytes(any_variable_named(number)) || 4
              read = case what
                     when :place then 2
                     when :recolor then 4
                     else { whole: 4, half: 2, byte: 1 }.fetch(sprite_roles.to_h.fetch(what))
                     end
              kept < read
            end

            # The one piece each of a sprite's poses is drawn from, when every one is a single piece in
            # the same place (rt_sprite_reposed changes such a sprite where it is in the table), or nil.
            def single_pieces(obj)
              return nil if obj.poses.any? { |name| picture_painting(name) || tile_pose_named(name) }

              pieces = obj.poses.map { |name| @art.sprite_picture(name, picture_named(name)).pieces }
              return nil unless pieces.all? { |each| each.length == 1 }

              pieces.flatten.then { |all| all if all.map { |piece| [piece.dx, piece.dy] }.uniq.length == 1 }
            end

            # The sprites a frame places one by one whose every number is a variable or written in
            # the program, by name — a variable the game's code writes through Lowering#store or
            # #emit_sum, which mark the sprite changed, and not one this lowering moves on by itself
            # (#written_unmarked?). Not one drawn with a list that holds other colours as the game runs:
            # which row it is drawn from follows what the list holds, which is none of its numbers.
            # Not one of a run whose list is walked (DrawOrderWalk): that list can name a sprite twice
            # in a pass, or not at all, so what a sprite keeps of its last placing is not what the
            # table holds.
            def kept_sprites
              @kept_sprites ||= begin
                drawn = @program.walk.select { |node| node.kind == :present_objects }
                walked = drawn.flat_map { |node| node.orders || [] }.reject { |run| order_read_by_slots?(run, front_dropped_lists) }
                (drawn.flat_map(&:names).uniq - walked.flat_map(&:objects)).select do |name|
                  obj = @objects.fetch(name)
                  Array(obj.recolors).none?(Symbol) &&
                    sprite_numbers(obj).all? { |number| number.kind == :var_ref && !written_unmarked?(number.name) }
                end
              end
            end

            # A variable this lowering writes where it is, with no mark: the frames counted at each
            # wait (Lowering#emit_wait_vblank), and the clock's readings (Lowering::Clock).
            def written_unmarked?(name) = [Frames::COUNT, Frames::STEP].include?(name) || name.to_s.start_with?("clock.")

            # The numbers a sprite is placed from that the game can change: whether it is on, its pose,
            # its place, and the list it is drawn with.
            def sprite_numbers(obj)
              [*showing_numbers(obj), obj.pose, obj.x, obj.y, (obj.recolor unless Array(obj.recolors).empty?)]
                .compact.map { |number| value_node(number) }.reject { |number| folded(number) }
            end

            # The numbers whether a sprite is on is worked out from: its own, and for one declared in
            # a scene the variable the game picks its scenes with (#showing_parts) — or the whole
            # sum, for a sprite whose on is neither.
            def showing_numbers(obj)
              on, scene = showing_parts(obj)
              return [obj.active] if on.nil?

              [on, (Build.var_ref(scene.first) if scene)]
            end

            # Whether a sprite is on, as its own number and the scene it shows in: a sprite declared
            # in a scene is on while its own number is and that scene is up (Builder#gated_by_scene),
            # [its number, [the variable the game picks its scenes with, the value that picks this
            # one]]; any other is [its number, nil]. Nil for a sum of another shape — a letter of text
            # shown while a condition holds is its scene and the condition — or a scene picked by a
            # number past a byte.
            def showing_parts(obj)
              active = value_node(obj.active)
              return [active, nil] unless active.kind == :binop && active.op == :*

              on, up = active.lhs, active.rhs
              return nil unless %i[var_ref int].include?(on.kind)
              return nil unless up.kind == :binop && up.op == :== && up.lhs.kind == :var_ref &&
                                up.rhs.kind == :int && up.rhs.value.between?(0, 0xFF)

              [on, [up.lhs.name, up.rhs.value]]
            end

            # The sprites kept as they were (#kept_sprites) placed from variable +name+.
            def sprites_placed_from(name)
              return [] unless @picture_sets&.empty?

              @sprites_by_number ||= kept_sprites.each_with_object(Hash.new { |all, key| all[key] = [] }) do |sprite, by|
                sprite_numbers(@objects.fetch(sprite)).each { |number| by[number.name] << sprite }
              end
              @sprites_by_number.fetch(name, [])
            end

            # Each sprite placed from variable +name+ marked changed, to be placed again
            # (Runtime::KeptSprites::PLACED): its place, when +name+ is where it is, its pose, when it
            # is its pose, and its other numbers, when +name+ is whether it is on, its scene or its list.
            def emit_sprites_changed(name)
              sprites_placed_from(name).uniq.each do |sprite|
                obj = @objects.fetch(sprite)
                names = ->(*numbers) { numbers.compact.map { |number| any_variable_named(value_node(number)) } }
                bits = []
                showing = names.call(*showing_numbers(obj)).include?(name)
                if names.call(obj.x, obj.y).include?(name) || (showing && passed_over_while_hidden?(sprite))
                  bits << Runtime::KeptSprites::PLACE_AS_PLACED
                end
                bits << Runtime::KeptSprites::NUMBERS_AS_PLACED if showing || names.call(obj.recolor).include?(name)
                bits << Runtime::KeptSprites::POSE_AS_PLACED if names.call(obj.pose).include?(name)
                @asm.load(:hl, sprite_kept_at(obj) + Runtime::KeptSprites::PLACED)
                bits.each { |bit| @asm.res(bit, [:hl]) }
              end
            end

            # Whether a walk of the sprites can pass the sprite +name+ over while it is not showing:
            # ShownSort's walk stops before it, or a ShownRun whose flag is down is left whole. It
            # is then not placed, and another sprite's entry goes where its own was. So a write of
            # whether it shows takes down its place mark too (#emit_sprites_changed), and it is
            # placed afresh when it shows again, its place written with the rest, where a sprite of
            # one piece would otherwise have only its picture written over that entry.
            def passed_over_while_hidden?(name)
              @sprites_passed_over ||= @reachable.select { |node| node.kind == :present_objects }.flat_map do |node|
                sorted = (node.orders || []).flat_map { |run| found_showing_by_sort(run) }
                sorted + (layer_changing?(node) ? [] : sprites_in_flag_runs(node))
              end.to_set
              @sprites_passed_over.include?(name)
            end

            def sprites_in_flag_runs(node)
              placed_in_order(node).grep(ShownRun).flat_map { |run| run.members.map { |obj, _| obj.name } }
            end

            # Where sprite +obj+ keeps what it was last placed with (Runtime::KeptSprites).
            def sprite_kept_at(obj)
              return Memory::FIRST if @measuring

              @sprites_kept_at ||= {}
              @sprites_kept_at[obj.name] ||= @memory.reserve("the sprite #{obj.name}'s last placing", Runtime::KeptSprites::BYTES)
            end

            # Reference#objects_on_screen: a sprite is drawn when it is switched on and its pose names
            # one of its pictures. It is drawn behind the background when the background's layer is
            # in front of its own; the background's see-through pixels still show it.
            #
            # +level+ is the depth it is placed at: its own, or for a sprite that changes layer as
            # the game runs, the one this placing is for (#emit_layer_changing_sprites). +shown_known+
            # for one already found showing on this pass, which is not asked again.
            def sprite_placement(obj, level = sprite_level(obj), shown_known: false)
              hidden = fresh("sprite_hidden")
              emit_jump_unless_shown(value_node(obj.active), hidden) unless shown_known
              emit_note_lending_sprite(obj)
              # A pose the program never changes is used as it is, so the build can see it is in range.
              said = folded(obj.pose)
              pose = said ? Build.int(said) : Build.var_ref(keep_step_local(:pose))
              unless said
                value(obj.pose)
                store(pose.name)
              end
              emit_refuse_pictures_not_up(obj, said, pose)
              unless fixed_sprite(obj, said, level)
                out_of_range = said ? nil : fresh("pose_out_of_range")
                if out_of_range
                  value(pose)
                  emit_jump_unless_below(obj.poses.length, out_of_range)
                end
                if said.nil? || said.between?(0, obj.poses.length - 1)
                  picture, attributes, lent = picture_and_attributes_drawn(obj, pose, level)
                  emit_sprite_call([*lent, picture, obj.x, obj.y, attributes])
                end
                @asm.label(out_of_range) if out_of_range
              end
              @asm.label(hidden)
            end

            # On to +hidden+ unless +active+ is 1: each test of it asked on its own where it is a
            # product of tests (Backends::ShownWhen). A pool's place past the things it holds is then
            # the count asked against the place's number, a byte at a time where it is kept; worked out
            # whole and compared with 1, it was three times that, for every place of the pool.
            def emit_jump_unless_shown(active, hidden)
              shown = ShownWhen.of(active) { |part| folded(part) }
              return jump_unless(Build.binop(:==, active, Build.int(1)), hidden) unless shown

              jump_unless(Build.binop(:==, shown.flag, Build.int(1)), hidden) if shown.flag
              shown.tests.each { |test| jump_unless(test, hidden) }
            end

            # rt_sprite handed +args+. When each is a number written in the program, a variable or a
            # table entry read at one, none of them calls a routine that takes numbers of its own, so
            # each is written straight where rt_take_args would copy it to, lowest byte first, and
            # the copy is passed over (rt_sprite_args_set): two instructions a byte rather than a
            # push and a copy, which is most of placing a sprite of one piece.
            def emit_sprite_call(args)
              return runtime_call("rt_sprite", args) unless args.all? { |arg| read_without_args?(arg) }

              args.each_with_index do |arg, i|
                value(arg)
                at = Runtime::Calls.arg(@memory, i, args.length)
                BCDE_LOW_FIRST.each_with_index do |register, byte|
                  @asm.load(:a, register)
                  @asm.load_high(at + byte, :a)
                end
              end
              @asm.call("rt_sprite_args_set")
            end

            # Whether +operand+ is worked out without a runtime routine that takes numbers (#emit_sprite_call):
            # a pool's sprite reads its place from one slot of a list (Lowering#fixed_slot).
            def read_without_args?(operand)
              return true if folded(operand) || any_variable_named(operand)
              return true if operand.is_a?(Node) && operand.kind == :list_get && fixed_slot(operand)

              operand.is_a?(Entry) && read_without_args?(operand.index)
            end

            # To +label+ unless BCDE, taken as a whole number of 32 bits, is below +count+: a number
            # below nought is far past it. A count of a byte, as a sprite's poses are, is asked of the
            # bytes where they are; a bigger one of rt_cmpu32.
            def emit_jump_unless_below(count, label)
              if count <= 0xFF
                @asm.load(:a, :b)
                @asm.or_a(:c)
                @asm.or_a(:d)
                @asm.jump(:nz, label)
                @asm.load(:a, :e)
                @asm.cp_a(count)
                @asm.jump(:nc, label)
              else
                @asm.load(:hl, constant_label(count))
                @asm.call("rt_cmpu32")
                @asm.cp_a(1)
                @asm.jump(:nz, label)
              end
            end

            # A sprite's field as a value: a node, or a variable named by a Symbol.
            def value_node(operand) = operand.is_a?(Symbol) ? Build.var_ref(operand) : operand

            # A sprite whose picture, place and colours are all written in the program — a letter of
            # tiled text — is placed from a record of the four kept in the cartridge
            # (rt_sprite_fixed), with nothing worked out as the game runs. True when it was.
            def fixed_sprite(obj, pose, level)
              x = folded(obj.x)
              y = folded(obj.y)
              # In a game that lends its sprites' lists, which of the eight a sprite is drawn in is
              # known only as it runs, so even a letter of text takes the slower way, through
              # rt_sprite and the list it borrows as its first piece is placed, every pass.
              return false if @art.lends?
              return false unless pose && x && y && Array(obj.recolors).empty? && pose.between?(0, obj.poses.length - 1)

              name = obj.poses.fetch(pose)
              attributes = sprite_attributes_word(obj, name, palette_of(name, nil), level)
              record = [picture_number(name), x, y, attributes & 0xFFFF, attributes >> 16]
              runtime_call("rt_sprite_fixed", [Address.new(drawing_table("fixed_sprite", 2, record))])
              true
            end

            # Whether a sprite at depth +level+ is behind the scenery: a background sits in front of it.
            def behind_scenery?(level) = @stacking.scenery.any? { |bg| !bg.bar? && @stacking.depths.of_scenery(bg) > level }

            # Which picture a sprite showing pose number +pose+ is drawn from, and the attributes its
            # pieces are drawn with — which palette, and whether behind the background — now. Its
            # pictures are a row of poses in its own colours, then a row for each list it can be
            # drawn with (Reference#object_recolor), so the two tables are read at the same place. A
            # list that holds other colours as the game runs has a row for every set it can hold, the
            # ones it was declared with first (Reference#colors_held_by). In a game whose sprites' lists
            # borrow the console's eight (Art#lends?), the attributes name none of the eight, and a
            # third entry is the game's number for the list the row is drawn in, which rt_sprite
            # borrows one of the eight for as the sprite's first piece goes in; nil otherwise.
            def picture_and_attributes_drawn(obj, pose, level)
              lists = Array(obj.recolors)
              sets = sets_drawn_with(lists)
              banked = @bank_pose_tables
              pictures, palettes, lent_palettes = pose_tables(obj, level)
              at = lists.empty? ? pose : emit_row_and_pose_kept(obj, lists, sets, pose)
              lent = Entry.new(lent_palettes, 1, false, at, banked) if lent_palettes
              [Entry.new(pictures, 2, true, at, banked), Entry.new(palettes, 4, true, at, banked), lent]
            end

            # The sets of colours a sprite drawn with +lists+ is drawn in, row by row: its own, then
            # each list's (#picture_and_attributes_drawn).
            def sets_drawn_with(lists) = [[nil], *lists.map { |colors| colors.is_a?(Symbol) ? sets_held_by(colors) : [colors] }]

            # Each set of colours a sprite is drawn in with each of its poses, in the order of its
            # tables' rows.
            def colors_and_poses_drawn(obj) = sets_drawn_with(Array(obj.recolors)).flatten(1).product(obj.poses)

            # The labels of a sprite's tables (#picture_and_attributes_drawn): its pictures and its
            # attributes, a row for each pose under each set of colours, and in a game whose sprites
            # borrow the eight lists, the list each row is drawn in (nil otherwise).
            def pose_tables(obj, level)
              rows = pose_rows(obj, level)
              # A row for every pose under every list is poses times lists, which a sprite of a few poses
              # walking a fade of many lists makes thousands of bytes of. A game whose part of the
              # cartridge always in view cannot hold them keeps them in its banks (GBC#build), read with
              # their bank put in view.
              banked = @bank_pose_tables
              pictures = drawing_table("pose_pictures", 2, rows.map(&:picture), banked: banked)
              palettes = drawing_table("pose_attributes", 4, rows.map(&:attributes), banked: banked)
              lent = drawing_table("pose_lent_palettes", 1, rows.map(&:palette), banked: banked) if @art.lends?
              [pictures, palettes, lent]
            end

            # A sprite's rows (PoseRow), a row for each pose under each set of colours it is drawn in,
            # the lists they are drawn in noted as worn in a game whose sprites borrow the eight.
            def pose_rows(obj, level)
              scene = lists_scene(obj)
              rows = colors_and_poses_drawn(obj).map do |colors, name|
                palette = palette_of(name, colors, scene: scene)
                PoseRow.new(picture: picture_number(name), palette: palette,
                            attributes: sprite_attributes_word(obj, name, @art.lends? ? 0 : palette, level))
              end
              if @art.lists_paged?
                rows = rows_in_pages(obj, rows) if scene
              elsif @art.lends?
                @art.note_lists_worn(obj.name, rows.map(&:palette).uniq, scene: scene)
              end
              rows
            end

            # In a game that numbers a scene's lists in pages: every drawn sprite's lists numbered,
            # each scene's put in pages (Art#assign_scene_lists_to_pages) and each sprite given the
            # number the lending knows it by (Art#number_lent_sprites), before any sprite's code or
            # table is made, since which lists two pages share is only known with every sprite's.
            def page_sprite_lists_by_scene
              drawn = @reachable.select { |node| node.kind == :present_objects }.flat_map(&:names).uniq
              # The sprites in no scene first, so a scene's list in the colours of one of theirs is
              # found to be that one (Art#sprite_list_number).
              loose, scened = drawn.map { |name| @objects.fetch(name) }.partition { |obj| lists_scene(obj).nil? }
              worn = (loose + scened).map do |obj|
                scene = lists_scene(obj)
                lists = colors_and_poses_drawn(obj).map { |colors, name| palette_of(name, colors, scene: scene) }
                [scene, Art::SpriteLists.new(sprite: obj.name, lists: lists.uniq, picture: obj.poses.first)]
              end
              worn.select(&:first).group_by(&:first).each do |scene, sprites|
                @art.assign_scene_lists_to_pages(scene, sprites.map(&:last))
              end
              @art.number_lent_sprites(IR::SpriteRows.names_by_screen(@program))
            end

            # +rows+ of sprite +obj+ in a game that numbers a scene's lists in pages, each row's
            # list named as the sprite names it (Art#paged_list_byte).
            def rows_in_pages(obj, rows)
              rows.map { |row| row.with(palette: @art.paged_list_byte(obj.name, row.palette)) }
            end

            # In a game that numbers a scene's lists in pages, what the lending is told of the
            # sprite about to be placed, written where it reads it: where the record of its number
            # is (Runtime::Picture::LENT_SPRITE_AT), and, in a scene with more than one page, the
            # page it keeps its lists in (LENT_SPRITE_PAGE; the arrival of a scene with one leaves
            # it at nought). A sprite in no scene wears only lists every scene keeps, which are in
            # no page.
            # A kept sprite with no posed block writes them before anything asks whether it shows,
            # since it can ask for its list from inside rt_sprite_kept. Every other sprite that is
            # not shown writes neither.
            def emit_note_lending_sprite(obj)
              return unless @art.lists_paged?

              counts = @memory[Runtime::Picture::LENT_COUNTS]
              @asm.load(:a, (counts + Runtime::Picture::LENT_PLACED_BY + @art.lent_sprite_number(obj.name)) & 0xFF)
              @asm.load([counts + Runtime::Picture::LENT_SPRITE_AT], :a)
              scene = lists_scene(obj)
              return unless scene

              pose_rows(obj, sprite_level(obj))
              return unless @art.scene_in_pages?(scene)

              @asm.load(:a, @art.page_of_sprite(obj.name))
              @asm.load([@memory[Runtime::Picture::LENT_PAGES] + Runtime::Picture::LENT_SPRITE_PAGE], :a)
            end

            # The scene whose own lists sprite +obj+ wears, in a game whose scenes number their own
            # (Art::TooManyLentLists): its scene, when that is one a scene's arrival hands over to,
            # since the arrival is what tells the lending whose numbers they are. Nil for the lists
            # every scene keeps.
            def lists_scene(obj)
              obj.scene if @art.lists_by_scene? && obj.scene && @scene && @scenes.key?(obj.scene)
            end

            # Where a sprite drawn with lists reads its tables: its row times its poses, plus its
            # pose. Worked out once and kept, since every table of the sprite is read at the same
            # place, and working out the row asks which list it is drawn with now and multiplies.
            def emit_row_and_pose_kept(obj, lists, sets, pose)
              kept = keep_step_local(:row_and_pose)
              value(Sum.new(:+, Sum.new(:*, row_drawn_with(obj, lists, sets), Build.int(obj.poses.length)), pose))
              store(kept)
              Build.var_ref(kept)
            end

            # One row of a sprite's tables: the picture a pose is drawn from in one list of colours,
            # the palette that list makes of it, and the attributes rt_sprite is handed for it.
            PoseRow = Data.define(:picture, :palette, :attributes)

            # Which row of its pictures a sprite is on: the first row of the list it is drawn with now,
            # and for a list that holds other colours, as many rows further as the set it holds.
            def row_drawn_with(obj, lists, sets)
              choice = RuntimeValue.new("rt_place_of_choice", [value_node(obj.recolor), Build.int(lists.length)])
              return choice if lists.none?(Symbol)

              first_rows = sets.each_with_object([0]) { |held, starts| starts << (starts.last + held.length) }
              # For each list, as rt_row_drawn_with reads it: its first row, where the number saying
              # which set it holds is kept (nought for a list that holds one set only), and how many
              # sets it holds besides the one it was declared with.
              entries = sets.each_index.flat_map do |at|
                name = at.zero? ? nil : lists[at - 1]
                held = name.is_a?(Symbol) ? place_of(@held_colors.fetch(name)) : 0
                others = name.is_a?(Symbol) ? sets_held_by(name).length - 1 : 0
                [first_rows[at] | (held << 16), others]
              end
              RuntimeValue.new("rt_row_drawn_with", [choice, Address.new(drawing_table("rows_drawn_with", 4, entries))])
            end

            # Reference#colors_held_by: every set of colours a named list can hold, the ones it was
            # declared with first, which is also what a number naming none of the others means.
            def sets_held_by(name)
              list = @color_lists.fetch(name) { raise LoweringError, "a sprite is drawn with the list of colors #{name.inspect}, which is not declared" }
              [list.colors, *list.recolors]
            end

            # Reference#exec_color_list_holds. Nothing is painted here: everything drawn with the list
            # reads what it holds as it is next drawn.
            def emit_color_list_holds(node)
              value(node.which)
              store(@held_colors.fetch(node.name))
            end

            def picture_number(name)
              run = picture_painting(name)
              return @art.painted_sprite_picture(name, run.width, run.height).number if run

              pose = tile_pose_named(name)
              return tile_pose_picture(pose).number if pose

              @art.sprite_picture(name, picture_named(name)).number
            end

            # A sprite's attributes as rt_sprite takes them: in the low byte, its palette and
            # whether it is behind the background, as the sprite table keeps them; above that, the
            # numbers a run names it by — whose it is, one up so nought is nobody's, and which picture
            # it is showing.
            def sprite_attributes_word(obj, picture, palette, level)
              behind = behind_scenery?(level) ? Console::GBCHardware::OBJ_BEHIND : 0
              whose = @drawn_sprites.name_number(obj.declared) + 1
              palette | behind | (whose << 8) | (@drawn_sprites.picture_number(picture) << 16)
            end

            # The palette picture +name+ is drawn in with the list +colors+ (nil for its own): the
            # colour each of its places shows, as the interpreter draws it. +scene+ is the scene whose
            # own lists the sprite wearing it is numbered among (#lists_scene).
            def palette_of(name, colors, scene: nil)
              written = colors_written_by_game(name, colors)
              return @art.painted_sprite_palette(name, written, scene: scene) if written

              # The pixels read once a picture and list a build: every sprite showing it asks again.
              image = picture_named(name)
              pixels = @cache.facts.sprite_pixels[[name, colors]] ||= sprite_pixels(image, colors)
              @art.sprite_palette(name, image, pixels, scene: scene)
            end

            # The colours by place, see-through first, of picture +name+ drawn with the list +colors+
            # (nil for its own), where its places are the ones the game writes as it runs: a picture
            # it paints, or one drawn from sprite tiles it loads. Nil for any other picture.
            def colors_written_by_game(name, colors)
              run = picture_painting(name)
              return painted_colors(run, colors) if run

              pose = tile_pose_named(name)
              return nil unless pose

              own = tile_pose_colors(pose)
              colors ? Array.new([[own.length, colors.length].max, Art::PLACES].min) { |place| colors[place] || own.fetch(place, 0) } : own
            end

            # The slots each sprite picture's colours take in its palettes (GBC::SpriteSlots), laid out
            # once a build from every picture a sprite the game places shows, and every set of colours
            # #pose_rows draws it in, so two pictures of the same colours can share a palette whatever
            # order their pixels use them in. Nil, every picture in its own order, where the layout is
            # not worth its bytes (SpriteSlots.layout_for) and in a try that lends the lists, which
            # SpriteSlots says why it does not lay out.
            #
            # Only a picture whose tiles are among the ones every screen shares is laid out. One the
            # game paints or loads the tiles of keeps the places it writes; one in a group of pictures,
            # or one whose tiles a scene brings in (Art#picture_tile), shares its tiles with no other
            # picture's, which the layout's count of tiles does not model. Each of those keeps its own
            # order, and its palettes are counted as reserved: the eight less those are what the
            # layout has. A scene's pictures are its own only in a try whose scenes bring them in, so
            # a layout is made for each kind of try.
            def sprite_slots
              return nil if @lends_sprite_colors

              layouts = @cache.facts.sprite_slots
              kind = @plans_scene_pictures ? :scene_pictures : :every_picture_shared
              layouts[kind] = laid_out_sprite_slots || false unless layouts.key?(kind)
              layouts[kind] || nil
            end

            # The layout of the pictures the game's placed sprites show (#sprite_slots), or nil.
            def laid_out_sprite_slots
              apart = grouped_pictures.keys | (@plans_scene_pictures ? scene_pictures.keys : [])
              sets = Hash.new { |all, name| all[name] = [] }
              reserved = []
              placed = @reachable.select { |node| node.kind == :present_objects }.flat_map(&:names).uniq
              placed.filter_map { |name| @objects[name] }.each do |obj|
                drawn = sets_drawn_with(Array(obj.recolors)).flatten(1)
                obj.poses.each do |name|
                  if !cut_from_own_pixels?(name)
                    reserved.concat(drawn.filter_map { |colors| colors_written_by_game(name, colors) }.map { |colors| Art.painted_palette(colors) })
                  elsif apart.include?(name)
                    reserved.concat(sprite_slots_picture(name, drawn).own_order_palettes)
                  else
                    sets[name] |= drawn
                  end
                end
              end
              pictures = sets.map { |name, colors| sprite_slots_picture(name, colors) }
              SpriteSlots.layout_for(pictures, reserved: reserved, piece_height: piece_height)
            end

            # Whether sprite picture +name+ is one of the game's pictures, whose tiles the build cuts
            # from its pixels, rather than one it paints or loads the tiles of as it runs.
            def cut_from_own_pixels?(name) = @pictures.key?(name) && !picture_painting(name) && !tile_pose_named(name)

            # Picture +name+ drawn in each of +sets+ (nil for its own colours), as SpriteSlots lays it
            # out: each drawing the colour of each of its own places, as #palette_of would draw it.
            def sprite_slots_picture(name, sets)
              image = picture_named(name)
              places = Art.own_sprite_places(image)
              drawings = sets.map do |colors|
                pixels = @cache.facts.sprite_pixels[[name, colors]] ||= sprite_pixels(image, colors)
                Art.colors_by_place(places, pixels, places.max.to_i + 1).drop(1)
              end
              SpriteSlots::PictureColors.new(name: name, width: image.width, height: image.height, places: places,
                                             drawings: drawings.uniq, fixed: !image.pieces.nil?)
            end

            # A sprite picture's pixels as the interpreter draws them (Reference#blit_image): the
            # number the picture stores, the colour +colors+ puts in its place when the sprite is
            # drawn with that list (Assets::Recolor), or Art::NOT_DRAWN where it is see-through.
            def sprite_pixels(image, colors)
              recolor = colors && Assets::Recolor.of(image, colors)
              Array.new(image.width * image.height) do |at|
                next Art::NOT_DRAWN unless image.drawn_at?(at)

                recolor ? recolor.color_for(at, image.raw_at(at)) : image.raw_at(at)
              end
            end

            def picture_named(name)
              @cache.image(@pictures.fetch(name) { raise LoweringError, "a sprite shows the picture #{name.inspect}, which is not defined" })
            end

            # Reference#pixels_overlap?: each side's picture now, and where the second stands from the
            # first.
            def value_of_pixels_overlap(node)
              runtime_call("rt_pixels_overlap", [picture_collided(node.a_poses, node.a_pose),
                                                     picture_collided(node.b_poses, node.b_pose),
                                                     Build.binop(:-, node.b_x, node.a_x), Build.binop(:-, node.b_y, node.a_y)])
            end

            # Which picture a sprite collides as: the one of +poses+ its pose names, counted back from
            # the last for a pose below nought (Reference#collision_sprite).
            def picture_collided(poses, pose)
              poses.each { |name| refuse_too_big_to_collide!(name) }
              pictures = drawing_table("collision_pictures", 2, poses.map { |name| picture_number(name) })
              Entry.new(pictures, 2, true, RuntimeValue.new("rt_pose_place", [value_node(pose), Build.int(poses.length)]))
            end

            # A picture made of pieces can be bigger than the mask a test of its pixels walks (Art::
            # LARGEST_SPRITE); a sprite showing one is refused that test, and told to test by a box.
            def refuse_too_big_to_collide!(name)
              if tile_pose_named(name)
                raise LoweringError, "a sprite showing the picture #{name.inspect} is tested pixel by pixel for touching " \
                                     "another, and that picture is drawn from sprite tiles the game loads, so a Game " \
                                     "Boy Color does not know its pixels. To fix this, give the sprite a hitbox:, " \
                                     "which is tested as a box."
              end
              image = picture_named(name)
              return if image.width <= Art::LARGEST_SPRITE && image.height <= Art::LARGEST_SPRITE

              raise LoweringError, "a sprite showing the picture #{name.inspect} is tested pixel by pixel for touching " \
                                   "another, and it is #{image.width}×#{image.height}. A Game Boy Color tests the " \
                                   "pixels of a picture of #{Art::LARGEST_SPRITE}×#{Art::LARGEST_SPRITE} at most. " \
                                   "To fix this, give the sprite a hitbox:, which is tested as a box."
            end

            # --- fades and tints ---

            # Reference#exec_fade and #exec_tint, as a walk of the colours (IR::Fading walks every fade
            # on a console that cannot blend; PaletteWalk says what the walk is and when it is done).
            def emit_fade(node) = emit_palette_walk(node)
            def emit_tint(node) = emit_palette_walk(node)

            def emit_palette_walk(node)
              walk = PaletteWalk.walk_for(node)
              runtime_call("rt_tint", [Build.int(walk.toward), Build.int(walk.color), walk.steps])
            end

            # --- tables of the drawing's numbers ---

            # A table of numbers one drawing step reads, kept in the data, and its label: +bytes+ an
            # entry, each kept as its low bytes (an Entry reading it decides whether with its sign).
            # A +banked+ one is kept in a bank of the cartridge of its own, for a runtime routine
            # that puts it in view as it reads it (a BankedAddress), rather than in the part always
            # in view, where a game's code and tables need the room.
            def drawing_table(what, bytes, entries, banked: false)
              label = "#{what} #{@drawing_tables.length + 1}"
              @drawing_tables << DrawingTable.new(label: label, bytes: bytes, entries: entries, banked: banked)
              label
            end

            # A table in the part always in view that several steps read the same of, kept once:
            # the one already made for +what+ with these numbers, or a new one. It is looked for
            # among the tables themselves, so one taken back with a measurement (#bytes_of) is
            # not found.
            def shared_drawing_table(what, bytes, entries)
              made = @drawing_tables.find do |table|
                !table.banked && table.label.start_with?("#{what} ") &&
                  table.bytes == bytes && table.entries == entries
              end
              made ? made.label : drawing_table(what, bytes, entries)
            end
          end
        end
      end
    end
  end
end
