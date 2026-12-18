# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # Where a Genesis cartridge's sound program on the Z80 entered each wake of a sound driver's
        # timer, held to the timer's own overflows as the emulator logged them
        # (Core#take_timer_overflows) and to the order the two processors reached their routines in.
        # The wakes of the plan (TimerBSchedule) say when each is due; the log says when the chip's
        # second timer ran out for it, and each wake is held to its own logged overflow, not to a
        # computed period. Each overflow is held to its wake's moment: not before it, and less
        # than a
        # tick after it, with the allowance of +first_early_by+ and +first_late_by+ on the first
        # (see
        # #initialize) and none on any other.
        #
        # ### The rules
        #
        # * The first overflow is not more than +first_early_by+ before wake 1's moment (the timer's
        #   prescaler runs through a load, so the first period can be that short) and less than a
        #   tick and +first_late_by+ after it.
        # * Every later overflow is exactly where the plan's rate puts it counted from the first:
        # the
        #   wake's moment less wake 1's, with +first_early_by+ more, taken up to the next whole tick
        #   after the first overflow. Every tick of the chip's timer is the same length after the
        #   first, and the chip logs on its samples, so there is nothing to allow.
        # * Wake n is entered after its own overflow and before the overflow of wake n + 1, or it is
        # entered
        #   by blank work (the Z80's work for a blank, where it plays what the blank left due),
        # after the
        #   blank's arrival and still before the overflow of wake n + 1.
        # * Blank work begins after the blank's arrival and after every wake whose moment is before
        # the
        #   blank has returned (or the blank work enters it), and before any other wake is entered.
        # * Each batch of requests the 68000 puts in the Z80's ring is taken inside the first wake
        #   entered after it was put there (a batch is a pass's requests; a wake takes every batch
        #   put there before it was entered, oldest first).
        # * Every write that starts or lets go of a note, or sets the loudness of a PSG voice, is
        # made
        #   inside a wake or inside blank work (#key_write_difference).
        #
        # Each finding is a sentence naming the wake or the write and the two clocks it is held
        # between.
        class Z80WakeOrder
          # A point the Z80 reached: its +kind+ (:wake entered, :wake_returns, :blank_work,
          # :blank_work_returns, :batch_taken)
          # and the console's clock there.
          Arrival = Data.define(:kind, :cycle)

          # The write that loaded the timer for the first wake, as the log has it: the clock it
          # began
          # and ended at (the memory write of the Z80's store is its last three T-states) and the
          # ticks
          # it was loaded for.
          TimerLoad = Data.define(:write_begins, :write_ends, :ticks)

          # One blank of the 68000: the +moment+ it is due at on the plan's clock, and the clock the
          # 68000
          # +arrival+ at it was made at.
          Blank = Data.define(:moment, :arrival)

          # The register of the FM chip that starts and lets go notes, and the bits of a byte to the
          # PSG
          # that make it a latch of a voice's loudness.
          FM_KEY_REGISTER = 0x28
          PSG_VOLUME_LATCH = 0x90

          # +entered_early_by+ is how many cycles before its logged overflow a wake may be entered.
          # The core runs the chip in whole samples (1008 cycles), so a flag can be read a little
          # before the clock the overflow is logged at; the default is none.
          #
          # +first_early_by+ and +first_late_by+ bound the first overflow alone; both default to
          # none. The chip's Timer B counts the wraps of a divide-by-16 prescaler (the chip's sample
          # divided by 16) that keeps running through a load (Nuked-OPN2, the die-traced model:
          # OPN2_DoTimerB's timer_b_subcnt is only ever cleared by its own wrap), so the first
          # period
          # after a load is up to fifteen samples short, and the chip locks the load on a sample of
          # its own (timer_b_load_lock), so the first overflow is up to a sample after the count
          # puts
          # it. +first_early_by+ is the first and +first_late_by+ the second and whatever else the
          # caller can count that the start of the timer is late by.
          # +batches+ are the clocks the 68000 finished putting each batch of requests in the Z80's
          # ring at, oldest first.
          # +timer_load+ (a TimerLoad) is the write that loaded the timer for wake 1, where the log
          # has
          # it: the first overflow is then held to the write, at the ticks it was loaded for, less
          # +first_early_by+ and plus +landing_by+ (the chip's sample, which the first overflow
          # lands on).
          # +moments+ are the clock each wake is due at, wake 1 first. +overflows+ are the clocks
          # the
          # timer ran out at, in the order they came, one for each wake (wake n is overflow n).
          # +arrivals+
          # are the Z80's (Arrival) and +blanks+ the 68000's (Blank), oldest first. +records_missed+
          # is how
          # many records the emulator had no room to keep: the order cannot be read then.
          def initialize(moments:, overflows:, arrivals:, blanks:, tick_cycles: TimerBSchedule::TICK_CYCLES,
                         records_missed: 0, entered_early_by: 0, first_early_by: 0, first_late_by: 0, batches: [], timer_load: nil, landing_by: 0)
            @moments = moments
            @overflows = overflows
            @arrivals = arrivals
            @blanks = blanks
            @tick = tick_cycles
            @records_missed = records_missed
            @entered_early_by = entered_early_by
            @first_early_by = first_early_by
            @first_late_by = first_late_by
            @timer_load = timer_load
            @landing_by = landing_by
            @batches = batches
            @batches_taken = arrivals.select { |arrival| arrival.kind == :batch_taken }.map(&:cycle)
            @entries = arrivals.select { |arrival| arrival.kind == :wake }.map(&:cycle)
            @wake_spans = spans_of(:wake, :wake_returns)
            @blank_work = spans_of(:blank_work, :blank_work_returns)
          end

          # The order of a run's Z80 as the emulator logged it (HeadlessRun::Z80Log: +arrivals+,
          # +overflows+, +records_missed+), held to +wake_moments+, the console's clock at each wake
          # the interpreter played, wake 1 first, and to +blanks+ (Blank) for a program that does
          # work for a blank. The last overflow may be one whose wake the run ended before, so it is
          # left out. A program with no blank work in its log is held to no blank's, since it has
          # none to hold.
          def self.for_log(log, wake_moments:, blanks: [], batches: [])
            kept = [log.overflows.size - 1, wake_moments.size].min
            blank_work = log.arrivals.any? { |arrival| arrival.kind == :blank_work }
            new(moments: wake_moments.first(kept), overflows: log.overflows.first(kept), arrivals: log.arrivals,
                timer_load: timer_load_of(log), landing_by: Runtime::ClockDriver::CHIP_SAMPLE_CYCLES,
                blanks: blank_work ? blanks : [], records_missed: log.records_missed, batches: batches,
                entered_early_by: Runtime::ClockDriver::CHIP_SAMPLE_CYCLES,
                first_early_by: Runtime::ClockDriver::FIRST_EARLY_CYCLES, first_late_by: Runtime::ClockDriver::START_LATE_CYCLES)
          end

          def self.timer_load_of(log)
            ends = log.timer_loaded_at or return nil
            return nil unless log.start

            memory_write = Runtime::ClockDriver::Z80_MEMORY_WRITE_TSTATES * Runtime::ClockDriver::CYCLES_A_TSTATE
            TimerLoad.new(write_begins: ends - memory_write, write_ends: ends, ticks: log.start.first_ticks)
          end

          # A sentence about the first rule a wake or a blank's work breaks, or nil.
          def difference
            return "the emulator dropped #{@records_missed} records of the run, which is too many to read its order" if @records_missed.positive?

            overflow_difference || entry_difference || blank_work_difference || batch_difference
          end

          # A sentence about the first write that starts or lets go of a note, or sets a PSG voice's
          # loudness, outside every wake and every blank work, or nil. +writes+ are [chip, register,
          # value,
          # clock] (Core#take_sound_writes(timed: true)). Writes before +starts+ are not the
          # program's:
          # the chips are silenced before its first wake.
          def key_write_difference(writes, starts: 0)
            spans = @wake_spans + @blank_work
            writes.each do |chip, register, value, clock|
              next if clock < starts

              keyed = chip == :fm ? register == FM_KEY_REGISTER : (value & PSG_VOLUME_LATCH) == PSG_VOLUME_LATCH
              next unless keyed
              next if spans.any? { |from, to| clock.between?(from, to) }

              what = chip == :fm ? "a note of the FM chip was started or let go" : "a voice of the PSG had its loudness set"
              return "#{what} at clock #{clock.round} (value $#{value.to_s(16).upcase}), outside every wake and every blank work of the sound program"
            end
            nil
          end

          private

          # The [begin, end] clocks of each run that begins with +opening+ and ends at the next
          # +closing+; a
          # run the Z80 never left ends at the last arrival.
          def spans_of(opening, closing)
            @arrivals.each_index.filter_map do |at|
              next unless @arrivals[at].kind == opening

              ended = ((at + 1)...@arrivals.size).find { |later| @arrivals[later].kind == closing }
              [@arrivals[at].cycle, (ended ? @arrivals[ended] : @arrivals.last).cycle]
            end
          end

          def wake_name(index) = "wake #{index + 1} (due at clock #{@moments[index].round})"

          def overflow_difference
            first = @overflows.first or return nil
            start = @moments.first or return nil
            if first < start - @first_early_by
              return "the timer ran out for #{wake_name(0)} at clock #{first.round}, #{(start - first).round} before its moment, " \
                     "which is more than the #{@first_early_by} the prescaler can make it early by"
            end
            if first >= start + @tick + @first_late_by
              return "the timer ran out for #{wake_name(0)} at clock #{first.round}, #{(first - start).round} after its moment, " \
                     "which is a whole tick (#{@tick}) and #{@first_late_by} or more"
            end

            if @timer_load
              nominal = @timer_load.ticks * @tick
              earliest = @timer_load.write_begins + nominal - @first_early_by
              latest = @timer_load.write_ends + nominal + @landing_by
              unless first.between?(earliest, latest)
                return "the timer ran out for #{wake_name(0)} at clock #{first.round}, which is not within #{@first_early_by} before " \
                       "and #{@landing_by} after #{@timer_load.ticks} ticks from the write that loaded it (clocks " \
                       "#{@timer_load.write_begins.round} to #{@timer_load.write_ends.round})"
              end
            end

            @overflows.each_with_index.drop(1).each do |overflow, index|
              due = @moments[index] or break
              ticks = ((Rational(due - start) + @first_early_by) / @tick).ceil
              expected = first + (ticks * @tick)
              next if overflow == expected

              return "the timer ran out for #{wake_name(index)} at clock #{overflow.round}, but the plan's rate counted from the first " \
                     "overflow puts it at clock #{expected.round} (#{(overflow - expected).round} off)"
            end
            nil
          end

          # The first batch that was not taken inside the first wake entered after it was put in the
          # ring, or nil. A batch put in after the run's last wake was entered has nothing to be
          # held to.
          def batch_difference
            @batches.each_with_index do |put_in, at|
              wake = @wake_spans.find { |entered, _| entered > put_in } or next
              taken = @batches_taken[at]
              name = "batch #{at + 1} (put in the ring at clock #{put_in.round})"
              if taken.nil?
                return "#{name} was not taken by the wake entered at clock #{wake.first.round}"
              elsif !taken.between?(wake.first, wake.last)
                return "#{name} was taken at clock #{taken.round}, outside the first wake entered after it (clocks #{wake.first.round} to #{wake.last.round})"
              end
            end
            nil
          end

          def inside_blank_work?(cycle) = @blank_work.any? { |from, to| cycle.between?(from, to) }

          # The [begin, end] clocks of the blank work for blank number +at+ (from 0): the first work
          # that begins after that blank's arrival and before the next blank's, or nil.
          def work_for(at)
            from = @blanks[at].arrival
            upto = @blanks[at + 1]&.arrival || Float::INFINITY
            @blank_work.find { |start, _| start >= from && start < upto }
          end

          def run_end = [@arrivals.last&.cycle, @overflows.last].compact.max

          def entry_difference
            @moments.each_index do |index|
              next_overflow = @overflows[index + 1]
              entered = @entries[index]
              unless entered
                if next_overflow
                  return "#{wake_name(index)} was never entered, though the timer ran out again at clock #{next_overflow.round}"
                end
                if run_end && @moments[index] < run_end
                  return "#{wake_name(index)} was never entered, though the run went on to clock #{run_end.round}"
                end

                next
              end
              by_blank_work = inside_blank_work?(entered)
              found = by_blank_work ? entered_by_blank_work_difference(index, entered) : entered_difference(index, entered)
              return found if found
              next unless next_overflow && entered >= next_overflow

              return "#{wake_name(index)} was entered at clock #{entered.round}, #{(entered - next_overflow).round} after the timer ran out " \
                     "again for wake #{index + 2} (clock #{next_overflow.round})"
            end
            nil
          end

          def entered_difference(index, entered)
            own = @overflows[index] or return nil
            return nil if entered + @entered_early_by >= own

            "#{wake_name(index)} was entered at clock #{entered.round}, #{(own - entered).round} before the timer ran out for it (clock #{own.round})"
          end

          # Entered by blank work: only a wake due before that blank (the catch-up the work makes),
          # never one due at or after it, which waits for its own overflow.
          def entered_by_blank_work_difference(index, entered)
            at = @blanks.each_index.find { |each| (work = work_for(each)) && entered.between?(*work) }
            return nil unless at

            blank = @blanks[at]
            return nil if @moments[index] < blank.moment

            "#{wake_name(index)} was entered by the work for blank #{at + 1} (due at clock #{blank.moment.round}), " \
              "though the wake is due at or after that blank"
          end

          def blank_work_difference
            paired = @blanks.each_index.filter_map { |at| work_for(at) }
            @blanks.each_with_index do |blank, at|
              name = "blank #{at + 1} (due at clock #{blank.moment.round})"
              work = work_for(at) || (return no_work_sentence(name, blank, paired, at))
              found = wakes_before_difference(name, blank, work.first, work.last) ||
                      wakes_after_difference(name, blank, work.first)
              return found if found
            end
            nil
          end

          # A blank with no work after its arrival: work that began before the arrival is named
          # as such, where there is none at all the blank is named.
          def no_work_sentence(name, blank, paired, at)
            floor = at.zero? ? -Float::INFINITY : @blanks[at - 1].arrival
            early = @blank_work.reverse.find { |start, to| !paired.include?([start, to]) && start < blank.arrival && start >= floor }
            if early
              return "the blank work for #{name} began at clock #{early.first.round}, #{(blank.arrival - early.first).round} " \
                     "before the blank's arrival (clock #{blank.arrival.round})"
            end

            "#{name} had no blank work after its arrival (clock #{blank.arrival.round})"
          end

          # Every wake due before the blank has returned before the work begins, or is entered by
          # the work.
          def wakes_before_difference(name, blank, from, to)
            @moments.each_index do |index|
              next unless @moments[index] < blank.moment

              entered = @entries[index]
              span = @wake_spans[index]
              if entered.nil? || entered > to
                return "the blank work for #{name} began at clock #{from.round}, before #{wake_name(index)} was entered" if entered.nil? || entered > from
              elsif entered < from && span && span.last > from
                return "the blank work for #{name} began at clock #{from.round}, before #{wake_name(index)} had returned (clock #{span.last.round})"
              end
            end
            nil
          end

          # No wake due at or after the blank is entered, outside blank work, before the work
          # begins.
          def wakes_after_difference(name, blank, from)
            @moments.each_index do |index|
              next unless @moments[index] >= blank.moment

              entered = @entries[index] or next
              next if inside_blank_work?(entered) || entered >= from

              return "#{wake_name(index)} was entered at clock #{entered.round}, #{(from - entered).round} before the blank work for #{name} began (clock #{from.round})"
            end
            nil
          end
        end
      end
    end
  end
end
