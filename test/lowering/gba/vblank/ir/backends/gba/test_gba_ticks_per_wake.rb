# frozen_string_literal: true

require "test_helper"

# An Advance cartridge whose sound timer wakes 60 times a second walks every tick a wake makes due
# (IR::Backends::GBA::Audio#emit_wake_ticks), as the interpreter does. A song of 24 ticks at 120
# ticks a second has two ticks a wake, so it plays for 12 wakes, about 12 frames, and not the 24
# that one tick a wake takes.
class TestGBATicksPerWake < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  private def game(tick_rate:)
    tune = Score.new(tempo: tick_rate, ticks_per_beat: 60, length: 24, plays_once: true,
                     parts: [Part.new(plays: :wave, notes: [Note.new(at: 0, key: :C4, length: 2)])])
    VBlank.build("GBATICKWAKE", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 60
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 3
        count = count + 1
      end
    end
  end

  # How many frames the cartridge says the song is playing in.
  private def frames_playing(built, frames)
    reader = VBlank::Diagnostics::Verifier.new(built, frames: frames)
    reader.watch_sound_names
    reader.sound_names_by_frame.count(&:song)
  ensure
    reader&.close
  end

  def test_a_song_at_two_ticks_a_wake_plays_for_half_as_long
    one_a_wake = frames_playing(game(tick_rate: 60), 60)
    two_a_wake = frames_playing(game(tick_rate: 120), 60)

    assert_in_delta 24, one_a_wake, 3, "one tick a wake: 24 ticks take 24 wakes"
    assert_in_delta 12, two_a_wake, 3, "two ticks a wake: 24 ticks take 12 wakes"
  end
end
