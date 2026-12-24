# frozen_string_literal: true

module VBlank
  module Diagnostics
    # Where a Sega Genesis cartridge's frames went, measured by running it.
    #
    # A pass of the game loop is meant to fit in one frame. One that does not shows the same
    # picture twice and the game runs at half speed for that pass, with nothing on screen to show
    # why. The runtime counts the frames each pass took as its wait ends, so those numbers are the
    # ones the game really played at, and nothing is added to the cartridge to get them.
    #
    # Which routines took the time comes from the emulator (TimeByRoutine): Genesis Plus GX adds up
    # the cycles each instruction took. A Genesis build keeps no record of what each routine is to
    # the author, so the game's routines are named by the label before them too.
    class GenesisProfiler
      SETTLE = 20
      FRAMES = 60

      # The console draws this many frames a second.
      FRAME_RATE = 59.9

      # The emulator's cycles in one line of the picture.
      LINE_CYCLES = 3420

      # A game that has not reached its passes by now has stopped trying to.
      MOST_FRAMES_TO_SETTLE = 3600

      # The labels of what runs while the game has nothing to do but wait for the screen.
      WAITS = /\Art_(sleep_until_vblank|stopped)/

      # The labels of the game's own code, which is all the build records of whose it is.
      GAME_LABELS = /\A(routine |main\b)/

      # What a run came to: the +passes+ measured, the +frames+ they took, the frame rate that is,
      # the frames the slowest took, which pass of the game it was and which frames from power-on it
      # ran over (+slowest_pass_frames+, counted as a tape counts them, so a tape reads them one by
      # one), and how many passes took each number of frames; TimeByRoutine::Report's five; and
      # +measured_frames+, the frames the time was read over, counted the same way; and
      # +video_tiles+, how many tiles the build put in video memory
      # (IR::Backends::Genesis::VideoTiles), nil for a game that draws from none.
      Result = Data.define(:passes, :frames, :fps, :slowest_frames, :slowest_pass, :slowest_pass_frames, :passes_by_frames,
                           :idle_share, :fewest_lines_spare, :fewest_lines_spare_unrounded, :game, :runtime,
                           :measured_frames, :video_tiles) do
        def to_h = super.merge(game: game.map(&:to_h), runtime: runtime.map(&:to_h),
                               measured_frames: [measured_frames.begin, measured_frames.end],
                               slowest_pass_frames: [slowest_pass_frames.begin, slowest_pass_frames.end],
                               video_tiles: video_tiles&.to_h)
      end

      FILE_NAME = "game.md"

      # +rom+ is a GenesisROM built with its record (Genesis::Places). +keys+ are held from power-on,
      # and +settle+ passes run before the +frames+ passes measured.
      def self.run(rom, frames: FRAMES, settle: SETTLE, keys: [])
        IR::Buttons.refuse_unholdable_buttons!(keys, Console::GENESIS)
        built = rom.built or raise ArgumentError, "this cartridge carries no record of its build to play it from"
        run = IR::Backends::Genesis::HeadlessRun.new.hold(*keys).run(built.source_program, frames: settle + frames + 1)
        took = ((settle + 1)..(settle + frames)).to_h { |pass| [pass, run.frames_took(pass)] }
        Emulator.load_genesis!
        result_of(took, *time_of(rom, frames: frames, settle: settle, keys: keys), built.video_tiles)
      end

      # +tape+ played on +rom+ from power-on, and each of +frames+ read by itself (TapeProfile).
      # +routines+ is how many of a frame's routines each reading keeps.
      def self.run_tape(rom, tape:, frames:, routines: TapeProfile::ROUTINES_KEPT)
        places = rom.built or raise ArgumentError, "this cartridge carries no record of its build to play it from"
        Emulator.load_genesis!
        frame = IR::Backends::Genesis::Runtime::Frame
        meter = Meter.new(time: time_by_routine(places), file_name: FILE_NAME,
                          shown_at: places.runtime.fetch(frame::SHOWN), passes_at: places.waits_counted_at,
                          routines: routines, team_player: frame.reads_team_player?(places.source_program),
                          six_buttons: frame.reads_six_buttons?(places.source_program))
        TapeProfile.play(rom, tape: tape, frames: frames, meter: meter)
      end

      # A tape's frames on the Genesis's core: a game for more than two is played with a Team Player in,
      # as it is played, and each player's buttons go to that player's plug.
      class Meter < TapeProfile::ProcessorTimeMeter
        def initialize(team_player: false, six_buttons: false, **options)
          super(**options)
          @team_player = team_player
          @six_buttons = six_buttons
        end

        def plug_in_controllers(core)
          core.plug_in_team_player(six_buttons: @six_buttons) if @team_player
        end

        def hold(core, buttons)
          IR::Buttons.refuse_players_past_controllers!(buttons, Console::GENESIS)
          pad = IR::Backends::Genesis::HeadlessRun::PAD_BUTTONS
          IR::Buttons.by_controller(buttons, controllers: Console::GENESIS.controllers)
                     .each_with_index { |held, port| core.set_buttons(held & pad, port: port) }
        end
      end

      # The time of the +frames+ after +settle+ passes, which frames those were, and the frame the
      # pass that ended the settling ended on (TapeProfile.wait_ended_on).
      def self.time_of(rom, frames:, settle:, keys:)
        places = rom.built
        shown_at = places.runtime.fetch(IR::Backends::Genesis::Runtime::Frame::SHOWN)
        Emulator.with_cartridge(rom, file_name: FILE_NAME) do |core|
          # A game for more than two is measured with a Team Player in, as it is played.
          frame = IR::Backends::Genesis::Runtime::Frame
          core.plug_in_team_player(six_buttons: frame.reads_six_buttons?(places.source_program)) if frame.reads_team_player?(places.source_program)
          TapeProfile.hold_by_controller(core, keys, Console::GENESIS)
          core.run_frame while core.frames < MOST_FRAMES_TO_SETTLE && core.wram_read32(places.waits_counted_at) <= settle
          first = core.frames + 1
          core.take_processor_time # the first ask starts the count
          shown = []
          by_frame = Array.new(frames) do
            core.run_frame
            shown << core.wram_read32(shown_at)
            core.take_processor_time
          end
          settled_on = TapeProfile.wait_ended_on(core, pass: settle + 1, first: first, shown: shown,
                                                       most_frames: MOST_FRAMES_TO_SETTLE) { core.wram_read32(shown_at) }
          [time_by_routine(places).report(by_frame), first..(first + frames - 1), settled_on]
        end
      end

      def self.time_by_routine(places)
        TimeByRoutine.new(code: places.code, waits: WAITS, line: LINE_CYCLES, game_labels: GAME_LABELS,
                          probes: IR::Backends::Genesis::SoundClock::PROBE_LABELS)
      end

      # What the frames each pass took (+took+, by pass) and the +time+ come to, over +measured_frames+;
      # +settled_on+ is the frame the first pass of +took+ ended on.
      def self.result_of(took, time, measured_frames, settled_on, video_tiles)
        frames = took.values.sum
        counted, slowest_frames = took.max_by { |pass, count| [count, -pass] }
        # The runtime counts the wait before the game's first pass as a pass of its own.
        Result.new(passes: took.size, frames: frames, fps: FRAME_RATE * took.size / frames,
                   slowest_frames: slowest_frames, slowest_pass: counted - 1,
                   slowest_pass_frames: TapeProfile.frames_of_pass(took, counted, settled_on),
                   passes_by_frames: took.values.tally.sort.to_h,
                   measured_frames: measured_frames, video_tiles: video_tiles, **time.to_h)
      end

      # How many tiles the build put in video memory, a line for the game and one for each scene
      # that brings tiles of its own in.
      def self.render_video_tiles(tiles, out:)
        return unless tiles

        out.puts "Video memory holds #{tiles.every_screen} of #{tiles.room} tiles for the pictures every scene shows."
        tiles.by_scene.each do |scene, count|
          out.puts format("  %4d of them with the scene :%s", count, scene)
        end
      end

      # The report, for a person.
      def self.render(result, out: $stdout)
        out.puts "Genesis: #{result.passes} passes of the game loop in #{result.frames} frames " \
                 "(#{format('%.1f', result.fps)} a second), waiting #{format('%.1f%%', result.idle_share * 100)} of " \
                 "the time. The tightest frame had #{result.fewest_lines_spare} lines to spare."
        out.puts "The time was measured over frames #{result.measured_frames.begin} to #{result.measured_frames.end} " \
                 "from power-on. A tape's frames are counted the same way: `rom.profile(tape:, frames:)` reads each one."
        out.puts TapeProfile.slowest_pass_line(result) if result.slowest_frames > 1
        result.passes_by_frames.each do |frames, passes|
          out.puts format("  %4d of them took %d %s", passes, frames, frames == 1 ? "frame" : "frames")
        end
        render_video_tiles(result.video_tiles, out: out)
        TimeByRoutine.render(result, out: out)
      end
    end
  end
end
