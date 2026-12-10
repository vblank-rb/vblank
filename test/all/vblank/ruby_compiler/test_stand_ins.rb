# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "date"

# Random, Time, Date and DateTime in per-frame code of a game on the compiler
# (docs/plain-ruby-compiler/constants-and-stand-ins.md, "Stand-ins"). Each draws or reads what the
# verb it stands for does, and Time, Date and DateTime answer what Ruby answers for the moment the
# console's clock holds. A method with no meaning on the console is refused in words.
class TestStandIns < Minitest::Test
  include RubyAnswers

  PASSES = 12
  MOMENT = Time.new(2026, 10, 22, 21, 7, 5)

  # --- Random: the game's own random numbers ---

  # A Random made in setup and called every frame draws what `seed` then `rand` draw.
  def test_a_random_made_in_setup_draws_what_seed_then_rand_draws
    stand_in = each_frame(:drawn) do
      rng = Random.new(0x5EED)
      drawn = 0
      game_loop { drawn = rng.rand(0..99) }
    end
    verbs = each_frame(:drawn) do
      seed 0x5EED
      drawn = 0
      game_loop { drawn = rand(0..99) }
    end
    assert_operator stand_in.uniq.size, :>, 3, "the numbers must change"
    assert_equal verbs, stand_in
    assert(stand_in.all? { |number| (0..99).cover?(number) })
  end

  # A Random made in per-frame code is a new generator every pass, as in Ruby: it draws the same number each pass.
  def test_a_random_made_in_per_frame_code_starts_again_every_pass
    stand_in = each_frame(:drawn) do
      drawn = 0
      game_loop { drawn = Random.new(7).rand(1..6) }
    end
    verbs = each_frame(:drawn) do
      drawn = 0
      game_loop do
        seed 7
        drawn = rand(1..6)
      end
    end
    assert_equal verbs, stand_in
    assert_equal 1, stand_in.drop(2).uniq.size
  end

  def test_a_random_a_once_makes_draws_what_seed_then_rand_draws
    stand_in = each_frame(:drawn) do
      drawn = 0
      game_loop do
        rng = once { Random.new(0x5EED) }
        drawn = rng.rand(0..99)
      end
    end
    verbs = each_frame(:drawn) do
      seed 0x5EED
      drawn = 0
      game_loop { drawn = rand(0..99) }
    end
    assert_equal verbs, stand_in
  end

  # A Random a `once` makes the first pass is made as setup code, so it is Ruby's own and seeds the stream.
  # `rand(Integer)` is a number from 0 up to, not counting, the Integer.
  def test_rand_of_an_integer_is_the_range_below_it
    stand_in = each_frame(:drawn) do
      rng = Random.new(3)
      drawn = 0
      game_loop { drawn = rng.rand(10) }
    end
    verbs = each_frame(:drawn) do
      seed 3
      drawn = 0
      game_loop { drawn = rand(0...10) }
    end
    assert_equal verbs, stand_in
    assert(stand_in.all? { |number| (0...10).cover?(number) })
  end

  # `rand` with no argument is a fraction from 0 up to, not counting, 1, as Ruby's Float is.
  def test_rand_with_no_argument_is_a_fraction_below_one
    got = each_frame(:drawn) do
      rng = Random.new(5)
      drawn = 0.5
      game_loop { drawn = rng.rand }
    end
    assert_operator got.drop(2).uniq.size, :>, 3, "the numbers must change"
    assert(got.drop(2).all? { |number| number >= 0 && number < 1 })
  end

  # One stream: the verbs draw beside a Random's own numbers, as they do from `seed`.
  def test_a_random_and_the_verbs_share_the_stream
    stand_in = each_frame(:both) do
      rng = Random.new(11)
      both = 0
      game_loop { both = (rng.rand(0..9) * 10) + rand(0..9) }
    end
    verbs = each_frame(:both) do
      seed 11
      both = 0
      game_loop { both = (rand(0..9) * 10) + rand(0..9) }
    end
    assert_equal verbs, stand_in
  end

  def test_a_random_with_no_seed_in_per_frame_code_is_refused
    refused("Random.new", /`Random.new` with no seed cannot run on the console.*\nTo fix this/m, on: :compiled) do
      drawn = 0
      game_loop { drawn = Random.new.rand(1..6) }
    end
  end

  def test_a_second_random_is_refused
    refused("two Randoms", /A game has one stream of random numbers.*\nTo fix this/m, on: :compiled) do
      one = Random.new(1)
      two = Random.new(2)
      drawn = 0
      game_loop { drawn = one.rand(0..9) + two.rand(0..9) }
    end
  end

  def test_a_random_setup_has_drawn_from_is_refused
    refused("a drawn Random", /`Random` whose numbers setup has drawn/, on: :compiled) do
      rng = Random.new(4)
      rng.rand(10)
      drawn = 0
      game_loop { drawn = rng.rand(0..9) }
    end
  end

  def test_a_method_of_random_with_no_meaning_on_the_console_is_refused
    refused("Random#bytes", /`bytes` of a `Random` cannot run on the console.*\nTo fix this/m, on: :compiled) do
      rng = Random.new(4)
      drawn = 0
      game_loop { drawn = rng.bytes(2).size }
    end
  end

  def test_the_class_methods_of_random_are_refused
    refused("Random.rand", /`Random.rand` cannot run on the console.*\nTo fix this/m, on: :compiled) do
      drawn = 0
      game_loop { drawn = Random.rand(6) }
    end
  end

  # --- Time, Date and DateTime: the console's clock ---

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

  def test_an_hour_asked_of_a_date_is_refused
    refused("Date#hour", /`hour` of a `Date` cannot run on the console.*\nTo fix this/m, on: :compiled) do
      hour = 0
      game_loop { hour = Date.today.hour }
    end
  end

  def test_a_method_of_time_the_clock_cannot_answer_is_refused
    refused("Time#zone", /`zone` of a `Time` cannot run on the console.*\nTo fix this/m, on: :compiled) do
      zone = 0
      game_loop { zone = Time.now.zone.size }
    end
  end

  def test_time_at_is_refused
    refused("Time.at", /`Time.at` cannot run on the console.*\nTo fix this/m, on: :compiled) do
      hour = 0
      game_loop { hour = Time.at(0).hour }
    end
  end

  def test_time_new_with_a_date_given_is_refused
    refused("Time.new(...)", /`Time.new` with a date given cannot run on the console.*\nTo fix this/m, on: :compiled) do
      hour = 0
      game_loop { hour = Time.new(2026, 1, 1).hour }
    end
  end

  # Ruby's Time.now always has an answer, and a time of zeros is not one.
  def test_time_now_with_no_clock_stops_the_game_in_words
    error = assert_raises(VBlank::IR::ProgramError) do
      game_player.run(built_program(:compiled) do
        hour = 0
        game_loop { hour = Time.now.hour }
      end, frames: 4)
    end
    assert_match(/no clock/, error.message)
  end

  # A console whose clock keeps no date, or that has none, has no `Time.now`, and the words name `clock`.
  def test_time_now_on_a_console_whose_clock_keeps_no_date_is_refused
    %i[gbc ps1].each do |console|
      game = VBlank.game("NODATE", consoles: [:gba, console], plain_ruby: :compiled) do
        screen :bitmap
        hour = 0
        game_loop { hour = Time.now.hour }
      end
      error = assert_raises(VBlank::RubyCompiler::Refused, console.to_s) { game.program(console: console) }
      assert_match(/`Time.now` cannot run on the console.*To fix this.*`clock`/m, error.message, console.to_s)
    end
  end

  private

  # The numbers of local +name+ at the end of each pass of the game +block+ builds on the compiler.
  def each_frame(name, &block)
    seen = []
    player = game_player
    player.each_vblank { seen << player[name] }
    player.run(built_program(:compiled, &block), frames: PASSES)
    seen
  end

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
