# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # Where each wake of an Advance program's sound driver was entered and where its writes to
        # the sound chip were made, held to the console's own clock (SoundClock): the interrupts
        # the hardware raised and the places the processor reached, never what the program says
        # the time is.
        #
        # A wake of the interpreter is at a moment counted from the start of pass 0, and the frame
        # the driver's clock starts in is the interpreter's frame 1. So a moment is laid on the
        # console's clock from the vertical blank that frame began at: the blank whose interrupt
        # the program reached its :clock_started place in.
        #
        # ### The first opportunity
        #
        # A wake is served by the first interrupt of the driver's clock raised at or after its
        # moment, and is entered before the clock's part of the interrupt routine (:looks to
        # :looks_end) that answers it has finished. The routine reads the interrupts pending as
        # its part begins, so an interrupt raised while another wake plays is answered by the next
        # part, and the wake is entered in that one.
        #
        # - A timer counts in whole steps (DriverTimer::CYCLES_A_COUNT cycles), on the console's
        #   own prescaler, which the program that starts the timer cannot see. The emulator starts
        #   a timer's counting from the prescaler's last step before it was enabled, not from the
        #   moment it was enabled (mGBA, src/gba/timer.c, GBATimerWriteTMCNT_HI: the timer's last
        #   event is the current time with the prescaler's low bits cleared). So the first
        #   overflow comes at the start rounded down to a step, plus the counts: the recording
        #   has every raise on that grid (test_advance_raises.rb), and the write that enabled
        #   the timer (SoundClock watches it) says where the start fell in its step, the phase.
        #   Every overflow after the first keeps that phase. The raise as the program counted on
        #   it is the raise and that phase later, less how far past a line's start the timer was
        #   started (the program counts its counts from the start of a line, the blank's line for
        #   the first). That is held to the wake's moment: at or after it, and less than the
        #   step after it that the program rounds up by. A wake is entered no earlier than its
        #   moment less the phase. A cartridge one step or two steps early is refused in the tests. GBATEK's
        #   timer section ("GBA Timers") gives the prescaler's divisors and nothing of where it
        #   starts or whether enabling a timer restarts it, so mGBA is the only source here.
        # - The line match raises its interrupt as the first line that starts at or after the
        #   moment does. Where none is raised for that line, the routine must be in its clock's
        #   part already, which asks again once it has set the match for the next wake.
        # - A blank that finds the next wake's frame over asks the timer's part to look
        #   (DriverTimer's LOOK, marked :asks) and the wake is entered in that part. That is the
        #   runtime's own rule for a wake whose interrupt was held off, and it restarts the timer,
        #   so the interrupt that was to come for it never does.
        # - A wake whose moment is a vertical blank itself is entered in the dispatch that answers
        #   that blank, which can be before the timer overflows within its step. The driver does
        #   its sound work from the blank then, so a note the wake starts is in the slice that
        #   blank mixes, as MusicPlayer2000 does its work from the blank (pokeemerald,
        #   src/m4a.c, m4aSoundMain). Only that dispatch, and only that wake.
        # - On a blank clock (DriverBlankClock) every wake's moment is a blank and the blank's own
        #   interrupt plays it, so a wake is entered after that blank is raised and before the
        #   interrupt routine that answered it leaves. The blanks are found by number, as below.
        class WakeMoments
          # Each voice's control register, whose value nought is silence.
          CONTROL_REGISTERS = { 1 => Console::Hardware::REG_SOUND1CNT_H, 2 => Console::Hardware::REG_SOUND2CNT_L,
                                4 => Console::Hardware::REG_SOUND4CNT_L }.freeze

          Wake = Data.define(:number, :moment)

          # The kinds of the game's own sounds in the sound log.
          OWN_SOUND_KINDS = %i[beep noise wave stop_wave].freeze

          # The registers those sounds write: the voices they take, without the speakers'.
          OWN_SOUND_REGISTERS = SoundRegisters::ADDRESSES.except(:square1_sweep, :square1_control, :square1_trigger,
                                                                 :sound_power, :speakers).values.freeze

          # One write of one of the game's own sounds, and the frame it was made in.
          OwnWrite = Data.define(:frame, :address, :value) do
            # The voice of the chip the register belongs to.
            def voice
              case address
              when Console::Hardware::REG_SOUND2CNT_L, Console::Hardware::REG_SOUND2CNT_H then :square
              when Console::Hardware::REG_SOUND4CNT_L, Console::Hardware::REG_SOUND4CNT_H then :noise
              else :wave
              end
            end
          end

          # One call of the routine that strikes the held sounds.
          OwnStrike = Data.define(:writes, :span, :blank_cycle, :in_interrupt, :by_waiting_handler)

          # +clock+ is a SoundClock, +timeline+ the interpreter's IR::SoundTimeline, +timed_audio+
          # the interpreter's timed sounds (Reference#timed_audio) and +console+ the console's
          # Console::Description.
          def initialize(clock, timeline, timed_audio, console)
            @clock = clock
            @timeline = timeline
            @timed_audio = timed_audio
            @console = console
            @arrivals = clock.arrivals
            @frame = console.cycles_a_frame
            @line = console.cycles_a_line
            @on_blank = clock.clock_raise_kind == :vblank
            @step = clock.clock_raise_kind == :vcount ? @line : DriverTimer::CYCLES_A_COUNT
            @raises = clock.raises.select { |raised| raised.kind == clock.clock_raise_kind }
            @enables = @on_blank ? [] : clock.writes.select { |write| write.address == timer_control_address && write.value.anybits?(DriverTimer::ENABLED) }
            @nought = nought_clock
          end

          # Whether the program's clock started in the run at all.
          def started? = !@nought.nil?

          # A sentence about the first wake entered where the console's clock says it should not
          # be, or nil.
          def timing_difference
            entered = arrivals_of(:wake)
            settled_wakes.each do |wake|
              entry = entered[wake.number - 1]
              difference = wake_difference(wake, entry)
              return difference if difference
            end
            return "more wakes were entered (#{entered.size}) than the interpreter has by the end of the run (#{due_wakes.size})" if entered.size > due_wakes.size

            stray_raise_difference || answered_difference
          end

          # A sentence about the first write that started a voice outside every wake and every sound
          # played where the game reached it, or about the first wake whose voices were started in a
          # number other than the interpreter's, or nil.
          #
          # A tune that stops writes a silence to each voice it held, which the interpreter logs as
          # the stop alone. In the wake that stops it, one such write a voice is left out of the
          # count (#silences_left_out).
          def voice_write_difference
            spans = spans_of(:wake, :wake_returns) + spans_of(:here, :here_returns) + spans_of(:own_sounds, :own_sounds_returns)
            started = @clock.writes.select { |write| started_voice(write) }
            stray = started.find { |write| spans.none? { |span| span.cover?(write.cycle) } }
            return "a voice was started at #{where(stray.cycle)} (clock #{stray.cycle}), outside every wake and every sound played where the game reached it" if stray

            wake_spans = spans_of(:wake, :wake_returns)
            settled_wakes.each do |wake|
              span = wake_spans[wake.number - 1] or next
              meant = voices_meant(wake.number)
              inside = started.select { |write| span.cover?(write.cycle) }
              got = inside.map { |write| voice_of(write) }.tally
              silences_left_out(wake.number, inside).each { |voice| got[voice] == 1 ? got.delete(voice) : got[voice] -= 1 }
              next if meant == got

              return "#{name_of(wake)} meant voices started #{meant.sort.to_h}, and the writes to the sound chip inside the wake started #{got.sort.to_h}"
            end
            nil
          end

          # A sentence about the game's own sounds where the cartridge did not write what the
          # interpreter heard, or nil.
          #
          # On each voice the sounds of one frame are written at one moment, so only the last of
          # them can be heard, and that is the one compared: every register write of the last
          # sound each voice was asked in a frame, against the last the cartridge wrote there.
          #
          # Each is struck inside the interrupt of the blank that starts its frame, after any wake
          # that falls before that blank and ahead of any on it or after, whose notes come over
          # it. The one write outside it is a waiting handler's, made at its call: the game's code
          # calls it while it runs the handlers that wait, and in no interrupt. Each call writes
          # its sound once, and every one of them counts (#waiting_count_difference).
          def own_sound_difference
            strikes = own_strikes
            meant = seen_through(last_on_each_voice(own_sounds_meant))
            made = seen_through(last_on_each_voice(strikes.map(&:writes)))
            if meant != made
              at = (0...[meant.size, made.size].max).find { |index| meant[index] != made[index] }
              return "the game's own sound, write #{at + 1}: the interpreter has #{name_write(meant[at])}, " \
                     "and the cartridge #{name_write(made[at])}"
            end

            outside_difference(strikes.reject { |strike| strike.in_interrupt || strike.by_waiting_handler }) ||
              waiting_count_difference(strikes) ||
              order_difference(strikes.select(&:in_interrupt))
          end

          private def outside_difference(outside)
            late = outside.find { |strike| !seen_through(strike.writes).empty? }
            return unless late

            "the game's own sound #{name_write(late.writes.first)} was struck outside a blank's interrupt and outside the call that asked for it"
          end

          # A sentence about the first frame and voice where a waiting handler's writes are not one
          # for each sound the interpreter heard there, or nil. A blank's strike writes one sound a
          # voice, the last of its pass, and stands for one or more of those heard beside the
          # handler's. With no such strike, the handler's writes are all of them.
          private def waiting_count_difference(strikes)
            called, struck = strikes.partition(&:by_waiting_handler)
            heard = sounds_by_frame_and_voice(own_sounds_meant)
            at_blank = sounds_by_frame_and_voice(struck.map(&:writes))
            sounds_by_frame_and_voice(called.map(&:writes)).each do |(frame, voice), count|
              all = heard.fetch([frame, voice], 0)
              next if frame > last_answered_frame || (at_blank.key?([frame, voice]) ? count < all : count == all)

              return "the #{voice} voice in frame #{frame}: a waiting handler wrote #{count} sounds, and the interpreter heard #{all} there"
            end
            nil
          end

          # How many of +sounds+, each the writes of one sound, wrote each frame and voice.
          private def sounds_by_frame_and_voice(sounds)
            sounds.flat_map { |writes| writes.map { |write| [write.frame, write.voice] }.uniq }.tally
          end

          private def order_difference(strikes)
            entered = arrivals_of(:wake)
            strikes.each do |strike|
              next if strike.writes.empty?

              blank = @timeline.blank(strike.writes.first.frame)
              entered.each_with_index do |entry, index|
                before = entry.cycle < strike.span.end
                next if before == (@timeline.timer_wake(index + 1) < blank)
                next if before && raised_within_a_count?(entry, index, strike)

                return "the game's own sound #{name_write(strike.writes.first)} was struck " \
                       "#{before ? "after" : "before"} wake #{index + 1}, which falls " \
                       "#{before ? "on that blank or after it" : "before that blank"}"
              end
            end
            nil
          end

          # Whether the wake +index+ entered at +entry+, ahead of the blank of +strike+, is one a
          # timer raised early: up to one count, 1,024 cycles, before the moment asked for, by
          # mGBA's rule for the prescaler, which GBATEK does not settle. A blank clock has no
          # timer, so it has no such wake.
          private def raised_within_a_count?(entry, index, strike)
            return false if @on_blank || entry.cycle >= strike.blank_cycle

            clock_of(index + 1) - entry.cycle <= DriverTimer::CYCLES_A_COUNT
          end

          # The writes of the last sound each voice got in each frame, from +sounds+, each the
          # writes of one sound, in the order made.
          private def last_on_each_voice(sounds)
            last = {}
            sounds.each do |writes|
              writes.group_by { |write| [write.frame, write.voice] }.each { |key, of_voice| last[key] = of_voice }
            end
            last.sort_by { |(frame, voice), _| [frame, voice] }.flat_map(&:last)
          end

          private def name_write(write)
            return "none" unless write

            "#{format('%#06x', write.value)} to #{format('%#010x', write.address)} at the blank starting frame #{write.frame}"
          end

          # The writes of the frames whose blank the run saw answered, on both sides alike.
          private def seen_through(writes) = writes.select { |write| write.frame <= last_answered_frame }

          # The last frame whose blank's interrupt routine was entered and left before the run
          # ended, or nought.
          private def last_answered_frame
            @last_answered_frame ||= begin
              blanks = @clock.raises.select { |raised| raised.kind == :vblank }.map(&:cycle)
              entered = arrivals_of(:enters).map(&:cycle)
              answered = blanks.rindex do |raised|
                first = entered.bsearch { |cycle| cycle >= raised }
                first && arrivals_of(:leaves).any? { |left| left.cycle >= first }
              end
              answered ? answered - blanks.index(@nought) + 1 : 0
            end
          end

          # What each of the interpreter's own sounds writes, frame 1 being the one the driver's
          # clock starts in.
          private def own_sounds_meant
            @timed_audio.select { |timed| timed.wake.nil? && OWN_SOUND_KINDS.include?(timed.entry.first) }.map do |timed|
              frame = (timed.moment / @frame).to_i
              SoundRegisters.at_addresses(chip_writes(*timed.entry)).filter_map do |address, value|
                OwnWrite.new(frame, address, value) if OWN_SOUND_REGISTERS.include?(address)
              end
            end
          end

          private def chip_writes(kind, sound = nil)
            case kind
            when :beep then GameBoySound.beep_writes(**sound.to_h)
            when :noise then GameBoySound.noise_hit_writes(**sound)
            when :wave
              GameBoySound.wave_start_writes(VBlank::Audio::Sound.wavetable(sound[:shape]),
                                             frequency: sound[:frequency], volume: sound[:volume])
            when :stop_wave then GameBoySound.wave_stop
            end
          end

          # Each call of the routine that strikes the held sounds: what it wrote, the frame
          # numbered by the blank raised before it, and whether it was in that blank's interrupt.
          private def own_strikes
            blanks = @clock.raises.select { |raised| raised.kind == :vblank }.map(&:cycle)
            nought = blanks.index(@nought)
            struck = spans_of(:own_sounds, :own_sounds_returns)
            of_calls = spans_of(:own_sound_now, :own_sound_now_returns).filter_map do |call|
              struck.find { |span| call.cover?(span.begin) }
            end
            struck.map do |span|
              blank = blanks.rindex { |raised| raised <= span.begin }
              writes = @clock.writes.filter_map do |write|
                next unless span.cover?(write.cycle) && OWN_SOUND_REGISTERS.include?(write.address)

                OwnWrite.new(blank - nought + 1, write.address, write.value)
              end
              OwnStrike.new(writes, span, blanks[blank], in_interrupt_of?(blanks[blank], span), by_waiting_handler?(span, of_calls))
            end
          end

          # Whether +span+ is a waiting handler's write: the first made in one of its calls
          # (+of_calls+, one a call), while the game ran the handlers that wait and in no interrupt,
          # so a handler that interrupted the game's work is not one.
          private def by_waiting_handler?(span, of_calls)
            return false unless of_calls.include?(span)

            reached = ->(kind) { arrivals_of(kind).count { |arrival| arrival.cycle <= span.begin } }
            # A run of the handlers may still be under way where the recording ends.
            reached.call(:waiting_handlers) > reached.call(:waiting_handlers_returns) && reached.call(:enters) == reached.call(:leaves)
          end

          # Whether +span+ lies in the interrupt routine that answered the interrupt raised at
          # +raised+: the one already running then, which serves what has come meanwhile before it
          # leaves, or the first entered after.
          private def in_interrupt_of?(raised, span)
            entered = @arrivals.reverse_each.find { |arrival| arrival.kind == :enters && arrival.cycle <= span.begin } or return false
            return false if left_between?(entered.cycle, span.end)

            after = arrivals_of(:enters).count { |arrival| arrival.cycle >= raised && arrival.cycle <= span.begin }
            after == 1 || (after.zero? && !left_between?(raised, span.begin))
          end

          private def left_between?(from, to) = arrivals_of(:leaves).any? { |arrival| arrival.cycle >= from && arrival.cycle <= to }

          # A sentence about the first interrupt of the driver's clock that the processor left
          # unanswered until the clock raised its next, though no routine was running to hold it
          # off, or nil. The processor takes an interrupt as soon as the one it is in has returned
          # (GBATEK, "GBA Interrupt Control"), so each raise is followed by the routine's entry
          # before the clock's next raise unless the routine was already running when it was
          # raised.
          private def answered_difference
            @raises.each_cons(2) do |raised, following|
              next if raised.cycle < @nought || following.cycle > horizon
              next if routine_running_at?(raised.cycle)
              next if @arrivals.any? { |arrival| arrival.kind == :enters && arrival.cycle >= raised.cycle && arrival.cycle < following.cycle }

              return "the interrupt raised at #{where(raised.cycle)} (clock #{raised.cycle}) was not answered before the next of the clock's, raised at clock #{following.cycle}, though no interrupt routine was running"
            end
            nil
          end

          private

          def arrivals_of(kind) = @arrivals.select { |arrival| arrival.kind == kind }

          def spans_of(from, to)
            arrivals_of(from).filter_map do |start|
              finish = @arrivals.find { |arrival| arrival.kind == to && arrival.cycle >= start.cycle }
              start.cycle..finish.cycle if finish
            end
          end

          # The clock of the blank the driver's clock was started in: the blank raised before the
          # interrupt routine that reached the place it started at was entered.
          def nought_clock
            started = arrivals_of(:clock_started).first or return nil
            entered = arrivals_of(:enters).reverse_each.find { |arrival| arrival.cycle <= started.cycle } or return nil
            blank = @clock.raises.reverse_each.find { |raised| raised.kind == :vblank && raised.cycle <= entered.cycle } or return nil
            blank.cycle
          end

          # Where the interpreter's wake +number+ falls on the console's clock.
          def clock_of(number)
            return @nought + @timeline.timer_wake(number) - @timeline.blank(1) unless @on_blank

            blank_raised_for(Wake.new(number, nil))&.cycle
          end

          # The last moment the program is known to have run to: the last place the processor was
          # seen to reach. A run ends wherever the frames end, which can be inside a wake, so a
          # wake entered then counts; one left unentered by a run that went on past its moment
          # does not (the tests hold both).
          def horizon = @arrivals.map(&:cycle).max || 0

          # Every wake of the interpreter whose moment the run reached.
          def due_wakes
            @due_wakes ||= (1..).lazy.map { |number| Wake.new(number, clock_of(number)) }.take_while { |wake| wake.moment && wake.moment <= horizon }.to_a
          end

          # The wakes whose interrupt had come by the end of the run, so the program had its answer
          # to give.
          def settled_wakes
            return due_wakes.select { |wake| blank_dispatch(wake.moment) } if @on_blank

            due_wakes.select { |wake| wake.moment + @step <= horizon }
          end

          # Where in the run +clock+ is, the way the interpreter and the display count it: the
          # frame (the driver's clock starts in frame 1) and the line.
          def where(clock)
            frames, into = (clock - @nought).divmod(@frame)
            "frame #{frames + 1}, line #{(160 + (into / @line).floor) % 228}"
          end

          def name_of(wake) = "wake #{wake.number} (moment at #{where(wake.moment)})"

          def wake_difference(wake, entry)
            return blank_wake_difference(wake, entry) if @on_blank

            span = deadline_span(wake, entry)
            return span if span.is_a?(String)
            return nil if span.nil? && entry.nil?

            name = name_of(wake)
            return "#{name} was not entered, though its interrupt was answered by clock #{span.end}" unless entry
            return "#{name} was entered at #{where(entry.cycle)} (clock #{entry.cycle}), before its moment" if entry.cycle < wake.moment - phase_at(entry.cycle)
            return "#{name} was entered at #{where(entry.cycle)} (clock #{entry.cycle}), before its interrupt was raised at clock #{span.begin}" if span && entry.cycle < span.begin && !asked_in_part?(entry) && !entered_on_its_blank?(wake, entry)
            return nil if span.nil? || entry.cycle <= span.end

            "#{name} was entered at #{where(entry.cycle)} (clock #{entry.cycle}), after the part of the interrupt routine that answered its interrupt finished at clock #{span.end}"
          end

          def blank_wake_difference(wake, entry)
            dispatch = blank_dispatch(wake.moment) or return nil
            return "#{name_of(wake)} was not entered in the interrupt that answered its blank" unless entry
            return nil if dispatch.cover?(entry.cycle)

            "#{name_of(wake)} was entered at #{where(entry.cycle)} (clock #{entry.cycle}), outside the interrupt that answered its blank (clocks #{dispatch.begin} to #{dispatch.end})"
          end

          # From the blank raised at +blank+ to where the interrupt routine that answered it left,
          # or nil where the run ended before. That routine is the one that reached the blank's
          # part (:blank_answered) after the raise, and it can have been entered before the raise:
          # a routine entered for another interrupt reads the blank's flag when it gets there
          # (GBATEK, "GBA Interrupt Control": the flags wait in IF for whoever reads them). Where
          # the next blank is raised first, no routine answered this one, and no cycle is in it.
          def blank_dispatch(blank)
            answered = arrivals_of(:blank_answered).find { |arrival| arrival.cycle >= blank } or return nil
            following = @clock.raises.find { |raised| raised.kind == :vblank && raised.cycle > blank }
            return blank...blank if following && following.cycle <= answered.cycle

            left = arrivals_of(:leaves).find { |arrival| arrival.cycle >= answered.cycle } or return nil
            blank..left.cycle
          end

          # The clock's span in which the wake has to be entered: from the interrupt that serves
          # it to where the part of the routine that answers it finishes. A sentence where no
          # interrupt was raised for it, and nil where the run ended before one was answered.
          def deadline_span(wake, entry)
            if @clock.clock_raise_kind == :vcount
              line_start = @nought + (((wake.moment - @nought) / @line).ceil * @line)
              raised = @raises.find { |candidate| candidate.cycle == line_start }
              return span_answered(raised.cycle) if raised

              return span_from(line_start) if in_clock_part?(line_start)
              return span_answered(line_start) if held_off_by_another_handler_at?(line_start)

              "#{name_of(wake)}: the line match raised no interrupt at the first line that starts at or after it (clock #{line_start}), and the routine was not in its clock's part to ask again"
            else
              timer_span(wake, entry)
            end
          end

          # The timer clock's way to a wake: its own interrupt, raised within a step of the
          # moment, and a blank that finds the wake's frame over and asks the routine to look.
          # Whichever comes first has the wake entered, so the wake is held to the earlier end.
          def timer_span(wake, entry)
            candidates = []
            raised = @raises.find { |candidate| counted_on(candidate) >= wake.moment }
            candidates << span_answered(raised.cycle) if raised && counted_on(raised) < latest_raise(wake)
            asked = blank_asking_for(wake, entry)
            candidates << span_from(asked.cycle) if asked
            return nil if candidates.empty? && entry && entry.cycle >= wake.moment && asked_in_part?(entry)
            return "#{name_of(wake)}: the timer raised no interrupt within a count (#{@step} cycles) of its moment, and no blank asked the routine to look" if candidates.empty?

            spans = candidates.compact
            spans.empty? ? nil : spans.map(&:begin).min..spans.map(&:end).min
          end

          # Whether the routine had asked itself to look in the part of it that entered +entry+: a
          # wake that is due once another has played (its overflow shared that one's interrupt) is
          # played by that part's loop and not by an interrupt of its own, and the timer is
          # started again after, so none is raised for it.
          def asked_in_part?(entry)
            began = @arrivals.reverse_each.find { |arrival| arrival.kind == :enters && arrival.cycle < entry.cycle }
            began && arrivals_of(:asks).any? { |asked| asked.cycle > began.cycle && asked.cycle < entry.cycle }
          end

          # Whether +wake+'s moment is a blank and +entry+ is in the dispatch that answered that
          # blank: the first one entered once it was raised, not yet left.
          def entered_on_its_blank?(wake, entry)
            blank = blank_raised_for(wake) or return false
            answered = arrivals_of(:enters).find { |arrival| arrival.cycle >= blank.cycle } or return false

            answered.cycle < entry.cycle && @arrivals.none? { |arrival| arrival.kind == :leaves && arrival.cycle > answered.cycle && arrival.cycle < entry.cycle }
          end

          # The raise of the blank +wake+'s moment is, or nil for a wake off the blanks. It is found
          # by number, counting the blanks recorded from the one the driver's clock started in: the
          # emulator's frames can run a few cycles long, more with each one, where the console's
          # are fixed (GBATEK, "LCD Dimensions and Timings"), so its clock does not say which.
          def blank_raised_for(wake)
            frame = @timeline.timer_wake(wake.number) / @console.cycles_a_frame
            return unless frame.denominator == 1

            blanks = @clock.raises.select { |raised| raised.kind == :vblank }
            nought = blanks.index { |raised| raised.cycle == @nought } or return nil
            blanks[nought + frame.to_i - 1]
          end

          # The first place a blank asked the routine to look after the wake's moment, the blank
          # being one raised after that moment too (a blank asks only about a wake whose frame is
          # over).
          def blank_asking_for(wake, entry)
            arrivals_of(:asks).find do |asked|
              asked.cycle > wake.moment && (entry.nil? || asked.cycle <= entry.cycle) &&
                @clock.raises.reverse_each.find { |raised| raised.kind == :vblank && raised.cycle <= asked.cycle }&.cycle.to_i > wake.moment
            end
          end

          # The clock a timer's interrupt is raised before for +wake+: a step past the moment (the
          # step the program rounds its counts up by).
          def latest_raise(wake) = wake.moment + @step

          # The raise as the program counted on it: later by how far into its step the timer was
          # started, since the console starts the count from the step before, and earlier by how
          # far past the start of a line the program started it, since it counted from there.
          def counted_on(raised) = raised.cycle + phase_at(raised.cycle) - past_line_start_at(raised.cycle)

          def past_line_start_at(clock)
            enabled = @enables.reverse_each.find { |write| write.cycle <= clock } or return 0
            (enabled.cycle - @nought) % @line
          end

          # How far into a step the last write that enabled the timer fell, at or before +clock+:
          # 0 where there was none, or for the line match.
          def phase_at(clock)
            enabled = @enables.reverse_each.find { |write| write.cycle <= clock } or return 0
            enabled.cycle % DriverTimer::CYCLES_A_COUNT
          end

          def timer_control_address = Console::Hardware::REG_TM0CNT_L + 2 + (4 * @clock.clock_raise_kind.to_s[-1].to_i)

          # From +from+ to the end of the first clock's part that began at or after it.
          def span_answered(from)
            began = arrivals_of(:looks).find { |arrival| arrival.cycle >= from } or return nil
            finished = arrivals_of(:looks_end).find { |arrival| arrival.cycle >= began.cycle } or return nil
            from..finished.cycle
          end

          # From +from+ to the end of the clock's part that is running or comes next.
          def span_from(from)
            finished = arrivals_of(:looks_end).find { |arrival| arrival.cycle >= from } or return nil
            from..finished.cycle
          end

          # Whether an interrupt routine was running at +clock+: entered and not yet left.
          def routine_running_at?(clock)
            last = @arrivals.reverse_each.find { |arrival| %i[enters leaves].include?(arrival.kind) && arrival.cycle < clock }
            last&.kind == :enters
          end

          # Whether the interrupt routine was inside its clock's part at +clock+: it had been
          # entered and had not finished the part.
          def in_clock_part?(clock)
            last = @arrivals.reverse_each.find { |arrival| %i[enters looks_end].include?(arrival.kind) && arrival.cycle < clock }
            last&.kind == :enters
          end

          # Whether the timer was running on a reload that no wake could change at +clock+: an
          # interrupt routine was running (entered and not yet left) and had either finished the
          # part that answers the clock's interrupt, so another routine of the program was
          # holding the interrupts off, or had asked itself to look, so it was playing the wakes
          # that were due one after the other. A wake writes the reload for a period after the
          # one running, so until the next wake the timer repeats the last reload, and its raises
          # drift from the moments by what a period's count falls short of, a few counts a period.
          # That is the timer reloading itself at each overflow with the last value written
          # (GBATEK, "GBA Timers"), a state the console reaches and no program can leave.
          # The routine finds its next wake by its moment and not by those raises, and starts the
          # timer again where the moment has not come.
          def timer_reload_unchangeable_at?(clock)
            since = arrivals_since_entry(clock) or return false

            since.any? { |arrival| %i[asks looks_end].include?(arrival.kind) }
          end

          # Whether, at +clock+, another routine of the program was holding interrupts off: an
          # interrupt routine entered and not yet left that had finished the part that answers the
          # clock's interrupt. The line match's interrupt raised while it ran waits, flagged, until
          # the routine returns (GBATEK, "GBA Interrupt Control": an interrupt is taken once the
          # one running has returned), and the first part of the routine after that plays every
          # wake whose moment has come, one after the other, so a wake whose line came in the
          # hold is entered there and no interrupt of its own is raised for it.
          def held_off_by_another_handler_at?(clock)
            since = arrivals_since_entry(clock) or return false

            since.any? { |arrival| arrival.kind == :looks_end }
          end

          # The places reached since the interrupt routine entered last before +clock+, or nil
          # where it had been left (or none was entered).
          def arrivals_since_entry(clock)
            entered = @arrivals.reverse_each.find { |arrival| arrival.kind == :enters && arrival.cycle < clock } or return nil
            since = @arrivals.select { |arrival| arrival.cycle > entered.cycle && arrival.cycle < clock }
            since.none? { |arrival| arrival.kind == :leaves } ? since : nil
          end

          # Whether the raise numbered +at+ is an overflow of the reload that was in force when its
          # period began: the last reload written before the raise that began it (SoundClock
          # watches the reload register), which no wake could change at that raise (see
          # #timer_reload_unchangeable_at?). The raise after a hold that held interrupts off past
          # a raise is such an overflow, and it comes after the routine's parts that the hold
          # allowed for are over, so judging it by the arrivals at its own clock would leave it
          # unexplained. The first raise began its period where the timer was enabled, which is
          # no state of the routine's.
          def period_began_unchangeable?(at)
            return false if at.zero?

            began = @raises[at - 1].cycle
            written = @clock.writes.any? { |write| write.address == timer_reload_address && write.cycle < began }
            written && timer_reload_unchangeable_at?(began)
          end

          def timer_reload_address = Console::Hardware::REG_TM0CNT_L + (4 * @clock.clock_raise_kind.to_s[-1].to_i)

          # An interrupt of a timer at a time no wake's step holds is a timer running at a rate of
          # its own.
          def stray_raise_difference
            return nil if @on_blank || @clock.clock_raise_kind == :vcount

            @raises.each_with_index do |raised, at|
              next if raised.cycle < due_wakes.first&.moment.to_i || raised.cycle > horizon
              next if timer_reload_unchangeable_at?(raised.cycle) || period_began_unchangeable?(at)

              held = due_wakes.any? { |wake| counted_on(raised) >= wake.moment && counted_on(raised) < latest_raise(wake) }
              return "the timer raised an interrupt at #{where(raised.cycle)} (clock #{raised.cycle}) that is within a count of no wake's moment" unless held
            end
            nil
          end

          # The voice a write to a trigger register starts, or nil.
          def voice_of(write) = SoundClock::TRIGGERS.key(write.address)

          def started_voice(write) = voice_of(write) && write.value.anybits?(SoundClock::TRIGGER_BIT)

          # The voices whose silencing write in wake +number+, among +inside+ (in the order made),
          # is the stop of a tune and not a start. A stop silences before anything starts, and only
          # the voices the tune it ends holds, so it is the wake's first start on such a voice, past
          # the silences the interpreter itself logs there (a voice at pitch and volume nought, as
          # a sound effect's end writes).
          private def silences_left_out(number, inside)
            of_wake = @timed_audio.each_index.select { |at| @timed_audio[at].wake&.timer? && @timed_audio[at].wake.number == number }
            stop = of_wake.find { |at| @timed_audio[at].entry == [:stop_music] } or return []
            held = voices_held_at(stop)
            logged = of_wake.filter_map { |at| silent_voice_of(@timed_audio[at].entry) }.tally
            inside.group_by { |write| voice_of(write) }.filter_map do |voice, writes|
              next unless held.include?(voice) && silence?(writes.first)

              voice if writes.count { |write| silence?(write) } > logged.fetch(voice, 0)
            end
          end

          # The voice a sound log entry writes a silence to, a pitch of nought, or nil.
          private def silent_voice_of((kind, voice, _, pitch))
            voice if kind == :voice && pitch.zero?
          end

          # The voices the tune ended by the stop at +stop+ (its place in the sound log) holds:
          # those written for a tune since the stop before it, less any a sound effect wrote a
          # pitch on last and so still holds.
          private def voices_held_at(stop)
            before = @timed_audio.first(stop).map(&:entry)
            effects = before.filter_map { |kind, name| name if kind == :sound_effect }
            written = before.select { |kind, *| kind == :voice }
            since = before.reverse.take_while { |entry| entry != [:stop_music] }
            of_the_tune = since.filter_map { |kind, voice, who| voice if kind == :voice && !effects.include?(who) }
            of_effects = written.to_h { |_, voice, who, pitch| [voice, effects.include?(who) && pitch.positive?] }
            of_the_tune.uniq.reject { |voice| of_effects[voice] }
          end

          # Whether +write+ is the silence a voice is given: the trigger bit with no pitch, on a
          # voice whose control register was last written nought. The wave voice's silence has no
          # trigger bit, so it is never counted as a start.
          private def silence?(write)
            return false unless write.value == SoundClock::TRIGGER_BIT

            control = CONTROL_REGISTERS.fetch(voice_of(write), nil) or return false
            last = @clock.writes.reverse_each.find { |each| each.address == control && each.cycle <= write.cycle }
            !last.nil? && last.value.zero?
          end

          # How many voices of each channel the interpreter's wake starts or retriggers.
          def voices_meant(number)
            @timed_audio.select { |timed| timed.entry.first == :voice && timed.wake&.timer? && timed.wake.number == number }
                        .map { |timed| timed.entry[1] }.tally
          end
        end
      end
    end
  end
end
