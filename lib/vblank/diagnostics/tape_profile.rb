# frozen_string_literal: true

module VBlank
  module Diagnostics
    # Where each frame went while a tape played, on the Game Boy Color, the Super Nintendo, the
    # Genesis and the PlayStation. Each console's profiler defines how one frame is played and measured
    # on its emulator (a meter: see .play); the tape, the frames, the readings and the report are the
    # same for all.
    #
    # `rom.profile` measures a game standing still, or holding the same buttons the whole time, and
    # adds every frame it measured into one report. The frame worth looking at is usually one a
    # player made slow: three enemies on screen, a chain of bombs going off. A tape (Playthroughs::Tape)
    # gets there by the same presses every time, and this plays it from power-on and reads every frame
    # asked for on its own: how many lines it had to spare, and which routines took its time.
    #
    # Which work held the picture. A frame is a picture shown. The game's pass ends; the runtime then
    # works out what the pass changed in the picture, waits for the blank, and copies it to the
    # console there, a blank at a time when it is more than one blank holds. Only then is the new
    # picture up. So a frame that shows no new picture lost it in one of two places, and the fix is
    # different for each:
    #
    #   :pass   the pass had not ended yet: the game's own work ran past the blank. Do less in a pass.
    #   :gap    the pass had ended a frame before, and the work after it was still going on: the gap
    #           between passes ran past the blank. Change less of the picture at once.
    #
    # Both come from two words the runtime keeps (Frame::PASSES, how many passes have ended, which
    # rises the moment a pass's own work is done, and Frame::SHOWN, the pass whose picture is up),
    # read at the end of every frame: a pass that had ended when a frame began and is still not
    # shown when it ends was held by its gap. That holds wherever the emulator's frame begins
    # against the blank.
    #
    # The emulator runs the processor a little ahead of the picture when nothing makes it wait, so a
    # frame that starts a long stretch of the game's own work can count some of the next frame's
    # time as well (it then counts more than a frame's worth of time), and the two words can
    # be read a little early. `rom.profile` adds frames up the same way, so the two agree.
    class TapeProfile
      # How many of a frame's routines a reading keeps, the game's and the runtime's each, where the
      # profile is not told (`rom.profile(tape:, frames:, routines:)`).
      ROUTINES_KEPT = 3

      # Frame::PASSES and Frame::SHOWN as every runtime starts them: no pass ended, none shown. A tape
      # is played from power-on, before the runtime has run an instruction to clear them, so what the
      # console's memory holds there is whatever it held at power-on (all ones on the Color), and the
      # first frame's count is taken from these instead.
      POWER_ON_WORDS = [0, 0].freeze

      # What a console's meter measured of one frame: the +lines_spare+ the game waited through, the
      # +awake_share+ of the frame's time it did not (0 to 1), and its busiest routines, the game's
      # and the runtime's (TimeByRoutine::Spent), by share of the frame's time.
      FrameCost = Data.define(:lines_spare, :awake_share, :game, :runtime)

      # One frame: its number, counted from 1 at power-on as a tape counts them; the +buttons+ the
      # tape held on it; the +lines_spare+ the game waited through and the +awake_share+ of the
      # frame it did not; how many passes of the game loop ended in it; +picture_held_by+, nil when
      # a new picture went up, else :pass, :gap or :setting_up (the game has not reached its loop
      # yet); and its routines by share of the frame's time, the game's and the runtime's
      # (TimeByRoutine::Spent).
      FrameReading = Data.define(:frame, :buttons, :lines_spare, :awake_share, :passes_ended, :picture_held_by,
                                 :game, :runtime) do
        def new_picture? = picture_held_by.nil?
        def to_h = super.merge(game: game.map(&:to_h), runtime: runtime.map(&:to_h))
      end

      # The +readings+ of the frames asked for, in order.
      Result = Data.define(:readings) do
        # The reading of frame +number+, or nil for a frame that was not measured.
        def frame(number) = readings.find { |reading| reading.frame == number }

        # The frames whose picture stood still.
        def held = readings.reject(&:new_picture?)

        # The frame the game was awake for the most of: the first of them, if several tie.
        def busiest = readings.max_by { |reading| [reading.awake_share, -reading.frame] }

        def to_h = { frames: readings.map(&:to_h) }
      end

      # The meter of a console whose emulator adds up time by address (Core#take_processor_time on
      # the Super Nintendo, the Genesis and the PlayStation), read as TimeByRoutine reads it.
      # +shown_at+ and +passes_at+ are where its runtime keeps Frame::SHOWN and Frame::PASSES in work
      # memory. A console whose core names its buttons or its memory otherwise gives its own in a subclass
      # (PS1Profiler::Meter).
      class ProcessorTimeMeter
        attr_reader :file_name

        # +routines+ is how many of a frame's routines a reading keeps, the game's and the runtime's each.
        def initialize(time:, file_name:, shown_at:, passes_at:, routines: ROUTINES_KEPT)
          @time = time
          @file_name = file_name
          @shown_at = shown_at
          @passes_at = passes_at
          @routines = routines
          @counting = false
        end

        # What the core counted since it was last asked, by address, as the profile names addresses. A console
        # whose core counts by another address than its routines have (DOS's linear one) turns them here.
        def processor_time(core) = core.take_processor_time

        # Two controllers, the console's own ports: nothing to plug in.
        def plug_in_controllers(_core) = nil

        def hold(core, buttons)
          first, second = IR::Buttons.by_controller(buttons)
          core.set_buttons(first)
          core.set_buttons(second, port: 1) unless second.empty?
        end

        # The passes ended, and the pass whose picture is up.
        def words(core) = [core.wram_read32(@passes_at), core.wram_read32(@shown_at)]

        # One frame played: what it cost when +measured+, else nil.
        def play_frame(core, measured:)
          unless measured
            core.run_frame
            return nil
          end
          core.take_processor_time unless @counting # the first ask starts the count
          @counting = true
          core.run_frame
          report = @time.report([processor_time(core)])
          FrameCost.new(lines_spare: report.fewest_lines_spare, awake_share: 1 - report.idle_share,
                        game: report.game.first(@routines), runtime: report.runtime.first(@routines))
        end
      end

      # Hold +buttons+ on +core+, one that takes each controller's buttons by its port, as the Super
      # Nintendo's and the Genesis's do. A player +console+ does not seat is refused, and a name
      # that is no player's button goes to the first controller, whose core refuses it.
      def self.hold_by_controller(core, buttons, console)
        IR::Buttons.refuse_players_past_controllers!(buttons, console)
        first, *others = IR::Buttons.by_controller(buttons, controllers: console.controllers)
        [first + (Array(buttons) - IR::Buttons::HELD_NAMES.keys), *others]
          .each_with_index { |held, port| core.set_buttons(held, port: port) }
      end

      # What `rom.profile(tape:, frames:)` does on a console whose +profiler+ answers run_tape: the
      # tape and the frames checked, played, and reported for a person or as JSON. +routines+ is how
      # many of a frame's routines each reading keeps, the game's and the runtime's each; nil for
      # ROUTINES_KEPT.
      def self.profile(rom, profiler, tape:, frames:, keys:, settle:, format:, out:, routines: nil)
        refuse_unplayable!(tape, frames, keys: keys, settle: settle)
        raise ArgumentError, "unknown profile format #{format.inspect} (use :human or :json)" unless %i[human json].include?(format)

        result = profiler.run_tape(rom, tape: tape, frames: frames, routines: routines_kept(routines))
        if format == :human
          BuildNotes.render(rom, out)
          render(result, out: out)
        else
          out.puts(JSON.generate(result.to_h.merge(BuildNotes.as_json(rom))))
        end
        result
      end

      # How many routines a reading keeps where the profile was told +routines+: that many, or
      # ROUTINES_KEPT where it was told none.
      def self.routines_kept(routines)
        return ROUTINES_KEPT if routines.nil?
        return routines if routines.is_a?(Integer) && routines.positive?

        raise ArgumentError, "routines: must be a whole number of routines to keep for each frame, 1 or more. " \
                             "It was #{routines.inspect}."
      end

      # A profile with no tape adds its frames into one report, which lists its routines itself.
      def self.refuse_routines_without_tape!(routines)
        return if routines.nil?

        raise ArgumentError, "routines: sets how many routines each frame of a tape keeps. This profile has no tape. " \
                             "To fix this, remove routines:, or give tape: and a range of frames."
      end

      # Which frames a range names is counted along a tape, so without one there is only how many to
      # measure.
      def self.refuse_frame_range_without_tape!(frames)
        return unless frames.is_a?(Range)

        raise ArgumentError, "This profile has no tape, so it cannot measure the frames #{frames}. To fix this, give a " \
                             "number of frames, such as 60. Only a profile with a tape can measure a range of frames."
      end

      # The frames a pass of the game loop ran over, counted from 1 at power-on as a tape counts
      # them, so a slow pass a profile names can be read frame by frame with a tape. +took+ is the
      # frames each measured pass took, by pass, in order, and +settled_on+ the frame the first of
      # them ended on (.wait_ended_on); each later pass ends its own frames after the last.
      def self.frames_of_pass(took, pass, settled_on)
        ended_on = settled_on + took.sum { |each, frames| each > took.keys.first && each <= pass ? frames : 0 }
        (ended_on - took.fetch(pass) + 1)..ended_on
      end

      # The frame pass +pass+ ENDED ON, as the frames a pass took are counted: where its wait ended.
      # A profile settles by counting passes ended (Frame::PASSES), and that count rises the moment
      # the pass's own work is done. The runtime then readies the pass's picture and waits for the
      # blank, and a pass whose work ends in the last few lines of a frame can run that past the
      # blank: its wait ends a frame after its count rose, and the frame between belongs to it.
      # Frame::SHOWN takes the pass's number in the blank its wait ends at, which an emulated frame
      # starts with, so the wait ended on the frame before the first one after which SHOWN reads
      # +pass+ or more.
      #
      # +shown+ is SHOWN as read after each frame from +first+ on; while it is short of +pass+, the
      # core plays on a frame at a time, the block reading SHOWN after each, as far as +most_frames+.
      # If SHOWN never gets there, the answer is the frame the count rose on, the one before +first+.
      def self.wait_ended_on(core, pass:, first:, shown:, most_frames:)
        until shown.any? { |each| each >= pass } || shown.size >= most_frames
          core.run_frame
          shown << yield
        end
        first - 1 + (shown.index { |each| each >= pass } || 0)
      end

      # Plays +tape+ on +rom+ from power-on and reads each of +frames+, a range counted from 1, with
      # the console's +meter+. A meter answers four things: +file_name+, what the cartridge is
      # written as for its emulator; plug_in_controllers(core), to plug in the console's adapter for
      # more controllers before the first frame, for a game that reads them; hold(core, buttons), to
      # put the buttons down for the next frame; words(core), the runtime's Frame::PASSES and
      # Frame::SHOWN as they stand; and play_frame(core, measured:), which plays one frame and answers
      # its FrameCost when it is measured, nil when not.
      def self.play(rom, tape:, frames:, meter:)
        held_on = buttons_by_frame(tape, frames.end)
        Emulator.with_cartridge(rom, file_name: meter.file_name) do |core|
          meter.plug_in_controllers(core)
          before = POWER_ON_WORDS
          readings = (1..frames.end).filter_map do |number|
            buttons = held_on[number - 1] || []
            meter.hold(core, buttons)
            cost = meter.play_frame(core, measured: number >= frames.begin)
            now = meter.words(core)
            reading = (read_frame(number, buttons, cost, before, now) if cost)
            before = now
            reading
          end
          Result.new(readings: readings)
        end
      end

      # What frame +number+ came to: +cost+ is what the meter measured in it, and +before+ and +now+
      # the passes ended and the pass shown at its start and at its end.
      def self.read_frame(number, buttons, cost, before, now)
        FrameReading.new(frame: number, buttons: buttons, lines_spare: cost.lines_spare, awake_share: cost.awake_share,
                         passes_ended: now.first - before.first, picture_held_by: picture_held_by(before, now),
                         game: cost.game, runtime: cost.runtime)
      end

      # nil when a new picture went up in the frame, or when the game has stopped and its last
      # picture is up (Frame::END_SHOWN, all ones); else which work held it (see the top).
      def self.picture_held_by(before, now)
        passes_before, shown_before = before
        shown = now.last
        return nil if shown != shown_before || shown == 0xFFFF_FFFF
        return :setting_up if passes_before.zero?

        passes_before > shown ? :gap : :pass
      end

      # A profile's line for its slowest pass: how many frames it took, which pass it was, and the
      # frames it ran over, to give a tape's profile as `frames:`.
      def self.slowest_pass_line(result)
        frames = result.slowest_pass_frames
        "The slowest pass took #{result.slowest_frames} frames: pass #{result.slowest_pass}, frames #{frames.begin} to " \
          "#{frames.end} from power-on."
      end

      # The buttons the tape holds on each frame up to +last+, from frame 1; past its end, none.
      def self.buttons_by_frame(tape, last)
        tape.presses_within(1..last).flat_map { |stretch| Array.new(stretch.frames.size, stretch.buttons) }
      end

      # The tape and the frames, checked before the console is switched on. +keys+ and +settle+ are
      # what else the profile was given: a tape gives the buttons and where to start.
      def self.refuse_unplayable!(tape, frames, keys:, settle:)
        unless tape.is_a?(Playthroughs::Tape)
          raise ArgumentError, "tape: must be a tape. To get one, take `played.tape` from a playthrough, or read a " \
                               "file with `VBlank::Playthroughs::Tape.read(path)`."
        end
        tape.refuse_seed_frame_by_frame!("a profile")
        if tape.in_passes
          raise ArgumentError, "This tape counts passes. A profile plays a tape a frame at a time. To fix this, give " \
                               "a tape of frames: `tape.in_frames_on(cartridge)`."
        end
        if tape.recorded_from_save? || tape.recorded_after_lead_in?
          raise ArgumentError, "This tape starts from #{tape.starts_from}. A profile plays a tape from power-on, so " \
                               "it would play another game. To fix this, record the tape from power-on."
        end
        unless frames.is_a?(Range) && frames.begin.is_a?(Integer) && frames.end.is_a?(Integer) &&
               frames.begin >= 1 && !frames.exclude_end? && frames.end >= frames.begin
          raise ArgumentError, "With a tape, frames: must be a range of frames counted from 1, such as 2070..2080. " \
                               "It was #{frames.inspect}."
        end
        unless Array(keys).empty?
          raise ArgumentError, "A profile with a tape takes its buttons from the tape. To fix this, remove keys:, " \
                               "or put the buttons on the tape."
        end
        return if settle.nil?

        raise ArgumentError, "A profile with a tape plays from power-on and measures the frames you name. To fix " \
                             "this, remove settle:, and name the frames with frames:."
      end

      # The frames a person typed (`--frames`, `FRAMES=`): a number of frames, "60", or a range of
      # a tape's frames, "590..610".
      def self.frames_from_text(text)
        case text.to_s
        when /\A\d+\z/ then Integer(text, 10)
        when /\A(\d+)\.\.(\d+)\z/ then Integer(::Regexp.last_match(1), 10)..Integer(::Regexp.last_match(2), 10)
        else
          raise ArgumentError, "#{text.inspect} is not a number of frames. Give a number, such as 60. With a tape, " \
                               "give a range of frames, such as 590..610."
        end
      end

      # A console whose profile plays a tape reaches a moment by the tape's presses, and cannot be
      # told a scene or a saved moment.
      def self.refuse_scene!(scene, from, console)
        return unless scene || from

        cannot = scene ? "It cannot measure one scene yet." : "It cannot start from a saved moment yet."
        raise ArgumentError, "A #{console} profile measures the game from power-on. #{cannot} To fix this, leave out " \
                             "#{scene ? '--scene' : '--from'}. To reach a moment, give a tape of presses (--tape) " \
                             "and the frames to read (--frames 300..310)."
      end

      # Only a console whose profile reads each frame by itself can play a tape.
      def self.refuse_tape!(tape, console)
        return if tape.nil?

        raise ArgumentError, "A #{console} profile cannot play a tape yet. A Game Boy Color, Super Nintendo, Genesis, " \
                             "PlayStation or DOS profile can. To fix this, remove tape:. To hold buttons, use keys:."
      end

      # The readings, for a person: a line for each frame, and under it its busiest routines.
      def self.render(result, out: $stdout)
        held = result.held
        first = result.readings.first.frame
        last = result.readings.last.frame
        busiest = result.busiest
        out.puts "Frames #{first} to #{last} of the tape: #{held.size} of #{result.readings.size} showed no new picture."
        out.puts "The busiest frame was #{busiest.frame}: the game was awake for #{percent(busiest.awake_share)} of it."
        result.readings.each { |reading| render_frame(reading, out) }
      end

      def self.percent(share) = format("%.1f%%", share * 100)

      def self.render_frame(reading, out)
        holding = reading.buttons.empty? ? "nothing held" : "holding #{reading.buttons.map(&:to_s).join(' + ').upcase}"
        out.puts "", "Frame #{reading.frame} (#{holding}): #{reading.lines_spare} lines to spare, awake " \
                     "#{percent(reading.awake_share)}. #{picture_words(reading)}"
        { "yours" => reading.game, "runtime" => reading.runtime }.each do |whose, spent|
          next if spent.empty?

          out.puts "  #{whose}: #{spent.map { |row| format('%.1f%% %s', row.share * 100, row.routine) }.join(', ')}"
        end
      end

      def self.picture_words(reading)
        case reading.picture_held_by
        when nil then "A new picture went up."
        when :pass then "The picture stood still: the pass was still running at the blank. Do less in one pass."
        when :gap then "The picture stood still: the pass had ended, but the work after it, putting its picture " \
                       "on the screen, ran past the blank. Change less of the picture at once."
        when :setting_up then "The game was still setting up, before its game loop."
        end
      end
    end
  end
end
