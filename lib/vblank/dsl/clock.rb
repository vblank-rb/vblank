# frozen_string_literal: true

module VBlank
  module DSL
    # The date and time
    #
    # The date and time, as the clock a cartridge carries keeps them. Builder#clock hands one
    # back, and each reading is a Value like any variable's.
    #
    # ```ruby
    # now = clock
    # if now.present? && now.set?
    #   draw_number now.hour, 40, 60, :white, digits: 2
    # else
    #   draw_text "set the clock", :center, 70, :white
    # end
    # ```
    #
    # Every reading in one pass of the game loop is of the same moment, so a minute cannot turn
    # over between reading the minute and the second.
    #--
    # Where a build has no clock to read yet, it answers as a cartridge without one (see IR::Clock).
    #++
    class Clock
      def initialize(builder)
        @builder = builder
      end

      # The hour, 0 to 23.
      def hour = reading(:hour)

      # The minute, 0 to 59.
      def minute = reading(:minute)

      # The second, 0 to 59.
      def second = reading(:second)

      # The year as it is written: 2026.
      def year = reading(:year)

      # The month, 1 for January to 12.
      def month = reading(:month)

      # The day of the month, 1 to 31.
      def day = reading(:day)

      # The day of the week, 0 for Sunday to 6 for Saturday.
      def weekday = reading(:weekday)

      # Whether this cartridge has a clock at all — false on most emulators unless they are told
      # it has one. Every reading above is 0 when it has none.
      def present? = Condition.new(@builder, IR::Build.clock(:present))

      # Whether the clock was ever set — false when its battery went in or ran out and it has
      # been counting up from 2000-01-01 since. Every reading above is 0 then too, so the game can
      # ask the player to set it rather than show a date that is not today.
      def set? = Condition.new(@builder, IR::Build.clock(:set))

      # Sets the clock to a date and time.
      #
      # Each part is a number or a Value the game works out, such as the player's choice on a
      # screen that asks. The readings are that moment at once, and move on from it, and
      # Clock#set? is true from then on. On a cartridge with no clock it does nothing, and every
      # reading stays 0.
      #
      # ```ruby
      # now.set_to(year: 2026, month: 10, day: chosen_day, hour: 9, minute: 30)
      # ```
      #
      # Each part is held to what a clock can keep: the year to 2000 to 2099, the day to the days
      # its month has. The day of the week follows from the date.
      #
      # * `year:` - the year as it is written, 2000 to 2099.
      # * `month:` - 1 for January to 12.
      # * `day:` - the day of the month.
      # * `hour:` - 0 to 23.
      # * `minute:` - 0 to 59.
      # * `second:` - 0 to 59.
      def set_to(year:, month:, day:, hour:, minute:, second: 0)
        given = { year: year, month: month, day: day, hour: hour, minute: minute, second: second }
        held = IR::Clock::SET_RANGES.to_h { |part, range| [part, number(given.fetch(part)).clamp(range.min, range.max)] }
        held[:day] = held[:day].clamp(1, days_in_month(held[:year], held[:month]))
        @builder.record_clock_set(IR::Build.set_clock(**held.transform_values(&:node)))
        nil
      end

      private

      def number(given)
        whole = Value.whole(given)
        whole.is_a?(Value) ? whole : Value.new(@builder, Value.node_for(whole))
      end

      # 1 when the two are equal and 0 when not, as a number to work with rather than a test.
      def one_if_equal(a, b) = Value.new(@builder, IR::Build.binop(:==, a.node, Value.node_for(b)))

      # How many days +month+ of +year+ has. The months alternate thirty-one and thirty from
      # January, starting again at August, which is what the bit test gives; February takes two
      # off that, or one in a leap year. Every fourth year between 2000 and 2099 is one.
      def days_in_month(year, month)
        february = one_if_equal(month, 2)
        leap = one_if_equal(year % 4, 0)
        ((month + (month >> 3)) & 1) + 30 - (february * (leap * -1 + 2))
      end

      def reading(name) = Value.new(@builder, IR::Build.clock(name))
    end
  end
end
