# frozen_string_literal: true

require "test_helper"

# `effects_take_voices_from_song:` on a sound driver reaches every song as the song node's flag, and a
# driver that does not name it leaves the songs as they were.
class TestSoundDriverEffectsTakeVoices < Minitest::Test
  Score = VBlank::Audio::Score

  private def score = Score.new(parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4)])])

  def test_a_song_under_the_driver_carries_the_flag
    driver = VBlank::Audio::SoundDriver.new(effects_take_voices_from_song: true)
    song = score.with(**driver.song_settings(score)).to_song

    assert song[:effects_take_voices]
  end

  def test_a_driver_that_does_not_name_it_leaves_the_song_alone
    song = score.with(**VBlank::Audio::SoundDriver.new.song_settings(score)).to_song

    refute song.key?(:effects_take_voices)
  end

  def test_the_setting_must_be_true_or_false
    error = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(effects_take_voices_from_song: 1) }

    assert_match(/effects_take_voices_from_song/, error.message)
  end
end
