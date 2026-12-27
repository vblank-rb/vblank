# frozen_string_literal: true

require "test_helper"

# An `fm:` instrument as a song part's `plays:`, on a console that shapes a recording: the note
# rings on after it ends rather than stopping.
class TestFMSoundInASongOnTheAdvance < Minitest::Test
  def test_a_note_rings_on_after_it_ends
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: game_console))
    b.instance_eval do
      screen :bitmap
      instrument :bell, fm: :bell
      # an eighth is 12 frames, then a rest
      song(:tune) { tempo 150; voice(:melody, plays: :bell) { note :C5, :eighth; rest :whole } }
      play_song :tune
      game_loop { wait_vblank }
    end
    b.finalize_program

    i = game_player.run(b.program, frames: 30)

    assert_includes i.active_samples, :bell
  end
end
