# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # Raised when a program cannot be made into a PlayStation program: it reaches something the
        # PlayStation cannot do, or something its build does not make yet, or it is too big for the
        # console's memory. Said to the author in plain words.
        class LoweringError < VBlank::BuildError; end
      end
    end
  end
end

require_relative "ps1/gte"  # The maths chip worked out in Ruby, which the assembler names its registers from
require_relative "ps1/r3000"
require_relative "ps1/linker"
require_relative "ps1/memory"
require_relative "ps1/face_pieces" # what the runtime cuts a face of a place into, before the runtime that cuts it
require_relative "ps1/face_fog"    # how a colour face fades into fog, before the runtime that mixes it
require_relative "ps1/adpcm"
require_relative "ps1/sound_memory"
require_relative "ps1/spu_writes" # what each sound is on the sound chip, before the runtime that writes it
require_relative "ps1/music" # the song table, before the player that reads it
require_relative "ps1/near_pieces" # a near face cut into equal pieces, by the rules in Ruby
require_relative "ps1/place_faces" # the chip's face loop's rules, before the runtime writing it
require_relative "ps1/runtime"
require_relative "ps1/spu_tables" # the sound chip's numbers and loops a computer's build made as the PlayStation plays
require_relative "ps1/texture_memory"
require_relative "ps1/table_rooms" # where tables in groups go, on the disc and in RAM
require_relative "ps1/level_overlays" # a program whose levels are read from the disc one at a time
require_relative "ps1/painted_art"
require_relative "ps1/painted_numbers" # a painted screen drawn in colour numbers, for a game that fades it
require_relative "ps1/plane_colors" # the colour table each background is drawn through
require_relative "ps1/lowering/table_sections" # tables in one section, or each in its own for a program read by level
require_relative "ps1/lowering/levels"    # what a program read by level lowers its own way
require_relative "ps1/lowering/paint"
require_relative "ps1/lowering/big_maps"  # A map bigger than a plane, brought into view as the view moves
require_relative "ps1/lowering/picture"
require_relative "ps1/lowering/collision"
require_relative "ps1/lowering/faces"
require_relative "ps1/lowering/place_loop"  # Lines the maths chip's loop draws
require_relative "ps1/lowering/place_turning" # A turned shape's sums in the processor's own loops
require_relative "ps1/lowering/level_recordings" # the recordings read with their level
require_relative "ps1/lowering/sound"
require_relative "ps1/lowering/shown_sort"
require_relative "ps1/lowering"
require_relative "ps1/sound_clock" # where the program reached the routines that time its sound, for the checked run
require_relative "ps1/wake_order" # those arrivals held to the order the interpreter's wakes came in
require_relative "ps1/line_clock" # the line timer's lines on the console's clock, from the interrupts it raised
require_relative "ps1/wake_moments" # the wakes and the chip's key writes held to those lines
require_relative "ps1/headless_run"
require_relative "ps1/column_shapes"    # The shapes a stretched column is drawn as
require_relative "ps1/polygon_fill" # the chip's fill of a triangle, the answer key the checked run draws faces with
require_relative "ps1/semi_transparency" # the chip's mix of a see-through texel, the answer key the checked run mixes with
require_relative "ps1/checked_run"

module VBlank
  module IR
    module Backends
      # The game as a PLAYSTATION program: the same program every other backend runs, lowered to the
      # R3000A, the console's processor, and written as a PS-X EXE, the file a PlayStation's BIOS loads
      # from a disc and an emulator or a loader on a real console takes as it is.
      #
      # How it is made. PS1::Lowering walks the IR and emits MIPS machine code through the Ruby assembler
      # (PS1::R3000), as the Genesis's lowering emits 68000, and shares with the other cartridge lowerings
      # what they all work out before writing an instruction (LoweringPlan, Sections). The runtime the code
      # calls is written in MIPS here, in Ruby, and calls nothing in the BIOS. The program is checked in
      # Beetle PSX through ruby-ps1-emulator, which `rake compile_ps1_core` builds.
      #
      # What it makes so far: a game's numbers, lists, tables, routines, scenes, timers and pad, and a
      # painted screen of one page or two, with its rectangles, pictures and text (Runtime::Paint), faded and
      # tinted by number (PaintedNumbers), a
      # screen drawn from tiles, its backgrounds and its sprites drawn whole by the graphics chip every
      # pass (Runtime::Tiles), and
      # the places drawn on it in 3D, each face cut by the processor and filled by the graphics chip
      # (Runtime::Faces), and its beeps, noise, waveforms, songs, sound effects and recordings on the sound chip
      # (Runtime::Sound, Runtime::Music).
      # Everything else a game draws or plays is refused by name until it is made
      # (Lowering::NOT_LOWERED_YET).
      class PS1
        # Where a running program keeps what a reader wants, which nothing in its bytes shows: every
        # variable by the game's name (its address in RAM), every list ([its address, its capacity,
        # the bytes a slot, its name]), where the runtime keeps how the run stands (Runtime::Frame's
        # names), where every label of the code went, and the program it was built from. +bytes+
        # gives what the program's sections come to (ByteCounts), and +routines+ where each of the
        # game's routines went (GameRoutine), for a profile naming where a frame's time went.
        # +sound_entries+ is every entry of the interpreter's sound log by the number the program's
        # own log keeps it as (empty for a game that makes no sound), and +sound_voicing+ what the
        # writes for those entries are worked out with (SPUWrites::Voicing: the loops in the sound
        # chip's memory, and the songs' parts), or nil. +recording_names+ is the game's recordings
        # by the number a place playing one keeps. +slot_places+ is where each of a pool's lists
        # keeps its slots, as its layout placed it (Backends::PoolLayout::SlotPlace,
        # Lowering#place_pools), by list. +work_memory+ is where the game's values were given their
        # places (Memory), for a listing of them. +sharing_variables+ are the variables whose place
        # another of the build's own numbers has too (SharedPlaces). +levels+ is the scenes'
        # routines read from the disc one at a time, none for a program that is whole in memory:
        # their addresses are each other's, so an address alone does not say which of them it is in.
        Places = Data.define(:variables, :lists, :runtime, :source_program, :code, :bytes, :routines, :sound_entries,
                             :sound_voicing, :recording_names, :slot_places, :work_memory, :sharing_variables,
                             :picture_borders, :levels) do
          # The memories and what was claimed in them, worked out only when a listing asks.
          def memory_areas = work_memory.areas

          # How many bytes each of the game's routines takes, biggest first.
          def routine_sizes = RoutineSize.summed(routines)

          # Where the runtime counts the times the game has waited for the screen.
          def waits_counted_at = runtime.fetch(Runtime::Frame::PASSES)

          # The sprites the last pass placed (Runtime::Tiles::DRAWN), as the interpreter's rows through
          # +drawn+ (SpriteNames), each word read by the block from its address; none on a screen with no
          # sprites of its own. In the order they are drawn: the back-most level first, and in the order
          # placed within each (Reference#sprites_by_depth). A screen drawn with no levels never writes one,
          # so every row there is at level nought, in the order placed.
          def drawn_sprite_rows(drawn)
            at = runtime[Runtime::Tiles::DRAWN] or return []
            word = ->(address) { Int32.wrap(yield(address)) }
            rows = Array.new(yield(at)) do |i|
              row = at + 4 + (i * Runtime::Tiles::DRAWN_BYTES)
              [word.call(row + Runtime::Tiles::DRAWN_LEVEL), i,
               drawn.row(word.call(row + Runtime::Tiles::DRAWN_WHOSE), word.call(row + Runtime::Tiles::DRAWN_PICTURE),
                         word.call(row + Runtime::Tiles::DRAWN_X), word.call(row + Runtime::Tiles::DRAWN_Y))]
            end
            rows.sort_by { |level, placed, _| [level, placed] }.map(&:last)
          end
        end

        # One routine of the game's in RAM: the addresses its code takes, and what it is to the author.
        GameRoutine = Data.define(:addresses, :routine)

        # What the program's sections come to: +code+, the bytes the processor runs, and +data+, the bytes
        # it only reads (the game's tables).
        ByteCounts = Data.define(:code, :data)

        # A program lowered and not yet linked, so that it can be linked a second way: its
        # +lowering+, the +memory+ it placed the game's values in, its table groups' +rooms+, the
        # runtime's sections before and after the game's, the game's, and whether its face pictures
        # have their edges copied (+picture_borders+).
        Lowered = Data.define(:program, :lowering, :memory, :rooms, :runtime, :game, :late, :picture_borders) do
          def sections = runtime + game + late
        end

        # The most bytes of scenes that stay in memory in a program read by level
        # (#build_by_level).
        #
        # A scene that stays is part of the program's file, which the BIOS reads from the disc
        # before the program starts, at double speed, as the program reads a level (psx-spx,
        # "Kernel (BIOS)", CdReadSector). So every kept byte is read before the first picture,
        # whether its scene is ever played or not, and only what is small is worth that.
        MOST_KEPT_SCENE_BYTES = 128 * 1024

        # What the build found to say about what it decided (Cartridge::LoweredBuild): nothing yet.
        def findings = (@findings ||= [])

        # +program+ as a PS-X EXE (Cartridge::PS1EXE), carrying its Places.
        #
        # A game whose tiles and pictures do not all fit in video memory is built again with each
        # scene's own tiles there only while it is up (+scene_tiles+, Lowering::Picture), as a
        # console game loads a level's art when the level starts. A game that fits is not built so.
        #
        # A game that does not fit in memory whole, with its tiles copied in by scene or not, is
        # built as a disc that reads each level as it starts (#build_by_level).
        def build(program, title: "VBLANK", cache: BuildCache.for(PS1, program))
          build_whole(program, title: title, cache: cache)
        rescue TextureMemory::Full, Linker::TooBig, SoundMemory::Full => e
          build_by_level(program, title: title, cache: cache, refusal: e)
        end

        private

        def build_whole(program, title:, cache:)
          build_with_borders_if_they_fit(program, title: title, cache: cache, scene_tiles: false)
        rescue TextureMemory::Full => e
          raise unless scenes_show_backgrounds?(cache.plan)

          build_by_scene(program, title: title, cache: cache, first_refusal: e)
        end

        # Whether some scene has a background of its own, whose tiles can be copied in as it starts.
        def scenes_show_backgrounds?(plan)
          plan.scenes.each_key.any? { |scene| plan.handover.arrival(scene).scenery.any? }
        end

        # The build again with each scene's tiles copied in as it starts. Where that fails too, and
        # it was not the sheet of tiles that did not fit at first, the first refusal stands: the
        # second one could blame tiles for what is the matter with something else.
        def build_by_scene(program, title:, cache:, first_refusal:)
          build_with_borders_if_they_fit(program, title: title, cache: cache, scene_tiles: true)
        rescue LoweringError
          raise if first_refusal.is_a?(TextureMemory::SheetFull)

          raise first_refusal
        end

        def build_with_borders_if_they_fit(program, title:, cache:, scene_tiles:)
          link_whole(lower(program, cache: cache, scene_tiles: scene_tiles, picture_borders: true), title: title)
        rescue TextureMemory::Full, Linker::TooBig => e
          # A face picture's copied column and row take video memory, and main memory in the
          # program that carries the picture (PlaceFaces#bordered_pictures). A game that fits
          # without them is built without them; one that does not is refused in the same words by
          # this second build. A game with no picture to copy would only be built the same again.
          raise if PlaceFaces.new(program).bordered_pictures.empty?

          built = link_whole(lower(program, cache: cache, scene_tiles: scene_tiles, picture_borders: false), title: title)
          log_borders_dropped(title, e)
          built
        end

        # For a game that does not fit in memory whole, its levels on the disc, each read into
        # memory and video memory as it starts (Backends::LevelPieces). +refusal+ is why the game
        # did not fit whole, and stands for a game with fewer than two levels, which has nothing to
        # gain.
        #
        # It stands too where a game short of video memory does not fit by level either: it names
        # what did not fit, which the second build could blame on something else. A game too big
        # for main memory is told what the second build found, which counts its biggest level.
        #
        # The smallest levels then stay in memory where there is room left over, up to
        # MOST_KEPT_SCENE_BYTES in all, so that going to a pause screen or a menu and back reads
        # nothing.
        def build_by_level(program, title:, cache:, refusal:)
          first = link_levels(program, kept: [], title: title, cache: cache) or raise refusal

          room = [first.spare, MOST_KEPT_SCENE_BYTES].min
          staying = first.split.small_levels(room).map { |entry| first.lowering.scene_of(entry) }
          staying.length.downto(1) do |count|
            kept = link_levels(program, kept: staying.first(count), title: title, cache: cache)
            return kept.exe if kept
          rescue LoweringError
            next # they do not all fit in video memory or memory, so fewer stay
          end
          first.exe
        rescue TextureMemory::Full => e
          refuse_by_level!(program, cache, refusal.is_a?(TextureMemory::Full) ? refusal : e)
        rescue Linker::TooBig => e
          refuse_by_level!(program, cache, e)
        end

        # +error+, why +program+ does not fit, raised. Where a wait keeps the pictures of the
        # scenes' sprites in memory (Lowering::Levels#level_claims), it says so, since a level read
        # without that wait takes its own pictures alone.
        def refuse_by_level!(program, cache, error)
          waiting = cache.plan.handover.first_wait_within_pass
          scene_sprites = program.walk.any? { |node| node.kind == :object && node.scene }
          raise error unless waiting && scene_sprites && cache.plan.scenes.size > 1

          waits = waiting == :loop ? "the game loop waits for the screen a second time" : "the scene #{waiting.to_s.delete_prefix("_scene_").to_sym.inspect} waits for the screen"
          raise error, "#{error.message} The pictures of every scene's sprites stay in memory and in video memory, " \
                       "because #{waits} part way through a pass. To read each scene's pictures as it starts, " \
                       "take that wait_vblank out."
        end

        # A build by level that had no room with every recording in memory: its +scene_tiles+ and
        # +picture_borders+, the program it +lowered+, the recordings that can go with their level,
        # and those that stay for where they are played from (#recordings_held).
        ShortOfRoom = Data.define(:scene_tiles, :picture_borders, :lowered, :recordings, :held)

        # A program read by level: its EXE, how it was split, the lowering that did it, and the
        # bytes of memory it leaves free.
        ByLevel = Data.define(:exe, :split, :lowering, :spare)

        # +program+ read by level, with the scenes +kept+ staying in memory, as a ByLevel, or nil
        # where that leaves fewer than two levels. Each way of building it is tried in turn: each
        # scene's tiles copied in as it starts, which needs one variable to pick the scenes, and
        # the face pictures' edges kept. Each is tried with every recording staying in memory, and
        # then, for a way short of sound memory or main memory, with some going with their level.
        def link_levels(program, kept:, title:, cache:)
          borders = PlaceFaces.new(program).bordered_pictures.empty? ? [true] : [true, false]
          failure = nil
          short_of_room = []
          [true, false].product(borders).each do |scene_tiles, picture_borders|
            lowered = lower(program, cache: cache, scene_tiles: scene_tiles, picture_borders: picture_borders, kept_scenes: kept)
            split = split_into_levels(lowered)
            return nil if split.levels.size < 2

            return link_by_level(lowered, split, title: title).tap { log_borders_dropped(title, failure) unless picture_borders }
          rescue SoundMemory::Full, Linker::TooBig => e
            failure = e
            lowering = lowered.lowering
            short_of_room << ShortOfRoom.new(scene_tiles: scene_tiles, picture_borders: picture_borders, lowered: lowered,
                                             recordings: lowering.recordings_by_level(split),
                                             held: lowering.recordings_held(split))
          rescue LoweringError => e
            failure = e
          end
          short_of_room.each do |short|
            next if short.recordings.empty?

            built = with_fewest_recordings_by_level(short.recordings) do |levelled|
              lowered = lower(program, cache: cache, scene_tiles: short.scene_tiles, picture_borders: short.picture_borders,
                                       kept_scenes: kept, levelled: levelled)
              link_by_level(lowered, split_into_levels(lowered), title: title)
            end
            log_borders_dropped(title, failure) unless short.picture_borders
            return built
          rescue LoweringError => e
            failure = e
          end
          refuse_naming_recordings!(failure, short_of_room.last)
        end

        # The block's build with as few of +recordings+, taken from the front, going with their
        # level as give it room. The block is given those, and raises where they are not enough.
        def with_fewest_recordings_by_level(recordings)
          built = yield(recordings)
          fewest = 1
          enough = recordings.size
          while fewest < enough
            count = (fewest + enough) / 2
            begin
              built = yield(recordings.first(count))
              enough = count
            rescue SoundMemory::Full, Linker::TooBig
              fewest = count + 1
            end
          end
          built
        end

        # +error+ raised, with what of +short+'s recordings would make room, where it is room that
        # is short: those kept in memory for where they are played from, and the looped ones where
        # they come to what is short.
        def refuse_naming_recordings!(error, short)
          raise error unless short && (error.is_a?(SoundMemory::Full) || error.is_a?(Linker::TooBig))

          advice = [held_advice(short.held), looped_advice(error, short.lowered)].compact
          raise error if advice.empty?

          raise error, [error.message, *advice].join(" ")
        end

        # Where a recording that stays in memory is played from (LevelRecordings::Held#cause), as
        # the refusal says it.
        HELD_CAUSE_SENTENCES = {
          before_loop: "The game plays %s before the game loop.",
          game_loop: "The game loop plays %s.",
          timer: "A timer plays %s.",
          called_scene: "A scene that another scene calls plays %s.",
          every_scene: "A routine that every scene calls plays %s."
        }.freeze

        def held_advice(held)
          return if held.empty?

          sentences = held.group_by(&:cause).map do |cause, found|
            words = found.size == 1 ? "the recording" : "the recordings"
            format(HELD_CAUSE_SENTENCES.fetch(cause), "#{words} #{recording_list(found.map { [_1.recording, _1.bytes] })}")
          end
          "#{sentences.join(' ')} So #{held.size == 1 ? 'it stays' : 'they stay'} in memory for the whole game. " \
            "A recording that only some of the scenes play, once the game loop runs, can be read from the disc " \
            "with its scene."
        end

        # Nil where the looped recordings are less than main memory is short by: to move them would
        # not make the game fit.
        def looped_advice(error, lowered)
          looped = lowered.lowering.sound_memory&.looped_recording_bytes
          return if looped.nil? || looped.empty?
          return if error.is_a?(Linker::TooBig) && looped.sum(&:last) < error.short.fetch(Memory::MAIN_AREA, 0)

          words = looped.size == 1 ? "recording #{recording_list(looped)} stays" : "recordings #{recording_list(looped)} stay"
          "The looped #{words} in memory for the whole game. A recording that plays once can be read from " \
            "the disc with its scene. To make room, make a looped recording shorter, or play it without `loop: true`."
        end

        # ":engine (300 KB) and :rain (200 KB)", of [name, bytes] pairs.
        def recording_list(recordings)
          names = recordings.map { |name, bytes| "#{name.inspect} (#{bytes.fdiv(1024).round} KB)" }
          names.size == 1 ? names.first : "#{names[0..-2].join(', ')} and #{names.last}"
        end

        def split_into_levels(lowered)
          lowering = lowered.lowering
          names = lowered.sections.map(&:name)
          LevelPieces.split(lowered.sections, entries: lowering.level_entries, shared: lowering.shared_routines,
                                              pinned: names - lowering.ownable_sections, claims: lowering.level_claims,
                                              interrupting: lowering.interrupting_routines)
        end

        # Says, where somebody asks (VBLANK_LOG=info), that the game was built without its face
        # pictures' copied columns and rows, and which memory +refusal+ found too small for them.
        def log_borders_dropped(title, refusal)
          memory = refusal.is_a?(Linker::TooBig) ? "main" : "video"
          VBlank.logger.info("build") do
            "#{title} keeps no copy of its face pictures' edges, so dots can show along faces. " \
              "With the copies it did not fit in #{memory} memory."
          end
        end

        def lower(program, cache:, scene_tiles:, picture_borders:, kept_scenes: nil, levelled: [])
          memory = Memory.new
          sound = Lowering::Sound.sounds?(program)
          songs = sound && Lowering::Sound.songs?(program)
          follows_level = songs && Music.follows_level?(program)
          effects = songs ? IR::Tunes.effects(program).uniq.size : 0
          timer = (Runtime::DriverTimer.plan_of(program) if sound)
          samples = sound && Lowering::Sound.samples?(program)
          by_number = Lowering::Paint.by_number?(program)
          over_picture = Lowering::Picture.over_picture?(program)
          camera = Lowering::Paint.moves_camera?(program)
          pixelates = Lowering::Paint.pixelates?(program)
          colors = by_number || Lowering::Picture.changes_colors?(program)
          counted = IR::Frames.counts_from_power_on?(program)
          place_faces = PlaceFaces.new(program)
          fogged = program.walk.any? { |node| node.kind == :fill_face && node.fog }
          Runtime.reserve(memory, faces: program.walk.any? { |node| node.kind == :fill_face }, fogged: fogged, sound: sound, counted: counted,
                                  plays_on: Lowering::Sound.plays_past_end?(program),
                                  songs: songs, follows_level: follows_level, effects: effects, timer: !timer.nil?,
                                  effects_at_once: timer&.effects_at_once,
                                  stamps_calls: !timer.nil? && Lowering::Sound.asks_at_call?(program),
                                  keeps_step: !timer.nil? && timer.on_song_tempo,
                                  counts_shape_frames: !timer&.shape_step.nil?,
                                  holds_music: Lowering::Sound.holds_music?(program),
                                  notes: { wobbles: Music.wobbles?(program), steps_shapes: Music.steps_shapes?(program),
                                           swells: Music.swells_under_level?(program), slides: Music.slides?(program) },
                                  samples: samples, recorded_pans: samples && IR::Tunes.recorded_pans?(program),
                                  glides: samples && Music.glides?(program),
                                  tiles: Lowering::Picture.tiled?(program),
                                  colors: colors, by_number: by_number, over_picture: over_picture, camera: camera,
                                  pixelates: pixelates,
                                  pads: Runtime::Pads.pads_read(program),
                                  place_loop: place_faces.takes_any?)
          Runtime::Frame.reserve_last_pass(memory) if cache.plan.keeps_last_pass_number?
          Runtime::Tiles.reserve_plane_mixes(memory) if Lowering::Picture.mixes_see_through?(program)
          Runtime::Tiles.reserve_front_memory(memory, **Lowering::Picture.front_parts(program))
          rooms = TableRooms.new(program, cache.plan)
          rooms.place(memory)
          lowering = Lowering.new(program, memory: memory, cache: cache, rooms: rooms, picture_borders: picture_borders,
                                           scene_tiles: scene_tiles, kept_scenes: kept_scenes, levelled: levelled)
          game = lowering.sections
          runtime = Runtime.sections(memory, main: Lowering::MAIN, frame_begins: lowering.frame_begins,
                                             faces: lowering.fills_faces?, fogged: fogged, gte: lowering.draws_places?,
                                             see_through_faces: lowering.see_through_faces?,
                                             place_loop: lowering.loop_variants,
                                             place_retextures: lowering.loop_retextures?,
                                             place_kept: lowering.loop_kept,
                                             place_counted_lights: lowering.loop_counts_light_changes?,
                                             sound: sound, songs: songs, effects: effects,
                                             timer: timer, effects_cut_notes: IR::Tunes.effects_cut_notes?(program),
                                             music_level_at: (lowering.variables[IR::Tunes::LEVEL] if follows_level), samples: samples,
                                             plays_on: Lowering::Sound.plays_past_end?(program),
                                             tiled: lowering.tiled_screen, colors: colors,
                                             channel_fades: PaletteWalk.channel_fades?(program),
                                             collides: lowering.collides?, by_number: by_number, over_picture: over_picture,
                                             camera: camera, pixelates: pixelates,
                                             scene_tiles: lowering.copies_scene_tiles?,
                                             level_uploads: lowering.level_uploads.any?,
                                             columns: program.walk.any? { |node| node.kind == :draw_column_at },
                                             count_at: (lowering.variables.fetch(IR::Frames::COUNT) if counted), disc: rooms.any?)
          # Everything has its place by now, so the program goes where the places end (Memory#program_at).
          late = Runtime.late_sections(memory, faces: lowering.fills_faces?)
          Lowered.new(program: program, lowering: lowering, memory: memory, rooms: rooms, runtime: runtime, game: game,
                      late: late, picture_borders: picture_borders)
        end

        def link_whole(lowered, title:)
          lowered.lowering.sound_memory&.refuse_overflow!
          linked = Linker.new(lowered.sections, memory: lowered.memory).link
          exe(lowered, linked, title: title, disc_data: (lowered.rooms.disc_data if lowered.rooms.any?), levels: [])
        end

        def link_by_level(lowered, split, title:)
          lowered.lowering.sound_memory&.refuse_overflow!
          tables = lowered.rooms.any? ? lowered.rooms.disc_data : "".b
          first_sector = Cartridge::PS1Disc::DATA_AT + Cartridge::PS1Disc.sectors_for(tables.bytesize)
          lowering = lowered.lowering
          overlays = LevelOverlays.new(split, first_sector: first_sector, disc_routine: !lowered.rooms.any?,
                                              gte: lowering.draws_places?, uploads: lowering.level_uploads,
                                              needed: lowering.needed_entries,
                                              recordings: lowering.level_recordings_plan(split.levels.keys),
                                              entry_sections: split.levels.keys.to_h { |entry| [entry, lowering.level_entry_sections(entry)] })
          linked = Linker.new(overlays.resident, memory: lowered.memory, levels: overlays.levels,
                                                 redirects: overlays.redirects).link
          built = exe(lowered, linked, title: title, disc_data: tables + linked.level_images.join, levels: split.levels.keys)
          ByLevel.new(exe: built, split: split, lowering: lowering, spare: linked.spare)
        end

        # +linked+ as a PS-X EXE carrying its Places, and what it reads from the disc, if anything.
        def exe(lowered, linked, title:, disc_data:, levels:)
          lowering = lowered.lowering
          memory = lowered.memory
          built = Places.new(variables: lowering.variables, lists: lowering.lists.transform_values(&:to_a),
                             runtime: memory.places.select { |name, _| name.start_with?("rt ") },
                             source_program: lowered.program, code: linked.places, bytes: byte_counts(linked),
                             routines: game_routines(lowering, linked), sound_entries: lowering.sound_entries,
                             sound_voicing: (lowering.sound_voicing if lowering.sound?), recording_names: lowering.recording_names,
                             slot_places: lowering.slot_places, work_memory: memory,
                             sharing_variables: lowering.sharing_variables, picture_borders: lowered.picture_borders,
                             levels: levels)
          Cartridge::PS1EXE.new(linked.image, title: title, entry: linked.address_of("rt_boot"), load_at: memory.program_at,
                                              built: built, disc_data: disc_data)
        end

        def game_routines(lowering, linked)
          lowering.section_routines.map do |label, routine|
            placed = linked.sections.fetch(label)
            GameRoutine.new(addresses: placed.address...(placed.address + placed.section.size), routine: routine)
          end
        end

        # How many bytes of the program are code and how many are data: the sections that hold the game's
        # tables (Lowering::TABLES_HOLDING) are data, and the rest code.
        def byte_counts(linked)
          data, code = linked.sections.values.partition { |placed| placed.section.holds == Lowering::TABLES_HOLDING }
          ByteCounts.new(code: code.sum { |placed| placed.section.size }, data: data.sum { |placed| placed.section.size })
        end
      end
    end
  end
end
