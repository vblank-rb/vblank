# frozen_string_literal: true

require "test_helper"

# What a driver's tempo count adds on a wake keeps the step every existing cartridge was built with
# while the tempo is no faster than the wakes, and is a whole tick or more past that.
class TestTunesCountStep < Minitest::Test
  Tunes = VBlank::IR::Tunes

  def test_a_tempo_at_the_wake_rate_adds_a_whole_tick_less_one
    assert_equal 65_535, Tunes.count_step(Rational(60), Rational(60))
  end

  def test_a_tempo_under_the_wake_rate_adds_its_share
    assert_equal 32_768, Tunes.count_step(Rational(30), Rational(60))
  end

  def test_a_tempo_over_the_wake_rate_adds_more_than_a_whole_tick
    assert_equal 131_072, Tunes.count_step(Rational(120), Rational(60))
    assert_equal 98_304, Tunes.count_step(Rational(90), Rational(60))
  end
end
