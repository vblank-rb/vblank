# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # Raised when a program cannot be made into a Super Nintendo cartridge: it reaches something
        # the Super Nintendo cannot do, or something its build does not make yet, or it is too big
        # for the cartridge or its memory. Said to the author in plain words.
        class LoweringError < VBlank::BuildError; end
      end
    end
  end
end

require_relative "snes/w65816"
require_relative "snes/gsu"
require_relative "snes/spc700"
require_relative "snes/linker"
require_relative "snes/memory"
require_relative "snes/samples"
require_relative "snes/dsp_writes"
require_relative "snes/own_sound_writes"
require_relative "snes/music"
require_relative "snes/compact_songs"
require_relative "snes/effect_plan"
require_relative "snes/effect_wake_cost"
require_relative "snes/sound_program_refusal"
require_relative "snes/song_banks"
require_relative "snes/text_layer_art"
require_relative "snes/runtime"
require_relative "snes/chip_code"
require_relative "snes/tile_bytes"
require_relative "snes/art"
require_relative "snes/map_places"
require_relative "snes/painted_art"
require_relative "snes/lowering/picture"
require_relative "snes/lowering/pose_rooms"
require_relative "snes/lowering/big_maps"
require_relative "snes/lowering/paint"
require_relative "snes/lowering/collision"
require_relative "snes/lowering/saving"
require_relative "snes/lowering/sound"
require_relative "snes/lowering/chip"
require_relative "snes/lowering/shown_sort"
require_relative "snes/half_variables"
require_relative "snes/lowering"
require_relative "snes/sound_stamps"
require_relative "snes/pose_waits"
require_relative "snes/headless_run"
require_relative "snes/request_stamp_moves"
require_relative "snes/checked_run"

module VBlank
  module IR
    module Backends
      # The game as a Super Nintendo cartridge: the same program every other backend runs, lowered
      # to the 65816, the console's 16-bit processor, and laid out in a LoROM cartridge.
      #
      # How it is made. SNES::Lowering walks the IR and emits 65816 machine code through the Ruby
      # assembler (SNES::W65816), as the Game Boy Color's lowering emits SM83, and shares with
      # that lowering what both work out before writing an instruction (LoweringPlan, RoutineCuts,
      # Sections). The runtime the code calls is written in 65816 here, in Ruby.
      #
      # The board. A plain cartridge is ROM alone, with battery-backed RAM when the game saves, and
      # runs on a plain console. A game that names the Super FX 2 (`variants: { snes: :superfx }`)
      # gets that chip's board instead (Cartridge::SNESROM::SUPER_FX): the same 65816 code, read at
      # the slow speed, with the chip's registers and RAM beside it, and the routines the game marks
      # `on_chip: true` lowered to the chip's own code (ChipCode). The SA-1 and the MSU-1 are not made.
      class SNES
        # Where a running cartridge keeps what a reader wants, which nothing in its bytes shows:
        # every variable by the game's name (its address in work RAM), every list ([its 24-bit
        # place, its capacity, the bytes a slot, its name]), where the runtime keeps how the run
        # stands (Runtime::Frame's names), where every label of the code went, the program it was
        # built from, each entry of the interpreter's sound log by the number the cartridge's own
        # log keeps it as (empty for a game that makes no sound), what the DSP writes for those
        # entries are worked out with (DSPWrites::Voicing, Lowering::Sound#sound_voicing), and the
        # game's recordings by the number a place playing one keeps (Runtime::Recordings), each
        # sprite picture's number as SpriteNames numbers the picture it shows
        # (Lowering::Picture#sprite_picture_names), and the pieces it made of each picture
        # (Lowering::Picture#sprite_pieces_built); and how much of the sound chip's memory the game
        # uses (Cartridge::SNESROM::SoundMemory, nil for no sound). +slot_places+ is where each list
        # a pool's layout moved keeps its slots, counted from the end of its header
        # (Backends::PoolLayout::SlotPlace, CartridgeHeadlessRun#slot_place_of). +half_variables+ is
        # the variables kept in two bytes (HalfVariables), read back with their sign spread upward;
        # +unsigned_lists+ the lists kept in two-byte slots read back with no sign. +bytes+ gives
        # what the cartridge's sections come to, as :code (what the processor runs) and :data (what
        # it only reads or sends on), for the size check (tools/emitted_snes_probe.rb).
        # +sound_effect_voicing+ says how to read which voices the sound effects hold as it runs
        # (Runtime::Effects::HeldVoices). +work_memory+ is the allocator and +chip_memory+ a Super
        # FX chip's (Lowering::Chip::ChipMemory, nil with none), for a listing of them
        # (#memory_areas). +own_sound_write_sets+ is how each of the game's own sounds writes its
        # voice, by the number the sound unit is told it by (DSPWrites.own_sound_write_set).
        Places = Data.define(:variables, :lists, :runtime, :source_program, :code, :routines, :sound_entries,
                             :sound_voicing, :recording_names, :sprite_picture_names, :sprite_pieces, :console_voice_bits,
                             :sound_memory, :slot_places, :half_variables, :unsigned_lists, :bytes,
                             :sound_effect_voicing, :work_memory, :chip_memory,
                             :sharing_variables, :own_sound_write_sets, :pose_rooms) do
          # What each memory was handed out as (Backends::MemoryArea), for a listing of them
          # (Diagnostics::MemoryListing), worked out only when one is asked for.
          def memory_areas = [*work_memory.areas, chip_memory&.area].compact

          # The voices, by number, the game's sound effects hold now, read through +read16+ (a word of
          # work RAM at an address).
          def sound_effect_voices(sound_ram, &read16) = sound_effect_voicing.voices(runtime, sound_ram, &read16)

          # How many bytes each of the game's routines takes, biggest first.
          def routine_sizes = RoutineSize.summed(routines)

          # Where the runtime counts the times the game has waited for the screen (32 bits).
          def waits_counted_at = runtime.fetch(Runtime::Frame::PASSES)

          # How many bytes the variable +name+ is kept in.
          def variable_bytes(name) = half_variables.include?(name) ? 2 : 4

          # The sprites the game placed in its last pass, as the interpreter gives them
          # (Reference#sprites): what the runtime keeps of what it placed (Runtime::Picture::DRAWN).
          # +drawn+ is the program's SpriteNames; the block reads a word of the running cartridge's
          # memory, given its address. A picture copied in other colours is named as the picture
          # it copies.
          # While a pass is part way through noting them, the rows are those it has noted so far
          # (#drawn_sprites_complete?).
          def drawn_sprite_rows(drawn)
            at = runtime.fetch(Runtime::Picture::DRAWN)
            signed = ->(value) { value >= 0x8000 ? value - 0x10000 : value }
            count = yield(at)
            if count.anybits?(Runtime::Picture::NOTES_OPEN)
              cursor = yield(runtime.fetch(Runtime::Picture::DRAWN_END))
              count = (cursor & Runtime::Picture::CURSOR_OFFSET) / Runtime::Picture::DRAWN_BYTES
            end
            Array.new(count) do |i|
              whose, picture, x, y = Array.new(4) { |word| yield(at + 2 + (i * Runtime::Picture::DRAWN_BYTES) + (word * 2)) }
              picture &= ~Runtime::Picture::NOTED_FAR
              drawn.row(signed.call(whose), sprite_picture_names.fetch(picture, picture), signed.call(x), signed.call(y))
            end
          end

          # Whether the notes are of a whole pass, read as #drawn_sprite_rows reads them.
          def drawn_sprites_complete?
            yield(runtime.fetch(Runtime::Picture::DRAWN)).nobits?(Runtime::Picture::NOTES_OPEN)
          end
        end

        # One routine of the game's in the cartridge: the addresses its code takes, 24 bits each,
        # and what it is to the author.
        GameRoutine = Data.define(:addresses, :routine)

        # The settings of one try (#build, BuildTries), each the Lowering's setting of the same name
        # (Art says what each does), +far_tables+ Memory's, +notes_apart+ the runtime's
        # (Runtime#reserve), and +console_player+ the runtime's and the Lowering's both
        # (Runtime::Carries.of). +one_sprite_tile_set+ and +shared_pose_tiles+ are each false, true,
        # or :failed for a game that tried it and did not fit, which is not tried again.
        Tried = Data.define(:sprite_squares, :screen_colors, :sprite_colors, :sprite_tiles, :background_tiles,
                            :lean_square_scenes, :small_sprite_scenes, :one_sprite_tile_set, :scene_recordings,
                            :shared_held_lists, :far_tables, :shared_pose_tiles, :notes_apart, :console_player,
                            :squares_on_grid, :staggered_columns, :joined_pictures, :map_places_read, :pose_rooms) do
          # Everything the simple way: a game that fits so builds the bytes it always has.
          def self.first = new(sprite_squares: true, screen_colors: false, sprite_colors: false, sprite_tiles: false,
                               background_tiles: false, lean_square_scenes: {}, small_sprite_scenes: [],
                               one_sprite_tile_set: false, scene_recordings: false, shared_held_lists: false,
                               far_tables: false, shared_pose_tiles: false, notes_apart: false, console_player: false,
                               squares_on_grid: false, staggered_columns: true, joined_pictures: [], map_places_read: [],
                               pose_rooms: [])
        end

        # A try that fit: the cartridge, the settings and lowering it was made with, what the
        # lowering's findings, and the sprite pieces it made of each picture.
        Fit = Data.define(:cartridge, :settings, :lowering, :findings, :sprite_pieces, :whole_blank_sides)

        # What the build found to say about what it decided (Cartridge::LoweredBuild).
        def findings = (@findings ||= [])

        def small_pieces_finding
          Guardrails::Finding.new(
            check: :snes_small_sprite_pieces, severity: :warning, node: :program,
            message: "The sprites have too many different tiles to keep their squares of 16×16, so this " \
                     "game is built from pieces of 8×8. Each sprite now takes more rows of the sprite table " \
                     "of #{Runtime::Picture::MOST_SPRITES}, and a sprite past the last row is not drawn. To " \
                     "fix this, use fewer different pictures."
          )
        end

        # +program+ as a cartridge (Cartridge::SNESROM), carrying its Places.
        #
        # A build is a series of tries (BuildTries), each a whole lowering with one Tried, until one
        # fits; what each try finds it needs is kept for every try after it (#settings_after says
        # what each thing that does not fit changes).
        #
        # A sprite's squares of 16×16 keep their four tiles together, so they share fewer than 8×8
        # pieces do and a game that only just fits its sprite tiles can run out. It is built again
        # in 8×8 pieces, which fits, and takes more of the sprite table, which it says, since a
        # game that needed the squares to fit the table has now lost sprites with no error. Before
        # any of that, squares put where each picture takes the fewest rows go back on the grid,
        # where they share more (+squares_on_grid+). That comes before every other step for those
        # tiles, so a game that fits on the grid is built as it would be with no square off it.
        #
        # A game whose backgrounds need more than the console's eight sets of colours is built again
        # with each scene bringing its own in (+screen_colors+, and +sprite_colors+ for a game whose
        # sprites are what does not fit; Art), which a game that fits has no
        # need of and is not built with: it stays the bytes it was. A scene whose sprites still hold
        # more lists the game changes than its eight sets, some of them lists other scenes draw with
        # too, is built again with each such list kept by the scenes that draw with it alone
        # (+sprite_colors+ of :lists, Art#held_scene_sprite_palette). A game whose sprites do not fit
        # the console's 512 tiles has each scene's in video memory while it is up (+sprite_tiles+),
        # before it gives up squares, and the same for 1024 background tiles (+background_tiles+).
        # A screen that still does not fit keeps a square only where it takes no more tiles than its
        # quarters (+lean_square_scenes+), then spends the tiles that leaves free on squares that take
        # more (#spare_tiles_attempt), and one that does not fit even so is cut small alone
        # (+small_sprite_scenes+); each says what it gave up (Picture#crowded_scene_findings). A try
        # finds every crowded screen before it stops (Art::ScreenSpritesFull), so a game of many takes
        # a try for each of those steps, not one for each screen. Before any of those, a game of sprites
        # drawn with lists of colours is built with each copy whose list gives each colour
        # of its picture one colour shown in each set the list can hold, as the picture's own tiles in a set of its own
        # (+shared_pose_tiles+, Art::Worn): a set for each such list, so it is tried only where the
        # sprites do not fit otherwise. It goes first because it costs fewer sets than the next: the
        # picture's own set stays open to other pictures. Then a game of sprites in several lists of
        # colours is built with one set of their pictures, worn in every list
        # (+one_sprite_tile_set+): what it costs is a whole set of
        # colours for each list, so it is tried only where the sprites do not fit otherwise, and
        # given up if the lists do not fit that way. A game whose backgrounds still need more than
        # eight sets with each scene's colours its own, some of them held by lists the game changes, is
        # built again with the short lists one background changes sharing a set (+shared_held_lists+,
        # Art): a background from the data pack of four-colour tiles walks a bank of three colours each.
        #
        # A game whose recordings all together do not fit the sound unit's memory, some of them
        # played by one scene alone, is built again with each scene sending its own across as it
        # takes over (+scene_recordings+, Runtime::Sound, "Each scene's recordings"). A game whose
        # songs play from the sound unit's own program (Lowering::Sound.sound_program?), and do not fit
        # in its memory beside that program, is built again on the console's own player
        # (+console_player+), which keeps its songs in the cartridge.
        #
        # A game whose runtime and variables do not fit the first 8K of work RAM, even with the
        # variables it names least past it (Lowering#place_variables), is built again with the
        # runtime's tables past it too (+far_tables+, Memory#reserve_table).
        #
        # A game whose songs' notes go in banks of their own reads them through a pointer on the
        # direct page, which only laying out the songs finds out, after the variables have their
        # places. Where the variables left no room for it, the game is built again with that room
        # held before they are placed (+notes_apart+, Runtime::Music, "A song's notes apart").
        #
        # What every try works out from the program alone is worked out once, in +cache+
        # (BuildCache), made for this build and handed to each try.
        def build(program, title: "VBLANK", cache: BuildCache.for(SNES, program))
          first = Tried.first
          # Squares with a blank side stay whole where no row can pass the console's limit: the
          # pieces of 8×8 they would be split into take more of each frame.
          first = first.with(joined_pictures: :all) unless row_can_crowd?(program)
          @build_tries = BuildTries.new(Lowering::CONSOLE.title, first)
          fit = begin
            @build_tries.run(next_settings: ->(error, try) { settings_after(error, try) },
                             better: ->(try, fitted) { spare_tiles_attempt(try.settings, fitted.lowering) },
                             last_resort: ->(error, try) { pose_rooms_settings(error, try) }) do |try|
              build_try(program, title, try, cache)
            end
          rescue Runtime::Sound::DoesNotFit => error
            raise error.for_sounds_of(program)
          end
          findings << small_pieces_finding unless fit.settings.sprite_squares
          findings.concat(fit.findings)
          findings.concat(slow_wake_findings(program, fit.lowering))
          findings.concat(lost_play_findings(program, fit.lowering))
          program.record_sprite_pieces_built(Lowering::CONSOLE.name, fit.sprite_pieces, whole_blank_sides: fit.whole_blank_sides)
          fit.cartridge
        end

        # Could a row of the screen pass what the console draws on one, with every square whole?
        # Each sprite counts a sprite piece and a strip for every 8 pixels of its widest picture,
        # rounded up to whole squares for the strips. A sprite whose row is written as a number
        # counts on the rows it stands on, and every other sprite on every row, so the answer errs
        # only towards yes.
        private def row_can_crowd?(program)
          limit = SpriteLines::Limit.of(Lowering::CONSOLE)
          pictures = program.walk.select { |node| node.kind == :bitmap }.to_h { |node| [node.name, node] }
          frame = program.children.find { |node| node.kind == :loop }
          moved = frame ? IR::Movement.moved_names(program, frame) : Set.new
          starts = IR::Movement.start_values(program)
          anywhere = [0, 0]
          rows = Hash.new { |all, line| all[line] = [0, 0] }
          program.walk.select { |node| node.kind == :object }.each do |node|
            shown = node.poses.filter_map { |name| pictures[name] }
            wide = shown.map(&:width).max || 8
            tall = shown.map(&:height).max || 8
            taken = [(wide + 7) / 8, 2 * ((wide + 15) / 16)]
            taken[1] = 1 if wide <= 8
            top = case node.y.kind
                  when :int then node.y.value
                  when :var_ref then starts[node.y.name] unless moved.include?(node.y.name)
                  end
            counts = top ? (top...(top + tall)).map { |line| rows[line] } : [anywhere]
            counts.each do |count|
              count[0] += taken[0]
              count[1] += taken[1]
            end
          end
          shared = rows.values.map { |count| [count[0] + anywhere[0], count[1] + anywhere[1]] }
          [anywhere, *shared].any? do |pieces, strips|
            pieces > limit.pieces || strips > limit.slivers
          end
        end

        # A warning where the sound of a game on a driver's timer can fall behind: its dearest
        # wake, by the build's sum (EffectWakeCost), does not end inside one tick. The sound is
        # late and nothing freezes, so the game builds. An effect asked again before the program
        # has taken the first ask up starts once. The sum is well above what a game's play takes,
        # so the words say what can happen and not what will.
        def slow_wake_findings(program, lowering)
          return [] unless lowering.sound_program? && lowering.timer_driver? && !EffectWakeCost.passed_over?
          return [] if EffectWakeCost.from_program(program).fits?

          [Guardrails::Finding.new(check: :snes_slow_sound_wake, severity: :warning, node: :program,
                                   message: [slow_wake_message(program), slow_plays_message(program)].compact.join(" "))]
        end
        private :slow_wake_findings

        # A warning where one pass can ask for more plays and stops of recordings than the sound
        # unit takes (Runtime::SoundProgram::PLAY_TURNS_MOST). The rest are lost, with no sound.
        def lost_play_findings(program, lowering)
          return [] unless lowering.sound_program? && lowering.timer_driver?

          asked = Lowering::Sound.recording_calls_per_wake(program, Runtime::SoundProgram.timer_clock(program))&.asked
          most = Runtime::SoundProgram::PLAY_TURNS_MOST
          return [] unless asked && asked > most

          names = recordings_named(program, %i[play_sample stop_sample])
          message = "One pass can play and stop #{names} more than #{most} times in all. The sound can take only " \
                    "#{most} in one pass, and the others are lost. Ask for fewer plays and stops in one pass. For " \
                    "example, move the `stop` out of the loop."
          [Guardrails::Finding.new(check: :snes_lost_recording_plays, severity: :warning, node: :program, message: message)]
        end
        private :lost_play_findings

        # "the recording :a", or "the recordings :a, :b", of the statements of +kinds+.
        private def recordings_named(program, kinds)
          names = program.walk.select { |node| kinds.include?(node.kind) && node.name }.map { |node| ":#{node.name}" }.uniq
          "the #{names.one? ? 'recording' : 'recordings'} #{names.join(', ')}" unless names.empty?
        end

        private def slow_wake_message(program)
          if program.walk.none? { |node| node.kind == :sound_effect_list }
            return slow_song_message(program) if Lowering::Sound.own_sound_count(program).zero?

            return "#{slow_song_message(program)} The game's beeps, noises and waves add to each step."
          end

          most = EffectWakeCost.most_at_once_that_fits(program)
          return "By a high estimate, the sound can fall behind when much plays at once." unless most

          "The sound can fall behind when many sound effects are asked at once. About #{most} at once " \
            "#{most == 1 ? 'stays' : 'stay'} in time. `effects_at_once: #{most}` can hold that."
        end

        # The game's own plays of a recording are work of each step too (SoundProgram, "The game's
        # own recordings"), so a warning of a game that plays one names it.
        private def slow_plays_message(program)
          names = recordings_named(program, %i[play_sample]) or return

          "Each `play` of #{names} adds to a step. Fewer plays in one pass can keep the sound in time."
        end

        # Songs alone can be too dear for a fast rate all the time they play: the words name
        # the rate, where the game wrote one.
        private def slow_song_message(program)
          late = "By a high estimate, the sound cannot finish one step before the next one."
          return "The songs can fall behind. #{late} Songs with fewer parts can keep them in time." if program.sound_rate_by_default?

          rate = IR::Tunes.effect_interrupt_rate(program)
          rate = rate.denominator == 1 ? rate.to_i : rate.to_f.round(1)
          "At `interrupts_per_second:` #{rate}, the songs can fall behind. #{late} A slower rate, or songs " \
            "with fewer parts, can keep them in time."
        end

        # How many times the last #build lowered the game: one for a game that fits as it first tries.
        def tries = @build_tries&.count || 0

        # The sprite pieces the build makes of each picture of +program+ (SpriteLines.pieces_built,
        # Lowering::Picture#sprite_pieces_built), which can differ from the console's rule for
        # cutting a picture wherever the build gives up squares: worked out by building the game,
        # or nil where it cannot be built. A build records them on the program as it finishes
        # (Program#record_sprite_pieces_built), so where the cartridge has been built already
        # nothing asks here.
        #
        # A program no cartridge is made of has no cartridge's pieces to match: one handed a file
        # as it starts, or one this build stops on in any way. Its build is not checked first, as a
        # cartridge's is (Cartridge::LoweredBuild), so a program the checks would refuse can stop it
        # with any error; that refusal is the cartridge build's to make, in its own words, and here
        # the console's rule stands (SpriteLines.picture_places).
        def self.sprite_pieces_built(program)
          return nil if program.start_file

          new.build(program).built.sprite_pieces
        rescue StandardError
          nil
        end

        private

        # One try of #build (BuildTries::Try), a Fit where it fits. Its lowering is the try's +made+,
        # which #settings_after reads.
        def build_try(program, title, try, cache)
          settings = try.settings
          board = board_for(program)
          memory = Memory.new(far_tables: settings.far_tables)
          carries = cache.facts.carries(board, screen_colors: settings.screen_colors, sprite_colors: settings.sprite_colors,
                                               sprite_tiles: settings.sprite_tiles, background_tiles: settings.background_tiles,
                                               console_player: settings.console_player)
          SoundProgramRefusal.refuse!(program, chip: carries.chip?) unless settings.console_player
          Runtime.reserve(memory, carries, notes_apart: settings.notes_apart, map_places_read: !settings.map_places_read.empty?)
          Runtime::Frame.reserve_last_pass(memory) if cache.plan.keeps_last_pass_number?
          memory.keep_scratch_room(Runtime.scratch_bytes(carries, fractions: Lowering.fractions_named?(program)))
          lowering = try.made = Lowering.new(program, memory: memory, sprite_squares: settings.sprite_squares,
                                                      screen_colors: settings.screen_colors,
                                                      sprite_colors: settings.sprite_colors, sprite_tiles: settings.sprite_tiles,
                                                      background_tiles: settings.background_tiles,
                                                      lean_square_scenes: settings.lean_square_scenes,
                                                      small_sprite_scenes: settings.small_sprite_scenes,
                                                      one_sprite_tile_set: settings.one_sprite_tile_set == true,
                                                      chip: carries.chip?, scene_recordings: settings.scene_recordings,
                                                      shared_held_lists: settings.shared_held_lists,
                                                      shared_pose_tiles: settings.shared_pose_tiles == true,
                                                      console_player: settings.console_player,
                                                      squares_on_grid: settings.squares_on_grid,
                                                      staggered_columns: settings.staggered_columns,
                                                      joined_pictures: settings.joined_pictures,
                                                      map_places_read: settings.map_places_read,
                                                      pose_rooms: settings.pose_rooms, cache: cache)
          begin
            game = lowering.sections + lowering.art_sections
          rescue LoweringError => e
            # A try that asked for the whole place of a variable kept in two bytes wrote code that
            # cannot run, so what stopped it may be that code: the next try keeps those whole.
            lowering.refuse_handed_over!
            # A screen whose sprites did not fit stops the try once every screen has been made,
            # whatever the build refused after it (Art#refuse_crowded_scenes!), but backgrounds over
            # their sets of colours, which no change to the sprites can help.
            lowering.refuse_crowded_scenes! unless e.is_a?(Art::BackgroundColorsFull)
            raise
          end
          lowering.refuse_handed_over!
          lowering.refuse_crowded_scenes!
          lowering.refuse_split_past_sprite_table!
          lowering.refuse_unread_second_places!
          runtime = Runtime.sections(memory, carries, lowering)
          try_findings = [*lowering.sprite_table_findings, *lowering.crowded_scene_findings, *lowering.scene_recording_findings]
          try_findings.concat(routines_without_their_chip(program)) unless carries.chip?
          sprite_pieces = lowering.sprite_pieces_built
          linked = Linker.new(runtime.sections + game, most_banks: board.most_banks).link
          routines = lowering.section_routines.map do |label, routine|
            placed = linked.sections.fetch(label)
            GameRoutine.new(addresses: placed.address...(placed.address + placed.section.size), routine: routine)
          end
          built = Places.new(variables: lowering.variables, lists: lowering.lists,
                             sharing_variables: lowering.sharing_variables,
                             own_sound_write_sets: lowering.own_sound_write_sets,
                             runtime: memory.places.select { |name, _| name.start_with?("rt ") },
                             source_program: program, code: linked.places, routines: routines,
                             sound_entries: lowering.sound_entries, sound_voicing: lowering.sound_voicing,
                             recording_names: lowering.recording_names,
                             sprite_picture_names: lowering.sprite_picture_names, sprite_pieces: sprite_pieces,
                             console_voice_bits: Music.voice_bits(DSPWrites::CONSOLE_VOICES.to_a - carries.recording_voices),
                             sound_memory: runtime.sound_memory, slot_places: lowering.slot_places,
                             half_variables: lowering.half_variables_kept, unsigned_lists: lowering.unsigned_lists,
                             bytes: byte_counts(linked), sound_effect_voicing: lowering.sound_effect_voicing,
                             work_memory: memory, chip_memory: lowering.chip_memory, pose_rooms: lowering.pose_rooms_told)
          vectors = { reset: linked.address_of("rt_reset"), nmi: linked.address_of("rt_nmi"),
                      irq: linked.address_of("rt_irq"), brk: linked.address_of("rt_irq"),
                      cop: linked.address_of("rt_irq") }
          cartridge = Cartridge::SNESROM.new(linked.banks, title: title, vectors: vectors.transform_values { |at| at & 0xFFFF },
                                                           built: built, board: board,
                                                           save_bytes: carries.saves || 0)
          Fit.new(cartridge: cartridge, settings: settings, lowering: lowering, findings: try_findings, sprite_pieces: sprite_pieces,
                  whole_blank_sides: lowering.pictures_with_whole_blank_sides)
        end

        # The settings of the try after +try+, which +error+ stopped (BuildTries), an Attempt, or nil
        # where nothing left to change would help.
        def settings_after(error, try)
          settings = try.settings
          lowering = try.made
          # Squares split at a blank side go first where the sprites' tiles run out, so the steps
          # after it are those of a game with none split.
          return settings.with(joined_pictures: :all) if error.is_a?(Art::TooMuch) && lowering.split_squares_out_of_tiles?
          # Pictures cut with their sides apart are the next thing given up where the sprites'
          # tiles run out, and then squares off their grid.
          return settings.with(staggered_columns: false) if error.is_a?(Art::TooMuch) && lowering.staggered_columns_out_of_tiles?
          return settings.with(squares_on_grid: true) if error.is_a?(Art::TooMuch) && lowering.moved_squares_out_of_tiles?

          case error
          # The variables it needed whole are whole from the next try on, and a program has only
          # so many variables, so the tries end (Lowering#place_of).
          when Lowering::VariableHandedOver then settings
          when MapPlaces::NewSecondPlaces then settings.with(map_places_read: (settings.map_places_read | error.layers).sort)
          when Memory::NearFull then settings.with(far_tables: true) unless settings.far_tables
          when Runtime::Music::NotesApartUnheld then settings.with(notes_apart: true) unless settings.notes_apart
          when Runtime::Sound::TooBig
            # A game on a timer driver has no console player to fall back to (SoundProgramRefusal): the error stands.
            return settings.with(console_player: true) if lowering.sound_program? && !lowering.timer_driver?

            settings.with(scene_recordings: true) unless settings.scene_recordings || !lowering.recordings_of_one_scene?
          when Art::SpriteTableShort then settings.with(joined_pictures: settings.joined_pictures | error.pictures)
          when Art::TooManyHeldBackgroundLists then settings.with(shared_held_lists: true)
          when Art::ScreenSpritesFull
            further_pose_rooms_settings(try) || shared_pose_tiles_attempt(settings, lowering) ||
              one_sprite_tile_set_attempt(error, settings, lowering) || crowded_scenes_settings(error, settings)
          when Art::TooManyBackgroundColors then settings.with(screen_colors: true)
          when Art::TooManySpriteColors then settings.with(sprite_colors: true)
          when Art::TooManySceneSpriteLists then settings.with(sprite_colors: :lists)
          when Art::TooMuch
            further_pose_rooms_settings(try) || sprite_tiles_attempt(error, settings, lowering) ||
              tiles_settings(error, settings, lowering)
          end
        end

        # The settings after nothing else fits the sprites' tiles (+error+ stopped +try+, the last):
        # more sprites kept to one pose in video memory (Lowering::PoseRooms), and the sprites'
        # squares, which the tries before gave up for room, tried whole again. Nil where the tiles
        # that ran out are not the sprites', or no more sprites can be kept so, so the error stands.
        def pose_rooms_settings(error, try)
          return nil unless error.is_a?(Art::TooMuch)

          names = try.made.more_pose_rooms or return nil
          try.settings.with(pose_rooms: names, sprite_squares: true, lean_square_scenes: {}, small_sprite_scenes: [])
        end

        # Once a game keeps some sprites to one pose (#pose_rooms_settings), more of them come
        # before anything that cuts pictures smaller or shares their colours: small pieces take
        # many more rows of the sprite table, and a game this large has none to spare.
        def further_pose_rooms_settings(try)
          return nil if try.settings.pose_rooms.empty?

          names = try.made.more_pose_rooms(refuse: false) or return nil
          try.settings.with(pose_rooms: names)
        end

        # The settings after the sprites' or the backgrounds' tiles did not fit with +settings+:
        # each scene's in video memory while it is up, where some are one scene's, and the
        # sprites' squares given up after that.
        def tiles_settings(error, settings, lowering)
          return settings.with(sprite_tiles: true) if error.is_a?(Art::TooManySpriteTiles) && lowering.sprites_of_one_scene?
          if error.is_a?(Art::TooManyBackgroundTiles) && lowering.backgrounds_of_one_scene?
            return settings.with(background_tiles: true)
          end

          settings.with(sprite_squares: false) if settings.sprite_squares
        end

        # The settings after the screens +error+ names did not fit their sprites (Art::ScreenSpritesFull):
        # each keeps only the squares that waste no tile, and one that did not fit so is cut small.
        # Nil where one of them was spending its spare tiles (#spare_tiles_attempt): that try is given
        # up, and the one before it stands.
        def crowded_scenes_settings(error, settings)
          lean = settings.lean_square_scenes
          return nil if error.scenes.any? { |scene| lean[scene]&.positive? }

          fresh = error.scenes.reject { |scene| lean.key?(scene) }
          lean_already = error.scenes.select { |scene| lean.key?(scene) }
          settings.with(lean_square_scenes: lean.merge(fresh.to_h { |scene| [scene, 0] }),
                        small_sprite_scenes: settings.small_sprite_scenes | lean_already)
        end

        # The attempts made where the sprites' tiles did not fit (+error+): sharing a picture's tiles
        # with its copies, then one set of pictures for every list. Nil for any other error.
        def sprite_tiles_attempt(error, settings, lowering)
          return nil unless error.is_a?(Art::TooManySpriteTiles)

          shared_pose_tiles_attempt(settings, lowering) || one_sprite_tile_set_attempt(error, settings, lowering)
        end

        # The game tried with each copy of a picture drawn with another list showing the
        # picture's own tiles where it can (+shared_pose_tiles+), an Attempt, or nil where no sprite draws
        # with another list or it was tried already. If it does not fit, the build carries on from
        # +settings+ as though it had not been tried: that try is made again, and the error it stops
        # with leads on as before.
        def shared_pose_tiles_attempt(settings, lowering)
          return nil if settings.shared_pose_tiles || !lowering.sprites_draw_with_lists?

          BuildTries::Attempt.new(settings: settings.with(shared_pose_tiles: true), otherwise: settings.with(shared_pose_tiles: :failed),
                                  given_up_on: [Art::TooMuch, Lowering::NotMadeYet], except: [Art::BackgroundColorsFull])
        end

        # The game tried with one set of its sprites' pictures (+one_sprite_tile_set+), an Attempt, or
        # nil where that does not apply or was tried already. If it does not fit, the build carries on
        # from +settings+ as though it had not been tried, once.
        #
        # Backgrounds over their sets of colours are not given up on: as this try found them, the other
        # tries change only how the sprites are kept, so each would fail too, and the last would
        # report the sprites instead.
        def one_sprite_tile_set_attempt(error, settings, lowering)
          return nil if settings.one_sprite_tile_set || !lowering.sprites_draw_with_lists?

          failed = settings.with(one_sprite_tile_set: :failed)
          otherwise = error.is_a?(Art::ScreenSpritesFull) ? crowded_scenes_settings(error, failed) : tiles_settings(error, failed, lowering)
          BuildTries::Attempt.new(settings: settings.with(one_sprite_tile_set: true), otherwise: otherwise,
                                  given_up_on: [Art::TooMuch, Lowering::NotMadeYet], except: [Art::BackgroundColorsFull])
        end

        # One more try after +settings+ fit, with the tiles each crowded scene left free (as +lowering+
        # made it) spent on squares that waste some (Art, "A crowded screen's sprites"), an Attempt, or
        # nil where none is left free. If it does not fit, the try that fit stands. The first try keeps
        # only the squares that waste nothing, so a picture with a blank quarter, the commonest kind,
        # would lose its square there although the room was free.
        def spare_tiles_attempt(settings, lowering)
          lean = settings.lean_square_scenes
          spare = lean.select { |_, tiles| tiles.zero? }
                      .to_h { |scene, _| [scene, lowering.free_sprite_tiles(scene)] }
                      .select { |_, tiles| tiles.positive? }
          return nil if spare.empty?

          BuildTries::Attempt.new(settings: settings.with(lean_square_scenes: lean.merge(spare)), given_up_on: [Art::TooMuch])
        end

        # A word that asks for a chip this cartridge does not have changes nothing, and a game much
        # too slow gives no other sign of why, so it is said once for each routine.
        def routines_without_their_chip(program)
          program.walk.select { |node| node.kind == :func && node.on_chip }.map do |routine|
            Guardrails::Finding.new(
              check: :snes_on_chip_without_chip, severity: :warning, node: routine,
              message: "The routine :#{routine.name} says `on_chip: true`, and this #{Console::SUPER_NINTENDO.title} " \
                       "cartridge has no chip. The routine runs on the console's own processor. To run it on the " \
                       "chip, add `variants: { snes: :superfx }` to the game, or build with `--variant superfx`."
            )
          end
        end

        # The board +program+'s cartridge is laid out for (Cartridge::SNESROM::BOARDS): the one its
        # variant names (Console::Variant#build), or a plain one. A variant whose board is not made
        # yet is refused.
        def board_for(program)
          variant = program.variant && Console.for(:snes).variant(program.variant)
          return Cartridge::SNESROM::PLAIN unless variant

          Cartridge::SNESROM::BOARDS.fetch(variant.build[:board]) do
            raise LoweringError, "This game is for a #{Console::SUPER_NINTENDO.title} with #{variant.title}. The " \
                                 "build cannot make a cartridge with that chip yet. To fix this, remove the chip " \
                                 "from variants: or from --variant."
          end
        end

        # The sections that hold what the processor runs: the runtime's own (which name nothing they
        # hold), the game's routines, and the code that paints a picture a column at a time.
        CODE_HOLDINGS = [nil, Lowering::ROUTINES, Lowering::Paint::COLUMN_CODE].freeze

        # How many bytes of the cartridge are code and how many are data: the game's tables, pictures,
        # songs and recordings are data, and so is the sound unit's program, which the processor only
        # sends across (Runtime::Sound#sections); the rest is code.
        def byte_counts(linked)
          code, data = linked.sections.values.partition do |placed|
            section = placed.section
            CODE_HOLDINGS.include?(section.holds) && !section.name.start_with?(Runtime::Sound.start_piece_label(""))
          end
          { code: code.sum { |placed| placed.section.size }, data: data.sum { |placed| placed.section.size } }
        end
      end
    end
  end
end
