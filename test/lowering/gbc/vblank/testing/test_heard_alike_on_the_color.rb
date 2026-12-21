# frozen_string_literal: true

require "test_helper"
require "heard_alike_tests"

# A port's heard sound held to its original's, on the Game Boy Color: both cartridges in libmgba.
class TestHeardAlikeOnTheColor < Minitest::Test
  include HeardVoiceTests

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
