# frozen_string_literal: true

require "date"

# Time, Date and DateTime in per-frame code answer what Ruby answers for the moment the console's
# clock holds (docs/plain-ruby-compiler/constants-and-stand-ins.md, "Stand-ins"). A console whose
# clock keeps the date plays these: the Advance's and the PC's. The Color's chip keeps none, so
# its game has no `Time.now`, and the refusal is in TestStandIns.
#
#   test/console/gba/vblank/ruby_compiler/test_stand_in_clock_on_the_advance.rb,
#   test/console/dos/vblank/ruby_compiler/test_stand_in_clock_on_dos.rb
module StandInClockTests
  MOMENT = Time.new(2026, 10, 22, 21, 7, 5)

  READINGS = {
    year: :year, month: :month, day: :day, hour: :hour, minute: :minute, second: :second, weekday: :weekday
  }.freeze

  def test_time_now_reads_what_the_clock_reads_and_what_ruby_gives
    got = clock_run(%i[year month day hour minute second weekday]) do
      year = month = day = hour = minute = second = weekday = 0
      game_loop do
        now = Time.now
        year = now.year
        month = now.month
        day = now.day
        hour = now.hour
        minute = now.min
        second = now.sec
        weekday = now.wday
      end
    end
    assert_equal ruby_readings(MOMENT), got
    assert_equal clock_verb_readings, got
  end

  # Time.new with no argument is the moment it is made.
  def test_time_new_with_no_argument_reads_the_clock
    got = clock_run(%i[hour minute]) do
      hour = minute = 0
      game_loop do
        now = Time.new
        hour = now.hour
        minute = now.min
      end
    end
    assert_equal [21, 7], got.values_at(:hour, :minute)
  end

  def test_time_names_other_than_the_short_ones_answer_too
    got = clock_run(%i[month day]) do
      month = day = 0
      game_loop do
        month = Time.now.mon
        day = Time.now.mday
      end
    end
    assert_equal [10, 22], got.values_at(:month, :day)
  end

  def test_datetime_now_reads_what_the_clock_reads_and_what_ruby_gives
    got = clock_run(%i[year month day hour minute second weekday]) do
      year = month = day = hour = minute = second = weekday = 0
      game_loop do
        now = DateTime.now
        year = now.year
        month = now.month
        day = now.day
        hour = now.hour
        minute = now.min
        second = now.sec
        weekday = now.wday
      end
    end
    assert_equal ruby_readings(DateTime.new(2026, 10, 22, 21, 7, 5)), got
  end

  def test_datetime_minute_and_second_answer_as_ruby_gives
    got = clock_run(%i[minute second]) do
      minute = second = 0
      game_loop do
        minute = DateTime.now.minute
        second = DateTime.now.second
      end
    end
    assert_equal [7, 5], got.values_at(:minute, :second)
  end

  def test_date_today_reads_the_day_the_clock_holds
    got = clock_run(%i[year month day weekday]) do
      year = month = day = weekday = 0
      game_loop do
        today = Date.today
        year = today.year
        month = today.month
        day = today.day
        weekday = today.wday
      end
    end
    assert_equal [2026, 10, 22, 4], got.values_at(:year, :month, :day, :weekday)
    assert_equal Date.new(2026, 10, 22).wday, got[:weekday]
  end

  private

  # The last readings of a game built from +block+ on a clock at MOMENT.
  def clock_run(names, &block)
    player = game_player.clock_at(MOMENT).run(built_program(:compiled, &block), frames: 4)
    names.to_h { |name| [name, player[name]] }
  end

  # Ruby's readings of +moment+.
  def ruby_readings(moment)
    { year: moment.year, month: moment.month, day: moment.day, hour: moment.hour, minute: moment.min,
      second: moment.sec, weekday: moment.wday }
  end

  # What the clock verb reads at MOMENT.
  def clock_verb_readings
    player = game_player.clock_at(MOMENT).run(built_program(:compiled) do
      now = clock
      year = month = day = hour = minute = second = weekday = 0
      game_loop do
        year = now.year
        month = now.month
        day = now.day
        hour = now.hour
        minute = now.minute
        second = now.second
        weekday = now.weekday
      end
    end, frames: 4)
    READINGS.keys.to_h { |name| [name, player[name]] }
  end
end
