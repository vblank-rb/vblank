# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # A DOS program played in the emulator (HeadlessRun), and then the same buttons, pass for
        # pass, played on the interpreter — stopping at the first pass the two disagree on, about
        # any variable, any list or pool, or any pixel (CartridgeCheck says how).
        class CheckedRun < HeadlessRun
          include CartridgeCheck

          # Besides a pool walk's own, what a light's steps work with: the program does not work
          # out the rows of a light that is off or has not changed (Lowering::Light).
          def self.uncompared_variables(program)
            program.walk.each_with_object(super) do |node, names|
              names.merge(IR::LightScenes.scratch_vars(node)) if node.kind == :shade_outside
            end
          end

          private

          # The sound log, and then the AdLib itself. A game that plays logs of AdLib writes is held
          # to those logs (ChipLogs) and plays no beep or song of notes, since the two would share
          # the card's registers. Otherwise: the log must be the interpreter's, and the writes the
          # card was given must be what each entry of it means (ChipWrites.difference), so a write
          # that never arrived, or arrived at the wrong register, shows up in the chip and not only
          # in the log.
          def further_difference(program, _before)
            return unless sound?

            logs = program.walk.select { |node| node.kind == :sample && node.chip_log }.to_h { |node| [node.name, node.chip_log] }
            unless logs.empty?
              return self.class.sounds_difference(@interpreter_sounds, audio_played) || ChipLogs.difference(audio_as_logged, opl_writes, logs: logs, voicing: Lowering::Sound.voicing_for(program),
                                                                                                              frames_a_second: Screen.of(program).cycles_a_second.fdiv(Screen.of(program).cycles_a_frame))
            end

            self.class.sounds_difference(@interpreter_sounds, audio_played) || wake_moments_difference(program) ||
              ChipWrites.difference(audio_as_logged, opl_writes, frames_played: @frames_recorded, voicing: Lowering::Sound.voicing_for(program))
          end

          # Each wake of the interpreter's timer held to the machine's own clock (WakeMoments),
          # whether it
          # logged an entry or not: entered by the first interrupt raised at or after its moment,
          # before the
          # next one; every entry the interpreter's wake made made while the program's wake of that
          # number runs;
          # and every voice started or let go by a write made inside a wake or a song started where
          # the game
          # asked. The wakes asked of the program are those before the last retrace it saw, less one
          # frame, and
          # before where the interpreter's run ends.
          def wake_moments_difference(program)
            clock = sound_clock or return nil
            lines_a_frame = Screen.of(program).cycles_a_frame / Console::DOSHardware::DOTS_A_LINE
            moments = WakeMoments.new(clock.arrivals, clock.raises, lines_a_frame: lines_a_frame,
                                       frame_cycles: frame_cycles_of(program), counter: counter_of(program))
            return nil unless moments.started? && @interpreter_timeline

            wakes = wakes_asked(moments)
            moments.timing_difference(wakes) || wake_entries_difference(moments, wakes.keys) ||
              wake_key_writes_difference(program, moments, clock, wakes.keys) || moments.key_write_difference(clock.opl_writes)
          end

          # How many of the machine's cycles a frame is, from the card's own timing: the card's
          # retraces are steady
          # on a PC, and the wake of a frame is placed in it by the frame's length, not by the next
          # retrace.
          def frame_cycles_of(program)
            screen = Screen.of(program)
            Rational(screen.cycles_a_frame * RubyDOSEmulator::Core::CYCLES_A_SECOND, screen.cycles_a_second)
          end

          # The timer chip's counter as the program sets it: the machine's cycles in a count, and
          # how many counts
          # the whole count the chip is set to (Runtime.timer_count) is off a frame's eighth by, a
          # frame over.
          def counter_of(program)
            screen = Screen.of(program)
            exact = Console::DOSHardware::PIT_CLOCK * Rational(screen.cycles_a_frame, screen.cycles_a_second * Runtime::TICKS_A_FRAME)
            WakeMoments::Counter.new(cycles: Rational(RubyDOSEmulator::Core::CYCLES_A_SECOND, Console::DOSHardware::PIT_CLOCK),
                                     rounding: (exact - exact.round).abs * Runtime::TICKS_A_FRAME,
                                     ticks_a_frame: Runtime::TICKS_A_FRAME,
                                     unit_cycles: clock_unit_cycles(program))
          end

          # How many cycles one unit of the program's wake clock is
          # (Runtime::Music::Timer#frame_units a frame).
          def clock_unit_cycles(program)
            timer = Lowering::Sound.driver_timer(program) or return 0
            Rational(frame_cycles_of(program), timer.frame_units)
          end

          # Each wake of the interpreter's timer the program had time to play, as its WakeAt by its
          # number from 1.
          def wakes_asked(moments)
            ran_to = [moments.last_frame - 1, frames_through_last_pass].min * @interpreter_frame
            (1..@interpreter_timeline.wakes_through(ran_to)).to_h { |number| [number, wake_at(@interpreter_timeline.timer_wake(number))] }
          end

          # Where +moment+ of the interpreter falls: the frame it is in and how far into it.
          def wake_at(moment)
            frames = Rational(moment, @interpreter_frame)
            WakeMoments::WakeAt.new(frame: frames.floor, into: frames - frames.floor)
          end

          # The first wake whose entries the interpreter logged and the program's wake of the same
          # number did not
          # log, in the same order, no more and no fewer: a wake that logs an entry of its own that
          # the
          # interpreter's wake of its number did not is a sound played in the wrong wake, however
          # alike the whole
          # log is.
          def wake_entries_difference(moments, numbers)
            made = in_interpreter_words(audio_as_logged)
            if moments.entry_count < made.size
              raise CannotAnswer, "the program logged #{made.size} entries and the emulator saw #{moments.entry_count} reach the sound log"
            end

            numbers.each do |number|
              want = @interpreter_timed_sounds.select { |timed| timed.wake&.timer? && timed.wake.number == number }.map(&:entry)
              logged = moments.entry_ordinals(number).filter_map { |ordinal| made[ordinal] }
              next if want == logged

              return "wake #{number} of the interpreter logged #{want.inspect}, and the program's wake #{number} logged #{logged.inspect}"
            end
            nil
          end

          # The voices a wake's entries start and let go, started and let go by writes to the chip
          # made inside that
          # wake and not later (WakeMoments#key_entry_difference).
          def wake_key_writes_difference(program, moments, clock, numbers)
            meant = ChipWrites.each_entry_in_context(audio_as_logged, Lowering::Sound.voicing_for(program)).to_a
            by_wake = numbers.to_h do |number|
              [number, moments.entry_ordinals(number).filter_map { |ordinal| meant[ordinal] }.flat_map { |_, writes| writes }]
            end
            moments.key_entry_difference(by_wake, clock.opl_writes)
          end

          # The same clock on both sides, started at the same moment (#clock_at). A run told no time
          # leaves the interpreter at the moment a PC's clock starts at then
          # (IR::Clock::UNTOLD_START). The frames setting up took are told too
          # (CartridgeCheck#prepare_interpreter).
          def prepare_interpreter(interpreter)
            super
            interpreter.clock_at(clock_given, set: clock_given_set?) if @clock_started
          end
        end
      end
    end
  end
end
