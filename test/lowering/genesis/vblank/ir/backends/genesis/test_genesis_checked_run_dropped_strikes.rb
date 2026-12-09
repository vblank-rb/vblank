# frozen_string_literal: true

require "test_helper"
require "effect_strikes_heard"

# Genesis::HeadlessRun lays the writes still listed to strike over the chips' registers (Runtime::Strikes), and
# leaves out the ones the game's own sound dropped, which strike nothing. That leaves a dropped write out of the
# overlay only: a register the game's sound leaves holding something else than the log says is still found.
class TestGenesisCheckedRunDroppedStrikes < Minitest::Test
  include EffectStrikesHeard

  Genesis = VBlank::IR::Backends::Genesis
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement

  # A checked run whose chips read one step off in every PSG register, as a cartridge that struck a write its
  # game's sound had dropped, or dropped one it should have made, would leave them.
  private def run_with_psg_off
    Class.new(Genesis::CheckedRun) do
      private def chip_registers_after_strikes
        psg, fm = super
        [psg.map { |value| value ^ 1 }, fm]
      end
    end.new
  end

  def test_the_cartridge_as_it_is_agrees_where_the_games_sound_drops_the_effects_writes
    Genesis::CheckedRun.new.run(game_sound_program(:genesis, :beep), frames: SOUNDED_ON + 6)
  end

  def test_a_register_wrong_where_the_games_sound_drops_the_effects_writes_disagrees
    assert_raises(Disagreement) { run_with_psg_off.run(game_sound_program(:genesis, :beep), frames: SOUNDED_ON + 6) }
  end
end
