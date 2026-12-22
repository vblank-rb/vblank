# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # A Game Boy Color cartridge played in the emulator (HeadlessRun), and then the same buttons,
        # pass for pass, played on the interpreter — stopping at the first pass the two disagree on,
        # about any variable, any list or pool, any pixel, or how far the sound log has grown — and
        # at the end, about every entry of the sound log (GBC::SoundLog reads the cartridge's) and the
        # save memory. Every checked run makes the same comparison and says it in the same words
        # (RunComparison).
        #
        # It takes the interpreter's calls, so a test written against Reference.new can be handed one
        # of these instead and play its game on a Game Boy Color with nothing else changed:
        #
        #   run = VBlank::IR::Backends::GBC::CheckedRun.new
        #   run.input_each_frame { |frame| frame < 30 ? [:right] : [] }.run(game.program, frames: 60)
        #   run[:x]
        #
        # The interpreter plays the program on the screen of the console it was built for. A program
        # built for the Advance plays on the Advance's larger screen there, so the two pictures are
        # compared over the Color's screen, the top-left 160×144 of it: what is past that the
        # cartridge cannot show. (Whether a test of a program built for the Advance is played here at
        # all is VBlank::Testing's decision.)
        class CheckedRun < HeadlessRun
          include CartridgeCheck

          # The lines before the blank in which the runtime holds a wake for the blank's copies, as
          # the runtime is written: read once, where this file loads. A test that builds a cartridge
          # holding for longer than that shows the check refuses it.
          LINES_HELD_BEFORE_BLANK = Runtime::DriverTimer::LINES_HELD_BEFORE_BLANK

          private

          # A log that grew differently says which entry it first differs at, read to the end.
          def moments_difference(interpreted)
            difference = super
            return difference unless difference&.include?("sound log")

            [difference, self.class.sounds_difference(@interpreter_sounds, whole_audio)].compact.join(", and ")
          end

          def further_difference(program, before)
            difference = self.class.sounds_difference(@interpreter_sounds, audio_played)
            difference ||= wake_moments_difference
            difference || (self.class.save_difference(before, @save) if SaveLayout.named_by?(program))
          end

          # Each entry the interpreter's wakes made, held to the moment its wake has
          # (RunComparison#wake_moments_difference), with the cartridge's clock put on the
          # interpreter's by its vertical blanks: the n-th blank's interrupt is the interpreter's
          # blank n, so the clock's cycles are the dots of the screen's clock the blanks' spacing
          # says they are.
          #
          # On the timer a wake is held to the interrupts the timer raised, in the order the
          # runtime's routines were reached (TimerWakeOrder, #timer_wakes_difference), and no
          # number of dots of lateness is allowed anywhere.
          #
          # On the blank clock a wake's entries are held to the order the cartridge's routines were
          # reached in (BlankWakeOrder): the wake is entered before any code of the game's pass has
          # run since its blank, or the wait's copies are made first, and every entry of it comes
          # before the code after its return is reached. An entry of a call the game made where it
          # asks (`this_frame: true`, or a recording's play or stop) is held to the call's routine.
          def wake_moments_difference
            blanks = blank_cycles
            return if blanks.size < 2 || @interpreter_frame.nil?
            return timer_wakes_difference(blanks) unless @blank_clock

            # The interpreter plays a program built for no console as the Advance, so its clock's
            # frame is not always the Color's (CartridgeCheck#play_on_interpreter), and a moment is
            # told in frames: the cartridge's blanks are one frame apart.
            frames = ->(cycles) { frames_at(cycles, blanks) }
            made = sound_entries_made.map do |entry, cycles|
              # The setting up before the first blank is the interpreter's moment 0: it keeps no
              # time of its own there.
              RunComparison::MadeEntry.new(entry: entry, moment: [frames.(cycles), 0].max * @interpreter_frame)
            end
            order = BlankWakeOrder.new(sound_arrivals)
            out_of_order = order.wake_order_difference || order.entries_outside_wakes_difference
            return out_of_order if out_of_order

            calls = call_routine_bounds(order, blanks)
            latest = ->(moment) { calls.fetch(moment) { latest_in_blank_wake(moment, order, blanks) } }
            ran_to = (frames.(blanks.last) - 1) * @interpreter_frame
            self.class.wake_moments_difference(@interpreter_timed_sounds, made,
                                               latest: latest, ran_to: ran_to)
          end

          # How long after +moment+, the blank wake of one blank, its entries may come: until the
          # code after the wake's return is reached, or the run's end where it stopped inside the
          # wake. A wake nothing was entered for allows none.
          def latest_in_blank_wake(moment, order, blanks)
            frame = moment / @interpreter_frame
            wake = frame.denominator == 1 ? order.wakes[frame - 1] : nil
            return 0 unless wake

            (frames_at(order.wake_end_cycle(wake), blanks) * @interpreter_frame) - moment
          end

          # What each call the game made where it asks is held to, by its moment: the code that
          # follows its routine (BlankWakeOrder#call_limits).
          def call_routine_bounds(order, blanks)
            frames = ->(cycles) { frames_at(cycles, blanks) * @interpreter_frame }
            order.call_limits.to_h { |from, limit| [frames.(from), frames.(limit) - frames.(from)] }
          end

          # A timer wake is held to the interrupts the timer raised and the order the runtime's
          # routines were reached in (TimerWakeOrder), and each entry it makes to the wake it was
          # made inside, with no allowance in dots anywhere. Each interpreter wake is put on the
          # cartridge's clock by its blanks, as for a blank wake.
          def timer_wakes_difference(blanks)
            timeline = @interpreter_timeline or return nil
            spacing = blank_spacing
            first_blank = steady_first_blank(blanks, spacing)
            # A wake the interpreter's run did not reach has no log to be held to.
            ran_to = [frames_at(blanks.last, blanks) - 1, frames_through_last_pass].min * @interpreter_frame
            cycles = interpreter_wake_moments(timeline, ran_to).map do |moment|
              first_blank + ((Rational(moment, @interpreter_frame) - 1) * spacing)
            end
            order = TimerWakeOrder.new(sound_arrivals, sound_raises, line_cycles: spacing / Console::GBCHardware::LINES,
                                                                      lines_held_before_blank: LINES_HELD_BEFORE_BLANK,
                                                                      frame_start: first_blank,
                                                                      by_raises: !sound_timer_has_recording?,
                                                                      records_missed: sound_records_missed)
            order.difference(cycles) || wake_entries_difference(order, cycles.size)
          end

          # How many of the processor's cycles a frame of the screen is: the cartridge runs the
          # Color at double speed (Runtime::Boot), so twice the screen's dots a frame (Pan Docs,
          # "CGB Registers", KEY1; "Timer and Divider Registers" for the timer's counts in the same
          # cycles). It is the screen's own length and not the mean of the blanks' arrivals: a
          # blank's interrupt is taken a little late wherever interrupts were held off, and the
          # first and last of a long run are not late alike, so their mean put the interpreter's
          # wakes a few cycles more apart than the timer's, a drift that grows with the run.
          def blank_spacing = Rational(2 * Console.described(:gbc).cycles_a_frame)

          # The clock of the first blank on the screen's rhythm: the earliest blank taken, as
          # +spacing+ lays the blanks out, is the one least late.
          def steady_first_blank(blanks, spacing)
            blanks.each_with_index.map { |cycle, at| cycle - (at * spacing) }.min
          end

          # The moment of each wake the interpreter ran before +ran_to+, in order. A game that
          # changes its sound driver's clock has them recorded as they ran
          # (Reference#sound_wake_moments), the frame pace's and the timer's by turns; any other
          # timer's follow from its numbers.
          def interpreter_wake_moments(timeline, ran_to)
            return @interpreter_wake_moments.take_while { |moment| moment < ran_to } if timeline.switching?

            (1..timeline.wakes_before(ran_to)).map { |number| timeline.timer_wake(number) }
          end

          # The first wake that made other entries than the interpreter's wake of its number, in
          # the same order: every entry made inside a wake, between its play and the code after it.
          # A recording coming round is left out: the recording's own interrupt makes it, wherever
          # it falls (inside a wake, nested), and the order of the whole log holds it.
          def wake_entries_difference(order, count)
            made = sound_entries_made
            (1..[count, order.wakes_played].min).each do |number|
              span = order.play_span(number)
              from = sound_arrivals.fetch(span.begin).cycle
              to = span.end < sound_arrivals.size ? sound_arrivals.fetch(span.end).cycle : Float::INFINITY
              logged = made.select { |_entry, cycle| cycle >= from && cycle < to }.map(&:first).reject { |entry| entry.first == :sample }
              want = @interpreter_timed_sounds.select { |timed| timed.wake&.counted? && timed.wake.number == number }.map(&:entry).reject { |entry| entry.first == :sample }
              next if want == logged

              return "wake #{number} of the interpreter logged #{want.inspect}, and the cartridge's wake #{number} logged #{logged.inspect}"
            end
            nil
          end

          # A moment of the cartridge's clock, in the processor's cycles, in frames of the
          # interpreter's clock: the first blank is frame 1 and the blanks are one frame apart.
          def frames_at(cycles, blanks)
            1 + Rational(cycles - blanks.first, blanks.last - blanks.first) * (blanks.size - 1)
          end

          # On the blank clock, each `this_frame: true` call and each play or stop of a recording is
          # played by the interpreter where the cartridge made it (Reference#move_sound_calls,
          # #move_recording_calls): a pass that spans several blanks calls
          # after some of them, and the blanks' wakes before it do not hear the song or effect.
          def play_on_interpreter(program, frames, width, height, save)
            blanks = blank_cycles
            timeline = IR::SoundTimeline.of(program)
            @blank_clock = blank_clock = blanks.size >= 2 && !timeline.timer? && !timeline.switching?
            @call_stamp_difference = nil
            # A driver stamps its calls' lines, on the blank as on a timer; with no driver a call is
            # played where the cartridge reached it.
            @sound_call_frames = if blank_clock && !timeline.driver_on_blank? then sound_calls_made.map { |cycles| frames_at(cycles, blanks) }
                                 else stamped_call_moments(blanks)
                                 end
            @recording_call_frames = (recordings_called.map { |cycles| frames_at(cycles, blanks) } if blank_clock)
            super
          end

          # A call stamped on a line the console's clock does not bear out is reported ahead of what
          # follows from it, since the interpreter is played to the stamp.
          def late_moments_difference = @call_stamp_difference || super

          # The moment each call a timer game stamped was made at, in the order made and in the
          # interpreter's frames: the start of the line stamped. Nil for one made before the first
          # blank, which the interpreter makes at the blank that starts its pass. A stamp on a line
          # the screen was not on as it was read is kept to fail the run with.
          def stamped_call_moments(blanks)
            return [] if blanks.size < 2

            sound_calls_stamped.map.with_index(1) do |stamp, number|
              next nil if stamp.read_at < blanks.first

              line = (stamp.frame * Console::GBCHardware::LINES) + stamp.line
              check_call_line(line, stamp, number, blanks)
              call_moment(Rational(line, Console::GBCHardware::LINES))
            end
          end

          def call_moment(frames) = frames

          # The stamp is held to the one line the processor read (SoundLog::CallStamp#line_read).
          # The console's clock only says which frame that was: a blank's interrupt can be taken
          # late, so a line worked out from the blanks can be out by part of a line, and never by
          # half a frame.
          def check_call_line(line, stamp, number, blanks)
            lines = Console::GBCHardware::LINES
            near = line_at(stamp.read_at, blanks)
            read = near + ((stamp.line_read - near + (lines / 2)) % lines) - (lines / 2)
            return if line == read

            @call_stamp_difference ||= "request #{number} made this frame was stamped as made on line #{line} of the screen's " \
                                       "clock, which was on line #{read} as it was read"
          end

          # The screen line at +cycle+, counted from the line the first frame's blank started. A
          # blank's interrupt is taken no sooner than its dispatch after its line starts, so that
          # much comes off the clock of the earliest one.
          def line_at(cycle, blanks)
            spacing = blank_spacing
            line_cycles = spacing / Console::GBCHardware::LINES
            start = steady_first_blank(blanks, spacing) - Console::GBCHardware::INTERRUPT_DISPATCH_CYCLES
            Console::GBCHardware::LINES + ((cycle - start) / line_cycles).floor
          end

          # The same clock on both sides, started at the same moment (#clock_at): the Color's chip,
          # which keeps no date, whichever console the program was built for.
          def prepare_interpreter(interpreter)
            interpreter.move_sound_calls(@sound_call_frames)
            interpreter.move_recording_calls(@recording_call_frames) if @recording_call_frames
            interpreter.clock_at(@clock_started, set: @clock_set, keeps_date: false) if @clock_started
            interpreter.frames_setting_up(dark_frames_counted)
          end

          def sounding_levels(run) = run.active_samples.dup
          def motor_of(run) = run.motor_on?
        end
      end
    end
  end
end
