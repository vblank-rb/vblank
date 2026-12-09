# frozen_string_literal: true

require "test_helper"
require "effect_strikes_heard"

# PS1::HeadlessRun lays the writes still listed to strike over the sound chip's registers (Runtime::Strikes), and
# leaves out the ones the game's own sound dropped, which strike nothing. That leaves a dropped write out of the
# overlay only: a register the chip holds other than the log says is still found.
#
# A dropped entry is a write of nought to the key-on register (Strikes::DROPPED), and the log holds no value for
# that register (SPUWrites.after leaves key on and off out), so leaving it out of the overlay hides nothing the log
# can answer. In this game the list is empty by the time the run reads the chip, so no listed drop reaches the
# overlay at all; the test below is for the one register the game's own beep is heard through.
class TestPS1CheckedRunDroppedStrikes < Minitest::Test
  include EffectStrikesHeard

  PS1 = VBlank::IR::Backends::PS1
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement

  # The left volume of the voice the game's beep sounds on, a distance from 1F801C00h.
  GAME_BEEP_VOLUME_REGISTER = PS1::SPUWrites.register(1, VBlank::Console::PS1Hardware::SPU_VOLUME_LEFT)

  # A checked run whose chip holds one register one step off, as a program that struck a write its game's sound had
  # dropped, or dropped one it should have made, would leave it.
  private def run_with_beep_volume_off
    Class.new(PS1::CheckedRun) do
      private def spu_registers_after_strikes
        super.tap { |registers| registers[GAME_BEEP_VOLUME_REGISTER] ^= 1 }
      end
    end.new
  end

  def test_the_program_as_it_is_agrees_where_the_games_sound_drops_the_effects_writes
    PS1::CheckedRun.new.run(game_sound_program(:ps1, :beep), frames: SOUNDED_ON + 6)
  end

  def test_one_register_wrong_where_the_games_sound_drops_the_effects_writes_disagrees
    assert_raises(Disagreement) { run_with_beep_volume_off.run(game_sound_program(:ps1, :beep), frames: SOUNDED_ON + 6) }
  end
end
