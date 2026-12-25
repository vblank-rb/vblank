# frozen_string_literal: true

require "stringio"

# A recording, a beep and a song, each in a game with no line that asks for sound, heard in a
# console's emulator, and a song a game declares and never plays, which builds and is silent. A test
# class that includes this names its console with #console.
module HeardWithNoSoundLine
  FRAMES_PLAYED = 60
  # The least a speaker swings, from its lowest sample to its highest, where a sound is heard: a
  # silent console holds one level, which is not always nought.
  HEARD_SWING = 1500

  def test_a_recording_is_heard = assert_heard(recording_game)

  def test_a_beep_is_heard = assert_heard(beep_game)

  def test_a_song_is_heard = assert_heard(song_game)

  def test_a_song_declared_and_never_played_builds_and_is_silent
    assert_operator swing_of(unplayed_song_game), :<=, HEARD_SWING
  end

  # The sound starts on the tenth pass and goes on, so the last two thirds of the run hold it.
  private def assert_heard(game) = assert_operator(swing_of(game), :>, HEARD_SWING)

  # How far the left speaker swings over the last two thirds of the run.
  private def swing_of(game)
    rom = game.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0)
    reader.step(FRAMES_PLAYED)
    left = reader.audio_samples.each_slice(2).map(&:first)
    low, high = left.drop(left.size / 3).minmax
    high - low
  end

  private def unplayed_song_game
    VBlank.game("UNSUNG", consoles: [console]) do
      screen :bitmap
      song(:tune) { note :A4, :whole }
      game_loop {}
    end
  end

  private def recording_game
    VBlank.game("RECORDED", consoles: [console]) do
      screen :bitmap
      boom = sample :boom, pcm: ([100] * 8 + [-100] * 8) * 100, rate: 8000
      pass = 0
      game_loop do
        pass += 1
        boom.play(loop: true) if pass == 10
      end
    end
  end

  private def beep_game
    VBlank.game("BEEPED", consoles: [console]) do
      screen :bitmap
      pass = 0
      game_loop do
        pass += 1
        beep 440, decay: :none if pass == 10
      end
    end
  end

  private def song_game
    VBlank.game("SUNG", consoles: [console]) do
      screen :bitmap
      song(:tune) do
        note :A4, :whole
        note :A4, :whole
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == 10
      end
    end
  end
end
