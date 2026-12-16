# frozen_string_literal: true

require "test_helper"
require "stringio"

# How much of a frame a game on its sound driver's timer is awake for, as a profile reports it. The
# game only plays a tune and waits for the screen, so nearly all of each frame is sleep.
#
# The emulator charges a sleep to the address of the HALT, and the profiler knows the sleep by the
# runtime's label there, so a label on any other instruction of the loop reads as a game that never
# sleeps.
class TestGBCSoundDriverTimerSleep < Minitest::Test
  # A tune played once a frame is a few thousand dots of the frame's 70,224, on the timer or from
  # the blank. A fifth of the frame leaves room for both and none for a sleep counted as work.
  MOST_AWAKE_SHARE = 0.2

  private def game_playing_a_tune(timer:)
    score = VBlank::Audio::Score
    notes = ->(key) { (0...8).map { |at| score::Note.new(at: at, key: key, length: 1) } }
    tune = score.new(tempo: 125, length: 8, parts: [score::Part.new(notes: notes.(:C4)), score::Part.new(notes: notes.(:E4)),
                                                     score::Part.new(plays: :noise, notes: notes.(:A5))])
    VBlank.game("TIMER SLEEP", consoles: %i[gbc]) do
      enable_sound
      sound_driver interrupts_per_second: 60 if timer
      music = songs :music, [tune]
      music.play 0
      game_loop { wait_vblank }
    end
  end

  private def awake_share(game)
    rom = game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, frames: 120).idle_share
  end

  def test_a_game_on_the_timer_sleeps_through_most_of_each_frame
    share = awake_share(game_playing_a_tune(timer: true))

    assert_operator share, :<=, MOST_AWAKE_SHARE, "awake #{(share * 70_224).round} of 70224 dots a frame"
  end

  def test_the_same_game_with_no_timer_sleeps_through_most_of_each_frame
    share = awake_share(game_playing_a_tune(timer: false))

    assert_operator share, :<=, MOST_AWAKE_SHARE, "awake #{(share * 70_224).round} of 70224 dots a frame"
  end
end
