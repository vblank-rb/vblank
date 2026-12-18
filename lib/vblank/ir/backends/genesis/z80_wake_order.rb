# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # Where a Genesis cartridge's sound program on the Z80 entered each wake of a sound driver's
        # timer, held to the timer's own overflows as the emulator logged them
        # (Core#take_timer_overflows) and to the order the two processors reached their routines in.
        # The wakes of the plan (TimerBSchedule) say when each is due; the log says when the chip's
        # second timer ran out for it, and each wake is held to its own logged overflow.
        #
        # ### The rules
        #
        # * Every overflow comes at or after its wake's moment, and less than a tick and +late_by+
        #   after it (+late_by+ is what the start of the clock can be late by: the chip's sample,
        #   the Z80's look at the timer and the handoffs between the processors, counted in
        #   Runtime::ClockDriver::START_LATE_CYCLES). None is allowed to come early, the first
        #   included.
        # * Every overflow after the first is where the plan's rate puts it counted from the first:
        #   the wake's moment less wake 1's, with the cycles the first overflow fell past its own
        #   moment (+first_remainder+) taken off, up to the next whole tick after the first
        #   overflow. Every tick of the chip's timer is the same length, and the chip logs on its
        #   samples, so there is nothing to allow.
        # * Wake n is entered after its own overflow and before the overflow of wake n + 1, or it is
        #   entered by blank work (the Z80's work for a blank, where it plays what the blank left
        #   due), after the blank's arrival and still before the overflow of wake n + 1.
        # * Blank work begins after the blank's arrival and after every wake whose moment is before
        #   the blank has returned (or the blank work enters it), and before any other wake is
        #   entered.
        # * Each batch of requests the 68000 puts in the Z80's ring (a pass's requests) is taken
        #   inside the first wake due at or after the blank that ends its pass, as the interpreter
        #   picks them up (Reference::SoundProgram#pick_up_before). A batch put in after that wake
        #   was entered is named as put in too late.
        # * Every write that starts or lets go of a note, or sets the loudness of a PSG voice, is
        #   made inside a wake or inside blank work (#key_write_difference).
        # * Every entry the Z80 makes in the sound log is made inside a wake or inside blank work.
        #
        # Each finding is a sentence naming the wake or the write and the two clocks it is held
        # between.
        class Z80WakeOrder
          # A point the Z80 reached: its +kind+ (:wake entered, :wake_returns, :blank_work,
          # :blank_work_returns, :batch_taken, :log_entry) and the console's clock there.
          Arrival = Data.define(:kind, :cycle)

          # One blank of the 68000: the +moment+ it is due at on the plan's clock, and the clock the
          # 68000 +arrival+ at it was made at.
          Blank = Data.define(:moment, :arrival)

          # A batch of requests in the Z80's ring: the number of the blank that ends the pass it is
          # of (+tag+), that blank's +moment+ on the console's clock, and the clock the 68000 had
          # put it in the ring at (+put_in+).
          Batch = Data.define(:tag, :moment, :put_in)

          # The register of the FM chip that starts and lets go notes, and the bits of a byte to the
          # PSG that make it a latch of a voice's loudness.
          FM_KEY_REGISTER = 0x28
          PSG_VOLUME_LATCH = 0x90

          # +entered_early_by+ is how many cycles before its logged overflow a wake may be entered.
          # The core runs the chip in whole samples (1008 cycles), so a flag can be read a little
          # before the clock the overflow is logged at; the default is none.
          #
          # +late_by+ is how far past a tick after its moment an overflow can come (see the rules);
          # the default is none. +first_remainder+ is the cycles the first overflow falls past wake
          # 1's moment as the Z80 counted it, where the log has it: the later overflows are then
          # held to the plan's rate from it, and where it is nil they are not.
          # +batches+ (Batch) are the batches of requests the 68000 put in the Z80's ring, oldest
          # first, as the ring holds them.
          # +moments+ are the clock each wake is due at, wake 1 first. +overflows+ are the clocks
          # the timer ran out at, in the order they came, one for each wake (wake n is overflow n).
          # +arrivals+ are the Z80's (Arrival) and +blanks+ the 68000's (Blank), oldest first.
          # +records_missed+ is how many records the emulator had no room to keep: the order cannot
          # be read then.
          def initialize(moments:, overflows:, arrivals:, blanks:, tick_cycles: TimerBSchedule::TICK_CYCLES,
                         records_missed: 0, entered_early_by: 0, late_by: 0, first_remainder: nil, batches: [])
            @moments = moments
            @overflows = overflows
            @arrivals = arrivals
            @blanks = blanks
            @tick = tick_cycles
            @records_missed = records_missed
            @entered_early_by = entered_early_by
            @late_by = late_by
            @first_remainder = first_remainder
            @batches = batches
            @batches_taken = arrivals.select { |arrival| arrival.kind == :batch_taken }.map(&:cycle)
            @entries = arrivals.select { |arrival| arrival.kind == :wake }.map(&:cycle)
            @wake_spans = spans_of(:wake, :wake_returns)
            @blank_work = spans_of(:blank_work, :blank_work_returns)
            @log_entries = arrivals.select { |arrival| arrival.kind == :log_entry }.map(&:cycle)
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
                blanks: blank_work ? blanks : [], records_missed: log.records_missed, batches: batches,
                entered_early_by: Runtime::ClockDriver::CHIP_SAMPLE_CYCLES, late_by: Runtime::ClockDriver::START_LATE_CYCLES,
                first_remainder: log.start&.first_remainder)
          end

          # A sentence about the first rule a wake or a blank's work breaks, or nil.
          def difference
            return "the emulator dropped #{@records_missed} records of the run, which is too many to read its order" if @records_missed.positive?

            overflow_difference || entry_difference || blank_work_difference || batch_difference || log_entry_difference
          end

          # The most cycles after its wake's overflow a PSG voice's loudness write may be made: the
          # 95th percentile of the same write in the retail sound driver Compile wrote for a game on
          # this console (its Z80 routine at $0436 of the program), measured
          # in Genesis Plus GX over the title tune's frames 894 to 1500 from power-on with no button
          # pressed, 1661 writes in 552 ticks of 287.7 lines: how long after Timer B's overflow (as
          # Core#take_timer_overflows logs it) each latch of a voice's loudness was written.
          PSG_VOLUME_LATE_BY_MOST = 179_862

          # The same measure for a write to the FM chip's key register (register $28, which starts
          # and lets go of a note): 202 writes of that run.
          FM_KEY_LATE_BY_MOST = 277_287

          # A write that starts or lets go of a note or sets a PSG voice's loudness: +kind+ is
          # :psg_volume or :fm_key, +clock+ when it was made and +late_by+ the cycles after the
          # latest overflow at or before it.
          KeyWrite = Data.define(:kind, :clock, :late_by)

          # Each such write (KeyWrite) made at or after the first overflow and at or after +starts+,
          # in the order made, with how long after its wake's overflow it was. +writes+ are as for
          # #key_write_difference.
          def key_write_lateness(writes, starts: 0)
            writes.filter_map do |chip, register, value, clock|
              kind = if chip == :fm
                       :fm_key if register == FM_KEY_REGISTER
                     elsif (value & PSG_VOLUME_LATCH) == PSG_VOLUME_LATCH
                       :psg_volume
                     end
              next unless kind && clock >= starts

              overflow = @overflows.reverse_each.find { |at| at <= clock } or next
              KeyWrite.new(kind: kind, clock: clock, late_by: clock - overflow)
            end
          end

          # A sentence about the first key write made later than the retail driver makes it
          # (PSG_VOLUME_LATE_BY_MOST, FM_KEY_LATE_BY_MOST) after its wake's overflow, or nil.
          def key_write_lateness_difference(writes, starts: 0)
            most = {psg_volume: PSG_VOLUME_LATE_BY_MOST, fm_key: FM_KEY_LATE_BY_MOST}
            late = key_write_lateness(writes, starts: starts).find { |write| write.late_by > most.fetch(write.kind) }
            return unless late

            "a #{late.kind == :fm_key ? "note of the FM chip was started or let go" : "voice of the PSG had its loudness set"} at clock " \
              "#{late.clock.round}, #{late.late_by.round} cycles after its wake's overflow, over the #{most.fetch(late.kind)} the retail sound driver takes"
          end

          # A sentence about the first write that starts or lets go of a note, or sets a PSG voice's
          # loudness, outside every wake and every blank work, or nil. +writes+ are [chip, register,
          # value, clock] (Core#take_sound_writes(timed: true)). Writes before +starts+ are not the
          # program's: the chips are silenced before its first wake.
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
          # +closing+; a run the Z80 never left ends at the last arrival.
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

            @overflows.each_with_index do |overflow, index|
              due = @moments[index] or break
              if overflow < due
                return "the timer ran out for #{wake_name(index)} at clock #{overflow.round}, #{(due - overflow).round} before its moment"
              end
              if overflow >= due + @tick + @late_by
                return "the timer ran out for #{wake_name(index)} at clock #{overflow.round}, #{(overflow - due).round} after its moment, " \
                       "which is a whole tick (#{@tick}) and #{@late_by} or more"
              end
              next if index.zero? || @first_remainder.nil?

              expected = expected_overflows(Rational(due - start), first)
              next if expected.include?(overflow)

              return "the timer ran out for #{wake_name(index)} at clock #{overflow.round}, but the plan's rate counted from the first " \
                     "overflow puts it at clock #{expected.first.round} (#{(overflow - expected.first).round} off)"
            end
            nil
          end

          # Where the plan's rate puts an overflow whose wake is +gap+ cycles after wake 1's, as the
          # clocks the overflow can be at: the ticks that reach the wake from the first overflow's
          # place, taken up to a whole tick. The Z80 counts in whole cycles and the interpreter's
          # moments can have a part of a cycle, so a wake that falls within a cycle of the end of a
          # tick can be counted into the tick after.
          def expected_overflows(gap, first)
            ticks = (gap - @first_remainder) / @tick
            whole = ticks.ceil
            counts = [whole]
            counts << whole + 1 if ((whole - ticks) * @tick) < 1
            counts.map { |count| first + (count * @tick) }
          end

          # The first batch that was not taken inside the first wake due at or after the blank that
          # ends its pass, or nil. The ring is read oldest first, so the n-th batch is the n-th
          # taken. A batch whose blank has no wake after it in the run has nothing to be held to.
          def batch_difference
            @batches.each_with_index do |batch, at|
              index = @moments.index { |moment| moment >= batch.moment } or next
              span = @wake_spans[index] or next
              name = "batch #{at + 1} (blank #{batch.tag}, put in the ring at clock #{batch.put_in.round})"
              wake = "wake #{index + 1} (clocks #{span.first.round} to #{span.last.round})"
              taken = @batches_taken[at]
              if batch.put_in > span.first
                return "#{name} was put in the ring after #{wake}, the first due at or after its blank, was entered"
              elsif taken.nil?
                return "#{name} was not taken by #{wake}, the first due at or after its blank"
              elsif !taken.between?(span.first, span.last)
                return "#{name} was taken at clock #{taken.round}, outside #{wake}, the first due at or after its blank"
              end
            end
            nil
          end

          # The first entry of the sound log made outside every wake and every blank work, or nil.
          def log_entry_difference
            spans = @wake_spans + @blank_work
            @log_entries.each_with_index do |clock, at|
              next if spans.any? { |from, to| clock.between?(from, to) }

              return "entry #{at + 1} of the Z80's sound log was made at clock #{clock.round}, outside every wake and every blank work of the sound program"
            end
            nil
          end

          def inside_blank_work?(cycle)
 = @blank_work.any? { |from, to| cycle.between?(from, to) }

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

          # A blank with no work after its arrival: work that began before the arrival is named as
          # such, where there is none at all the blank is named.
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
