# frozen_string_literal: true

require "test_helper"

# How many frames of a note's shapes are due on each wake of a sound timer.
class TestShapeClock < Minitest::Test
  Clock = VBlank::Audio::ShapeClock

  def test_a_wake_adds_the_time_it_takes_in_frames_of_a_sixtieth_of_a_second
    assert_equal (65_536 * 60) / 100, Clock.step(100)
    assert_equal (65_536 * 60) / 240, Clock.step(240)
  end

  # A console's own frame is not quite a sixtieth of a second, and a game waking once a frame
  # keeps no count.
  def test_a_rate_of_about_once_a_frame_keeps_no_count
    [59.5, 59.73, 60, 60.3, 60.5].each { |rate| assert_nil Clock.step(rate), "#{rate} wakes a second" }
    [59.4, 60.6, 120].each { |rate| refute_nil Clock.step(rate), "#{rate} wakes a second" }
  end

  # The count starts half way, so a frame falls due on the wake nearest to it.
  def test_the_first_wake_steps_the_frame_nearest_to_it
    assert_equal 1, Clock.after_wake(Clock::START, Clock.step(100))[1]
    assert_equal 0, Clock.after_wake(Clock::START, Clock.step(150))[1]
  end
end
