# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # Where each wake of a PlayStation program's sound driver was entered and where its writes
        # to the sound chip were made, held to the console's own clock: the interrupts the console
        # raised (LineClock) and the stamp of each write to the chip's registers, never to what the
        # program says the time is (WakeOrder holds the order the program's routines were reached
        # in).
        #
        # A wake of the interpreter is at a whole line of the line timer's count since the clock's
        # nought, which is the blank the clock was started at. The line timer's interrupt rises as
        # its count reaches the line the program set as its target, so a program whose wake is the
        # first at or after a line has an interrupt at that line, and one whose clock is out, or
        # whose target is a line off, has none there.
        class WakeMoments
          # The registers of the sound chip that start and let go voices, from its first register.
          KEY_REGISTERS = [Console::PS1Hardware::SPU_KEY_ON, Console::PS1Hardware::SPU_KEY_ON + 2, Console::PS1Hardware::SPU_KEY_OFF,
                           Console::PS1Hardware::SPU_KEY_OFF + 2].freeze

          # The pairs of arrivals that a routine that writes the keys runs between: where it begins,
          # where it returns.
          SPANS = { wake: :wake_returns, blank_wake: :blank_wake_returns, here: :here_returns, stopping: :stopping_returns }.freeze

          # +arrivals+ are the SoundClock::Arrival of a run, +line_clock+ its LineClock, +raises+ the console's
          # interrupts, and +nought_frame+ the interpreter's frame the clock's nought is at.
          def initialize(arrivals, line_clock, raises, nought_frame)
            @arrivals = arrivals
            @line_clock = line_clock
            @raises = raises
            @nought_frame = nought_frame
          end

          # A sentence about the first wake entered where the console's lines say it should not be,
          # or nil. +wakes+ is each wake's WakeAt by its number from 1.
          def timing_difference(wakes)
            entered = @arrivals.each_index.select { |at| @arrivals[at].kind == :wake }
            wakes.each do |number, wake|
              at = entered[number - 1] or next
              difference = timing_difference_of(number, wake, at, number > 1 ? return_cycle(entered[number - 2]) : 0)
              return difference if difference
            end
            nil
          end

          # A sentence about the first write that started or let go a voice outside every wake of
          # the program's and every routine of the game's played where it was reached, or nil.
          # +writes+ are [register, value, clock].
          def key_write_difference(writes)
            spans = key_spans
            writes.each do |register, _value, clock|
              next unless KEY_REGISTERS.include?(register)
              next if spans.any? { |from, to| clock.between?(from, to) }

              return "a voice was started or let go at clock #{clock} (register #{format('%03Xh', register)}) outside every wake and every sound played where the game reached it"
            end
            nil
          end

          # A sentence about the first wake of the program's whose entries start or let go voices
          # and whose span does not hold the writes that do, or nil. +writes_by_wake+ is each wake's
          # number from 1 with the SPUWrites it means ([:key_on, voice], [:key_off, voice] and
          # [:silence, voices]), and +writes+ the chip's, as [register, value, clock].
          #
          # The runtime gathers what a wake asks of the chip's voices and writes it once as the wake
          # ends, and the last ask for a voice wins (Runtime::Sound#emit_key): a voice let go and
          # started again in one wake is written as started alone, since the chip starts it from the
          # beginning of its loop either way. So each voice is held to what the wake's entries leave
          # it asked for.
          def key_entry_difference(writes_by_wake, writes)
            entered = @arrivals.each_index.select { |at| @arrivals[at].kind == :wake }
            writes_by_wake.each do |number, meant|
              at = entered[number - 1] or next
              span = @arrivals[at].cycle..return_cycle(at)
              asked = voices_asked(meant)
              [[:on, KEY_ON_REGISTER, "start"], [:off, KEY_OFF_REGISTER, "let go"]].each do |ask, register, verb|
                wanted = asked.fetch(ask)
                got = writes.inject(0) { |bits, (reg, value, clock)| reg == register && span.cover?(clock) ? bits | value : bits }
                next if wanted & got == wanted

                return "wake #{number} logged entries that #{verb} voices #{format('%04b', wanted)}, and the writes to the " \
                       "sound chip inside the wake #{verb} #{format('%04b', wanted & got)}: the rest are written outside it"
              end
            end
            nil
          end

          # A sentence about the first write that starts a voice of the game's no entry is waiting
          # on, or the first write of the keys that leaves a waiting one unstarted, or nil.
          # +entry_writes+ is each sound log entry's SPUWrites, in the order logged, and +writes+
          # the chip's, as [register, value, clock].
          #
          # What is asked of the voices is gathered, and written once as a wake ends, or as the
          # game stops (Runtime::Sound#emit_key). So an entry logged where the game asked, outside
          # any wake, has its voice started by the next of those writes, unless a later entry lets
          # the voice go first. It pays for one start of its own voice. The voices past the game's
          # four play recordings, and a song's recorded note starts one with no entry in the log,
          # so a start of theirs that nothing asked for is not caught here.
          def key_on_entry_difference(entry_writes, writes)
            waiting = { on: 0, off: 0 }
            key_events(entry_writes, writes).each do |clock, kind, what|
              case kind
              when :entry then waiting = voices_asked(what, waiting)
              when :start
                unasked = what & GAME_VOICES & ~waiting[:on]
                if unasked.positive?
                  return "the sound chip was told at clock #{clock} to start voices #{format('%04b', unasked)} that no entry " \
                         "was waiting to start"
                end
                waiting[:on] &= ~what
              when :written
                late = waiting[:on] & GAME_VOICES
                next if late.zero?

                return "the keys were written by clock #{clock} without starting voices #{format('%04b', late)}, which an " \
                       "entry was waiting to start"
              end
            end
            nil
          end

          # A sentence about the first blank the interrupt left to the pass's wait while the pass
          # was not ending, or nil. The interrupt that finds a blank without its wake serves it,
          # unless the pass is ending, which the runtime says by its ENDING (Runtime::SoundClock).
          def deferral_difference
            @arrivals.each_with_index do |arrival, at|
              next unless arrival.kind == :blank_serving && arrival.words.first.zero?

              later = @arrivals.drop(at + 1)
              before_next_interrupt = later.take_while { |after| !%i[timer_irq blank_irq].include?(after.kind) }
              next if before_next_interrupt.any? { |after| after.kind == :blank_wake }
              next if before_next_interrupt.size == later.size # the run ended first

              return "an interrupt at clock #{arrival.cycle} found a blank waiting for its wake with the pass not ending, and left it to the wait"
            end
            nil
          end

          private

          # The routines that write the keys before they return (#key_on_entry_difference).
          KEY_WRITERS_RETURN = %i[wake_returns blank_wake_returns stopping_returns].freeze

          # The log's entries, the writes that start voices, and the returns of the routines that
          # write the keys, each as [clock, kind, its writes or voices], in the clock's order.
          def key_events(entry_writes, writes)
            logged = @arrivals.select { |arrival| arrival.kind == :entry }.zip(entry_writes)
            events = logged.map { |arrival, asked| [arrival.cycle, :entry, asked || []] }
            events += writes.filter_map { |register, value, clock| [clock, :start, value] if register == KEY_ON_REGISTER }
            returns = @arrivals.select { |arrival| KEY_WRITERS_RETURN.include?(arrival.kind) }
            events += returns.map { |arrival| [arrival.cycle, :written, nil] }
            events.sort_by.with_index { |(clock, _), at| [clock, at] }
          end

          KEY_ON_REGISTER = Console::PS1Hardware::SPU_KEY_ON
          KEY_OFF_REGISTER = Console::PS1Hardware::SPU_KEY_OFF
          GAME_VOICES = (1 << SPUWrites::VOICES) - 1 # The voices the log's entries name, a bit each

          # The voices (a bit each) a wake's writes leave asked to start (:on) and to let go (:off):
          # the last ask wins, over what was asked before them (+asked+).
          def voices_asked(meant, asked = { on: 0, off: 0 })
            meant.each do |write|
              case write.first
              when :key_on then ask(asked, :on, 1 << write[1])
              when :key_off then ask(asked, :off, 1 << write[1])
              when :silence then ask(asked, :off, (0...SPUWrites::VOICES).sum { |voice| write[1][voice] == 1 ? 1 << voice : 0 })
              end
            end
            asked
          end

          def ask(asked, which, voices)
            asked[which] |= voices
            asked[which == :on ? :off : :on] &= ~voices
          end

          def return_cycle(at)
            came_back = @arrivals[(at + 1)..].find { |arrival| arrival.kind == :wake_returns }
            came_back ? came_back.cycle : @arrivals[at].cycle
          end

          def key_spans
            SPANS.flat_map do |from, to|
              starts = @arrivals.select { |arrival| arrival.kind == from }
              ends = @arrivals.select { |arrival| arrival.kind == to }
              starts.zip(ends).filter_map { |start, finish| [start.cycle, finish.cycle] if start && finish }
            end
          end

          def timing_difference_of(number, wake, at, previous_return)
            where = "wake #{number} at line #{wake.line} of the clock, in frame #{wake.frame}"
            begins = @line_clock.clock_of_line(wake.line) or return nil
            entered_at = @arrivals[at].cycle
            return "#{where}, was entered at clock #{entered_at}, before its line began at clock #{begins.round}" if entered_at < begins

            raised = timer_raise_at(wake.line)
            if raised.nil? && begins >= previous_return
              return "#{where}: the line timer raised no interrupt at that line, so nothing woke the player for it at its moment"
            end

            late_difference(where, wake, raised, begins, entered_at, previous_return)
          end

          def timer_raise_at(line) = @raises.find { |raised| raised.kind == :line_timer && @line_clock.line_of(raised) == line }

          # The wake entered after the next interrupt, where the handler that answered the interrupt
          # that could wake it had the player free: the handler enters every wake that is due as it
          # looks, so an interrupt raised after that first look is one the wake should not have
          # waited for. An interrupt raised before it is no later than the one the handler is
          # answering: the console raises them a little apart (the blank's comes a little after the
          # line timer's tick of its line), and the handler takes both pending.
          def late_difference(where, wake, raised, begins, entered_at, previous_return)
            blank = @line_clock.blank_of_frame(wake.frame, @nought_frame)
            from = [raised&.clock || begins, blank&.clock || 0].max
            look = first_look_of_free_handler(from) or return nil
            following = @raises.find { |other| other.clock > look.cycle } or return nil
            return nil if entered_at <= [following.clock, previous_return].max

            "#{where}, was entered at clock #{entered_at}, after the next interrupt came at clock #{following.clock}, though the " \
              "interrupt that could wake it came at clock #{from.round} and the player was free"
          end

          # The first look at the wake clock of the first interrupt of the program's answered at or
          # after +clock+, where the player was free and the pass not ending, or nil.
          def first_look_of_free_handler(clock)
            at = @arrivals.index { |arrival| %i[timer_irq blank_irq].include?(arrival.kind) && arrival.cycle >= clock } or return nil
            gate = @arrivals[at + 1]
            return nil unless gate&.kind == :blank_looks && gate.words.first.zero?

            @arrivals.drop(at + 1).find { |arrival| arrival.kind == :look }
          end
        end
      end
    end
  end
end
