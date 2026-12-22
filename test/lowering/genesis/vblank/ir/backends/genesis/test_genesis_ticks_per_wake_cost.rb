# frozen_string_literal: true

require "test_helper"
require "stringio"

# What the busiest wake the Genesis's sound program allows costs: 14 ticks a wake, at 60 wakes a
# second, measured by the profiler's idle share and the fewest lines the game's passes left spare.
# The profiler counts the console's own cycles, so the figures are the same on every machine and the
# pins have no slack. The heaviest build measured is a song and a sound effect, the music volume
# moving and a wave sounding: one more tick a wake makes a pass late there (15 ticks, 58.44 frames a
# second), and 17 ticks a wake disagree with the interpreter in a song with an effect and a volume.
class TestGenesisTicksPerWakeCost < Minitest::Test
  TICKS_A_WAKE = 14
  WAKES = 60
  KEYS = %i[C4 E4 G4].freeze

  private def tune(rate, length, keys)
    notes = Array.new(length) { |tick| VBlank::Audio::Score::Note.new(at: tick, key: keys[tick % 3], length: 1) }
    VBlank::Audio::Score.new(tempo: rate, ticks_per_beat: 60, length: length, plays_once: true,
                             parts: [VBlank::Audio::Score::Part.new(notes: notes)])
  end

  private def built(effects_and_volume: false, with_wave: false)
    rate = TICKS_A_WAKE * WAKES
    song = tune(rate, rate * 3, KEYS)
    chime = tune(rate, rate / 2, %i[C5 E5 G5])
    game = VBlank.game("TICKSCOST", consoles: %i[genesis]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES
      music = songs :music, { tune: song }
      sfx = sound_effects(:sfx, { chime: chime }) if effects_and_volume
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play :tune
        if effects_and_volume
          sfx.play :chime if pass % 20 == 3
          music_volume(pass % 7) if pass % 5 == 0
        end
        wave :square, :C4, volume: :full if with_wave && pass % 30 == 13
      end
    end
    game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
  end

  private def measured(**options) = VBlank::Diagnostics::GenesisProfiler.run(built(**options), frames: 120)

  def test_a_song_alone_at_the_most_ticks
    result = measured

    assert_operator result.idle_share, :>=, 0.6275999836859413
    assert_operator result.fewest_lines_spare_unrounded, :>=, 125.67222222222222
  end

  def test_a_song_and_an_effect_with_the_music_volume_at_the_most_ticks
    result = measured(effects_and_volume: true)

    assert_operator result.idle_share, :>=, 0.22260899742918264
    assert_operator result.fewest_lines_spare_unrounded, :>=, 20.766374269005848
  end

  def test_the_same_with_a_wave_sounding_at_the_most_ticks
    result = measured(effects_and_volume: true, with_wave: true)

    assert_operator result.idle_share, :>=, 0.21447581186618356
    assert_operator result.fewest_lines_spare_unrounded, :>=, 20.21783625730994
  end
end
