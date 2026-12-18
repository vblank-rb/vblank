# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # The numbers the Z80 loads into the FM chip's second timer (Timer B) so that it runs out
        # just after
        # each wake of a sound driver, however the driver's rate falls against the timer's steps.
        #
        # Timer B counts ticks of 16 samples of the chip (each sample 144 cycles of the chip's
        # clock, a
        # seventh of the master clock): TICK_CYCLES of the console's count. It is loaded with a
        # number N and
        # runs out after 256 - N ticks (YM2612 notes at plutiedev.com), then loads itself again with
        # the same
        # number, so a wake's gap is always a whole number of ticks. A driver's rate is not: 60
        # wakes a
        # second is 55 ticks and a half. So the count is changed from wake to wake, a tick longer or
        # shorter,
        # and that is this class: for wake n, the fewest ticks that bring the overflow to the wake's
        # moment
        # or past it, counted from the overflow before.
        #
        # An overflow is therefore never before its wake, and less than a tick after it (the
        # lateness of
        # one wake is taken off the next count, so it never adds up). A rate that is a whole number
        # of ticks
        # is the same count every wake. The first count is cut to reach the first wake from where
        # the timer
        # started.
        #
        # Moments are the console's master clock count, from power-on, and exact (Rational): the
        # 68000's
        # runtime counts the same in whole units of a line, with the denominator held as
        # Runtime::Wakes holds
        # it (MOST_UNITS), so that is what #for_plan gives.
        class TimerBSchedule
          # Master clock cycles in one tick of Timer B: 16 samples of 144 cycles of the chip's
          # clock, which
          # is a seventh of the master clock.
          TICK_CYCLES = 16 * 144 * 7

          # The most ticks the timer counts: its number is 8 bits, 256 - N ticks for N from 0 to
          # 255.
          MOST_TICKS = 256

          # One run-out of the timer: for wake +wake+ (from 1), the +ticks+ it was loaded for and
          # the moment
          # +at+ it runs out.
          Overflow = Data.define(:wake, :ticks, :at)

          attr_reader :period, :first_wake, :started_at

          # +period+ is how far apart the wakes are and +first_wake+ the moment of the first, in
          # master
          # clock cycles; +started_at+ the moment the timer was loaded for the first count.
          def initialize(period:, first_wake:, started_at: 0)
            @period = Rational(period)
            @first_wake = Rational(first_wake)
            @started_at = Rational(started_at)
            refuse_unreachable_rate!
            refuse_unreachable_first_wake!
          end

          # The plan's wakes (IR::Backends::SoundWakePlan), counted as the 68000's runtime counts
          # them: the
          # period in whole units of a line, and the first wake in the same units after the first
          # frame.
          def self.for_plan(plan, cycles_a_line:, cycles_a_frame:)
            period = Rational((plan.wake * plan.units).round, plan.units) * cycles_a_line
            first_line = plan.first + Rational(cycles_a_frame, cycles_a_line)
            first = Rational((first_line * plan.units).round, plan.units) * cycles_a_line
            new(period: period, first_wake: first)
          end

          # The number to load into the chip's register $26 for a count of +ticks+.
          def self.register_value(ticks) = MOST_TICKS - ticks

          # The ticks every wake is loaded for, if they are all the same (the rate is a whole number
          # of
          # ticks and the first count is that long), or nil.
          def constant_ticks
            ticks = period / TICK_CYCLES
            return nil unless ticks.denominator == 1 && first_wake - started_at == period

            ticks.to_i
          end

          # Each run-out in turn, wake 1 on, for as long as it is asked for.
          def overflows
            Enumerator.new do |yielder|
              at = started_at
              wake = first_wake
              number = 1
              loop do
                ticks = ((wake - at) / TICK_CYCLES).ceil
                at += ticks * TICK_CYCLES
                yielder << Overflow.new(wake: number, ticks: ticks, at: at)
                wake += period
                number += 1
              end
            end
          end

          private

          def refuse_unreachable_rate!
            if period < TICK_CYCLES
              raise BuildError, "The sound driver's wakes come too fast for the Sega Genesis. Its sound chip's timer " \
                                "can wake the sound program once in #{TICK_CYCLES} cycles at the most. " \
                                "Name a lower interrupts_per_second."
            end
            return unless period > MOST_TICKS * TICK_CYCLES

            raise BuildError, "The sound driver's wakes come too slow for the Sega Genesis. Its sound chip's timer " \
                              "counts #{MOST_TICKS} ticks of #{TICK_CYCLES} cycles at the most. " \
                              "Name a higher interrupts_per_second."
          end

          def refuse_unreachable_first_wake!
            ticks = ((first_wake - started_at) / TICK_CYCLES).ceil
            return if ticks.between?(1, MOST_TICKS)

            raise BuildError, "The sound driver's first wake is not between one tick and #{MOST_TICKS} ticks after " \
                              "the timer starts, which is all its timer can wait. Name a first_wake_at nearer the start."
          end
        end
      end
    end
  end
end
