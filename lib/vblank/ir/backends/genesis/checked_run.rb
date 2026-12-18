# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # A Genesis cartridge played in the emulator (HeadlessRun), and then the same buttons, pass
        # for pass, played on the interpreter — stopping at the first pass the two disagree on,
        # about any variable, any list or pool, or any pixel (CartridgeCheck says how).
        #
        # It takes the interpreter's calls, so a test written against Reference.new can be handed
        # one of these instead and play its game on a Genesis with nothing else changed. The
        # interpreter plays the program on the screen of the console it was built for, and the two
        # pictures are compared over the Genesis's, 320×224, each colour as the three bits of each
        # channel the console keeps (Console::Description#color_bits).
        class CheckedRun < HeadlessRun
          include CartridgeCheck
          include SharedPlaces::Compared

          private

          # The sound log and the chips themselves, past the moments: every entry of the log, and
          # the first time the game was found waiting with a chip's register holding something other
          # than what the interpreter's log says it must, as far as the entries the cartridge had
          # logged then (ChipWrites.after). The log agreeing is not enough: a write dropped on the
          # way or sent to the wrong register would leave the log right and the sound wrong.
          def further_difference(program, before)
            difference = self.class.sounds_difference(@interpreter_sounds, audio_played)
            difference ||= chip_difference
            difference ||= wake_moments_difference
            difference || (self.class.save_difference(before, @save) if SaveLayout.named_by?(program))
          end

          # The recording sounding, as the cartridge's moments keep it.
          def sounding_levels(run) = run.active_samples

          # Each entry the interpreter's wakes made, held to the wake it came from
          # (RunComparison#wake_moments_difference), with the cartridge's clock put on the
          # interpreter's by the blank its wakes' clock started at (SoundClock#counted_arrivals).
          #
          # Every wake the interpreter played is held to the order the cartridge's routines were
          # reached in (WakeOrder), whether it made an entry or not: entered by the first tick of
          # the line interrupt or the blank after its moment, or, where that one left it to the
          # wait, by the wait. Every entry of it is made before it returns, between its arrival and
          # the arrival at its return, and none before its moment. The interpreter's wake number is
          # the cartridge's n-th arrival at the wake.
          def wake_moments_difference
            clock = sound_clock
            blanks = clock&.blank_cycles
            return if blanks.nil? || blanks.size < 2 || @interpreter_frame.nil?

            # The console's clock and the interpreter's are the same count, so the blank the wakes'
            # clock started at is the interpreter's blank 1 and nothing is fitted.
            on_axis = ->(cycles) { @interpreter_frame + cycles - blanks.first }
            order = WakeOrder.new(clock.counted_arrivals, frame: @interpreter_frame, cycles_a_line: Console::GENESIS.cycles_a_line)
            numbers = @interpreter_timed_sounds.select(&:wake).to_h { |timed| [timed.moment, timed.wake.number] }
            ran_to = on_axis.(blanks.last) - @interpreter_frame
            # Every wake the interpreter played, with an entry in the log or none: a wake that
            # logged nothing is still entered and returned, in its place.
            timeline = @interpreter_timeline
            moments = (1..timeline.wakes_before(ran_to)).to_h do |number|
              [number, order.on_console_clock(timeline.timer_wake(number), interpreter_frame: @interpreter_frame)]
            end
            out_of_order = order.wake_order_difference(moments) || order.key_write_difference(clock.sound_writes) ||
                           z80_order_difference(on_console_start: blanks.first, timeline: timeline)
            return out_of_order if out_of_order

            made = sound_entries_made.map do |entry, cycles|
              RunComparison::MadeEntry.new(entry: entry, moment: [on_axis.(cycles), 0].max)
            end
            latest = lambda do |moment|
              ends = numbers[moment] && order.wake_end_cycle(numbers[moment])
              ends ? on_axis.(ends) - moment : 0
            end
            self.class.wake_moments_difference(@interpreter_timed_sounds, made, latest: latest, ran_to: ran_to)
          end

          # Where the Z80 entered each wake of a game built with the Z80 clock driver, held to the
          # interpreter's moments and to the overflows the emulator logged
          # (Z80WakeOrder). +on_console_start+ is the console's clock at the interpreter's blank 1,
          # which puts the interpreter's moments on the console's clock. The last overflow may be
          # one whose wake the run ended before, so it is left out.
          def z80_order_difference(on_console_start:, timeline:)
            log = z80_log or return
            kept = log.overflows.size - 1
            return if kept < 1

            moments = (1..kept).map { |number| on_console_start + timeline.timer_wake(number) - @interpreter_frame }
            Z80WakeOrder.new(moments: moments, overflows: log.overflows.first(kept), arrivals: log.arrivals, blanks: [],
                             records_missed: log.records_missed, entered_early_by: Runtime::ClockDriver::CHIP_SAMPLE_CYCLES,
                             late_by_up_to: Runtime::ClockDriver::LATE_BY_UP_TO).difference
          end

          def chip_difference
            voicing = rom.built.sound_voicing
            # Only as far as the interpreter's log goes: past it, nothing held the cartridge's
            # entries.
            logged_entries = audio_as_logged.take(@interpreter_sounds.size + wake_entries_dropped)
            stop = ChipWrites.misnamed_stop(logged_entries, voicing)
            return "entry #{stop + 1} of the sound log: the cartridge stopped #{logged_entries[stop][1].inspect}, not the tune playing" if stop

            chip_reads.each_with_index do |(logged, (psg, fm)), i|
              wrong = ChipWrites.after(logged_entries.take(logged), voicing).filter_map do |(chip, register), value|
                got = chip == :psg ? psg.fetch(register) : fm.getbyte(register)
                format("%<chip>s register $%<register>02X holds $%<got>02X, the log says $%<value>02X", chip: chip, register: register, got: got, value: value) if got != value
              end
              return "the wait at the end of pass #{i + 1}: the sound chips: #{wrong.join(', ')}" unless wrong.empty?
            end
            nil
          end
        end
      end
    end
  end
end
