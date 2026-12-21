# frozen_string_literal: true

require "test_helper"
require "sound_comparison"

# How many more waves the desktop build may break than the console
# (SoundComparison::WAVES_BROKEN_SPARE): one, for a beep that begins over the tail of the one before
# it. A build that loses its place in its waves breaks more than that, so one break beyond it fails.
# A voice struck again every frame is held to the console's worst frame instead.
class TestNativeSoundComparisonSpare < Minitest::Test
  include SoundComparison

  def test_the_desktop_build_breaking_as_many_waves_as_the_console_passes
    assert waves_broken_within_spare?(7, 7)
  end

  def test_the_desktop_build_breaking_fewer_waves_than_the_console_passes
    assert waves_broken_within_spare?(0, 2)
  end

  def test_the_one_break_of_a_beep_over_a_tail_passes
    assert waves_broken_within_spare?(1, 0)
  end

  def test_the_desktop_build_breaking_one_more_wave_than_the_spare_fails
    refute waves_broken_within_spare?(2, 0)
    refute waves_broken_within_spare?(8, 6)
  end

  def test_a_build_that_breaks_every_wave_fails
    refute waves_broken_within_spare?(40, 7)
  end

  def test_a_voice_struck_every_frame_breaking_no_more_in_a_frame_than_the_console_passes
    assert waves_broken_in_a_frame_within_spare?(3, 3)
    assert waves_broken_in_a_frame_within_spare?(1, 3)
  end

  def test_a_voice_struck_every_frame_breaking_a_wave_more_in_a_frame_than_the_console_fails
    refute waves_broken_in_a_frame_within_spare?(4, 3)
    refute waves_broken_in_a_frame_within_spare?(7, 3)
  end
end
