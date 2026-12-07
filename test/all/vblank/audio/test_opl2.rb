# frozen_string_literal: true

require "test_helper"

# The chip's pitch and level maths, held to its data sheet. What the operators and envelopes sound like
# is heard through OPL2Track's tests.
class TestOPL2 < Minitest::Test
  OPL2 = VBlank::Audio::OPL2

  def test_a_pitch_is_the_pair_of_fnum_and_block_nearest_the_note_in_the_lowest_octave_that_holds_it
    fnum, block = OPL2.pitch_for(440.0)

    assert_equal 4, block
    assert_in_delta 440.0, fnum * 49_716 * (2.0**(block - 20)), 1.5
    assert_operator fnum, :<=, 1023
    assert_operator fnum, :>, 511, "a lower octave would not hold it, so this is the finest step"
  end

  def test_a_note_too_high_for_the_chip_is_its_highest
    assert_equal [1023, 7], OPL2.pitch_for(20_000.0)
  end

  def test_a_level_is_three_quarters_of_a_decibel_a_step_down_from_full
    assert_equal 0, OPL2.level_for(15)
    assert_equal 7, OPL2.level_for(8), "5.5 decibels down, about half as loud"
    assert_equal 63, OPL2.level_for(0), "nothing is as quiet as the chip goes"
  end

  def test_each_volume_down_is_a_lower_level_up
    levels = (1..15).map { |volume| OPL2.level_for(volume) }

    assert_equal levels.sort.reverse.uniq, levels
  end
end
