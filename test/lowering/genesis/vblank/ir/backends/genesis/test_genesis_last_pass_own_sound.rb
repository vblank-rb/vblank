# frozen_string_literal: true

require "test_helper"

# A game's own sound (`beep`) asked in the pass the run stops in is played by the interpreter at
# once, since no wake comes after it. On a driver's timer the Genesis queues it and applies it at
# the blank that ends the pass, which a run stopped there never reaches. The checked run counts a
# queued sound as the cartridge's own (Genesis::HeadlessRun#queued_own_sounds), so the two agree on
# every frame the beep falls on.
class TestGenesisLastPassOwnSound < Minitest::Test
  BEEP_PASS = 3

  private def game
    VBlank.game("LASTBEEP", consoles: %i[genesis]) do
      screen :bitmap
      enable_sound
      sound_driver
      define_sound :click, frequency: 660, duty: :quarter, decay: :fast
      song :tune do
        tempo 100
        note :C4, :quarter
        note :E4, :quarter
      end
      pass = var :pass, 0
      game_loop do
        play_song :tune
        pass += 1
        beep :click if pass == BEEP_PASS
      end
    end.program
  end

  # The beep falls in the pass the run stops in, the one before it, and the one after.
  def test_a_beep_in_the_last_pass_is_counted_by_both
    [BEEP_PASS - 2, BEEP_PASS - 1, BEEP_PASS].each do |frames|
      assert game_player.run(game, frames: frames), "stopped after #{frames} frames"
    end
  end
end
