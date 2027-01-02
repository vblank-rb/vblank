# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # Raised when a program cannot be made into a DOS program: it reaches something DOS cannot do,
        # or something its build does not make yet, or it is too big for conventional memory. Said to
        # the author in plain words.
        class LoweringError < VBlank::BuildError; end
      end
    end
  end
end

require_relative "dos/x86"
require_relative "dos/screen"
require_relative "dos/memory"
require_relative "dos/chip_writes"
require_relative "dos/music"
require_relative "dos/runtime"
require_relative "dos/runtime/rows"
require_relative "dos/runtime/flat"
require_relative "dos/runtime/mode_x"
require_relative "dos/runtime/saving"
require_relative "dos/runtime/reflected_interrupts"
require_relative "dos/runtime/level_reading"
require_relative "dos/runtime/clock"
require_relative "dos/runtime/sound"
require_relative "dos/runtime/chip_logs"
require_relative "dos/chip_logs"
require_relative "dos/code_levels"
require_relative "dos/runtime/samples"
require_relative "dos/runtime/music"
require_relative "dos/wake_moments" # each wake held to the machine's own clock, for the checked run
require_relative "dos/sound_clock" # where the program reached the routines that time its sound, for the checked run
require_relative "dos/pass_watch" # what the program had at points inside each pass, for the checked run
require_relative "dos/runtime/effects"
require_relative "dos/runtime/sprites"
require_relative "dos/runtime/sprite_blocks"
require_relative "dos/runtime/lists"
require_relative "dos/runtime/overlap"
require_relative "dos/runtime/scenery"
require_relative "dos/runtime/view_cover"
require_relative "dos/runtime/turning"
require_relative "dos/runtime/view"
require_relative "dos/runtime/regions"
require_relative "dos/runtime/fades"
require_relative "dos/runtime/light"
require_relative "dos/lowering/sprites"
require_relative "dos/lowering/lists"
require_relative "dos/lowering/clock"
require_relative "dos/lowering/sound"
require_relative "dos/lowering/scenery"
require_relative "dos/lowering/levels"
require_relative "dos/lowering/scene_palettes"
require_relative "dos/lowering/light_darkness"
require_relative "dos/lowering/light"
require_relative "dos/lowering"
require_relative "dos/headless_run"
require_relative "dos/checked_run"

module VBlank
  module IR
    module Backends
      # The game as a DOS program: the same program every other backend runs, lowered to a 486 in
      # 32-bit protected mode and written as an MZ .EXE, the file DOS loads from a disk and DOSBox
      # runs from a folder. It is checked in DOSBox (ruby-dos-emulator, a DOSBox core that `rake
      # compile_dos_core` builds) against the interpreter, which stays the answer key.
      #
      # THE DESIGN, DECIDED BEFORE ANY CODE WAS WRITTEN. Each row is a decision the operator handed
      # over. Take it unless the code shows it is wrong; when one is wrong, change it, and say why in
      # a paragraph below the table.
      #
      #   Question          Decision
      #   ----------------  -----------------------------------------------------------------------
      #   Processor         16-bit REAL MODE, an MZ .EXE, needing a 386. 32-bit registers and
      #                     arithmetic come through the operand-size prefix (0x66), so IR::Int32 maps
      #                     onto native 32-bit operations. No DOS extender: DOS/4GW cannot be shipped.
      #                     (Changed: see "A 32-bit program" below.)
      #   Memory            Conventional memory (640 KB). Code and data in segments; pictures and big
      #                     lists in far segments of their own. A game too big is refused at build
      #                     time in plain words, as other consoles refuse a full cartridge.
      #   Video (plain)     VGA mode 13h: 320 x 200, 256 colours, the frame buffer at A000:0000, the
      #                     palette through ports 3C8h/3C9h (6 bits a channel).
      #   Variants          :mode_x is 320 x 240, 256 colours, unchained (Abrash's Mode X).
      #                     :vesa_640x480 is 640 x 480, 256 colours, through VESA BIOS banks. A game
      #                     picks one as `variants: { dos: :mode_x }`, as `variants: { snes: :superfx }`
      #                     picks the Super Nintendo's chip.
      #   Frame             One frame is one vertical retrace (poll port 3DAh, bit 3): about 70 Hz in
      #                     13h and Mode X, 60 Hz at 640 x 480. The description's frame length says so.
      #   Sprites           There is no sprite hardware. The processor draws sprites into a back
      #                     buffer that is copied to video memory in the retrace. The description
      #                     states the limits, generous but finite.
      #   AdLib             The OPL2 at ports 388h/389h, nine FM voices: music and effects.
      #   Sound Blaster     The DSP at 220h, IRQ 5, DMA 1 (BLASTER=A220 I5 D1): recordings, 8-bit
      #                     mono, single-cycle or auto-init DMA. A machine set up otherwise is told in
      #                     plain words at start.
      #   Keys              A keyboard interrupt handler (IRQ 1, port 60h) keeps the held keys. Arrows
      #                     are the d-pad, Ctrl is A, Alt is B, Enter is Start, Right Shift is Select,
      #                     Z and X are L and R. No joystick.
      #   Saves             A file beside the program.
      #   Emulator          A DOSBox libretro core (dosbox-svn), driven like the other consoles'
      #                     cores: mount a temporary folder as C:, run the .EXE, step frames, read
      #                     video memory and the shown picture, read memory and sound, press keys.
      #
      # WHERE THE CODE PARTS FROM THE TABLE, AND WHY:
      #
      # - A 32-BIT PROGRAM. The plain build switches the machine into protected mode by itself and
      #   runs on a 486 there (Runtime::Flat), since an ordinary game's code passes the 64K one
      #   real-mode segment holds. It still needs no extender. The numbers stay in one segment of
      #   64K; the code, pictures, tables and tiles' pixels do not, nor do maps and songs once
      #   they pass it. 16-bit real mode is the variant :sixteen_bit, for a
      #   386 or a machine a memory manager or Windows already has in protected mode. Mode X is
      #   a 32-bit program too: its picture is more than 64K, and is reached a row a selector
      #   (Runtime::Rows). The 640 x 480 screen is not made yet.
      # - MODE X IS 60 HZ, NOT 70. The table said "about 70 Hz in 13h and Mode X". Mode 13h draws its 200 lines
      #   with the card's 400-line timing (each line twice, 449 lines of 800 dots). Mode X's 240 lines are
      #   drawn with 480-line timing (527 lines of 800 dots), near the 640 x 480 mode's: more lines
      #   a frame at the same dot clock, so fewer frames a second.
      #   Console::DOSHardware::LINES_A_FRAME has the numbers and the variants' descriptions use them.
      # - THE EMULATOR'S FRONTEND IS WRITTEN IN C INSIDE THE CORE (see ruby-dos-emulator): the keys must
      #   reach the keyboard at a moment in the machine's own time, which only the core can schedule. A
      #   small C extension calls it, so a DOS program plays in any Ractor, as each console's does.
      # - A PROGRAM TELLS THE READER WHERE ITS DATA IS. DOS loads an EXE wherever it finds room, so the
      #   program's first act is to store its data segment at 0040:00F0, the 16 bytes the PC's designers
      #   kept for programs to share (Diagnostics::DOSMemory), and a variable's address is an offset in it.
      #
      # WHAT IS DIFFERENT FROM THE PLAYSTATION'S AND THE GENESIS'S LOWERINGS: nothing about where the
      # lowering sits. It is a peer of those two: it walks the IR and emits machine code itself, through
      # a Ruby assembler (DOS::X86) and a writer for the file (the MZ .EXE), and shares what the other
      # cartridge lowerings decide before writing an instruction (LoweringPlan, BuildCache). It has no use
      # for RoutineCuts or Sections, which fit routines into a cartridge's banks: a DOS program's code is
      # one segment of any length in the 32-bit program, and one of 64K in the 16-bit one, refused
      # at build time when it is too big. Never the C lowering through a cross-compiler.
      #
      # WHAT IS DIFFERENT, AND WHY IT MATTERS: the runtime is written once, in the 16-bit program's
      # terms of segments and offsets, and the 32-bit program gives each segment a descriptor of the
      # same base (Runtime::Flat). So a game's variables live in one data segment in both, and a
      # list or picture too big for what is left goes in a segment of its own and is reached through
      # ES.
      class DOS
        # WHERE A RUNNING PROGRAM KEEPS WHAT A READER WANTS, which nothing in its bytes shows: every variable by
        # the game's name (its offset in the data segment), every list (none are made yet), where the runtime
        # keeps how the run stands (Runtime::Frame's names), and the program it was built from. +bytes+ gives
        # what the program comes to (ByteCounts). +labels+ is every label of the code by name, its offset in the code
        # segment, which is where the program starts in memory; +data_segment+ is where the data segment is, in
        # paragraphs from there. A profile names the routine an address is in from the first and finds where
        # DOS put the code from the second (Diagnostics::DOSProfiler).
        # +levels+ is the scenes whose maps and tiles are read from the file as each starts, in the
        # order the file keeps them, and +code_levels+ those whose code is.
        # +extended_bytes+ is what the program keeps above 1 MB.
        Places = Data.define(:variables, :lists, :runtime, :source_program, :code, :bytes, :routines, :sound_entries,
                             :own_sound_entries, :labels, :data_segment, :second_picture, :levels, :code_levels,
                             :extended_bytes) do
          # Where the runtime counts the times the game has waited for the screen.
          def waits_counted_at = runtime.fetch(Runtime::Frame::PASSES)

          # How many bytes each of the game's routines takes, biggest first.
          def routine_sizes = RoutineSize.summed(routines)
        end

        # One routine of the game's: the offsets in the code segment its code takes, and what it is to the author.
        GameRoutine = Data.define(:addresses, :routine)

        # A label inside a routine, as the lowering names the places its loops and tests jump to
        # (Lowering#fresh_label): the routine, what the place is, and a count ("routine work.end_loop#7").
        PLACE_IN_ROUTINE = /\.\w+#\d+\z/

        # The game's own routines among +labels+ (name to offset in the code), each running to the next label that
        # is not a place inside it, or to +code_size+ for the last. The game's code is the routine MAIN and then
        # each `func` and scene, in front of the runtime's.
        def self.game_routines(labels, code_size)
          ordered = labels.sort_by { |name, offset| [offset, name] }
          ordered.each_with_index.filter_map do |(name, offset), at|
            next unless name.match?(Lowering::GAME_ROUTINE) && !name.match?(PLACE_IN_ROUTINE)

            following = ordered.drop(at + 1).find { |other, where| where > offset && !other.start_with?("#{name}.") }
            GameRoutine.new(addresses: offset...(following ? following.last : code_size), routine: name)
          end
        end

        # What the program comes to: +code+, the bytes the processor runs, and +data+, the bytes it only reads.
        ByteCounts = Data.define(:code, :data)

        # What the build found to say about what it decided (Cartridge::LoweredBuild): nothing yet.
        def findings = (@findings ||= [])

        # The most code a 16-bit program can have: it is one segment, reached by a 16-bit offset.
        MOST_CODE_BYTES = Console::DOSHardware::SEGMENT_SIZE

        # The most a program keeps above 1 MB before each scene's code is kept in its file
        # (DOS::CodeLevels): what a PC of 4 MB has free there, which is the 3072K past the first
        # megabyte less the 64K at its start that a memory manager keeps for DOS.
        SMALL_PC_EXTENDED_BYTES = (3072 - 64) * 1024

        # +conventional_bytes+ is the most a flat build keeps below the first megabyte,
        # +small_pc_bytes+ the most above it before code is read a scene at a time, and
        # +kept_scene_bytes+ the most of the smallest scenes' code that then stays in memory.
        # A test gives smaller figures to have a small game built as a big one is.
        def initialize(conventional_bytes: MOST_CONVENTIONAL_BYTES, small_pc_bytes: SMALL_PC_EXTENDED_BYTES,
                       kept_scene_bytes: LevelScenes::MOST_KEPT_SCENE_BYTES)
          @conventional_bytes = conventional_bytes
          @small_pc_bytes = small_pc_bytes
          @kept_scene_bytes = kept_scene_bytes
        end

        # +program+ as an MZ EXE (Cartridge::DOSEXE), carrying its Places. The code is first,
        # the runtime behind the game's, and the data segment starts on the first paragraph
        # after it, in memory the loader gives beyond the file (EXTRA_PARAGRAPHS), cleared by
        # the program as it starts. A 32-bit program that does not fit below the first megabyte
        # keeps its art above it, and if it still does not fit, its code too (Runtime::Flat).
        #
        # The sprite table has a place for every sprite. Where the game's numbers then do not fit
        # the data segment, it has a place for each sprite one pass can show instead. Maps or
        # tiles past what the build keeps at once are read a level at a time (Lowering::Levels),
        # where the game has two scenes or more whose backgrounds can be. A program that keeps
        # more above 1 MB than a PC of 4 MB has reads each scene's code too, where that brings it
        # under and makes it smaller, and otherwise is kept whole.
        def build(program, title: "VBLANK", cache: BuildCache.for(DOS, program))
          build_as_kept(program, title, cache, far_art: false)
        rescue Lowering::ArtPastMemory => past
          raise unless past.part == NEAR_ART_PAST_SEGMENT_PART && Screen.of(program).flat?

          build_with_far_art(program, title, cache)
        end

        # How a try is built: +sprite_places+ the sprite table's places, +reads_levels+ whether
        # each scene's maps and tiles are read as it starts, +code+ how the code is kept
        # (:whole_if_small, whole unless the program proves too big for a small PC, :by_scene, each
        # scene's read as it is called, or :whole, whole whatever its size), and +far_art+ whether
        # the maps' cells and the songs' notes are past the art's first 64K (Memory#far_art).
        Settings = Data.define(:sprite_places, :reads_levels, :code, :far_art)

        # Raised by a build that keeps more above 1 MB than a small PC has, with scenes whose code
        # can be read as each starts, and caught by #build.
        class CodeLevelsNeeded < StandardError
          def initialize = super("the code and art are more than a PC of 4 MB has above 1 MB")
        end

        # Raised by a build that reads code by scene where that would not bring the program under
        # a small PC's size, or make it smaller, and caught by #build, which keeps it whole.
        class CodeKeptWhole < StandardError
          def initialize = super("reading code by scene would not help this program")
        end

        # The code kept whole, unless the program proves too big for that.
        private def build_as_kept(program, title, cache, far_art:)
          build_whole_code(program, title, cache, code: :whole_if_small, far_art: far_art)
        rescue CodeLevelsNeeded
          build_reading_code(program, title, cache, far_art: far_art)
        end

        # For a 32-bit program whose maps and music do not fit the art's first 64K even with a
        # level in at a time. A game with levels still reads them.
        private def build_with_far_art(program, title, cache)
          return build_as_kept(program, title, cache, far_art: true) unless scenes_with_a_level(program, cache) > 1

          begin
            build_reading_levels(program, title, cache, code: :whole_if_small, far_art: true)
          rescue CodeLevelsNeeded
            build_reading_code(program, title, cache, far_art: true)
          end
        end

        private def build_whole_code(program, title, cache, code:, far_art:)
          build_with_sprite_table(program, title, cache, reads_levels: false, code: code, far_art: far_art)
        rescue Lowering::ArtPastMemory
          raise unless scenes_with_a_level(program, cache) > 1

          build_reading_levels(program, title, cache, code: code, far_art: far_art)
        end

        private def build_reading_code(program, title, cache, far_art:)
          build_reading_levels(program, title, cache, code: :by_scene, far_art: far_art)
        rescue CodeKeptWhole
          build_whole_code(program, title, cache, code: :whole, far_art: far_art)
        end

        private def build_reading_levels(program, title, cache, code:, far_art:)
          build_with_sprite_table(program, title, cache, reads_levels: true, code: code, far_art: far_art)
        rescue Lowering::ArtPastMemory => still_past
          raise still_past.counting_one_level
        end

        private def scenes_with_a_level(program, cache)
          backgrounds = Lowering::Scenery.backgrounds_in(program)
          Lowering::Levels.backgrounds_read_with_level(backgrounds, program, cache.plan).map(&:scene).uniq.size
        end

        private def build_with_sprite_table(program, title, cache, reads_levels:, code:, far_art:)
          every_sprite = Lowering::Sprites.count_in(program)
          settings = Settings.new(sprite_places: every_sprite, reads_levels: reads_levels, code: code, far_art: far_art)
          build_with_settings(program, title, cache, settings: settings)
        rescue Memory::Full
          shown = sprite_places_shown_together(program)
          raise unless shown && shown < every_sprite

          build_with_settings(program, title, cache, settings: settings.with(sprite_places: shown))
        end

        # Whether the timer's and the card's interrupts are served while DOS works, so that sound
        # plays on through a call to it (Runtime::ReflectedInterrupts): a game that makes sound
        # calls DOS as it plays where it saves, and a player hears a song stop for a save. A game
        # that makes none does without the handlers and their stack.
        private def reflects_interrupts?(program) = SaveLayout.named_by?(program) && Lowering::Sound.used_by?(program)

        # A test of a table with too few places gives one fewer than any pass shows.
        private def sprite_places_shown_together(program) = Lowering::Sprites.most_shown_together(program)

        private def build_with_settings(program, title, cache, settings:)
          build_keeping_art(program, title, cache, settings: settings, extended_art: nil)
        rescue ExtendedMemoryNeeded => needed
          build_with_art_above(program, title, cache, settings: settings, art_bytes: needed.art_bytes)
        end

        # What a build writes its code with. A test of a build past 600K of code gives one that
        # pads a small game out to that.
        private def assembler(flat:) = X86.new(flat: flat)

        private def build_with_art_above(program, title, cache, settings:, art_bytes:)
          art = Runtime::Flat::ExtendedArt.new(bytes: art_bytes)
          build_keeping_art(program, title, cache, settings: settings, extended_art: art)
        rescue CodeMoveNeeded
          code_and_art = Runtime::Flat::ExtendedCodeAndArt.new(art_bytes: art_bytes)
          build_keeping_art(program, title, cache, settings: settings, extended_art: code_and_art)
        end

        # Raised by a flat build with its art above the first megabyte that still does not fit
        # below it, and caught by #build, which builds again with the code above it too
        # (Runtime::Flat, "Code above 1 MB").
        class CodeMoveNeeded < StandardError
          def initialize = super("the code does not fit below the first megabyte")
        end

        # Raised by a flat build whose pictures and tables do not fit below the first megabyte, and caught by #build, which
        # builds again with the art above it (Runtime::Flat, "Art above 1 MB"). +art_bytes+ is the art's size, which the
        # start of that build must know before it is written.
        class ExtendedMemoryNeeded < StandardError
          attr_reader :art_bytes

          def initialize(art_bytes)
            @art_bytes = art_bytes
            super("the art of #{art_bytes} bytes does not fit below the first megabyte")
          end
        end

        private def build_keeping_art(program, title, cache, settings:, extended_art:)
          sprite_places = settings.sprite_places
          memory = Memory.new(Screen.of(program))
          memory.reads_levels = settings.reads_levels
          memory.code_by_level = settings.code == :by_scene
          memory.far_art = settings.far_art
          code_moved = !extended_art.nil? && extended_art.code_moved?
          # A flat build goes back to real mode to call DOS for its art above 1 MB, its levels and
          # its save file.
          real_call = !extended_art.nil? || settings.reads_levels || (memory.screen.flat? && SaveLayout.named_by?(program))
          memory.most_sprites_placed = sprite_places if sprite_places < Lowering::Sprites.count_in(program)
          if real_call && (settings.reads_levels || reflects_interrupts?(program))
            reflected = Runtime::ReflectedInterrupts.new(samples: Lowering::Sound.samples?(program), above_1mb: !extended_art.nil?)
          end
          walks = Lowering.walks_colors?(program)
          view = Lowering.shown_through_view?(program)
          outside_light = Lowering::Light.outside_of(program)
          # The player is shown a picture made from the game's: with sprites over it, the view
          # moved or in blocks, or a light's dark filled in.
          second = sprite_places.positive? || view || !outside_light.nil?
          save_bytes = (SaveLayout.memory_of(program).size if SaveLayout.named_by?(program))
          front_level = Lowering::Scenery.front_sprite_level(program)
          Runtime.reserve(memory, saves: save_bytes, clock: Lowering::Clock.used_by?(program),
                                  area: Lowering.area_used_by?(program), sprites: sprite_places,
                                  walks: walks, view: view, light: !outside_light.nil?,
                                  turned: Lowering::Sprites.turned_in?(program),
                                  channel_fades: PaletteWalk.channel_fades?(program),
                                  stacked: Lowering::Scenery.stacks_sprites?(program), sprites_in_front: !front_level.nil?,
                                  overlaps: Lowering.overlaps_in?(program), sound: Lowering::Sound.used_by?(program),
                                  music: Lowering::Sound.songs?(program), effects: Lowering::Sound.effect_count(program),
                                  music_level: Lowering::Sound.follows_level?(program), driver_timer: Lowering::Sound.driver_timer(program),
                                  music_changes: Lowering::Sound.changes_of(program),
                                  samples: Lowering::Sound.samples?(program), chip_logs: Lowering::Sound.chip_logs?(program),
                                  real_call: real_call, extended_art: !extended_art.nil?,
                                  code_moved: code_moved, reflected: reflected)
          memory.reserve(Runtime::Frame::LAST_PASS, 4) if cache.plan.keeps_last_pass_number?
          Lowering::Sprites.reserve(memory, program, sprite_places: sprite_places)
          Lowering::Scenery.reserve(memory, program)
          Runtime::LevelReading.reserve(memory) if settings.reads_levels
          Runtime::LevelReading.reserve_code(memory) if settings.code == :by_scene
          lowering = Lowering.new(program, memory: memory, cache: cache)
          flat = memory.screen.flat?
          asm = assembler(flat: flat)
          if flat
            # The start is 16-bit code at the top of the image, and the tables of the switch follow it
            # (Runtime::Flat); the game's code and the runtime's after them are 32-bit.
            asm.selectors = Runtime::Flat.selectors(memory.screen, real_call: real_call)
            Runtime::Flat.emit_real_mode_start(asm, memory, extended_art: extended_art, real_call: real_call,
                                                            reflected: reflected)
            Runtime::Flat.emit_tables(asm, Runtime::Flat.handlers_by_irq(timer: "rt_timer", keyboard: "rt_keyboard",
                                                                                    sound_blaster: (Lowering::Sound.samples?(program) ? "rt_sample_irq" : nil)),
                                      screen: memory.screen, real_call: real_call)
            # The few routines that run before the code is above 1 MB, ahead of the game's in
            # the image.
            Runtime::Flat.emit_low_code(asm, memory, extended_art) if code_moved
          else
            asm.jmp("start")
          end
          lowering.emit(asm)
          # A level is read into art above 1 MB, whatever the art comes to: one way of reading it.
          raise ExtendedMemoryNeeded, DOS.in_paragraphs(lowering.art).bytesize if settings.reads_levels && !extended_art

          Runtime.emit(asm, memory, palette: lowering.palette, starts: lowering.starts, pictures: lowering.pictures?,
                                    saves: lowering.saves?, clock: lowering.clock?, area: lowering.area?,
                                    sprites: sprite_places.positive?, regions: lowering.regions?,
                                    walks: walks || !lowering.scene_palettes.nil?,
                                    scene_palettes: lowering.scene_palettes,
                                    view: view, second: second, light: outside_light,
                                    columns: Lowering.draws_columns?(program), front_level: front_level,
                                    channel_fades: PaletteWalk.channel_fades?(program),
                                    fractions: Lowering.divides_fractions?(program), frame_begins: lowering.frame_begins, bends: lowering.bends_routine,
                                    lists: Lowering::Lists.used_in?(program), sorts: Lowering::Lists.sorted_in?(program),
                                    shown_sorts: Lowering::Lists.shown_sorted_in?(program), packs: Lowering::Lists.packed_in?(program),
                                    overlaps: Lowering.overlaps_in?(program), scenery: lowering.scenery_plan,
                                    sound: Lowering::Sound.used_by?(program), music_table_at: lowering.music_table_at,
                                    music_apart_notes: lowering.music_apart_notes,
                                    effects: Lowering::Sound.effect_count(program),
                                    driver_timer: Lowering::Sound.driver_timer(program),
                                    music_level: Lowering::Sound.follows_level?(program), main_volume: program.main_volume,
                                    music_changes: Lowering::Sound.changes_of(program), samples: lowering.sample_settings,
                                    extended_art: extended_art, real_call: real_call, reflected: reflected,
                                    level_art: lowering.level_art)
          # A flat build's code can pass one segment: every place in it is a 32-bit offset, the tables the code keeps
          # (the sines, the palette fades) are read through wide places, and what is too much for the machine
          # is refused with the memory (refuse_too_much_memory!).
          refuse_too_much_code!(asm.here, memory.screen) unless flat
          art = DOS.in_paragraphs(lowering.art)
          DOS.refuse_too_much_art!(art.bytesize) unless flat
          sized_for = code_moved ? extended_art.art_bytes : extended_art&.bytes
          if sized_for && sized_for != art.bytesize
            raise "the art changed size between two builds of one game"
          end

          whole = asm
          split = (split_code(asm, lowering) if code_moved && settings.code == :by_scene)
          if split
            Runtime::LevelReading.emit_code(split.resident, memory, split.levels,
                                            art_level_bytes: lowering.level_art&.bytesize.to_i,
                                            tail_bytes: extended_art.bytes, sound: Lowering::Sound.used_by?(program))
            split.lay_room
            asm = split.resident
          end

          # The bytes of the code DOS loads: all of it, or where the code moves above 1 MB, the
          # low part alone.
          loaded_code = code_moved ? asm.offset_of(Runtime::Flat::LOW_END) : asm.here
          art_segment = (loaded_code + 15) / 16
          layout = DOS.layout_after_code(art_segment: art_segment, art_bytes: art.bytesize, sound_bytes: lowering.sound_region.bytesize,
                                         art_in_file_tail: !extended_art.nil?)
          code_bytes = (asm.here + 15) / 16 * 16 # the code in the file's tail, where it moves
          sounds_segment = layout.sounds_segment
          data_segment = layout.data_segment
          shown = DOS.picture_shown_after_data(memory.screen, second: second)
          after_pictures = shown + Runtime::Rows.picture_paragraphs(memory.screen)
          if flat
            above = code_moved ? code_bytes + art.bytesize : art.bytesize
            refuse_too_much_extended_art!(above, code_moved: code_moved)
            refuse_too_much_memory!(layout.image_bytes, after_pictures,
                                    art_bytes: art.bytesize, save_bytes: save_bytes,
                                    extended_art: extended_art)
          end
          # After the memory check, which moves the code above 1 MB first where it must.
          refuse_code_past_small_pc!((code_moved ? code_bytes : 0) + art.bytesize, cache, settings) if extended_art
          refuse_reading_that_gains_nothing!(whole, split, lowering, art_bytes: art.bytesize, code_moved: code_moved) if settings.code == :by_scene
          art_levels = lowering.level_art&.bytes || "".b
          file_bytes = art_levels.bytesize + split&.file_bytes.to_i # ahead of the code and art DOS does not load
          numbers = {}
          if extended_art
            header_bytes = Cartridge::DOSEXE.header_size_for(asm.segment_word_count)
            numbers = extended_art.numbers(code_bytes: code_bytes,
                                           tail_at: header_bytes + layout.image_bytes + file_bytes)
            # The art's selector starts where the code ends, so the room is before it: a place
            # below nought from there, which wraps round 4 GB to it.
            numbers[:level_code_at] = (split.room_at - code_bytes) & 0xFFFF_FFFF if split
          end
          segments = { code: 0, art: art_segment, sounds: sounds_segment, data: data_segment,
                       back: data_segment + PICTURE_AFTER_DATA, shown: data_segment + shown,
                       save: data_segment + after_pictures }
          assembled, code_blocks = split ? split.assemble(segments, numbers) : [asm.assemble(segments, numbers), "".b]
          refuse_segment_words_past!(assembled, loaded_code) if code_moved
          places = Places.new(variables: lowering.variables, lists: lowering.lists,
                              runtime: Runtime.places(memory, sprites: sprite_places.positive?, view: view, sound: Lowering::Sound.used_by?(program),
                                                          samples: Lowering::Sound.samples?(program)),
                              source_program: program, code: asm.here,
                              bytes: ByteCounts.new(code: asm.here, data: art.bytesize + lowering.sound_region.bytesize),
                              routines: routines_of(whole, split),
                              sound_entries: lowering.sound_entries, own_sound_entries: lowering.own_sound_entries,
                              labels: split ? split.labels : asm.labels, data_segment: data_segment,
                              second_picture: second,
                              levels: lowering.level_art&.blocks.to_a.map(&:scene),
                              code_levels: split ? scenes_of(split.levels.map(&:entry), cache) : [],
                              extended_bytes: extended_bytes(extended_art, code_bytes, art.bytesize))
          image = assembled.bytes.byteslice(0, loaded_code).ljust(art_segment * 16, "\0") +
                  (extended_art ? lowering.sound_region : art + lowering.sound_region)
          overlay = if code_moved then assembled.bytes.ljust(code_bytes, "\0") + art
                    elsif extended_art then art
                    else "".b
                    end
          Cartridge::DOSEXE.new(image, title: title, entry: [0, 0], overlay: code_blocks + art_levels + overlay,
                                stack: [data_segment, 0xFFFE], relocations: assembled.segment_words.map { |at| [0, at] },
                                extra_paragraphs: after_pictures + ((save_bytes.to_i + 15) / 16),
                                built: places)
        end

        # The program in +asm+ cut so that each scene's code is read as it is called (CodeLevels).
        # CodeKeptWhole where no scene's can be.
        private def split_code(asm, lowering)
          split = CodeLevels.new(asm, spans: lowering.routine_spans, entries: lowering.scene_routine_labels,
                                      claims: lowering.level_placing_claims, most_kept: @kept_scene_bytes)
          split unless split.levels.empty?
        end

        # Reading by scene is judged by everything read so, code and pictures together, as bytes
        # above 1 MB: CodeKeptWhole where nothing can be, or where it does not help.
        private def refuse_reading_that_gains_nothing!(whole, split, lowering, art_bytes:, code_moved:)
          code = ->(bytes) { code_moved ? bytes : 0 }
          here = (split ? split.resident : whole).here
          least = code.(split ? split.least_bytes : whole.here) + art_bytes
          nothing_read = !split && !lowering.level_pictures?
          return unless nothing_read || code_kept_whole?(least: least, read_by_scene: code.(here) + art_bytes,
                                                         whole: code.(whole.here) + art_bytes + lowering.level_picture_bytes_saved)

          raise CodeKeptWhole
        end

        # Whether reading by scene would not help: with every scene's read the program is +least+
        # bytes, still past a small PC, or what stays when read so is no smaller than the +whole+.
        # A test of reading by scene in a game too small for it to help gives its own.
        private def code_kept_whole?(least:, read_by_scene:, whole:)
          least > @small_pc_bytes || read_by_scene >= whole
        end

        private def refuse_code_past_small_pc!(bytes, cache, settings)
          return unless settings.code == :whole_if_small

          raise CodeLevelsNeeded if bytes > @small_pc_bytes && cache.plan.scenes.size > 1
        end

        private def routines_of(whole, split)
          routines = DOS.game_routines(whole.labels, whole.here)
          split ? routines.map { |routine| split.moved(routine) } : routines
        end

        private def scenes_of(entries, cache)
          cache.plan.scenes.keys.select { |scene| entries.include?(Lowering.routine_label(scene)) }
        end

        private def extended_bytes(extended_art, code_bytes, art_bytes)
          return 0 unless extended_art

          extended_art.code_moved? ? code_bytes + art_bytes : art_bytes
        end

        # +art+ made a whole number of paragraphs with noughts.
        def self.in_paragraphs(art) = art.ljust((art.bytesize + 15) / 16 * 16, "\0")

        # The code above 1 MB is read from the file as it is, with no relocation done to it by
        # DOS, so a word naming a segment may be only in the part DOS loads.
        private def refuse_segment_words_past!(assembled, loaded_code)
          past = assembled.segment_words.select { |at| at + 2 > loaded_code }
          return if past.empty?

          raise "a word naming a segment is past the code DOS loads, at #{past.first}"
        end

        # Where the segments after the code are, in paragraphs, and how many bytes DOS loads.
        Layout = Data.define(:sounds_segment, :data_segment, :image_bytes)

        # The layout of what follows the code (which ends at +art_segment+, the next whole paragraph). The sound region is
        # always in the loaded image, after the art where the art is in the image and straight after the code where the art
        # is the file's tail (+art_in_file_tail+, DOSEXE's overlay, which DOS never loads). The numbers' segment follows
        # what is loaded, so it never lies over bytes the file does not hold.
        def self.layout_after_code(art_segment:, art_bytes:, sound_bytes:, art_in_file_tail:)
          art_loaded = art_in_file_tail ? 0 : art_bytes
          sounds_segment = art_segment + (art_loaded / 16)
          Layout.new(sounds_segment: sounds_segment, data_segment: sounds_segment + (sound_bytes / 16),
                     image_bytes: (art_segment * 16) + art_loaded + sound_bytes)
        end

        # A segment of 64K for the numbers and the stack, in memory the loader gives beyond the file.
        EXTRA_PARAGRAPHS = Console::DOSHardware::SEGMENT_SIZE / 16

        # THE PICTURE THE GAME DRAWS, in a segment of its own after that one: every pixel a pass draws goes
        # here, and the rows that changed are copied to the card as the retrace begins (Runtime, "THE
        # PICTURE"). A reader of the running program finds it this many paragraphs past the data segment.
        # It is a segment's worth, or for a screen of more pixels than that, as many as it has (Runtime::Rows).
        PICTURE_AFTER_DATA = EXTRA_PARAGRAPHS

        # A game with sprites, a camera or blocks has a second picture after the first: the one shown, the game's with
        # the sprites over it (Runtime::Sprites) as the view has it (Runtime::View). Where the picture the
        # player is shown is, in paragraphs past the data segment: the second where there is one (+second+),
        # the game's own where there is not.
        def self.picture_shown_after_data(screen, second:)
          PICTURE_AFTER_DATA + (second ? Runtime::Rows.picture_paragraphs(screen) : 0)
        end

        # The save memory of a game that saves is in a segment of its own after those
        # (Runtime::Saving).

        # The most art a 16-bit program can have: its pictures, tables, maps and music are one
        # segment, since a place in them is a word. A 32-bit program holds only its maps, their
        # records and its music to that much, which a word names there too, and keeps its pictures
        # and tables past it with places of 32 bits. One whose maps and music pass that much is
        # built again with the maps' cells among the tile pixels and the songs' notes after them
        # (Memory#far_art), which leaves the records and the tables of the songs. Asked by the
        # lowering as soon as the art is made, before any instruction names a place in it, since a
        # place past the segment's end fits no 16-bit offset, and again by the build once a 16-bit
        # program's art is rounded up to whole paragraphs.
        MOST_ART_BYTES = Console::DOSHardware::SEGMENT_SIZE
        ART_PAST_SEGMENT_PART = "pictures and tables past one segment of #{MOST_ART_BYTES / 1024}K".freeze
        NEAR_ART_PAST_SEGMENT_PART = "maps and music past one segment of #{MOST_ART_BYTES / 1024}K".freeze

        # A 16-bit program's art, +bytes+ of it.
        def self.refuse_too_much_art!(bytes)
          return if bytes <= MOST_ART_BYTES

          raise Lowering::NotMadeYet.new("This game's pictures and tables are #{bytes} bytes. A 16-bit DOS program keeps them " \
                                         "in one segment of #{MOST_ART_BYTES}. #{sixteen_bit_fix('which keeps them outside this limit')}",
                                         part: ART_PAST_SEGMENT_PART)
        end

        # What a 32-bit program's words reach, +bytes+ of it: its maps, their records and its music,
        # or, with the cells and notes kept past them (Memory#far_art), the records and tables
        # alone. An author reads this only of the second, since #build answers the first by keeping
        # the cells and notes past them.
        def self.refuse_too_much_near_art!(bytes)
          return if bytes <= MOST_ART_BYTES

          raise Lowering::ArtPastMemory.new("This game's sound effects, backgrounds and tables of songs are #{bytes} bytes. The DOS build " \
                                         "keeps them in one segment of #{MOST_ART_BYTES}. To fix this, use fewer or shorter sound " \
                                         "effects, or fewer backgrounds.", part: NEAR_ART_PAST_SEGMENT_PART)
        end

        # A 16-bit program's save memory, +bytes+ of it, is one segment, counted in words.
        def self.refuse_save_past_segment!(bytes)
          return if bytes < Console::DOSHardware::SEGMENT_SIZE

          raise Lowering::NotMadeYet.new("This game's save memory is #{bytes} bytes (#{bytes / 1024}K). A 16-bit DOS program keeps it " \
                                         "in one segment of #{Console::DOSHardware::SEGMENT_SIZE}. " \
                                         "#{sixteen_bit_fix('which keeps a save as long as the memory holds')}",
                                         part: "save memory past one segment of 64K")
        end

        # How a game that does not fit a 16-bit program is mended: the plain build is a 32-bit
        # program, +which+ says what that one gains.
        def self.sixteen_bit_fix(which)
          "To fix this, remove dos: sixteen_bit from variants: or from --variant, and the game builds " \
            "as a 32-bit program, #{which}."
        end

        private

        # What DOS leaves a program below the first megabyte is about 600K once DOS, the
        # drivers and the display's memory are taken out. A flat build holds its image, the 64K
        # of numbers and the pictures after it there; when they do not fit with the art, the
        # art goes above the first megabyte (Runtime::Flat), when they do not fit without the
        # art, the code goes above it too, and when what is left still does not fit the game is
        # refused in words.
        MOST_CONVENTIONAL_BYTES = 600 * 1024

        # The first 32K of a save is not counted, so a game whose save is 32K is held to the same
        # figure as before. A longer save is counted with the rest (+save_bytes+ is nil for a game
        # that saves nothing).
        def refuse_too_much_memory!(image_bytes, paragraphs_after_image,
                                    art_bytes:, save_bytes:, extended_art:)
          long_save = [save_bytes.to_i - SaveLayout::SIZE, 0].max
          total = image_bytes + (paragraphs_after_image * 16) + long_save
          return if total <= @conventional_bytes
          raise ExtendedMemoryNeeded, art_bytes unless extended_art
          raise CodeMoveNeeded unless extended_art.code_moved?

          refuse_too_long_save!(total + SaveLayout::SIZE, save_bytes) if long_save.positive?
          raise conventional_memory_error(
            "#{conventional_need_message(total)} " \
            "Its code and pictures are above 1 MB already. " \
            "Its pictures on the screen and its recordings must stay below. " \
            "To fix this, use fewer or shorter recordings."
          )
        end

        def conventional_need_message(total)
          "This game needs #{total / 1024}K of memory below the first megabyte, where " \
            "#{@conventional_bytes / 1024}K is free."
        end

        def conventional_memory_error(message)
          part = "a program of more than #{@conventional_bytes / 1024}K"
          Lowering::NotMadeYet.new(message, part: part)
        end

        def refuse_too_long_save!(total, save_bytes)
          raise conventional_memory_error(
            "#{conventional_need_message(total)} " \
            "The save memory is #{save_bytes / 1024}K of that. " \
            "To fix this, use fewer copies in `save_data`, or keep less in each record."
          )
        end

        # The pictures and tables of a flat build are kept above the first megabyte when they do not fit below it, up to the
        # most the BIOS can say a machine has there (Runtime::Flat::MOST_EXTENDED_BYTES).
        def refuse_too_much_extended_art!(bytes, code_moved:)
          return if bytes <= Runtime::Flat::MOST_EXTENDED_BYTES

          most = Runtime::Flat::MOST_EXTENDED_BYTES / (1024 * 1024)
          what = code_moved ? "code, pictures and tables" : "pictures and tables"
          megabytes = (bytes + 1024 * 1024 - 1) / (1024 * 1024)
          raise Lowering::ArtPastMemory.new(
            "This game's #{what} are #{megabytes} MB. " \
            "A DOS game can have #{most} MB of them. " \
            "To fix this, use fewer or smaller pictures and tables.",
            part: "#{what} of more than #{most} MB"
          )
        end

        def refuse_too_much_code!(bytes, screen)
          return if bytes <= MOST_CODE_BYTES

          raise Lowering::NotMadeYet.new("This game's code is #{bytes} bytes. A 16-bit DOS program keeps its code in one " \
                                         "segment of #{MOST_CODE_BYTES}. #{DOS.sixteen_bit_fix('which has no such limit')}",
                                         part: "code past one segment of #{MOST_CODE_BYTES / 1024}K")
        end
      end
    end
  end
end
