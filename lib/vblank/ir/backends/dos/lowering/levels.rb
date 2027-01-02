# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        class Lowering
          # Maps, tiles and sprite pictures read a level at a time. A place in a map or a
          # background's record is 16 bits, so the build holds every scene's maps together to 64K
          # where it can, and the tiles to what a cell can name. A game past either keeps the maps
          # and tiles of each scene's own backgrounds in its file, and reads one scene's as it takes
          # over, over the last one's, as a console's games read a level as it begins
          # (Runtime::LevelReading). What every scene shows, and each background's record, stay in
          # memory.
          #
          # ### The art of such a build
          #
          # One scene's maps and tiles take the same places as the next one's: each is made past as
          # many noughts as what stays takes, so a place counted in it is the one it is read to,
          # and room for the biggest is left there.
          #
          # ### A level's own sprite pictures
          #
          # A build that reads its code by level reads the pictures only some levels' sprites show
          # with each of those levels, since a sprite's table, which stays, names one place for its
          # picture. The places are all in one room among the pictures, where two pictures overlap
          # only if no level shows both, so what stays grows with the biggest level and not with
          # the count of them. A level's are read before its scene runs, and before a sprite of it
          # is placed: a line can change the number that shows a scene with no line picking it.
          #
          # This is done only where the scenes take turns (IR::DownSceneChanges#picked_alone?)
          # and the game never waits part way through a pass (Backends::LevelScenes
          # #sprites_with_level?). A picture the game also draws itself, or paints from sprite
          # tiles, stays. One it compares (`overlaps?`) is read with the level whose routines alone
          # compare it. One compared by the game's own lines, a handler, or a routine two scenes
          # reach stays.
          #
          # ### Writing to a level's background
          #
          # Its cells are in memory only while its scene is up, so a change made from a line that
          # runs with another scene up is left unmade, which is what the interpreter shows
          # (IR::DownSceneChanges).
          module Levels
            # One scene's maps and tiles as the file keeps them, each a whole number of dwords,
            # which is what is copied up at a time.
            Block = Data.define(:scene, :maps, :tiles) do
              def bytes = maps + tiles

              def bytesize = maps.bytesize + tiles.bytesize
            end

            # One scene's sprite pictures as the file keeps them: runs of them as pairs of where
            # each goes in the room for pictures and its bytes, each a whole number of dwords.
            ScenePictures = Data.define(:scene, :runs) do
              def bytes = runs.map(&:last).join

              def bytesize = runs.sum { |_at, run| run.bytesize }
            end

            # A sprite picture the levels of +scenes+ read, and no other: its key among the art's
            # places, where it goes in the room for pictures, and its bytes.
            LevelPicture = Data.define(:key, :scenes, :at, :bytes) do
              def past = at + bytes.bytesize
            end

            # Every level's block and then every level's +pictures+, in the order the file keeps
            # them, and where one is read to: its maps +maps_at+ bytes into the art, its tiles
            # +tiles_after+ bytes past where the tiles start, and its pictures in the room that
            # starts +pictures_at+ bytes into the art.
            LevelArt = Data.define(:blocks, :maps_at, :tiles_after, :pictures, :pictures_at) do
              # The levels as the file has them, ahead of the code and art it ends with.
              def bytes = (blocks + pictures).map(&:bytes).join

              def bytesize = (blocks + pictures).sum(&:bytesize)
            end

            # The ones of +backgrounds+ that can be read with their scene: each a scene's own,
            # which no other scene's lines run beside (LevelScenes#own_background?), with no tile
            # the game paints, since the painting outlasts the scene. A status bar stays.
            def self.backgrounds_read_with_level(backgrounds, program, plan)
              scenes = LevelScenes.new(scenes: plan.scenes.keys, kept: [], handover: plan.handover)
              painted = program.walk.select { |node| node.kind == :tile_run && node.picture.nil? }.flat_map(&:tiles)
              backgrounds.select { |bg| !bg.bar? && scenes.own_background?(bg) && !bg.tiles.intersect?(painted) }
            end

            # The levels of a build that reads them, or nil.
            attr_reader :level_art

            # How many bytes the pictures read with levels would take beyond the room they share,
            # which is what a build that keeps them all has more of.
            def level_picture_bytes_saved
              pictures = @level_pictures.to_a
              pictures.sum { |picture| picture.bytes.bytesize } - pictures.map(&:past).max.to_i
            end

            def level_pictures? = !@level_pictures.to_a.empty?

            # +scene+'s sprite pictures read, where it has its own and another level's are in:
            # before its routine runs, and before a sprite of it is placed.
            def emit_pictures_read(scene)
              at = @level_art&.pictures&.index { |pictures| pictures.scene == scene }
              return unless at

              read = fresh_label("pictures_read")
              @asm.cmp(X86.mem(nil, @memory[Runtime::LevelReading::PICTURES_LOADED], size: 32), at + 1)
              @asm.je(read)
              @asm.call(Runtime::LevelReading.pictures_label(scene))
              @asm.label(read)
            end

            # A pass places each sprite with code of the sprite's own, which would stay in memory
            # and grow with every level. So in a build that reads its code by level, the placing of
            # a run of sprites one scene alone shows is a routine of its own, read with the scene's,
            # and the game's loop calls it while the scene is picked.
            LevelPlacing = Data.define(:routine, :scene_routine, :place)

            # Each routine that places one scene's sprites, with that scene's routine.
            def level_placing_claims = @level_placings.to_a.to_h { |placing| [placing.routine, placing.scene_routine] }

            private

            # Each sprite picture some levels show and not all, given its place in the room at the
            # start of the picture art, and the room left for the biggest level's.
            def lay_level_pictures
              @level_pictures = []
              return unless @memory.code_by_level && flat?

              pictures_by_showing_levels.sort_by.with_index { |(_, scenes), at| [-scenes.size, scenes.map(&:to_s).sort, at] }
                                        .each { |(name, set), scenes| lay_level_picture(name, set, scenes) }
              @picture_art << ("\0".b * @level_pictures.map(&:past).max.to_i)
            end

            # Each picture in each set of colours a level can read, as [name, set] => the levels
            # whose sprites show it.
            def pictures_by_showing_levels
              return {} unless LevelScenes.new(scenes: @plan.scenes.keys, kept: [], handover: @plan.handover).sprites_with_level?

              levels = @plan.scenes.keys.select { |scene| @plan.handover.picked_alone?(scene) }
              shown = sprite_pictures_by_scene
              with_sprites = shown.values.flat_map(&:to_a).uniq & levels
              drawn = pictures_drawn_by(@program.walk.reject { |node| node.kind == :pixels_overlap })
              add_comparing_scenes(shown)
              shown.select do |(name, _set), scenes|
                !drawn.include?(name) && !tile_poses.key?(name) && scenes.all? { |scene| levels.include?(scene) } &&
                  scenes.size < with_sprites.size
              end
            end

            # Every [name, set] a sprite shows, with the scenes of the sprites that show it, nil
            # for a sprite of no scene.
            def sprite_pictures_by_scene
              sprite_objects.each_value.with_object({}) do |sprite, shown|
                color_sets(sprite).each do |set|
                  sprite.poses.each { |name| (shown[[name, set]] ||= Set.new) << sprite.scene }
                end
              end
            end

            # A compare reads both its pictures as it runs, so the scene that runs it reads them
            # too: nil, which keeps them, where no one scene alone does.
            def add_comparing_scenes(shown)
              @program.walk.select { |node| node.kind == :pixels_overlap }.each do |node|
                scene = @plan.handover.only_scene_running(node)
                (node.a_poses + node.b_poses).each { |name| shown[[name, nil]]&.add(scene) }
              end
            end

            # The first place in the room clear of every picture a level of +scenes+ also reads.
            def lay_level_picture(name, set, scenes)
              image = picture_image(name)
              pixels = set ? recolored_pixels(name, set) : (0...(image.width * image.height)).map { |at| image.color_at(at) if image.drawn_at?(at) }
              bytes = [image.width, image.height].pack("v2") +
                      pixels.map { |color| color ? palette_entry(color) : Runtime::TRANSPARENT }.pack("C*")
              bytes = in_whole_dwords(bytes)
              at = 0
              @level_pictures.select { |other| other.scenes.intersect?(scenes) }.sort_by(&:at).each do |other|
                at = [at, other.past].max if other.at < at + bytes.bytesize
              end
              key = set ? [:recolored, name, set] : name
              @art_places[key] = at
              @picture_art_keys << key
              @level_pictures << LevelPicture.new(key: key, scenes: scenes, at: at, bytes: bytes)
            end

            # Each level's runs of pictures, after the levels' blocks.
            def add_level_pictures_to_levels
              return if @level_pictures.empty?

              runs = @plan.scenes.keys.filter_map do |scene|
                own = @level_pictures.select { |picture| picture.scenes.include?(scene) }
                ScenePictures.new(scene: scene, runs: picture_runs(own)) unless own.empty?
              end
              @level_art ||= LevelArt.new(blocks: [], maps_at: 0, tiles_after: 0, pictures: [], pictures_at: 0)
              @level_art = @level_art.with(pictures: runs)
            end

            # +pictures+ as runs of places that follow one another, each read in one go.
            def picture_runs(pictures)
              pictures.sort_by(&:at).chunk_while { |one, following| one.past == following.at }
                      .map { |run| [run.first.at, run.map(&:bytes).join] }
            end

            # +items+, the sprites and runs of sprites to place, each written by the block.
            def emit_placings_by_level(items, &place)
              return items.each(&place) unless @memory.code_by_level && @routine == Lowering::MAIN

              items.chunk_while { |one, following| same_placing_scene?(one, following) }.each do |run|
                scene, picked = placing_scene(run.first)
                next run.each(&place) unless scene

                emit_level_placing_call(scene, picked) { run.each(&place) }
              end
            end

            def same_placing_scene?(one, other)
              scene, picked = placing_scene(one)
              other_scene, other_picked = placing_scene(other)
              scene == other_scene && picked&.to_h == other_picked&.to_h
            end

            # The routine of the scene +item+ is placed for, and the test among those its sprites
            # are shown under that holds only while the scene is picked. Nil where they are not all
            # one scene's under one such test, or a list the game made orders them, which is read
            # whether or not any of them shows.
            def placing_scene(item)
              return if item.is_a?(Build::DrawOrder) && !order_read_by_slots?(item, lists_dropped_from_front)

              sprites = item.is_a?(Build::DrawOrder) ? run_sprites(item) : [item]
              scene = sprites.first&.scene
              # Only where no pass runs two scenes: a second one's code would be read again here.
              return unless scene && sprites.all? { |sprite| sprite.scene == scene } && @plan.handover.picked_alone?(scene)

              tests = sprites.map { |sprite| factors_of(sprite.active).find { |test| picks_scene?(test, scene) } }
              [Lowering.routine_label(scene), tests.first] if tests.all? && tests.map(&:to_h).uniq.one?
            end

            # The values +node+ multiplies: a sprite is shown where every one is one.
            def factors_of(node)
              node.kind == :binop && node.op == :* ? factors_of(node.lhs) + factors_of(node.rhs) : [node]
            end

            def picks_scene?(test, scene)
              return false unless test.kind == :binop
              return picks_scene?(test.lhs, scene) && picks_scene?(test.rhs, scene) if test.op == :or

              test.op == :== && test.lhs.kind == :var_ref && test.rhs.kind == :int &&
                scene_picking_values.include?([test.lhs.name, test.rhs.value, scene])
            end

            # Each variable, value and scene a choice between scenes names.
            def scene_picking_values
              @scene_picking_values ||= @program.walk.select { |node| Frames.scene_dispatch?(node) }.flat_map do |node|
                node.clauses.map { |value, scene| [node.var, value, scene] }
              end.to_set
            end

            def emit_level_placing_call(scene_routine, picked, &place)
              @level_placings ||= []
              routine = "#{scene_routine} sprites #{@level_placings.size}"
              not_picked = fresh_label("level_sprites_not_picked")
              jump_unless(picked, not_picked)
              call_routine(routine)
              place_label(not_picked)
              @level_placings << LevelPlacing.new(routine: routine, scene_routine: scene_routine,
                                                  place: -> { place.call })
            end

            def emit_level_placings
              @level_placings.to_a.each do |placing|
                @routine = placing.routine
                start = @asm.here
                @asm.label(@routine)
                placing.place.call
                @asm.ret
                routine_spans[@routine] = start...@asm.here
              end
            end

            def read_with_level?(bg)
              return false unless @memory.reads_levels

              @level_backgrounds ||= Levels.backgrounds_read_with_level(scenery_backgrounds, @program, @plan)
              @level_backgrounds.any? { |own| own.equal?(bg) }
            end

            # The tiles, maps and record of every background, by its number: what stays first, and
            # then each level's past it.
            def make_background_records
              records = Array.new(scenery_backgrounds.size)
              leveled, staying = (0...scenery_backgrounds.size).partition { |number| read_with_level?(scenery_backgrounds[number]) }
              staying.each { |number| records[number] = scenery_record(scenery_backgrounds[number], number) }
              lay_level_art(leveled, records) unless leveled.empty?
              records
            end

            def lay_level_art(numbers, records)
              art = @art
              tiles = @tile_art
              map_rows = @map_rows_at || {}
              blocks = numbers.group_by { |number| scenery_backgrounds[number].scene }.map do |scene, own|
                @art = "\0".b * art.bytesize
                @tile_art = "\0".b * tiles.bytesize
                @map_rows_at = map_rows.dup # a map kept already is found, and another level's is not
                own.each { |number| records[number] = scenery_record(scenery_backgrounds[number], number) }
                Block.new(scene: scene, maps: in_whole_dwords(@art.byteslice(art.bytesize..)),
                          tiles: in_whole_dwords(@tile_art.byteslice(tiles.bytesize..)))
              end
              @level_art = LevelArt.new(blocks: blocks, maps_at: art.bytesize, tiles_after: tiles.bytesize,
                                        pictures: [], pictures_at: 0)
              @art = art << ("\0".b * blocks.map { |block| block.maps.bytesize }.max)
              @tile_art = tiles << ("\0".b * blocks.map { |block| block.tiles.bytesize }.max)
              @map_rows_at = map_rows
            end

            def in_whole_dwords(bytes) = bytes.ljust((bytes.bytesize + 3) / 4 * 4, "\0")

            # +scene+'s maps and tiles read in as it takes over, where it is a level. The changes
            # held for a level's background are let go first: its cells are about to be another's.
            def emit_level_read(scene)
              return unless @level_art&.blocks&.any? { |block| block.scene == scene }

              forget_held_level_cells if Scenery.holds_cells?(@program)
              @asm.call(Runtime::LevelReading.routine_label(scene))
            end

            def forget_held_level_cells
              scenery_backgrounds.each_with_index do |bg, number|
                next unless read_with_level?(bg)

                @asm.mov(:si, @art_places.fetch([:background, number]))
                @asm.call("rt_scenery_forget_held")
              end
            end

            # #for_background for a change to cells or a map: to a level's background, made only
            # while its scene is up. A name several scenes declare is tested for the scene already.
            def for_background_change(node)
              for_background(node) do |number|
                bg = scenery_backgrounds[number]
                next yield(number) unless read_with_level?(bg) && changed_while_down?(node, bg)

                down = fresh_label("level_down")
                jump_unless(Build.binop(:==, Build.var_ref(@scene), Build.int(@plan.scenes.fetch(bg.scene))), down)
                yield number
                place_label(down)
              end
            end

            def changed_while_down?(node, bg)
              !@plan.handover.background_named(node, scene: @lowering_scene, error: LoweringError).nil? &&
                @plan.handover.change_can_run_while_down?(bg)
            end
          end
        end
      end
    end
  end
end
