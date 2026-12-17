# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game with rows bent by scroll_each_row, a tune on the sound driver's timer and a chime asked for
# every few dozen passes. Each bent row is scrolled by the display's interrupt as the line before it
# ends, so whatever the sound code does between two lines must not hold that interrupt off past
# the line's start. Every pass is held to the interpreter's picture (GBC::CheckedRun).
class TestGBCSoundDriverTimerBentRows < Minitest::Test
  Game = SoundMomentsGame

  # A chime asked for each 37 passes: the pass that asks ends at a line a little different from the
  # one before it, so over a few hundred passes it ends at every part of the screen.
  private def chiming_bent_game(every: 37)
    tune = Game.tune
    chime = Game.chime
    solid = Minitest::Test::SOLID_TILE
    VBlank.game("BENT CHIME", consoles: %i[gbc]) do
      screen :tiled
      image :stripe, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      image(:green_art, "#" => :green) { solid }
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      enable_sound
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      water.scroll_each_row { |row| row & 7 }
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 1
        effects.play :chime if count % every == 5
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  def test_every_pass_of_a_bent_game_with_a_timer_tune_and_a_chime
    VBlank::IR::Backends::GBC::CheckedRun.new.run(chiming_bent_game, frames: 300) # raises where the two part
  end
end
