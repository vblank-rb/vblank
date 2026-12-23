# frozen_string_literal: true

require "test_helper"
require "heard_alike_tests"

# A port's heard sound held to its original's, on the Game Boy Color: both cartridges in libmgba.
class TestHeardAlikeOnTheColor < Minitest::Test
  include HeardVoiceTests

  # A Color's recording plays on the wave voice, whose recordings' pitch is not read, and the result
  # says so, of the voices mixed and of voices chosen.
  def test_the_result_lists_the_recordings_as_not_compared
    [{}, { hearing: [[:wave], [:wave]] }].each do |chosen|
      assert_match(/reads no recording's pitch/, not_compared_of(recording_game, **chosen), chosen.inspect)
    end
  end

  # A line that is always there stops being read, so a game with no recording is not told of any.
  def test_a_game_with_no_recording_is_told_of_no_recording_not_compared
    assert_empty not_compared_of(tune_game)
  end

  private def not_compared_of(game, **chosen)
    compared = as_a_file(game) { |path| VBlank::Playthroughs::HeardComparison.play(listen, game, path, **alike_settings, **chosen) }
    VBlank::Playthroughs::HeardReport.not_compared_lines(compared).join(" ")
  end

  private def recording_game
    VBlank.build("HEARD", console: :gbc, out: nil, err: nil) do
      clap = sample :clap, pcm: Array.new(2000) { |i| (i / 20).odd? ? 100 : -100 }, rate: 13_379
      pass = var :pass, 0
      game_loop do
        pass += 1
        clap.play if pass == 5
      end
    end
  end

  private def console = :gbc

  # The Color's speaker is heard settling for a few frames after power-on, on any cartridge, and a
  # square voice that is switched off settles again from wherever its wave stood. Both cartridges
  # click alike from power-on, so each plays a lead-in that waits past the first.
  private def alike_settings = { lead_ins: [past_the_power_on_click, past_the_power_on_click] }

  # From power-on the click is a sound of its own, and two builds of one game click alike.
  def test_from_power_on_two_builds_click_alike_before_the_tune
    compared = VBlank::Playthroughs::HeardComparison.play(listen, tune_game, tune_game)

    assert_predicate compared, :alike?
    assert_operator compared.mixed.notes, :>=, 2, "the speaker settling, and the tune"
  end
end
