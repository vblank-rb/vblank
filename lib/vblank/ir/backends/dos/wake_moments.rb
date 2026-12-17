# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # Where each wake of a DOS program's sound driver timer was entered and where its writes to
        # the
        # AdLib were made, held to the machine's own clock: the IRQ 0 the timer chip raised and the
        # retrace
        # the card began (SoundClock#raises), the processor's arrivals at the player's routines
        # (SoundClock#arrivals), and the stamp of each write to the chip, never to what the program
        # says
        # the time is.
        #
        # A wake of the interpreter is at a moment in a frame: a whole frame of the interpreter and
        # a part of
        # it. The frame's start is the retrace the machine began for it, counted on from the retrace
        # the wake
        # clock started at (the first pass's end), and the part is a part of the frame's length (the
        # console's own, since the
        # card's retraces are steady on a PC but DOSBox's are not quite), so no count of the
        # runtime's is the clock.
        #
        # THE FIRST OPPORTUNITY. A wake is served by the first IRQ 0 raised at or after its moment,
        # and is
        # entered before the next one (the processor takes the interrupt as it is raised, with only
        # a few
        # instructions of interrupts-off code to wait for). Each interrupt is matched to the first
        # arrival at
        # the player's interrupt routine (:tick) at or after it, which is where it was taken. The
        # wake's
        # arrival must come after that arrival and before the next one.
        #
        # What the runtime defers on its own rule is an exception, and the rule is read from the
        # labels:
        # - A tick that finds wakes held (Runtime::Music::WAKES_HELD, set while a reader of the
        #   program
        #   holds a pass) plays none, and a wake whose first opportunity it was is entered by the
        #   next tick.
        # - The wakes of the stretch between a frame's last tick and its retrace are played where
        #   the pass
        #   closes (:close_wake), since no tick comes between: so a wake is played there only if no
        #   tick
        #   that plays wakes was raised between its moment and the close.
        class WakeMoments
          # Where a wake of the interpreter falls: +frame+ is the interpreter's frame its moment is
          # in, and
          # +into+ how far into that frame it is, in frames (0 up to 1).
          WakeAt = Data.define(:frame, :into)

          KEY_REGISTER = ChipWrites::KEY_REGISTER
          VOICES = ChipWrites::VOICES
          KEY_BIT = ChipWrites::KEY_ON

          # The timer chip's counter, which the runtime sets its wake clock by (see
          # #deferral_allowance):
          # +cycles+ is the machine's cycles in one count of it, +ticks_a_frame+ the interrupts a
          # frame is set to, and +rounding+ how many counts the whole
          # number the chip is set to is off the frame's eighth by, a frame over (so it is read from
          # the
          # build's constants, never fitted).
          Counter = Data.define(:cycles, :rounding, :ticks_a_frame)
          NO_COUNTER = Counter.new(cycles: 0, rounding: 0, ticks_a_frame: 1)

          # +arrivals+ are the SoundClock::Arrival of a run, +raises+ its Core::Raise, and
          # +lines_a_frame+ how many
          # lines of the card a frame has, which a message names a place in a frame by.
          def initialize(arrivals, raises, lines_a_frame:, frame_cycles: nil, counter: NO_COUNTER)
            @arrivals = arrivals
            @counter = counter
            @frame_cycles = frame_cycles
            @starts = arrivals.find { |arrival| arrival.kind == :clock_starts }
            @retraces = raises.select { |raised| raised.kind == :retrace }.map(&:clock)
            @ticks = raises.select { |raised| raised.kind == :timer }.map(&:clock)
            @tick_arrivals = arrivals.select { |arrival| arrival.kind == :tick }
            @lines_a_frame = lines_a_frame
          end

          # The interpreter's frame the wake clock's nought is at: the frames the first pass took.
          def clock_nought_frame = @starts&.words&.first

          # The last interpreter frame whose retrace the machine has begun.
          def last_frame = clock_nought_frame + @retraces.size - 1 - nought_retrace

          # Whether the program started its wake clock.
          def started? = !@starts.nil?

          # The wakes the program entered, in order: each an Arrival, of the interrupt's (:wake) or
          # the
          # pass's end's (:close_wake).
          def entered_wakes = @arrivals.select { |arrival| WAKE_KINDS.include?(arrival.kind) }

          WAKE_KINDS = %i[wake close_wake].freeze
          WAKE_ENDS = { wake: :wake_returns, close_wake: :close_wake_returns }.freeze

          # The ordinals (from 0) of the sound log's entries made while wake +number+ (from 1) ran:
          # every entry
          # made between its arrival and the arrival at its end.
          def entry_ordinals(number)
            position = @arrivals.index(entered_wakes[number - 1]) or return []
            ended = @arrivals[(position + 1)..].index { |arrival| arrival.kind == WAKE_ENDS.fetch(@arrivals[position].kind) }
            span = (position + 1)...(ended ? position + 1 + ended : @arrivals.size)
            before = @arrivals.first(span.begin).count { |arrival| arrival.kind == :entry }
            (before...(before + @arrivals[span].count { |arrival| arrival.kind == :entry })).to_a
          end

          # How many entries the program made in all.
          def entry_count = @arrivals.count { |arrival| arrival.kind == :entry }

          # A sentence about the first wake entered where the machine's hardware says it should not
          # be, or
          # nil. +wakes+ is each wake's WakeAt by its number from 1, for every wake the interpreter
          # played,
          # with an entry in the log or none.
          def timing_difference(wakes)
            entered = entered_wakes
            wakes.each do |number, wake|
              moment = clock_of(wake) or next
              arrival = entered[number - 1] or return "#{place_of(number, wake)} was never entered by the program: it entered #{entered.size} wakes"
              difference = wake_difference(number, wake, moment, arrival)
              return difference if difference
            end
            nil
          end

          # A sentence about the first change of a voice's key (started or let go) made outside
          # every wake of
          # the program's and every song started where the game asked, or nil. +writes+ are [frame,
          # register,
          # value, clock].
          def key_write_difference(writes)
            spans = write_spans
            state = Array.new(VOICES, false)
            writes.each do |_, register, value, clock|
              next unless key_register?(register)

              voice = register - KEY_REGISTER
              on = value.anybits?(KEY_BIT)
              next if state[voice] == on

              state[voice] = on
              next if spans.any? { |from, to| clock.between?(from, to) }

              return "voice #{voice} was #{on ? 'started' : 'let go'} at clock #{clock}, #{frame_and_line_of(clock)}, outside every wake and every song " \
                     "started where the game asked"
            end
            nil
          end

          # A sentence about the first wake whose entries start or let go voices and whose span does
          # not
          # hold the writes that do, or nil. +writes_by_wake+ is each wake's number from 1 with the
          # AdLib
          # writes its entries mean, each a ChipWrites::Write, and +writes+ the chip's, as [frame,
          # register,
          # value, clock]. The key writes the entries mean must be among the key writes made while
          # the wake
          # ran, in the order they were meant (the chip has others besides: a held note's pitch
          # moves).
          def key_entry_difference(writes_by_wake, writes)
            entered = entered_wakes
            writes_by_wake.each do |number, meant|
              arrival = entered[number - 1] or next
              span = arrival.cycle..span_end(arrival)
              made = key_writes(writes.select { |write| span.cover?(write[3]) }.map { |_, register, value, _| [register, value] })
              wanted = needed_key_writes(key_writes(meant.map { |write| [write.register, write.value] }), keys_down_before(writes, span.begin))
              next if subsequence?(wanted, made)

              return "wake #{number} logged entries that write the voices' keys #{describe(wanted)}, and the writes to the chip inside the " \
                     "wake are #{describe(made)}: the rest are written outside it"
            end
            nil
          end

          private

          # The key writes a wake must make of the ones its entries mean: every start of a voice,
          # and a let-go of a
          # voice only where the voice was down when the wake began and is not started again after
          # (a voice let go
          # that was already up has nothing to let go, and the chip is not written to for it).
          def needed_key_writes(wanted, down)
            wanted.each_with_index.select do |(voice, on), at|
              on || (down[voice] && wanted.drop(at + 1).none? { |later, later_on| later == voice && later_on })
            end.map(&:first)
          end

          # Which voices' keys were down before +clock+, from the key writes made till then.
          def keys_down_before(writes, clock)
            down = Array.new(VOICES, false)
            writes.each do |_, register, value, at|
              down[register - KEY_REGISTER] = value.anybits?(KEY_BIT) if at < clock && key_register?(register)
            end
            down
          end

          def key_register?(register) = register.between?(KEY_REGISTER, KEY_REGISTER + VOICES - 1)

          # [voice, key down] for each write to a key register.
          def key_writes(writes)
            writes.select { |register, _| key_register?(register) }.map { |register, value| [register - KEY_REGISTER, value.anybits?(KEY_BIT)] }
          end

          def subsequence?(wanted, made)
            at = 0
            wanted.all? do |key|
              at += 1 while at < made.size && made[at] != key
              (at += 1) <= made.size
            end
          end

          def describe(keys) = keys.map { |voice, on| "#{voice}#{on ? '+' : '-'}" }.join(" ")

          # The clock of the end of the routine that began at +arrival+.
          def span_end(arrival)
            at = @arrivals.index { |other| other.equal?(arrival) }
            ended = @arrivals[(at + 1)..].find { |other| other.kind == WAKE_ENDS.fetch(arrival.kind) }
            ended ? ended.cycle : arrival.cycle
          end

          # The spans of clock a chip write may be made in: the wakes' and the songs started where
          # the game asked.
          def write_spans
            wakes = @arrivals.each_index.filter_map do |at|
              arrival = @arrivals[at]
              next unless WAKE_KINDS.include?(arrival.kind)

              [arrival.cycle, span_end(arrival)]
            end
            starts = @arrivals.select { |arrival| arrival.kind == :here }
            ends = @arrivals.select { |arrival| arrival.kind == :here_returns }
            wakes + starts.zip(ends).filter_map { |from, to| [from.cycle, to.cycle] if from && to }
          end

          # The clock of a wake's moment, as a Rational, or nil where the run has not got as far as
          # the
          # retrace that ends its frame.
          def clock_of(wake)
            from = nought_retrace or return nil
            start = @retraces[from + wake.frame - clock_nought_frame] or return nil
            @retraces[from + wake.frame - clock_nought_frame + 1] or return nil
            start + (Rational(frame_cycles) * wake.into)
          end

          # The index of the retrace the wake clock started at: the last one at or before the
          # arrival.
          def nought_retrace = @starts && @retraces.rindex { |clock| clock <= @starts.cycle }

          # The frame of the interpreter and the line of the card +clock+ falls in.
          def frame_and_line_of(clock)
            index = @retraces.rindex { |retrace| retrace <= clock }
            following = index && @retraces[index + 1]
            return "before the first retrace seen" unless following

            frame = clock_nought_frame + index - nought_retrace
            line = Rational((clock - @retraces[index]) * @lines_a_frame, following - @retraces[index]).floor
            "in frame #{frame} at line #{line}"
          end

          def place_of(number, wake)
            "wake #{number} (frame #{wake.frame}, #{wake.into.to_f.round(3)} of the way through it)"
          end

          # What the machine's raises say of a wake entered at +arrival+, or nil where it is in
          # order. The wake
          # is entered by an interrupt raised no earlier than its moment and no later than the
          # DEADLINE: the first
          # interrupt that the runtime's own clock (see #lag) cannot take as before the wake.
          def wake_difference(number, wake, moment, arrival)
            named = place_of(number, wake)
            return "#{named} was entered at clock #{arrival.cycle}, #{frame_and_line_of(arrival.cycle)}, before its moment at clock #{moment.round}" if arrival.cycle < moment - resolution(arrival.cycle)

            deadline = deadline_raise(moment)
            if arrival.kind == :close_wake
              return nil if deadline.nil? || deadline > arrival.cycle

              return "#{named} was played where the pass ended, at clock #{arrival.cycle}, though the interrupt raised at clock #{deadline} " \
                     "(#{frame_and_line_of(deadline)}) could have played it"
            end
            handler = handler_of(arrival)
            raised = handler && @ticks.select { |clock| clock <= handler.cycle }.last
            if raised.nil? || raised < moment - resolution(raised)
              return "#{named} was entered at clock #{arrival.cycle}, with no interrupt raised for it since its moment at clock #{moment.round}"
            end
            if deadline && raised > deadline
              lost = interrupt_difference(named, deadline, arrival)
              return lost if lost

              return "#{named} was entered at clock #{arrival.cycle}, #{frame_and_line_of(arrival.cycle)}, after the next interrupt was taken at clock " \
                     "#{handler.cycle}, though the interrupt that could play it was raised at clock #{deadline} (#{frame_and_line_of(deadline)}), " \
                     "#{(deadline - moment).round} cycles after its moment at clock #{moment.round}"
            end

            interrupt_difference(named, raised, arrival)
          end

          # The first interrupt that plays wakes, raised at or after +moment+, that the runtime's
          # clock takes as
          # past it however its count falls: raised more than the clock's lag and its resolution
          # after it.
          def deadline_raise(moment) = @ticks.find { |clock| clock > moment && !held_tick?(clock) && clock - lag(clock) - resolution(clock) > moment }

          # THE RUNTIME'S OWN RULE FOR A WAKE THAT FALLS JUST BEFORE AN INTERRUPT. It sets its wake
          # clock at
          # each pass's end (rt_music_clock_set) from how many counts the timer chip's counter has
          # counted since
          # its last interrupt, taking that as the time since the interrupt at the retrace. The
          # counter is read
          # after the retrace began, by as long as the program takes to see the retrace and get to
          # the read
          # (the latch, rt_music_retrace_latched), so the clock runs that much behind. It also stops
          # while wakes
          # are held for a reader (WAKES_HELD): each interrupt it finds so is a tick of the clock
          # lost until the
          # clock is set again. An interrupt that falls within that lag after a wake is taken as
          # before it, and
          # the wake waits for the next one.
          def lag(raised)
            set = last_clock_set_before(raised) or return 0
            latched = @arrivals.select { |arrival| arrival.kind == :retrace_latched && arrival.cycle <= set.cycle }.last or return 0
            retrace = @retraces.select { |clock| clock <= latched.cycle }.last or return 0
            held = @tick_arrivals.count { |tick| tick.cycle > set.cycle && tick.cycle < raised && tick.words[0].zero? && !tick.words[1].zero? }
            (latched.cycle - retrace) + (held * Rational(frame_cycles, @counter.ticks_a_frame))
          end

          # How finely the runtime can know the time: the counter's count is whole, so its read is a
          # count
          # out; and the count the chip is set to is a whole number, which is off the frame's eighth
          # by its
          # rounding, for each frame since the clock was set.
          def resolution(raised)
            set = last_clock_set_before(raised) or return 0
            @counter.cycles * (1 + (@counter.rounding * Rational(raised - set.cycle, frame_cycles).ceil))
          end

          def last_clock_set_before(clock) = @arrivals.select { |arrival| arrival.kind == :clock_set && arrival.cycle < clock }.last

          # How many cycles a frame is: the console's own (given), or as the retraces say.
          def frame_cycles = @frame_cycles || Rational(@retraces.last - @retraces.first, @retraces.size - 1)

          # The arrival at the player's interrupt routine that was last reached at or before
          # +arrival+.
          def handler_of(arrival) = @tick_arrivals.select { |tick| tick.cycle <= arrival.cycle }.last

          # The arrival at the player's interrupt routine that took the interrupt raised at
          # +raised+.
          def tick_of(raised) = @tick_arrivals.find { |arrival| arrival.cycle >= raised }

          def held_tick?(raised)
            tick = tick_of(raised)
            !tick.nil? && tick.words[0].zero? && !tick.words[1].zero?
          end

          def interrupt_difference(named, raised, arrival)
            tick = tick_of(raised)
            return "#{named}: the interrupt raised at clock #{raised} (#{frame_and_line_of(raised)}) was never taken" unless tick

            following = @ticks.find { |clock| clock > raised }
            if following && tick.cycle >= following
              return "#{named}: the interrupt raised at clock #{raised} (#{frame_and_line_of(raised)}) was taken at clock #{tick.cycle}, after the next had been raised at clock #{following}"
            end
            return "#{named} was entered at clock #{arrival.cycle}, #{frame_and_line_of(arrival.cycle)}, before the interrupt raised at clock #{raised} (#{frame_and_line_of(raised)}) was taken" if arrival.cycle < tick.cycle

            nil
          end
        end
      end
    end
  end
end
