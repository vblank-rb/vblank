# frozen_string_literal: true

require "test_helper"

# The sound timeline's numbers, worked out by hand from the consoles' descriptions. Each expected value
# is written as a literal: a test that worked it out with the timeline would restate the code.
class TestSoundTimeline < Minitest::Test
  Timeline = VBlank::IR::SoundTimeline

  SNES = VBlank::Console.described(:snes)
  ADVANCE = VBlank::Console.described(:gba)

  # The Super Nintendo's driver timer as an original names it: timer 0's 8 kHz over 96.
  WAKES = Rational(8000, 96)

  private def snes_timer = Timeline.new(console: SNES, wakes_a_second: WAKES)

  def test_a_blank_and_a_row_are_whole_cycles_of_the_master_clock
    timeline = snes_timer

    # A Super Nintendo frame is 357,366 master cycles and a line 1,364.
    assert_equal 30 * 357_366, timeline.blank(30)
    assert_equal (30 * 357_366) + (100 * 1364), timeline.row(30, 100)
  end

  # The timer runs off the sound unit's 32,040 a second, named for 32,000:
  #   P = 21,477,270 / ((8000/96) * (32,040/32,000)) = 21,477,270 * 96 * 32,000 / (8000 * 32,040)
  #     = 206,181,792 / 801 = 22,909,088 / 89 cycles.
  # Its first wake is one wake after the first frame is shown: 357,366 + 22,909,088/89 = 54,714,662/89.
  def test_the_timer_wakes_where_the_rationals_say
    timeline = snes_timer

    assert_equal Rational(22_909_088, 89), timeline.wake_period
    assert_equal Rational(54_714_662, 89), timeline.timer_wake(1)
    assert_equal Rational(54_714_662 + (22_909_088 * 9), 89), timeline.timer_wake(10)
  end

  # Wake j is at 357,366 + j * 22,909,088/89. Before the blank of frame 36,000 (12,865,176,000 cycles):
  #   j < 35,999 * 357,366 * 89 / 22,909,088 = 49,978.2..., so 49,978 wakes, the last in frame 35,999.
  # A floored step of 65,536ths a frame would lose a seventh of a wake in this run.
  def test_the_timers_grid_over_36000_frames_has_the_wakes_the_rationals_say
    timeline = snes_timer

    assert_equal 49_978, timeline.wakes_before(timeline.blank(36_000))
    assert_operator timeline.timer_wake(49_978), :<, timeline.blank(36_000)
    assert_operator timeline.timer_wake(49_979), :>=, timeline.blank(36_000)
  end

  # Row 100 of the pass that starts at blank 30 is at 10,857,380. The first wake not before it is
  # j = ceil((10,857,380 - 357,366) * 89 / 22,909,088) = ceil(40.78) = 41, at 971,078,182/89: 30.53 frames,
  # in the asking pass's own frame.
  def test_a_row_is_heard_on_the_first_wake_at_or_after_it_in_its_own_frame
    timeline = snes_timer
    stamp = timeline.row(30, 100)

    assert_equal 40, timeline.wakes_before(stamp)
    assert_equal Rational(971_078_182, 89), timeline.timer_wake(41)
    assert_operator timeline.timer_wake(41), :<, timeline.blank(31)
  end

  def test_a_wake_exactly_at_a_moment_is_not_before_it
    timeline = snes_timer

    assert_equal 0, timeline.wakes_before(timeline.timer_wake(1))
    assert_equal 1, timeline.wakes_before(timeline.timer_wake(1) + 1)
  end

  # first_wake_at is seconds from the start of pass 0: half a second is 10,738,635 cycles.
  def test_the_first_wake_can_be_named
    timeline = Timeline.new(console: SNES, wakes_a_second: WAKES, first_wake_at: 1/2r)

    assert_equal 10_738_635, timeline.timer_wake(1)
  end

  # The sound unit's sample of the first wake: 54,714,662/89 * 32,040 / 21,477,270 = 656,575,944/715,909,
  # 917.1 samples in. The Advance's sound keeps no clock of its own.
  def test_a_moment_is_a_sample_of_the_sound_unit_where_it_has_a_clock
    assert_equal Rational(656_575_944, 715_909), snes_timer.sample(Rational(54_714_662, 89))
    assert_nil Timeline.new(console: ADVANCE, wakes_a_second: 100).sample(280_896)
  end

  # In units of an 89th of a cycle: a wake is 22,909,088, a frame 357,366 * 89 = 31,805,574, and a
  # line 1,364 * 89 = 121,396. The first wake, a wake after blank 1, is 31,805,574 + 22,909,088 = 54,714,662.
  def test_the_wake_clock_is_whole_numbers
    clock = snes_timer.wake_clock

    assert_equal Timeline::WakeClock.new(unit: 89, wake: 22_909_088, frame: 31_805_574, line: 121_396, first: 54_714_662, mix_early: 0), clock
  end

  # A first wake a third of a cycle in, at a wake of 100 a second on the Advance (167,772.16 cycles,
  # 4,194,304/25): the unit is 75, the smallest both are whole in. A wake is 12,582,912 and the first 25.
  # The Advance's line is 1,232 cycles (GBATEK), so it is 1,232 * 75 = 92,400.
  def test_the_wake_clock_unit_makes_the_first_wake_whole
    timeline = Timeline.new(console: ADVANCE, wakes_a_second: 100, first_wake_at: Rational(1, 3 * 16_777_216))

    assert_equal Timeline::WakeClock.new(unit: 75, wake: 12_582_912, frame: 21_067_200, line: 92_400, first: 25, mix_early: 14_784_000), timeline.wake_clock
  end

# The Advance makes the slice 160 lines of 1,232 cycles before the blank that ends its picture
# (GBATEK, "LCD Video Controller Timing"); a console that mixes at the blank has no such lead.
  def test_the_advance_mixes_160_lines_before_the_blank
    timeline = Timeline.new(console: ADVANCE, wakes_a_second: 100)

    assert_equal (3 * 280_896) - (160 * 1232), timeline.mix_moment(3)
  end

  def test_a_console_that_mixes_at_the_blank_has_the_blank_for_its_mix
    assert_equal 3 * 357_366, snes_timer.mix_moment(3)
  end

  def test_a_game_naming_no_timer_is_on_the_blank_clock
    refute_predicate Timeline.new(console: ADVANCE), :timer?
    assert_predicate snes_timer, :timer?
  end
end
