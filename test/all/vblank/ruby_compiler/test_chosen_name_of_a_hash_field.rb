# frozen_string_literal: true

require "test_helper"

# What the end-of-floor screen counts: a percentage for each kind of thing, in a Hash.
class FloorEndRatios
  game_variables ratios: :tally_ratios, saved: false

  def initialize
    @ratios = { kill: 0, secret: 0 }
  end

  def count(kills)
    @ratios[:kill] += kills
    @ratios[:secret] += 2
  end
end

# `game_variables ratios: :tally_ratios` names the variable of each entry of the Hash in `@ratios`
# `tally_ratios_kill`, the name a test or a profile reads it by.
class TestChosenNameOfAHashField < Minitest::Test
  def test_each_entry_is_named_after_the_chosen_name_and_its_key
    built = VBlank.game("RATIOS", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      summary = FloorEndRatios.new
      game_loop { summary.count(3) }
    end
    run = game_player.run(built.program(console: game_console), frames: 2)

    assert_equal [6, 4], [run[:tally_ratios_kill], run[:tally_ratios_secret]]
  end

  def test_an_entry_named_like_another_variable_is_refused
    error = assert_raises(VBlank::DSL::PlainRuby::Refused) do
      VBlank.game("CLASH", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        var :tally_ratios_kill, 0
        summary = FloorEndRatios.new
        game_loop { summary.count(3) }
      end.program(console: game_console)
    end

    assert_includes error.message, "tally_ratios_kill"
  end
end
