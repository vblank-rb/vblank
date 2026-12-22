# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game with rows bent by scroll_each_row, a tune on the sound driver's timer and a chime asked for
# every third pass after a busy loop of a different length each pass, so a pass ends now before a
# blank and now after one, and at times has more to copy than a frame has time for. Every pass is
# held to the interpreter's sound and picture, and nothing a pass asked for is lost.
class TestGBCChimeAfterAVaryingLoop < Minitest::Test
  FRAMES = 150 # long enough for wakes held past a second blank, at the plain rate
  ONE_WAKE_A_FRAME = Rational(4_194_304 * 2, 140_448) # the frame's own rate, at double speed

  private def chiming_game(**driver)
    tune = SoundMomentsGame.tune
    chime = SoundMomentsGame.chime
    VBlank.game("VARYING CHIME", consoles: %i[gbc]) do
      screen :tiled
      image :stripe, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver(**driver)
      enable_sound
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      water.scroll_each_row { |row| row & 7 }
      count = var(:count, 0)
      spin = var(:spin, 0)
      seed 1
      game_loop do
        music.play 0 if count == 1
        repeat(rand(0..127)) { spin += 1 }
        effects.play :chime if count % 3 == 0
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  private def assert_plays_as_the_interpreter(game)
    VBlank::IR::Backends::GBC::CheckedRun.new.run(game, frames: FRAMES) # raises where the two part
  end

  def test_the_chimes_are_all_heard_at_the_plain_rate
    assert_plays_as_the_interpreter(chiming_game)
  end

  def test_the_chimes_are_all_heard_at_one_wake_a_frame
    assert_plays_as_the_interpreter(chiming_game(interrupts_per_second: ONE_WAKE_A_FRAME))
  end
end
