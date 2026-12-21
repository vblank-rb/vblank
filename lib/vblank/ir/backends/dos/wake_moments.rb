# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # Where each wake of a DOS program's sound driver timer was entered and where its writes to
        # the AdLib were made, held to the machine's own clock: the IRQ 0 the timer chip raised and
        # the retrace the card began (SoundClock#raises), the processor's arrivals at the player's
        # routines (SoundClock#arrivals), and the stamp of each write to the chip. Never to what the
        # program says the time is.
        #
        # A wake of the interpreter is at a moment in a frame: a whole frame of the interpreter and
        # a part of it. The frame's start is the retrace the machine began for it, counted on from
        # the retrace the wake clock started at (the first pass's end). The part is a part of the
        # frame's length, the console's own, since the card's retraces are steady on a PC but
        # DOSBox's are not quite. So no count of the runtime's is the clock.
        #
        # ### The first opportunity
        #
        # A wake is served by the first IRQ 0 raised at or after its moment, and is entered before
        # the next one (the processor takes the interrupt as it is raised, with only a few
        # instructions of interrupts-off code to wait for). Each interrupt is matched to the first
        # arrival at the player's interrupt routine (:tick) at or after it, which is where it was
        # taken. The wake's arrival must come after that arrival and before the next one. Nothing is
        # excused for how late the runtime read its own counter: that is the runtime's to put right,
        # and the order rule below holds it to doing so.
        #
        # What the runtime defers on its own rule is an exception, and the rule is read from the
        # labels:
        # - A tick that finds wakes held (Runtime::Music::WAKES_HELD, set while a reader of the
        #   program holds a pass) plays none, and a wake whose first opportunity it was is entered
        #   by the next tick. The held tick still counts, so the wakes after it are not late.
        # - The wakes of the stretch between a frame's last tick and its retrace are played where
        #   the pass closes (:close_wake), since no tick comes between. So a wake is played there
        #   only if no tick that plays wakes was raised between its moment and the close, or the
        #   one raised was raised inside the close's own interrupts-off stretch and not yet taken
        #   (#close_wake_difference), a stretch held to what its path takes (#close_length_difference).
        #
        # ### The order of the pass's close
        #
        # The runtime sets its wake clock from the timer chip's counter, read as the retrace begins
        # (:retrace_latched). No wake may be entered between the program's seeing the retrace and
        # that read, since a wake there would be played from a clock that the read has not yet set.
        # A tick taken before the program saw the retrace is the machine's
        # (#latch_order_difference).
        #
        # ### The rate of the interrupts
        #
        # IRQ 0 is raised TICKS_A_FRAME times a frame, the rate the lowering is designed for
        # (Counter#ticks_a_frame, from Runtime::TICKS_A_FRAME), so the raises are held to that
        # spacing.
        class WakeMoments
          # Where a wake of the interpreter falls: +frame+ is the interpreter's frame its moment is
          # in, and +into+ how far into that frame it is, in frames (0 up to 1).
          WakeAt = Data.define(:frame, :into)

          KEY_REGISTER = ChipWrites::KEY_REGISTER
          VOICES = ChipWrites::VOICES
          KEY_BIT = ChipWrites::KEY_ON

          # The timer chip's counter, which bounds how finely the runtime can know the time (see
          # #resolution): +cycles+ is the machine's cycles in one count of it, +ticks_a_frame+ the
          # interrupts a frame is designed for, +rounding+ how many counts the whole number the chip
          # is set to is off the frame's eighth by, a frame over, +unit_cycles+ how many cycles one
          # unit of the runtime's wake clock is. It is read from the build's constants, never fitted
          # to a run.
          Counter = Data.define(:cycles, :rounding, :ticks_a_frame, :unit_cycles)
          NO_COUNTER = Counter.new(cycles: 0, rounding: 0, ticks_a_frame: 1, unit_cycles: 0)

          # +arrivals+ are the SoundClock::Arrival of a run, +raises+ its Core::Raise, and
          # +lines_a_frame+ how many lines of the card a frame has, which a message names a place in
          # a frame by. +frame_cycles+ is the console's own frame length in cycles; given with a
          # +counter+, it also holds the spacing of the interrupts.
          #--
          # A run at a high wake rate has thousands of ticks and tens of thousands of arrivals, and
          # each wake asks which tick, which clock set and which retrace lie before or after a
          # clock. So everything is sorted by clock once (stably, so arrivals of one clock keep the
          # order they were recorded in) and each of those questions is a binary search, and the
          # resolution of a tick is worked out once.
          #++
          def initialize(arrivals, raises, lines_a_frame:, frame_cycles: nil, counter: NO_COUNTER)
            @arrivals = arrivals.each_with_index.sort_by { |arrival, at| [arrival.cycle, at] }.map(&:first)
            @arrival_cycles = @arrivals.map(&:cycle)
            @counter = counter
            @frame_cycles = frame_cycles
            @starts = @arrivals.find { |arrival| arrival.kind == :clock_starts }
            @retraces = raises.select { |raised| raised.kind == :retrace }.map(&:clock).sort
            @ticks = raises.select { |raised| raised.kind == :timer }.map(&:clock).sort
            @tick_arrivals = @arrivals.select { |arrival| arrival.kind == :tick }
            @clock_sets = @arrivals.select { |arrival| arrival.kind == :clock_set }
            @latches = @arrivals.select { |arrival| arrival.kind == :retrace_latched }
            @entered_wakes = @arrivals.select { |arrival| WAKE_KINDS.include?(arrival.kind) }
            @positions = @arrivals.each_with_index.to_h.compare_by_identity
            @entries_before = @arrivals.each_with_object([0]) { |arrival, counts| counts << (counts.last + (arrival.kind == :entry ? 1 : 0)) }
            @positions_of_kind = @arrivals.each_index.group_by { |at| @arrivals[at].kind }
            @resolutions = {}
            @lines_a_frame = lines_a_frame
          end

          # The interpreter's frame the wake clock's nought is at: the frames the first pass took.
          def clock_nought_frame = @starts&.words&.first

          # The last interpreter frame whose retrace the machine has begun.
          def last_frame = clock_nought_frame + @retraces.size - 1 - nought_retrace

          # Whether the program started its wake clock.
          def started? = !@starts.nil?

          # The wakes the program entered, in order: each an Arrival, of the interrupt's (:wake) or
          # the pass's end's (:close_wake).
          attr_reader :entered_wakes

          WAKE_KINDS = %i[wake close_wake].freeze

          # The arrivals allowed between a retrace beginning and the counter's read.
          POLL_AND_READ = %i[retrace_seen read_path].freeze
          # The arrivals allowed between a retrace beginning and the program's seeing it: a tick the
          # processor took, the wakes it played and what they logged (#latch_order_difference).
          TICK_BEFORE_SEEN = %i[tick wake wake_returns entry].freeze
          WAKE_ENDS = { wake: :wake_returns, close_wake: :close_wake_returns }.freeze

          # The ordinals (from 0) of the sound log's entries made while wake +number+ (from 1) ran:
          # every entry made between its arrival and the arrival at its end.
          def entry_ordinals(number)
            wake = entered_wakes[number - 1] or return []
            position = @positions.fetch(wake)
            ended = end_position(position)
            (@entries_before[position + 1]...@entries_before[ended || @arrivals.size]).to_a
          end

          # How many entries the program made in all.
          def entry_count = @entries_before.last

          # A sentence about the first wake entered where the machine's hardware says it should not
          # be, or nil. +wakes+ is each wake's WakeAt by its number from 1, for every wake the
          # interpreter played, with an entry in the log or none.
          def timing_difference(wakes)
            spacing_difference || latch_order_difference || close_length_difference || wakes_difference(wakes)
          end

          # A sentence about the first change of a voice's key (started or let go) made outside
          # every wake of the program's and every song started where the game asked, or nil.
          # +writes+ are [frame, register, value, clock].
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

              return "voice #{voice} was #{on ? 'started' : 'let go'} at clock #{clock}, #{frame_and_line_of(clock)}, outside every wake, every song " \
                     "started where the game asked, and every pass close's delivery of what its pass asked for"
            end
            nil
          end

          # A sentence about the first wake whose entries start or let go voices and whose span does
          # not hold the writes that do, or nil. +writes_by_wake+ is each wake's number from 1 with
          # the AdLib writes its entries mean, each a ChipWrites::Write, and +writes+ the chip's, as
          # [frame, register, value, clock]. The key writes the entries mean must be among the key
          # writes made while the wake ran, in the order they were meant (the chip has others
          # besides: a held note's pitch moves).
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

          # A sentence about the interrupts' spacing where it is not the designed rate's, or nil. A
          # frame's length and the designed rate are from the build, so a program that sets the chip
          # to another rate is refused, whatever rate its own count says it has. The chip is set to
          # a whole number of counts, so the spacing may be off by the counts that rounding leaves,
          # and by one more.
          def spacing_difference
            return nil unless @frame_cycles && @starts && @counter.ticks_a_frame > 1

            designed = Rational(@frame_cycles, @counter.ticks_a_frame)
            allowed = @counter.cycles * (1 + (Rational(@counter.rounding, @counter.ticks_a_frame)))
            raised = @ticks.select { |clock| clock >= @starts.cycle }
            raised.each_cons(2) do |before, after|
              next if (after - before - designed).abs <= allowed

              return "interrupts were raised #{(after - before).round} cycles apart, where #{@counter.ticks_a_frame} a frame of #{@frame_cycles.round} " \
                     "cycles is #{designed.round} apart (clocks #{before} and #{after})"
            end
            nil
          end

          # A sentence about the first thing the processor reached between a retrace's raise and the
          # read of the timer's counter that follows it, where that is not the retrace poll loop or
          # the read path, or nil. A wake, an interrupt handler or a log entry there is work done
          # between the retrace and the read, which the clock set from the read does not allow for.
          # Where the order holds, the delay from the retrace to the read is the least the program
          # can see the retrace by (it polls the card), and #latch_delay_before is the run's own.
          #
          # ### A tick taken before the program saw the retrace
          #
          # The stretch that must hold nothing else starts where the program saw the retrace
          # (:retrace_seen), not at the retrace's raise. The program polls the card, so the
          # retrace begins a little before the read that sees it, and a tick raised then, or
          # raised just before the retrace, is taken by the processor at once, as the hardware
          # does: its handler, and the wakes it plays, run before the program can know of the
          # retrace, and nothing the program does can put them after the read. That tick counts
          # toward the frame before the read (the read then finds it served), and its wakes are
          # still held to their moments by #wakes_difference. Only that tick's arrivals are allowed
          # before the program saw the retrace (TICK_BEFORE_SEEN); anything else there is refused.
          # A run with no :retrace_seen between the retrace and the read is held from the retrace.
          def latch_order_difference
            @latches.each do |latch|
              retrace = last_at_or_before(@retraces, latch.cycle) or next
              first = @arrival_cycles.bsearch_index { |cycle| cycle > retrace } || @arrivals.size
              past = @arrival_cycles.bsearch_index { |cycle| cycle >= latch.cycle } || @arrivals.size
              seen = (first...past).find { |at| @arrivals[at].kind == :retrace_seen }
              other = (seen && @arrivals[first...seen].find { |arrival| !TICK_BEFORE_SEEN.include?(arrival.kind) }) ||
                      @arrivals[(seen ? seen + 1 : first)...past].find { |arrival| !POLL_AND_READ.include?(arrival.kind) } or next
              return "the program reached #{other.kind} at clock #{other.cycle} (#{frame_and_line_of(other.cycle)}) between the retrace at " \
                     "clock #{retrace} and the read of the timer's counter at clock #{latch.cycle}, which sets the wake clock"
            end
            nil
          end

          # How long after the retrace the counter was read for the clock set at +set+: the run's
          # own delay, once #latch_order_difference holds.
          def latch_delay_before(set)
            latch = last_arrival_at_or_before(@latches, set.cycle) or return 0
            retrace = last_at_or_before(@retraces, latch.cycle) or return 0
            latch.cycle - retrace
          end

          def wakes_difference(wakes)
            entered = entered_wakes
            wakes.each do |number, wake|
              moment = clock_of(wake) or next
              next if @ticks.empty? || moment > @ticks.last # the run ended before an interrupt could serve it

              arrival = entered[number - 1] or return "#{place_of(number, wake)} was never entered by the program: it entered #{entered.size} wakes"
              difference = wake_difference(number, wake, moment, arrival)
              return difference if difference
            end
            nil
          end

          # The key writes a wake must make of the ones its entries mean: every start of a voice,
          # and a let-go of a voice only where the voice was down when the wake began and is not
          # started again after (a voice let go that was already up has nothing to let go, and the
          # chip is not written to for it).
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
            ended = end_position(@positions.fetch(arrival))
            ended ? @arrivals[ended].cycle : arrival.cycle
          end

          # The position of the first arrival after the wake at +position+ that ends it, or nil.
          def end_position(position)
            ends = @positions_of_kind.fetch(WAKE_ENDS.fetch(@arrivals[position].kind), [])
            ends.bsearch { |at| at > position }
          end

          # The last of the sorted +clocks+ at or before +clock+, or nil.
          def last_at_or_before(clocks, clock)
            past = clocks.bsearch_index { |other| other > clock } || clocks.size
            past.zero? ? nil : clocks[past - 1]
          end

          # The last of the +arrivals+ (sorted by clock) at or before +clock+, or nil.
          def last_arrival_at_or_before(arrivals, clock)
            past = arrivals.bsearch_index { |arrival| arrival.cycle > clock } || arrivals.size
            past.zero? ? nil : arrivals[past - 1]
          end

          # The spans of clock a chip write may be made in: the wakes', the songs started where the
          # game asked, and where the pass's end plays what the pass asked for (among it the game's
          # own sound, which the interpreter plays at the blank after the pass's wakes,
          # Reference::SoundProgram#play_own_sound_before).
          def write_spans
            wakes = @entered_wakes.map { |arrival| [arrival.cycle, span_end(arrival)] }
            wakes + spans_between(:here, :here_returns) + spans_between(:deliver, :deliver_returns)
          end

          # The spans of clock from each arrival of kind +from+ to the next of kind +to+.
          def spans_between(from, to)
            starts = @arrivals.select { |arrival| arrival.kind == from }
            ends = @arrivals.select { |arrival| arrival.kind == to }
            starts.zip(ends).filter_map { |begins, finishes| [begins.cycle, finishes.cycle] if begins && finishes }
          end

          # The clock of a wake's moment, as a Rational, or nil where the run has not got as far as
          # the retrace that ends its frame.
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
          # order. The wake is entered by an interrupt raised no earlier than its moment and no
          # later than the DEADLINE: the first interrupt that plays wakes, raised after the moment.
          def wake_difference(number, wake, moment, arrival)
            named = place_of(number, wake)
            return "#{named} was entered at clock #{arrival.cycle}, #{frame_and_line_of(arrival.cycle)}, before its moment at clock #{moment.round}" if arrival.cycle < moment - resolution(arrival.cycle)

            deadline = deadline_raise(moment)
            return close_wake_difference(named, moment, arrival, deadline) if arrival.kind == :close_wake

            handler = handler_of(arrival)
            raised = handler && last_at_or_before(@ticks, handler.cycle)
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

          # A wake played where the pass ends is in order only where no interrupt that plays wakes
          # was raised between its moment and that arrival.
          #
          # ### A tick raised while the close holds interrupts off
          #
          # The close turns interrupts off as it begins (:close_begins, just after its CLI) and
          # plays the wakes of the frame just ended before it sets the clock. A tick raised after
          # that waits for the
          # close to end: the processor cannot take it, and the close plays the wake sooner than
          # that tick could. So a wake the close plays after such a raise, and before the tick is
          # taken, is in order. The raise must fall inside the close's own stretch, from its
          # beginning to its clock set, and that stretch is held to what its path takes
          # (#close_length_difference), so interrupts turned off earlier, or held off longer, do
          # not hide a late wake.
          def close_wake_difference(named, moment, arrival, deadline)
            return "#{named} was played where the pass ended, at clock #{arrival.cycle}, and no interrupt was left to play it" if deadline.nil?
            return nil if deadline > arrival.cycle
            return nil if raised_inside_close?(deadline, arrival)

            "#{named} was played where the pass ended, at clock #{arrival.cycle}, though the interrupt raised at clock #{deadline} " \
              "(#{frame_and_line_of(deadline)}, #{(deadline - moment).round} cycles after its moment at clock #{moment.round}) could have played it"
          end

          # Whether the tick raised at +raised+ fell inside the interrupts-off stretch of the close
          # that played the wake at +arrival+, and had not been taken when it played it.
          def raised_inside_close?(raised, arrival)
            close = closes.find { |begins, ends| begins.cycle < arrival.cycle && (ends.nil? || arrival.cycle <= ends) } or return false
            taken = tick_of(raised)
            close.first.cycle < raised && (close.last.nil? || raised <= close.last) && (taken.nil? || taken.cycle > arrival.cycle)
          end

          # Each close of a pass, as [its :close_begins arrival, the clock of its clock set, its
          # delivery of what the pass asked for or its end, whichever comes first], or nil for the
          # end where the run stopped inside it. A close whose interrupts played frames beyond the
          # pass's keeps its clock and goes from its frames straight to the delivery.
          CLOSE_STRETCH_ENDS = %i[clock_set deliver close_ends].freeze

          def closes
            @closes ||= (@positions_of_kind[:close_begins] || []).map do |at|
              ends = @arrivals[(at + 1)..].find { |other| CLOSE_STRETCH_ENDS.include?(other.kind) }
              [@arrivals[at], ends&.cycle]
            end
          end

          # The instructions of the close's path from turning interrupts off to its clock set
          # (Runtime::Music.emit_pass_close), which is what that stretch may take besides the
          # wakes themselves: the path with no frame or wake to play, each frame it plays, and
          # each wake around the wake's own routine. None reads a port, and the emulator's clock
          # moves no more than a cycle for each of them, so they bound the cycles.
          CLOSE_PATH_INSTRUCTIONS = 25
          CLOSE_FRAME_INSTRUCTIONS = 10
          CLOSE_WAKE_INSTRUCTIONS = 6

          # A sentence about the first close that held interrupts off for more of its own work
          # than its path takes, or nil.
          def close_length_difference
            closes.each do |begins, ends|
              next unless ends

              spans = @entered_wakes.select { |wake| wake.kind == :close_wake && wake.cycle.between?(begins.cycle, ends) }
              own = ends - begins.cycle - spans.sum { |wake| span_end(wake) - wake.cycle }
              frames = [begins.words.fetch(0, 0) - begins.words.fetch(1, 0), 0].max
              allowed = CLOSE_PATH_INSTRUCTIONS + (CLOSE_FRAME_INSTRUCTIONS * frames) + (CLOSE_WAKE_INSTRUCTIONS * spans.size)
              next if own <= allowed

              return "the pass's close at clock #{begins.cycle} (#{frame_and_line_of(begins.cycle)}) kept interrupts off for #{own} cycles of its own work " \
                     "before it set the clock, more than the #{allowed} its path takes"
            end
            nil
          end

          # The first interrupt that plays wakes, raised after +moment+ by more than the resolution:
          # the first opportunity, whichever way the runtime's counts fall, with no allowance for
          # how late it reads its counter. An interrupt within the resolution of the moment may
          # serve the wake or leave it to the next. A tick found held plays none, so the next one
          # that plays is the opportunity.
          #--
          # A tick that is not the opportunity for one moment is not for any later moment either, so
          # the search for a later moment starts at the tick found for the one before it.
          #++
          def deadline_raise(moment)
            from = @deadline_moment && moment >= @deadline_moment ? @deadline_from : 0
            found = (from...@ticks.size).find { |at| @ticks[at] - resolution(@ticks[at]) > moment && !held_tick?(@ticks[at]) }
            @deadline_moment = moment
            @deadline_from = found || @ticks.size
            found && @ticks[found]
          end

          # How finely the runtime can know the time: the counter's count is whole, so its read is a
          # count out; the count the chip is set to is a whole number, which is off the frame's
          # eighth by its rounding, for each frame since the clock was set; the clock counts in
          # whole units, a tick being a whole number of them, so the ticks of a frame lose up to a
          # unit each (the frame's last tick makes it up).
          def resolution(raised) = @resolutions[raised] ||= resolution_at(raised)

          def resolution_at(raised)
            set = last_clock_set_before(raised) or return 0
            (@counter.cycles * (1 + (@counter.rounding * Rational(raised - set.cycle, frame_cycles).ceil))) + (@counter.unit_cycles * @counter.ticks_a_frame) + latch_delay_before(set)
          end

          def last_clock_set_before(clock)
            past = @clock_sets.bsearch_index { |set| set.cycle >= clock } || @clock_sets.size
            past.zero? ? nil : @clock_sets[past - 1]
          end

          # How many cycles a frame is: the console's own (given), or as the retraces say.
          def frame_cycles = @frame_cycles || Rational(@retraces.last - @retraces.first, @retraces.size - 1)

          # The arrival at the player's interrupt routine that was last reached at or before
          # +arrival+.
          def handler_of(arrival) = last_arrival_at_or_before(@tick_arrivals, arrival.cycle)

          # The arrival at the player's interrupt routine that took the interrupt raised at
          # +raised+.
          def tick_of(raised) = @tick_arrivals.bsearch { |arrival| arrival.cycle >= raised }

          def held_tick?(raised)
            tick = tick_of(raised)
            !tick.nil? && tick.words[0].zero? && !tick.words[1].zero?
          end

          def interrupt_difference(named, raised, arrival)
            tick = tick_of(raised)
            return "#{named}: the interrupt raised at clock #{raised} (#{frame_and_line_of(raised)}) was never taken" unless tick

            following = @ticks.bsearch { |clock| clock > raised }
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
