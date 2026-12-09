# frozen_string_literal: true

require "test_helper"
require "effect_strikes_heard"

# Genesis::HeadlessRun lays the writes still listed to strike over the chips' registers (Runtime::Strikes), and
# leaves out the ones the game's own sound dropped, which strike nothing. That leaves a dropped write out of the
# overlay only: a register the game's sound leaves holding something else than the log says is still found.
class TestGenesisCheckedRunDroppedStrikes < Minitest::Test
  include EffectStrikesHeard

  Genesis = VBlank::IR::Backends::Genesis
  Strikes = Genesis::Runtime::Strikes
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement

  # The volume register of the PSG voice the game's own beep sounds on, and the one the effect plays on.
  GAME_BEEP_VOLUME_REGISTER = Genesis::ChipWrites.psg_volume_register(1)

  # A checked run whose drop failed: where a dropped strike is listed, the effect's own write it should have
  # replaced stays listed and strikes over the game's beep, a PSG volume command for the beep's voice that is not
  # the volume the log says. #reads_with_a_drop_listed counts those reads, so a test can say the drop happened.
  class OneWriteOffRun < Genesis::CheckedRun
    attr_reader :reads_with_a_drop_listed

    def initialize(off:)
      super()
      @off = off
      @reads_with_a_drop_listed = 0
    end

    private

    def chip_registers_after_strikes
      psg, fm = super
      return [psg, fm] unless drop_listed?

      @reads_with_a_drop_listed += 1
      lay_psg_write(psg, stale_effect_volume_command(psg), 0) if @off
      [psg, fm]
    end

    # The command byte of a PSG volume write for the beep's voice (a one in bit 7, the voice, a one in bit 4, then
    # the attenuation) at an attenuation one step from what +psg+ holds.
    def stale_effect_volume_command(psg)
      voice = 1
      0x90 | (voice << 5) | ((psg[GAME_BEEP_VOLUME_REGISTER] + 1) & 0x0F)
    end

    def drop_listed?
      at = half(runtime_place(Strikes::HEAD))
      tail = half(runtime_place(Strikes::TAIL))
      listed = []
      until at == tail
        listed << half(runtime_place(Strikes::LIST) + at)
        at = (at + Strikes::ENTRY_BYTES) & Strikes::LIST_MASK
      end
      listed.include?(Strikes::DROPPED)
    end
  end

  def test_the_cartridge_as_it_is_agrees_where_the_games_sound_drops_the_effects_writes
    run = OneWriteOffRun.new(off: false)
    run.run(game_sound_program(:genesis, :beep), frames: SOUNDED_ON + 6)

    assert_operator run.reads_with_a_drop_listed, :>, 0, "a dropped strike was listed in this run"
  end

  def test_one_register_wrong_where_the_games_sound_drops_the_effects_writes_disagrees
    run = OneWriteOffRun.new(off: true)

    assert_raises(Disagreement) { run.run(game_sound_program(:genesis, :beep), frames: SOUNDED_ON + 6) }
    assert_operator run.reads_with_a_drop_listed, :>, 0, "a dropped strike was listed in this run"
  end
end
