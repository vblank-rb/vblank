# frozen_string_literal: true

module VBlank
  module Diagnostics
    # Where a DOS program's frames went, measured by running it.
    #
    # A pass of the game loop is meant to fit in one frame. One that does not shows the same picture
    # twice and the game runs at half speed for that pass, with nothing on screen to show why. The
    # runtime counts the frames each pass took as its wait ends (Runtime::Frame::STEPS), so those numbers
    # are the ones the game really played at, and nothing is added to the program to get them.
    #
    # Which routines took the processor's time comes from the emulator (TimeByRoutine): ruby-dos-emulator's
    # patch to DOSBox adds up the cycles each instruction spent by the linear address it was at
    # (RubyDOSEmulator::Core#take_processor_time). DOS puts the program wherever it finds room, so the
    # profile turns each address into an offset in the code segment before it names the routine there
    # (+places.labels+). An address outside the program is DOS's or the BIOS's (a key's interrupt, the
    # disk, the video BIOS), and is all one line, DOS_AND_BIOS.
    #
    # ### The time is in DOSBox's cycles
    #
    # The time is in DOSBox's cycles, which is one for each instruction and more for a repeated string
    # instruction or a slow port, and the machine is given a fixed number of them each millisecond
    # (RubyDOSEmulator::Core::CYCLES), so the same program reads the same on every computer. The program
    # spins on the card's retrace bit while it waits for the next frame, so that wait is counted as the
    # instructions that spin: they are what WAITS names, and are the time the game had to spare.
    class DOSProfiler
      SETTLE = 20
      FRAMES = 60

      # A game that has not reached its passes by now has stopped trying to.
      MOST_FRAMES_TO_SETTLE = 3600

      # The labels of what runs while the game has nothing to do but wait for the screen.
      WAITS = /\Art_(sleep_until_retrace|sleep_and_mark_retrace|(mark_)?retrace_(ends|begins)|retrace_seen|stopped)\z/

      # The labels of the game's own code, which is all the build records of whose it is.
      GAME_LABELS = /\A(routine |main\b)/

      # What the time at an address outside the program is called.
      DOS_AND_BIOS = "DOS and the BIOS"

      # The program is written as GAME.EXE, a name DOS can use whatever the game is called.
      FILE_NAME = "GAME.EXE"

      # What a run came to: the +passes+ measured, the +frames+ they took, the frame rate that is, the
      # frames the slowest took, which pass of the game it was and which frames from power-on it ran
      # over (+slowest_pass_frames+, counted as a tape counts them), and how many passes took each number
      # of frames; TimeByRoutine::Report's five; and +measured_frames+, the frames the time was read
      # over, counted the same way.
      Result = Data.define(:passes, :frames, :fps, :slowest_frames, :slowest_pass, :slowest_pass_frames, :passes_by_frames,
                           :idle_share, :fewest_lines_spare, :fewest_lines_spare_unrounded, :game, :runtime,
                           :measured_frames) do
        def to_h = super.merge(game: game.map(&:to_h), runtime: runtime.map(&:to_h),
                               measured_frames: [measured_frames.begin, measured_frames.end],
                               slowest_pass_frames: [slowest_pass_frames.begin, slowest_pass_frames.end])
      end

      # +rom+ is a DOSEXE built with its record (DOS::Places). +keys+ are held from power-on, and
      # +settle+ passes run before the +frames+ passes measured.
      def self.run(rom, frames: FRAMES, settle: SETTLE, keys: [])
        IR::Buttons.refuse_unholdable_buttons!(keys, Console::DOS)
        built = rom.built or raise ArgumentError, "this program carries no record of its build to play it from"
        refuse_code_levels!(built)
        run = IR::Backends::DOS::HeadlessRun.new.hold(*keys).run(built.source_program, frames: settle + frames + 1)
        took = ((settle + 1)..(settle + frames)).to_h { |pass| [pass, run.frames_took(pass)] }
        Emulator.load_dos!
        result_of(took, timing_of(built), *time_of(rom, frames: frames, settle: settle, keys: keys))
      end

      # The frame rate the program is built for, and how many lines of the picture a frame has.
      Timing = Data.define(:fps, :lines_a_frame) do
        # One line of the picture, in DOSBox's cycles.
        def line_cycles = RubyDOSEmulator::Core::CYCLES * 1000 / fps / lines_a_frame
      end

      def self.timing_of(places)
        screen = IR::Backends::DOS::Screen.of(places.source_program)
        Timing.new(fps: screen.cycles_a_second.fdiv(screen.cycles_a_frame),
                   lines_a_frame: Console::DOSHardware::LINES_A_FRAME.fetch(screen.mode))
      end

      # The time of the +frames+ after +settle+ passes, which frames those were, and the frame the pass
      # that ended the settling ended on (TapeProfile.wait_ended_on).
      def self.time_of(rom, frames:, settle:, keys:)
        places = rom.built
        shown_at = places.runtime.fetch(IR::Backends::DOS::Runtime::Frame::SHOWN)
        Emulator.with_cartridge(rom, file_name: FILE_NAME) do |core|
          before_program = start_program(core, keys)
          read = ->(place) { DOSMemory.read32(core, place) }
          core.run_frame while core.frames < MOST_FRAMES_TO_SETTLE && read.call(places.waits_counted_at) <= settle
          # Frames are counted from the program's own first, as a tape counts them, so the frames the start-up took
          # before the program was let go are not among them.
          first = core.frames - before_program + 1
          core.take_processor_time # the first ask starts the count
          shown = []
          by_frame = Array.new(frames) do
            core.run_frame
            shown << read.call(shown_at)
            offsets_in_code(core, places, core.take_processor_time)
          end
          settled_on = TapeProfile.wait_ended_on(core, pass: settle + 1, first: first, shown: shown,
                                                       most_frames: MOST_FRAMES_TO_SETTLE) { read.call(shown_at) }
          [time_by_routine(places, timing_of(places)).report(by_frame), first..(first + frames - 1), settled_on]
        end
      end

      # +tape+ played on +rom+ from power-on, and each of +frames+ read by itself (TapeProfile).
      # +routines+ is how many of a frame's routines each reading keeps.
      def self.run_tape(rom, tape:, frames:, routines: TapeProfile::ROUTINES_KEPT)
        places = rom.built or raise ArgumentError, "this program carries no record of its build to play it from"
        refuse_code_levels!(places)
        Emulator.load_dos!
        meter = Meter.new(time: time_by_routine(places, timing_of(places)), file_name: FILE_NAME,
                          shown_at: places.runtime.fetch(IR::Backends::DOS::Runtime::Frame::SHOWN),
                          passes_at: places.waits_counted_at, routines: routines, places: places)
        TapeProfile.play(rom, tape: tape, frames: frames, meter: meter)
      end

      # A program that reads its code by scene runs one scene's routine and then another's at
      # one address, so the time counted at an address cannot be given to a routine.
      def self.refuse_code_levels!(places)
        return if places.code_levels.empty?

        raise ProfileError, "This game reads each scene's code from its file into the same memory, so a profile " \
                            "cannot tell one scene's routines from another's. To profile it, build one scene of it " \
                            "alone (`slices:`)."
      end

      # A tape's frames measured on the DOSBox core: the program is let go from its start before the first
      # frame, its numbers are read from its data segment, and the time is turned from linear addresses to
      # offsets in its code.
      class Meter < TapeProfile::ProcessorTimeMeter
        def initialize(places:, **options)
          super(**options)
          @places = places
        end

        # The program waits for its first frame at its start (DOSProfiler.start_program).
        def plug_in_controllers(core) = DOSProfiler.start_program(core, [])

        def hold(core, buttons)
          IR::Buttons.refuse_players_past_controllers!(buttons, Console::DOS)
          DOSProfiler.press(core, buttons)
        end

        def words(core) = [@passes_at, @shown_at].map { |place| DOSMemory.read32(core, place) }

        def processor_time(core) = DOSProfiler.offsets_in_code(core, @places, core.take_processor_time)
      end

      # The program is held at its start for a reader (Diagnostics::DOSMemory::START_GATE_AT): play until it
      # waits there, let it go, and put down the +keys+ it is played with. Gives how many frames the start-up took.
      def self.start_program(core, keys)
        core.run_frame until core.gate_closed? || core.frames > DOSProbe::GATE_FRAMES
        core.release_gate
        press(core, keys)
        core.frames
      end

      # Puts down the buttons +buttons+ (their names) as keys, and lets go of the others.
      def self.press(core, buttons) = core.press(buttons.filter_map { |button| DOSProbe::KEYS[button] })

      # +spent+ (linear address to cycles, as the core counts) by the offset in the program's
      # code segment, which is where DOSMemory.code_at says. A game whose code is above 1 MB
      # calls DOS from the copy DOS loaded, so an address in that low part is its offset there
      # too. Every address outside the code is DOS_AND_BIOS's.
      def self.offsets_in_code(core, places, spent)
        code_at = DOSMemory.code_at(core, places)
        loaded_at = DOSMemory.loaded_code_at(core, places)
        low_end = places.labels.fetch(IR::Backends::DOS::Runtime::Flat::LOW_END, 0)
        spent.each_with_object(Hash.new(0)) do |(address, cycles), by_offset|
          offset = address - code_at
          unless offset.between?(0, places.code - 1)
            offset = address - loaded_at
            offset = places.code unless offset.between?(0, low_end - 1)
          end
          by_offset[offset] += cycles
        end
      end

      def self.time_by_routine(places, screen)
        TimeByRoutine.new(code: places.labels.merge(DOS_AND_BIOS => places.code), waits: WAITS, line: screen.line_cycles,
                          game_labels: GAME_LABELS)
      end

      # What the frames each pass took (+took+, by pass) and the +time+ come to, over +measured_frames+;
      # +settled_on+ is the frame the first pass of +took+ ended on.
      def self.result_of(took, screen, time, measured_frames, settled_on)
        frames = took.values.sum
        counted, slowest_frames = took.max_by { |pass, count| [count, -pass] }
        # The runtime counts the wait before the game's first pass as a pass of its own.
        Result.new(passes: took.size, frames: frames, fps: screen.fps * took.size / frames,
                   slowest_frames: slowest_frames, slowest_pass: counted - 1,
                   slowest_pass_frames: TapeProfile.frames_of_pass(took, counted, settled_on),
                   passes_by_frames: took.values.tally.sort.to_h,
                   measured_frames: measured_frames, **time.to_h)
      end

      # The report, for a person.
      def self.render(result, out: $stdout)
        out.puts "DOS: #{result.passes} passes of the game loop in #{result.frames} frames " \
                 "(#{format('%.1f', result.fps)} a second), waiting #{format('%.1f%%', result.idle_share * 100)} of " \
                 "the time. The tightest frame had #{result.fewest_lines_spare} lines to spare."
        out.puts "The time was measured over frames #{result.measured_frames.begin} to #{result.measured_frames.end} " \
                 "from power-on."
        out.puts TapeProfile.slowest_pass_line(result) if result.slowest_frames > 1
        result.passes_by_frames.each do |frames, passes|
          out.puts format("  %4d of them took %d %s", passes, frames, frames == 1 ? "frame" : "frames")
        end
        TimeByRoutine.render(result, out: out)
      end
    end
  end
end
