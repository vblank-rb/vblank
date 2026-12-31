# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        class Lowering
          # Sprites kept to one pose in video memory at a time (+pose_rooms+, the sprites' names),
          # for a game whose sprites do not fit the console's 512 tiles any other way. A Super
          # Nintendo's own games keep a big character this way: room for the one pose it shows, and
          # that pose's tiles copied there from the cartridge in the blank as the character changes,
          # just before the sprite table that shows it.
          #
          # A sprite kept so has pictures of its own, drawn from its room (Art#place_pose_room).
          # Each call that places it notes the picture it shows (rt_sprite_place_roomed), the end of
          # the pass lists the rooms whose picture changed (rt_pose_rooms_prepare), and the blank
          # copies them in (rt_pose_copies, Runtime::PoseRooms).
          #
          # Which sprites are kept so is chosen as a try runs out of tiles (#more_pose_rooms): the
          # sprites facing the same poses that give the most tiles back, and again while the game
          # does not fit. One blank has room for only so many poses: the rest wait, each sprite
          # showing the pose its room holds until it has had its copy (Runtime::PoseRooms). One
          # pose too big for a blank can never be copied, so it is refused.
          module PoseRooms
            # The label of the table of where each picture's room copy is, by the picture's number.
            RECORDS = "art pose records"

            # The label of the table of the most each room's copy takes of a blank, by room.
            MOST = "art pose most"

            # What a reader of the running cartridge is told of its rooms (SNES::PoseWaits).
            # +sprites+ names each room's sprite, +pictures+ each picture drawn from a room by its
            # number as
            # [pose, which list of colours, -1 for its own], +wait_bound+ the most passes on end a
            # pose can wait, 0 where every screen's rooms fit one blank together.
            Rooms = Data.define(:sprites, :pictures, :wait_bound)

            # Refused: a sprite that must change pose in video memory has a pose no blank can copy.
            class TooMuchToCopy < LoweringError; end

            public def pose_rooms_told
              return nil if roomed_objects.empty?

              pictures = @art.sprite_pictures.filter_map do |key, picture|
                [picture.number, [key.pose, list_drawn_with(@objects.fetch(key.sprite), key.swapped)]] if key.is_a?(Art::RoomKey)
              end
              Rooms.new(sprites: roomed_objects.map(&:name), pictures: pictures.to_h, wait_bound: pose_wait_bound)
            end

            private

            # A wait needs more poses changing than a blank has room for, beside the most changed
            # map cells one blank can carry. Where rooms do not fit, each pass that waits sets one
            # waiting room aside in turn, so each waits at most once for each room there is.
            def pose_wait_bound
              cells = (Runtime::Picture::MOST_CELLS * Runtime::PoseRooms::BYTES_A_CELL) +
                      (Runtime::Picture::CELL_SETUP_LINES * Runtime::Blank::BYTES_A_LINE)
              rooms = screens_of_rooms.map { |screen| roomed_objects.select { |obj| on_screen?(obj, screen) } }
              fit = rooms.all? { |there| there.sum { |obj| most_copy_cost(obj) } <= pose_share - cells }
              fit ? 0 : pose_room_count
            end

            # The bytes of new poses a blank of this game has room for.
            public def pose_share
              strips = BigMapRules.any?(@program) ? Runtime::PoseRooms::STRIP_BYTES : 0
              Runtime::PoseRooms::BLANK_POSE_BYTES - strips
            end

            def list_drawn_with(obj, swapped)
              return -1 unless swapped

              obj.recolors.index { |list| colors_of_list(list) == swapped }
            end

            def colors_of_list(list) = list.is_a?(Symbol) ? color_list_named(list).colors : list

            # Whether the game can change which pose +obj+ shows: it faces more than one, and its
            # pose is not a number the build knows.
            def pose_changes?(obj) = obj.poses.uniq.length > 1 && folded(obj.pose).nil?

            def roomed_object?(obj) = @pose_rooms_named.include?(obj.name)

            # The name the art keeps +obj+'s picture +pose+ under, in the colours +swapped+ or its
            # own.
            def art_key(obj, pose, swapped = nil)
              return Art::RoomKey.new(pose: pose, swapped: swapped, sprite: obj.name) if roomed_object?(obj)

              swapped ? [pose, swapped] : pose
            end

            def picture_shown(obj, pose, swapped = nil) = @art.sprite_pictures.fetch(art_key(obj, pose, swapped))

            # The sprites kept to a room, in the order declared: a room's number is its place here.
            def roomed_objects = @roomed_objects ||= @objects.values.select { |obj| roomed_object?(obj) }

            public def pose_room_count = roomed_objects.length

            # Whether some sprite that is not kept to a room shows the picture +name+, or wears
            # +list+ with it, so the picture takes tiles of its own in video memory.
            def kept_whole?(name, list = nil)
              users = @objects.values.select { |obj| obj.poses.include?(name) && (list.nil? || obj.recolors.include?(list)) }
              users.empty? || users.any? { |obj| !roomed_object?(obj) }
            end

            # The block, which reserves colours for a picture: its tiles take no places where only
            # rooms draw it.
            def reserving_tiles_if(whole, &block)
              whole ? block.call : @art.with_scratch_sprite_tiles(&block)
            end

            def make_room_picture(obj, pose, mixed, number: @art.sprite_pictures.length)
              @art.room_sprite_picture(art_key(obj, pose), @cache.image(picture_named(pose)), mixed: mixed.include?(pose),
                                                                                             held: picture_palette_in_places(pose, mixed.include?(pose)),
                                                                                             scenes: colors_scenes_of_picture(pose), number: number)
            end

            # The pictures of the sprites kept to a room that are not made yet, then each room
            # placed and the numbers the pass keeps of them.
            def make_pose_rooms(mixed)
              return if roomed_objects.empty?

              roomed_objects.each { |obj| obj.poses.uniq.each { |pose| make_room_picture(obj, pose, mixed) } }
              place_pose_rooms
              refuse_pose_over_blank!
              reserve_pose_room_numbers
            end

            # The rooms of every screen's sprites first (Art#place_pose_room), then each scene's.
            def place_pose_rooms
              every_screen, of_one_scene = roomed_objects.partition { |obj| room_scene(obj).nil? }
              (every_screen + of_one_scene).each { |obj| @art.place_pose_room(room_keys(obj), room_scene(obj)) }
            end

            def room_scene(obj) = @sprite_tiles ? obj.scene : nil

            def room_keys(obj)
              colors = [nil, *obj.recolors.map { |list| colors_of_list(list) }]
              colors.flat_map { |swapped| obj.poses.uniq.map { |pose| art_key(obj, pose, swapped) } }.uniq
            end

            # What copying the picture +key+ into its room takes of a blank, counted as bytes.
            def copy_cost(key)
              runs = @art.room_runs(key)
              Runtime::PoseRooms::BYTES_A_COPY + runs.sum { |run| run.bytes.bytesize + Runtime::PoseRooms::BYTES_A_RUN }
            end

            def most_copy_cost(obj) = room_keys(obj).map { |key| copy_cost(key) }.max

            # The screens a room can change on: each scene's, or the one screen of a game with none.
            def screens_of_rooms = @scenes.empty? ? [nil] : @scenes.keys

            def on_screen?(obj, screen) = obj.scene.nil? || obj.scene == screen

            def refuse_pose_over_blank!
              over = roomed_objects.select { |obj| most_copy_cost(obj) > Runtime::PoseRooms::BLANK_POSE_BYTES }
              refuse_too_much_to_copy!(over) unless over.empty?
            end

            def refuse_too_much_to_copy!(objects)
              names = objects.map { |obj| ":#{obj.declared || obj.name}" }.uniq.join(", ")
              raise TooMuchToCopy, "The pictures of the sprites do not fit in video memory. A pose of #{names} " \
                                   "is too big to copy in one blank, so it cannot change there. To fix this, " \
                                   "make the poses of #{names} smaller."
            end

            def reserve_pose_room_numbers
              words = ((2 * pose_room_count) + 3) & ~3 # the start table writes four bytes at a time
              [Runtime::PoseRooms::WANTED, Runtime::PoseRooms::SENT, Runtime::PoseRooms::INSTEAD].each do |name|
                reserve_started_at_none(name, words)
              end
              reserve_started_at_none(Runtime::PoseRooms::FIRST, 4)
              [Runtime::PoseRooms::QUEUE, Runtime::PoseRooms::FILLS].each { |name| @memory.reserve(name, words) }
              [Runtime::PoseRooms::QUEUED, Runtime::PoseRooms::FILLED, Runtime::PoseRooms::COST,
               Runtime::PoseRooms::LEFT, Runtime::PoseRooms::DRAWINGS, Runtime::PoseRooms::PREPARED].each { |name| @memory.reserve(name, 2) }
            end

            def reserve_started_at_none(name, bytes)
              address = @memory.reserve(name, bytes)
              (0...bytes).step(4) { |at| @starts << [address + at, -1] }
            end

            # --- choosing ---

            # The sprites to keep to a room in the next try, those of this one and the group facing
            # the same poses that gives the most tiles back, or nil where the tiles that ran out are
            # not the sprites' or no group gives any back. Where only groups with a pose too big to
            # copy are left, refused, or nil with +refuse+ off.
            public def more_pose_rooms(refuse: true)
              full = @art&.full_sprite_scenes
              return nil if full.nil? || full.empty?

              groups = @objects.values.select { |obj| room_candidate?(obj, full) }.group_by { |obj| obj.poses.uniq.sort }
              freed = groups.filter_map do |poses, objects|
                gives = tiles_given_back(poses, objects)
                [gives, objects] if gives.positive?
              end
              fits, over = freed.partition { |_, objects| objects.all? { |obj| poses_fit_blank?(obj) } }
              best = fits.max_by(&:first)
              return @pose_rooms_named + best.last.map(&:name) if best

              refuse_too_much_to_copy!(over.max_by(&:first).last) if refuse && !over.empty?
              nil
            end

            def room_candidate?(obj, full)
              return false if roomed_object?(obj) || obj.over_picture || !pose_changes?(obj)
              return false if obj.poses.intersect?(@tile_runs.filter_map(&:picture))

              full.include?(nil) || obj.scene.nil? || full.include?(obj.scene)
            end

            # What the pictures +poses+ of +objects+ take of video memory kept whole, less a room of
            # the biggest of them for each sprite. A copy of a pose in another list of colours takes
            # places of its own, but where the game draws copies from their pose's own tiles.
            def tiles_given_back(poses, objects)
              tiles = poses.map { |pose| pose_tiles(pose) }
              copies = @shared_pose_tiles ? 0 : objects.flat_map(&:recolors).uniq.length
              (tiles.flatten(1).uniq.length * (1 + copies)) - (tiles.map(&:length).max * objects.length)
            end

            def poses_fit_blank?(obj)
              most = obj.poses.map { |pose| pose_tiles(pose).length }.max
              Runtime::PoseRooms::BYTES_A_COPY + (most * Art::TILE_BYTES) <= Runtime::PoseRooms::BLANK_POSE_BYTES
            end

            # The tiles of the picture +pose+ that draw something, each by the colour at each pixel.
            def pose_tiles(pose)
              (@pose_tiles ||= {})[pose] ||= begin
                image = @cache.image(picture_named(pose))
                image.pieces ? piece_tiles(image) : grid_tiles(image)
              end
            end

            def piece_tiles(image) = image.small_pieces.map { |_, _, own| own.bytes }.reject { |bytes| bytes.all?(&:zero?) }

            def grid_tiles(image)
              cut = SpritePieces.cut(image.width, image.height) do |x, y|
                at = (y * image.width) + x
                image.drawn_at?(at) ? image.color_at(at) + 1 : 0
              end
              cut.map { |_, _, colors| colors }
            end

            # --- the cartridge ---

            # For each picture drawn from a room, by its number: what its copy takes of a blank,
            # where its tiles are, and the place and bytes of each run of them. Each list of tiles
            # is kept once, whichever rooms it goes into.
            def pose_room_sections
              return [] if roomed_objects.empty?

              tiles = {}
              asm = W65816.new(RECORDS, holds: Picture::ART)
              asm.label(RECORDS)
              keys = @art.sprite_pictures.sort_by { |_, picture| picture.number }.map(&:first)
              keys.each do |key|
                if key.is_a?(Art::RoomKey)
                  asm.data_longs("#{RECORDS} #{@art.sprite_pictures.fetch(key).number}")
                  asm.data_bytes(0)
                else
                  asm.data_bytes(0, 0, 0, 0)
                end
              end
              keys.grep(Art::RoomKey).each { |key| write_pose_record(asm, key, tiles) }
              [asm.section, most_copy_section, *tiles.map { |bytes, label| bytes_section(label, bytes) }]
            end

            def most_copy_section
              asm = W65816.new(MOST)
              asm.label(MOST)
              roomed_objects.each { |obj| asm.data_words(most_copy_cost(obj)) }
              asm.section
            end

            def write_pose_record(asm, key, tiles)
              runs = @art.room_runs(key)
              bytes = runs.map(&:bytes).join
              label = tiles[bytes] ||= "art pose tiles #{tiles.length}"
              asm.label("#{RECORDS} #{@art.sprite_pictures.fetch(key).number}")
              asm.data_words(copy_cost(key))
              asm.data_longs(label)
              asm.data_bytes(0)
              asm.data_words(runs.length)
              runs.each do |run|
                asm.data_words(Runtime::Picture::SPRITE_TILES + (run.first * Art::TILE_BYTES / 2), run.bytes.bytesize)
              end
            end
          end
        end
      end
    end
  end
end
