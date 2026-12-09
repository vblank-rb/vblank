# frozen_string_literal: true

require "test_helper"
require "effect_strikes_heard"

# PS1::HeadlessRun lays the writes still listed to strike over the sound chip's registers (Runtime::Strikes), and
# leaves out the ones the game's own sound dropped, which strike nothing. That leaves a dropped write out of the
# overlay only: a register the chip holds other than the log says is still found.
class TestPS1CheckedRunDroppedStrikes < Minitest::Test
  include EffectStrikesHeard

  PS1 = VBlank::IR::Backends::PS1
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement

  # A checked run whose chip reads one step off in every register, as a program that struck a write its game's
  # sound had dropped, or dropped one it should have made, would leave it.
  private def run_with_registers_off
    Class.new(PS1::CheckedRun) do
      private def spu_registers_after_strikes = super.transform_values { |value| value ^ 1 }
    end.new
  end

  def test_the_program_as_it_is_agrees_where_the_games_sound_drops_the_effects_writes
    PS1::CheckedRun.new.run(game_sound_program(:ps1, :beep), frames: SOUNDED_ON + 6)
  end

  def test_a_register_wrong_where_the_games_sound_drops_the_effects_writes_disagrees
    assert_raises(Disagreement) { run_with_registers_off.run(game_sound_program(:ps1, :beep), frames: SOUNDED_ON + 6) }
  end
end
