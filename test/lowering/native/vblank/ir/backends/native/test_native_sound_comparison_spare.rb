# frozen_string_literal: true

require "test_helper"
require "sound_comparison"

# How many more waves the desktop build may break than the console
# (SoundComparison::WAVES_BROKEN_SPARE): the console's count moves by two with where its notes land,
# and a build that loses its place in its waves breaks more than that, so one break beyond the spare
# fails.
class TestNativeSoundComparisonSpare < Minitest::Test
  include SoundComparison

  def test_the_console_counting_two_fewer_than_the_desktop_build_passes
    assert waves_broken_within_spare?(7, 5)
  end

  def test_the_desktop_build_breaking_one_more_than_the_spare_fails
    refute waves_broken_within_spare?(8, 5)
  end

  def test_a_build_that_breaks_a_wave_each_frame_fails
    refute waves_broken_within_spare?(40, 7)
  end
end
