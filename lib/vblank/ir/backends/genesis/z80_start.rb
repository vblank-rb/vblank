# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # Where the Z80 of a game built with the clock driver (Runtime::ClockDriver) loaded the
        # timer for its first wake, held to what the hardware and the counted instruction lengths
        # fix, against the interpreter's first wake.
        #
        # * The write that loads the timer is no sooner after the 68000's go-ahead than the lengths
        #   of the instructions between say, and less than the bus's release, the Z80's restart and
        #   the look of its wait later (Runtime::ClockDriver::START_WINDOW_CYCLES): a start a tick
        #   late is outside it.
        # * The count it loaded is the one its own count of the time since the blank gives: the
        #   ticks from the write to the first wake's moment, taken up to a whole tick
        #   (Runtime::ClockDriver.counted_write_clock). One tick more or less is named.
        #
        # Each finding is a sentence naming the two clocks it is held between.
        class Z80Start
          # What the run logged of the start: the clock of the 68000's go-ahead (+line_seen+), of
          # the
          # end of the write that loads the timer (+write_end+), of the interpreter's blank 1 on the
          # console's clock (+blank_arrival+) and its first wake's moment on it (+first_moment+),
          # the counter's byte the 68000 left for the Z80 (+counter_byte+), how many ticks the
          # Z80's loop over the lines gave beyond the frame's (+loop_ticks+), and the ticks it
          # loaded (+first_ticks+).
          Facts = Data.define(:line_seen, :write_end, :blank_arrival, :first_moment, :counter_byte, :loop_ticks, :first_ticks)

          def initialize(facts, driver: Runtime::ClockDriver)
            @facts = facts
            @driver = driver
          end

          # A sentence about the first rule the start breaks, or nil.
          def difference = window_difference || count_difference

          private

          def window_difference
            least = @facts.line_seen + (@driver::M68K_STORE_CYCLES * 7) + (counted_z80_cycles)
            most = least + @driver::START_WINDOW_CYCLES
            return nil if @facts.write_end >= least && @facts.write_end < most

            "the Z80 loaded the timer at clock #{@facts.write_end.round}, which is #{(@facts.write_end - least).round} " \
              "from the earliest the instruction lengths allow after the 68000's go-ahead (clock #{@facts.line_seen.round}), " \
              "and more than the #{@driver::START_WINDOW_CYCLES} the release and the look of its wait can add"
          end

          def count_difference
            counted = @driver.counted_write_clock(@facts.blank_arrival, @facts.counter_byte, @facts.loop_ticks)
            expected = ((@facts.first_moment - counted) / Rational(Genesis::TimerBSchedule::TICK_CYCLES)).ceil
            return nil if @facts.first_ticks == expected

            "the Z80 loaded the timer for #{@facts.first_ticks} ticks, where the time it counted since the blank " \
              "(clock #{counted.round}) and the first wake's moment (clock #{@facts.first_moment.round}) give #{expected}"
          end

          def counted_z80_cycles
            lines = @driver.lines_since_blank(@facts.counter_byte)
            ((@driver::START_TSTATES + (lines * @driver::LOOP_TSTATES) + (@facts.loop_ticks * @driver::TICK_TURN_EXTRA_TSTATES)) *
              @driver::CYCLES_A_TSTATE)
          end
        end
      end
    end
  end
end
