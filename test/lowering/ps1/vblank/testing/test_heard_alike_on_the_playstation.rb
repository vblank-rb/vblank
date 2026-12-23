# frozen_string_literal: true

require "test_helper"
require "heard_alike_tests"

# A port's heard sound held to its original's, on the PlayStation: both programs in Beetle PSX,
# whose samples the probe hands out as it does every other console's. Beetle mixes the sound chip's
# 24 voices into one output and has no setting to leave one out, so no voice is heard alone here.
class TestHeardAlikeOnThePlayStation < Minitest::Test
  include HeardAlikeTests

  # No voice of this console is heard alone, so no recording's pitch is read, and the result
  # says so.
  def test_the_result_lists_the_recordings_as_not_compared
    compared = as_a_file(tune_game) { |path| VBlank::Playthroughs::HeardComparison.play(listen, tune_game, path, **alike_settings) }

    assert_match(/reads no recording's pitch/, VBlank::Playthroughs::HeardReport.not_compared_lines(compared).join(" "))
  end

  private def console = :ps1

  private def voices_heard_alone? = false

  # A voice played alone is refused where no voice can be played alone, before anything is played.
  def test_a_voice_chosen_is_refused_saying_no_voice_plays_alone
    error = assert_raises(ArgumentError) do
      VBlank::Playthroughs::HeardComparison.play(listen, tune_game, tune_game, **alike_settings, hearing: [[:square1], [:square1]])
    end

    assert_match "cannot play a voice alone", error.message
  end
end
