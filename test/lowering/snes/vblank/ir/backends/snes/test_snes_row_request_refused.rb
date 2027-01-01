# frozen_string_literal: true

require "test_helper"

# A request at a screen row (`sent_after_rows:`) on a Super FX cartridge with no sound driver timer
# is refused in words. Rows are the sound program's to send, and it cannot run on that board, so the
# build would else stop on a routine that no part of it defines.
class TestSNESRowRequestRefused < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  private def game
    chime = Score.new(tempo: 125, length: 2, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :A5)])])
    VBlank.game("ROWS", consoles: %i[snes], variants: { snes: :superfx }) do
      fx = sound_effects :sfx, { chime: chime }
      game_loop do
        fx.play :chime, sent_after_rows: 40
        wait_vblank
      end
    end
  end

  def test_the_lowering_says_the_board_cannot_send_at_a_row
    error = assert_raises(SNES::LoweringError) { SNES.new.build(game.program(console: :snes, variant: :superfx)) }

    assert_match(/Super FX chip.*sent_after_rows:/m, error.message)
  end

  def test_a_build_says_the_driver_has_no_wakes
    said = StringIO.new
    assert_raises(VBlank::StoppedByChecks) { game.build_rom(console: :snes, variant: :superfx, out: StringIO.new, err: said) }

    assert_match(/no wakes/, said.string)
  end
end
