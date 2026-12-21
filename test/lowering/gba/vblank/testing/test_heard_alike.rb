# frozen_string_literal: true

require "test_helper"
require "heard_alike_tests"

# A port's heard sound held to its original's, on the Advance: both cartridges in libmgba.
class TestHeardAlike < Minitest::Test
  include HeardVoiceTests

  private def console = :gba

  # The late one reaches its first screen a few frames after ours, and is given the lead-in that
  # waits them out: the two are the same sound from there on, and a lag allowance of none holds it.
  def test_a_lead_in_for_each_is_not_counted
    late = 7
    led_in = VBlank.playthrough("the late one's extra frames") { wait frames: late }
    as_a_file(tune_game(starts: START + late)) do |path|
      failure = assert_raises(Minitest::Assertion) do
        assert_heard_alike tune_game, path, listen, **alike_settings, max_lag_seconds: EXACT_START_SECONDS
      end
      assert_match "the second starts", failure.message

      assert_heard_alike tune_game, path, listen, **alike_settings, max_lag_seconds: EXACT_START_SECONDS, lead_ins: [nil, led_in]
    end
  end

  def test_a_setting_that_makes_no_sense_is_refused_before_anything_is_played
    error = assert_raises(ArgumentError) { assert_heard_alike "no.gba", "none.gba", listen, level_share_apart: 10 }

    assert_match "level_share_apart", error.message
  end
end
