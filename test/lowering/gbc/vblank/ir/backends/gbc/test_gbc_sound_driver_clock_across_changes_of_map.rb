# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "many_tiles"

# A game that moves its sound driver's clock (`sound_driver_clock`) and changes between two scenes
# whose maps have too many tiles to copy with the display on. So the display goes off and on, and
# the sound timer is stopped and set again, while a wake of the timer can still wait for the pass's
# end before it hears a change of the clock. The checked run holds every wake and note to the
# interpreter's.
class TestGBCSoundDriverClockAcrossChangesOfMap < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  # More than half of the tiles the display holds, so each scene's set replaces the other's.
  TILES_A_SCENE = 280

  def test_the_wakes_keep_the_interpreters_time_with_a_change_of_map_every_3_passes
    assert_plays_as_interpreted 100, every: 3
  end

  def test_the_wakes_keep_the_interpreters_time_with_a_change_of_map_every_13_passes
    assert_plays_as_interpreted 150, every: 13
  end

  private def assert_plays_as_interpreted(rate, every:)
    run = GBC::CheckedRun.new.run(program(rate, every), frames: 120)

    assert_operator run.sound_entries_made.size, :>, 100
  end

  private def program(rate, every)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    tune = SoundMomentsGame.tune
    count_of_tiles = TILES_A_SCENE
    builder.instance_eval do
      screen :tiled
      first_map = ManyTiles.declare(self, :a, count_of_tiles, :red)
      second_map = ManyTiles.declare(self, :z, count_of_tiles, :blue, from: count_of_tiles)
      sound_driver interrupts_per_second: rate
      music = songs :music, [tune]
      scene(:first) { background :ground, tiles: :a, map: first_map }
      scene(:second) { background :ground, tiles: :z, map: second_map }
      count = 0
      amount = 0
      turn = 0
      since = 0
      game_loop do
        music.play 0 if count == 0
        sound_driver_clock :timer if count % 50 == 3
        sound_driver_clock :frames if count % 50 == 28
        since += 1
        if since == every
          since = 0
          turn ^= 1
        end
        case turn
        when 0 then call :first
        when 1 then call :second
        end
        amount = count % 8
        tint :red, amount * 5
        count = count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end
end
