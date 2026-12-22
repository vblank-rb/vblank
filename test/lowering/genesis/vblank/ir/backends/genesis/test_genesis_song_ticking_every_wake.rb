# frozen_string_literal: true

require "test_helper"

# A song whose tick comes on every wake of the sound driver's timer: 60 ticks a second on wakes a
# hair slower than that, so that its count adds exactly a whole tick a wake, which is one more
# than the 68000's words hold.
class TestGenesisSongTickingEveryWake < Minitest::Test
  # One 131,072nd under 60 a second: the step is 65,536 and a half, floored.
  WAKES_A_SECOND = Rational(60 * 131_072, 131_073)

  def test_a_song_ticking_on_every_wake_plays_as_the_interpreter
    plays(sound_driver: {})
  end

  def test_one_whose_effects_tick_on_the_songs_count_does_too
    plays(sound_driver: { effects_tempo: :song })
  end

  private

  def plays(sound_driver:)
    run = VBlank::IR::Backends::Genesis::CheckedRun.new.run(game(sound_driver), frames: 120)

    assert_operator run.audio_played.count { |heard| heard.first == :note }, :>, 4, "the song went round its notes"
  end

  def game(settings)
    scale = %i[C4 E4 G4 C5].each_with_index.map { |key, i| VBlank::Audio::Score::Note.new(at: i * 12, key: key) }
    tune = VBlank::Audio::Score.new(parts: [VBlank::Audio::Score::Part.new(notes: scale)], tempo: 150, ticks_per_beat: 24, length: 60)
    chime = VBlank::Audio::Score.new(plays_once: true, parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5, length: 6)])],
                                     tempo: 150, ticks_per_beat: 24)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: TestGenesisSongTickingEveryWake::WAKES_A_SECOND, **settings
      music = songs :music, [tune]
      effects = sound_effects :sfx, { chime: chime }
      music.play 0
      pass = 0
      game_loop do
        pass += 1
        effects.play :chime if pass == 20
      end
    end
    builder.finalize_program
    builder.program
  end
end
