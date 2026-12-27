# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        class Lowering
          # A sprite kept to one pose in video memory, lowered for a Genesis. Mixed into Lowering.
          #
          # Every picture a sprite can show normally sits in video memory for as long as its scene is up,
          # so showing another pose is pointing the sprite table at other tiles. A big character with many
          # frames can need more tiles than video memory holds beside the screen's other pictures (1471 in
          # all). The console's own games give such a character a room of tiles for one frame, and when he
          # changes frame they have the video chip copy that frame's tiles into the room from the cartridge
          # in the blank: Dr. Robotnik's Mean Bean Machine copies 88 tiles of Robotnik's for each frame of
          # his it shows. The Advance's build does the same (GBA::ScreenLayout#pick_set_for_one_frame).
          #
          # How it is decided, as the Advance decides it. A sprite whose pose the game can change (it faces
          # more than one, and its pose is not a number fixed as the game is built) can give tiles back.
          # The sprites facing the same poses, in the same order, are weighed together, as they read one
          # table of pictures: the tiles their poses take, less a room for each of them. The build that ran
          # out of tiles is tried again with the group that gives the most kept to one pose (#streamed_after),
          # and again with the next, until the tiles fit or none would give any back. A game whose tiles fit
          # is never built this way, so it is the bytes it was.
          #
          # What it costs. The pose each such sprite shows is noted as it is placed, one instruction. The
          # blank at the end of the pass (Runtime::Tiles#emit_upload) compares it with the pose last copied
          # in, and copies only on a change, before the sprite table that shows it, so the frame that first
          # shows a pose draws it from its own tiles. The rooms together are held to what the video chip
          # moves in a blank beside the sprite table, the colours and a bending game's line table (#most_room_tiles), so every room changing on
          # one frame still lands before the screen is drawn.
          #
          # A big map that jumps writes a whole view in the same blank, and the two can be more
          # than it moves. Each room then has a second copy, in video memory no picture takes, and
          # the poses go into the copy not shown a blank ahead of the rest (#emit_rooms_prepared).
          module PoseRooms
            # The most tiles all the rooms may hold together: what the video chip copies in one blank, less
            # the sprite table and the colour memory, which are copied in the same blank.
            MOST_TILES = (Console::GenesisHardware::BLANK_DMA_BYTES - (Runtime::Tiles::MOST_SPRITES * Runtime::Tiles::SPRITE_BYTES) -
                          (Art::PALETTES * Art::PLACES * 2)) / Art::TILE_BYTES

            # ...and in a game that bends a background row by row, less the table of every line's scroll too,
            # which the same blank copies after the poses (Runtime::Tiles#emit_scroll_written).
            MOST_TILES_BESIDE_LINES = (Console::GenesisHardware::BLANK_DMA_BYTES - (Runtime::Tiles::MOST_SPRITES * Runtime::Tiles::SPRITE_BYTES) -
                                       (Art::PALETTES * Art::PLACES * 2) -
                                       (Runtime::Tiles::LINES * Runtime::Tiles::LINE_BYTES)) / Art::TILE_BYTES

            # The most tiles all this game's rooms may hold together.
            def most_room_tiles = bends.any? ? MOST_TILES_BESIDE_LINES : MOST_TILES

            # The routine the blank calls.
            POSES_SENT = "art poses sent"

            # The routines of a game with a big map (#big_map_rooms_sections): the one a pass calls
            # before it waits, the one the blank calls before it changes anything on the screen, and
            # the sprite table's renaming.
            ROOMS_PREPARED = "art rooms prepared"
            ROOMS_COPIED_AHEAD = "art rooms copied ahead"
            NOTES_RENAMED = "art notes renamed"

            # A sprite's room: its first tile, the first tile of its second copy (nil for none),
            # how many tiles it holds, the poses it faces, and where in work RAM are kept the pose
            # it shows (+wanted+) and the pose last copied into the room (+sent+), each -1 for none
            # yet, and the video memory address of the copy shown (+shown+, nil for a room with
            # one).
            PoseRoom = Data.define(:first, :spare, :tiles, :poses, :wanted, :sent, :shown)

            # Video memory no picture is put in while the planes are 32 rows down, as tiles (the
            # first and how many): each plane's map is 4K at the start of an 8K block. A second copy
            # of the rooms goes there.
            SPARE_TILES = Ractor.make_shareable(
              [Runtime::Tiles::PLANE_A_AT, Runtime::Tiles::PLANE_B_AT]
                .map { |map| [(map + 0x1000) / Art::TILE_BYTES, 0x1000 / Art::TILE_BYTES] }
            )

            # Whether the copy of the rooms shown is the second one.
            SECOND_SHOWN = "art rooms second copy shown"

            # The words the video chip moves in one blank, less the sprite table, the scroll and
            # every colour.
            BLANK_WORDS = (Console::GenesisHardware::BLANK_DMA_BYTES - (Runtime::Tiles::MOST_SPRITES * Runtime::Tiles::SPRITE_BYTES) -
                           8 - (Art::PALETTES * Art::PLACES * 2)) / 2

            # The words of a big map's view (Runtime::BigMaps), as the video chip copies it.
            VIEW_WORDS = Runtime::BigMaps::VIEW_ROWS * Runtime::BigMaps::PLANE_COLUMNS

            # Whether a sprite of the game is kept to one pose in video memory.
            public def streams_poses? = !@pose_rooms.to_h.empty?

            # The sprites to keep to one pose in the try after one that ran out of tiles with +streamed+ kept so
            # (Genesis#build): those, and the group of sprites facing the same poses that gives the most tiles
            # back. Nil where no group left would give any back, or its rooms would be more than #most_room_tiles.
            # Asked of a try whose sprite pictures are cut already (Picture#make_sprite_art).
            #
            # A sprite drawn from copies of its poses in each list's colours (Picture#remapped?) is never one:
            # a room holds the pose as the cartridge keeps it, so streamed it would go back to a palette for
            # each list, which is what did not fit. Nor is a sprite facing any of the same poses, since the
            # copied sprite keeps those poses whole and streaming the other gives none of their tiles back.
            public def streamed_after(streamed)
              return nil unless tiled?

              rooms = streamed.sum { |name| room_tiles(@objects.fetch(name).poses) }
              copied = @objects.values.select { |obj| remapped?(obj) }.flat_map(&:poses)
              groups = @objects.values.reject { |obj| streamed.include?(obj.name) || obj.poses.intersect?(copied) }
                               .select { |obj| pose_changes?(obj) }.group_by(&:poses)
              freed = groups.filter_map do |poses, objects|
                next unless poses.all? { |name| @art.cut_of(name) }

                room = room_tiles(poses)
                next if rooms + (room * objects.length) > most_room_tiles

                gives = poses.uniq.flat_map { |name| @art.cut_tiles(name) }.uniq.length - (room * objects.length)
                [gives, objects] if gives.positive?
              end
              best = freed.max_by(&:first) or return nil
              (streamed + best.last.map(&:name)).freeze
            end

            private

            # Whether the game can change which pose +obj+ shows: it faces more than one, and its pose is
            # not a number the build knows.
            def pose_changes?(obj) = obj.poses.uniq.length > 1 && folded(obj.pose).nil?

            def streamed?(obj) = @streamed.include?(obj.name)

            # The tiles a room for +poses+ holds: the most any of them is cut into.
            def room_tiles(poses) = poses.uniq.map { |name| @art.cut_tiles(name).length }.max

            # What a sprite's picture drawn from its room is kept under in the art.
            def room_key(obj, name) = [:room, obj.name, name]

            # ...and drawn from the room's second copy (#make_second_rooms).
            def second_room_key(obj, name) = [:second_room, obj.name, name]

            # Each sprite kept to one pose given its room, among the tiles every screen shows, and its pictures
            # drawn from it (Art#room_picture); and the two numbers the blank compares (PoseRoom). Made before
            # any scene takes its copy of the tiles (Art#pose_room).
            def make_pose_rooms
              @pose_rooms = {}
              @objects.each_value do |obj|
                next unless streamed?(obj)

                obj.poses.uniq.each { |name| cut_sprite_picture(name) }
                tiles = room_tiles(obj.poses)
                first = @art.pose_room(tiles, "the room for one pose of the sprite :#{obj.name}")
                obj.poses.uniq.each { |name| @art.room_picture(room_key(obj, name), name, first) }
                wanted = @memory.reserve("the pose the sprite #{obj.name.inspect} shows", 4)
                sent = @memory.reserve("the pose copied into the room of the sprite #{obj.name.inspect}", 4)
                @starts << [wanted, -1] << [sent, -1]
                @pose_rooms[obj.name] = PoseRoom.new(first: first, spare: nil, tiles: tiles, poses: obj.poses, wanted: wanted, sent: sent, shown: nil)
              end
              make_second_rooms
            end

            # A second copy of each room, in the video memory beside the planes' maps
            # (SPARE_TILES), for a game whose big map can rewrite a whole view in the blank
            # (#emit_rooms_copied_ahead). A room that fits neither hole has none.
            def make_second_rooms
              return unless @pose_rooms.any? && @backgrounds.any? { |bg| big_map?(bg) }

              @memory.reserve(Runtime::Tiles::ROOMS_COPY_AHEAD, 2)
              return unless plane_size.last == 32

              free = SPARE_TILES.map(&:dup)
              @pose_rooms.to_h.each do |name, room|
                hole = free.find { |_, left| left >= room.tiles } or next

                spare = hole[0]
                hole[0] += room.tiles
                hole[1] -= room.tiles
                obj = @objects.fetch(name)
                obj.poses.uniq.each { |pose| @art.room_picture(second_room_key(obj, pose), pose, spare) }
                shown = @memory.reserve("the copy of the room of the sprite #{name.inspect} shown", 4)
                @starts << [shown, room.first * Art::TILE_BYTES]
                @pose_rooms[name] = room.with(spare: spare, shown: shown)
              end
              @memory.reserve(SECOND_SHOWN, 2) unless second_rooms.empty?
            end

            def second_rooms = @pose_rooms.to_h.select { |_, room| room.spare }

            # A0 made the table of pictures that name the second copy of +obj+'s room, where that
            # is the copy shown (#emit_other_copy_shown). Chosen as the sprite is placed, so a pass
            # goes through no sprite's notes to name it, and pays a test a sprite that has a room.
            def emit_table_of_copy_shown(obj)
              return unless @pose_rooms.to_h[obj.name]&.spare

              first = fresh("first_copy")
              @asm.tst(:w, at(@memory[SECOND_SHOWN]))
              @asm.branch(:eq, first)
              @asm.lea(@asm.abs_l(pose_table(obj, second: true)), @asm.a(0))
              @asm.label(first)
            end

            # D1, the pose a sprite placed shows (Picture#emit_sprite_placing), noted for the blank, where the
            # sprite has a room.
            def emit_pose_wanted(obj)
              room = @pose_rooms.to_h[obj.name] or return
              @asm.move(:l, @asm.d(1), at(room.wanted))
            end

            # The routine the blank calls (Runtime::Tiles#emit_upload), and what it reads: for each room whose
            # sprite shows a pose other than the one copied in, and one of its own, that pose's tiles copied
            # into the room by the video chip (Runtime::Tiles's rt_vram_run_copied). A sprite showing a pose
            # its table does not have draws nothing, and nothing is copied. For each list of poses, a table of
            # where each pose's tiles are and how many words they are, a long each; and each pose's tiles.
            def pose_rooms_sections
              return [] unless streams_poses?

              tables = {}
              @pose_rooms.each_value { |room| tables[room.poses] ||= "art pose table #{tables.length}" }
              asm = M68000.new(POSES_SENT, holds: Picture::ART)
              asm.label(POSES_SENT)
              @pose_rooms.each do |name, room|
                table = tables.fetch(room.poses)
                past = "#{POSES_SENT} past #{name}"
                asm.move(:l, asm.disp(5, Memory.displacement(room.wanted)), asm.d(0))
                asm.cmp(:l, asm.disp(5, Memory.displacement(room.sent)), asm.d(0))
                asm.branch(:eq, past)
                asm.cmp(:l, asm.imm(room.poses.length), asm.d(0))
                asm.branch(:cc, past) # read with no sign, a pose below nought is past the last
                asm.move(:l, asm.d(0), asm.disp(5, Memory.displacement(room.sent)))
                asm.lsl(:l, 3, asm.d(0)) # eight bytes a pose
                asm.lea(asm.abs_l(table), asm.a(1))
                asm.movea(:l, asm.idx(1, 0, 0), asm.a(0))
                asm.move(:l, asm.idx(1, 4, 0), asm.d(1))
                if room.spare
                  asm.move(:l, asm.disp(5, Memory.displacement(room.shown)), asm.d(0))
                else
                  asm.move(:l, asm.imm(room.first * Art::TILE_BYTES), asm.d(0))
                end
                emit_read_before_stage(asm, bytes: room.tiles * Art::TILE_BYTES, skip: "#{past} pads")
                asm.jsr(asm.abs_l("rt_vram_run_copied"))
                asm.label(past)
              end
              asm.rts
              tables.each do |poses, label|
                asm.label(label)
                poses.each { |name| asm.data_longs(pose_tiles_label(name), @art.cut_tiles(name).length * Art::TILE_BYTES / 2) }
              end
              [asm.section, *big_map_rooms_sections(tables), *pose_tiles_sections(tables.keys.flatten.uniq)]
            end

            def work_ram(asm, name) = asm.disp(5, @memory.displacement(name))

            # The routines of a game with a big map, in one section: none in any other.
            def big_map_rooms_sections(tables)
              return [] unless big_map_settings

              asm = M68000.new(ROOMS_PREPARED, holds: Picture::ART)
              emit_rooms_prepared(asm, tables)
              emit_rooms_copied_ahead(asm, tables)
              emit_notes_renamed(asm)
              [asm.section]
            end

            # Where a pass's picture is made ready, before it waits: whether the blank must copy
            # poses ahead. It is worked out here so that the blank, which has no time to spare,
            # asks one word.
            #
            # A big map's view and the poses can be more than one blank moves, and what is left
            # goes in as the screen is drawn: the top of the picture then mixes the old view and
            # the new. So where a whole view is to be written and that would happen, the blank
            # copies the poses into the copy of the rooms not shown, which changes nothing on the
            # screen, and the rest waits for the next blank: the whole picture is a frame late.
            #
            # A game that plays a recording writes its views with the processor, which already runs
            # far into the picture, so there any pose to copy waits a blank ahead.
            def emit_rooms_prepared(asm, tables)
              done = "#{ROOMS_PREPARED} done"
              asm.label(ROOMS_PREPARED)
              unless second_rooms.empty?
                emit_view_words_counted(asm)
                asm.branch(:eq, done)
                emit_pose_words_counted(asm, tables)
                asm.branch(:eq, done)
                unless @memory.reserved?(Runtime::ControllerRead::PENDING)
                  asm.add(:l, asm.d(4), asm.d(5))
                  asm.cmp(:l, asm.imm(BLANK_WORDS), asm.d(5))
                  asm.branch(:le, done)
                end
                asm.move(:w, asm.imm(1), work_ram(asm, Runtime::Tiles::ROOMS_COPY_AHEAD))
              end
              asm.label(done)
              asm.rts
            end

            # In a blank that #emit_rooms_prepared marked: each room with a second copy given the
            # pose it shows in the copy not shown, then the wait for the next blank, where that
            # copy is shown from and the sprite table's notes of the pass made to name it. The
            # wakes of a game's sound go on through the wait, as through any long copy
            # (Runtime::Wakes#emit_copy_release). A blank with the screen off, as a scene's tiles
            # come in, has nothing to hide from.
            def emit_rooms_copied_ahead(asm, tables)
              done = "#{ROOMS_COPIED_AHEAD} done"
              asm.label(ROOMS_COPIED_AHEAD)
              unless second_rooms.empty?
                asm.clr(:w, work_ram(asm, Runtime::Tiles::ROOMS_COPY_AHEAD))
                emit_jump_while_screen_off(asm, done)
                emit_second_rooms_copied(asm, tables)
              end
              asm.label(done)
              asm.rts
            end

            # A jump to +label+ where the coming blank has the screen off.
            def emit_jump_while_screen_off(asm, label)
              asm.tst(:w, work_ram(asm, Runtime::Frame::DISPLAY_ON))
              asm.branch(:eq, label)
              return unless @memory.reserved?(Runtime::Tiles::SCREEN_OFF_FOR_TILES)

              asm.tst(:w, work_ram(asm, Runtime::Tiles::SCREEN_OFF_FOR_TILES))
              asm.branch(:ne, label)
            end

            # D4, the words of every view the coming blank writes whole, its flags saying whether
            # any.
            def emit_view_words_counted(asm)
              asm.moveq(0, asm.d(4))
              big_map_settings.layers.each do |layer|
                other = "#{ROOMS_PREPARED} past layer #{layer}"
                state = @memory[Runtime::BigMaps::STATE] + (layer * Runtime::BigMaps::STATE_BYTES)
                asm.cmp(:w, asm.imm(Runtime::BigMaps::PLAN_WHOLE), asm.abs_l(state, Runtime::BigMaps::PLAN))
                asm.branch(:ne, other)
                asm.add(:l, asm.imm(VIEW_WORDS), asm.d(4))
                asm.label(other)
              end
              asm.tst(:l, asm.d(4))
            end

            # D5, the words of the poses the coming blank would copy into the rooms, its flags
            # saying whether any: each pose changed.
            def emit_pose_words_counted(asm, tables)
              asm.moveq(0, asm.d(5))
              @pose_rooms.each do |name, room|
                past = "#{ROOMS_PREPARED} counted #{name}"
                asm.move(:l, asm.disp(5, Memory.displacement(room.wanted)), asm.d(0))
                asm.cmp(:l, asm.disp(5, Memory.displacement(room.sent)), asm.d(0))
                asm.branch(:eq, past)
                asm.cmp(:l, asm.imm(room.poses.length), asm.d(0))
                asm.branch(:cc, past)
                asm.lsl(:l, 3, asm.d(0))
                asm.lea(asm.abs_l(tables.fetch(room.poses)), asm.a(1))
                asm.add(:l, asm.idx(1, 4, 0), asm.d(5))
                asm.label(past)
              end
              asm.tst(:l, asm.d(5))
            end

            def emit_second_rooms_copied(asm, tables)
              named = ->(name, plus = 0) { asm.disp(5, @memory.displacement(name) + plus) }
              Runtime::Wakes.emit_if_started(asm, @memory, named, "#{ROOMS_COPIED_AHEAD} wakes let go") do
                asm.jsr(asm.abs_l("rt_wakes_copy_serves"))
              end
              second_rooms.each do |name, room|
                past = "#{ROOMS_COPIED_AHEAD} copied #{name}"
                asm.move(:l, asm.disp(5, Memory.displacement(room.wanted)), asm.d(0))
                # A sprite showing no pose leaves the copy as it is, so it must be copied into
                # when the sprite shows one again.
                asm.move(:l, asm.imm(-1), asm.disp(5, Memory.displacement(room.sent)))
                asm.cmp(:l, asm.imm(room.poses.length), asm.d(0))
                asm.branch(:cc, past)
                asm.move(:l, asm.d(0), asm.disp(5, Memory.displacement(room.sent)))
                asm.lsl(:l, 3, asm.d(0))
                asm.lea(asm.abs_l(tables.fetch(room.poses)), asm.a(1))
                asm.movea(:l, asm.idx(1, 0, 0), asm.a(0))
                asm.move(:l, asm.idx(1, 4, 0), asm.d(1))
                emit_other_copy_address(asm, room)
                emit_read_before_stage(asm, bytes: room.tiles * Art::TILE_BYTES, skip: "#{past} pads")
                asm.jsr(asm.abs_l("rt_vram_run_copied"))
                asm.label(past)
              end
              # A read left pending is not left across a second sleep.
              Runtime::ControllerRead.emit_settle(asm, named) if @memory.reserved?(Runtime::ControllerRead::PENDING)
              Runtime::Wakes.emit_if_started(asm, @memory, named, "#{ROOMS_COPIED_AHEAD} wakes marked") do
                asm.jsr(asm.abs_l("rt_wakes_copy_ends"))
              end
              asm.jsr(asm.abs_l("rt_sleep_until_vblank"))
              emit_other_copy_shown(asm)
            end

            # D0, the video memory address of the copy of +room+ not shown.
            def emit_other_copy_address(asm, room)
              asm.move(:l, asm.imm((room.first + room.spare) * Art::TILE_BYTES), asm.d(0))
              asm.sub(:l, asm.disp(5, Memory.displacement(room.shown)), asm.d(0))
            end

            def emit_other_copy_shown(asm)
              second_rooms.each_value do |room|
                emit_other_copy_address(asm, room)
                asm.move(:l, asm.d(0), asm.disp(5, Memory.displacement(room.shown)))
              end
              asm.move(:w, work_ram(asm, SECOND_SHOWN), asm.d(0))
              asm.addq(:w, 1, asm.d(0))
              asm.and(:w, asm.imm(1), asm.d(0))
              asm.move(:w, asm.d(0), work_ram(asm, SECOND_SHOWN))
              asm.jsr(asm.abs_l(NOTES_RENAMED))
            end

            # The sprite table's notes (Runtime::Tiles) of a pass name the copy of each room shown
            # as its sprites were placed. They are made to name the copy shown now, the other one
            # after a change. D0 to D3, D5 and A1 are used.
            def emit_notes_renamed(asm)
              done = "#{NOTES_RENAMED} done"
              asm.label(NOTES_RENAMED)
              if second_rooms.empty?
                asm.rts
                return
              end
              asm.move(:w, work_ram(asm, Runtime::Tiles::SPRITE_COUNT), asm.d(5))
              asm.branch(:eq, done)
              asm.move(:w, asm.d(5), asm.d(0))
              asm.lsl(:w, 3, asm.d(0))
              asm.lea(asm.abs_l(@memory[Runtime::Tiles::SPRITES] + (Runtime::Tiles::MOST_SPRITES * Runtime::Tiles::SPRITE_BYTES)), asm.a(1))
              asm.sub(:w, asm.d(0), asm.a(1))
              note = "#{NOTES_RENAMED} note"
              following = "#{NOTES_RENAMED} next"
              asm.label(note)
              asm.move(:w, asm.disp(1, 4), asm.d(0)) # its priority, palette, mirroring and tile
              asm.move(:w, asm.d(0), asm.d(1))
              asm.and(:w, asm.imm(0x7FF), asm.d(1))
              second_rooms.each { |name, room| emit_note_renamed(asm, name, room, following) }
              asm.label(following)
              asm.addq(:l, Runtime::Tiles::SPRITE_BYTES, asm.a(1))
              asm.subq(:w, 1, asm.d(5))
              asm.branch(:ne, note)
              asm.label(done)
              asm.rts
            end

            # The note's tile, in D1, moved to the copy of +room+ shown where it is in either copy.
            def emit_note_renamed(asm, name, room, following)
              hit = "#{NOTES_RENAMED} in #{name}"
              other = "#{NOTES_RENAMED} not in #{name}"
              first = "#{NOTES_RENAMED} to the first of #{name}"
              asm.move(:w, asm.d(1), asm.d(2))
              asm.sub(:w, asm.imm(room.first), asm.d(2))
              asm.cmp(:w, asm.imm(room.tiles), asm.d(2))
              asm.branch(:cs, hit)
              asm.move(:w, asm.d(1), asm.d(2))
              asm.sub(:w, asm.imm(room.spare), asm.d(2))
              asm.cmp(:w, asm.imm(room.tiles), asm.d(2))
              asm.branch(:cc, other)
              asm.label(hit)
              asm.move(:w, asm.imm(room.first), asm.d(3))
              asm.tst(:w, work_ram(asm, SECOND_SHOWN))
              asm.branch(:eq, first)
              asm.move(:w, asm.imm(room.spare), asm.d(3))
              asm.label(first)
              asm.add(:w, asm.d(2), asm.d(3))
              asm.and(:w, asm.imm(0xF800), asm.d(0))
              asm.or(:w, asm.d(3), asm.d(0))
              asm.move(:w, asm.d(0), asm.disp(1, 4))
              asm.bra(following)
              asm.label(other)
            end

            def pose_tiles_label(name) = "art pose tiles #{name}"

            # The tiles of each pose +names+, as its room holds them (Art#cut_tiles), a section each.
            def pose_tiles_sections(names)
              names.map do |name|
                asm = M68000.new(pose_tiles_label(name), holds: Picture::ART)
                asm.label(pose_tiles_label(name))
                asm.data_bytes(@art.cut_tiles(name).join.bytes)
                asm.section
              end
            end
          end
        end
      end
    end
  end
end
