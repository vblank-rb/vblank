# frozen_string_literal: true

require "test_helper"

# What `exact_loop: true` on a Score hands every build: the loop's exact start and length in frames, and
# what a player counts from them (IR::Tunes.exact_loop). The songs are played in
# test/console/genesis/vblank/audio/test_exact_song_loop_on_the_genesis.rb.
class TestExactSongLoop < Minitest::Test
  Score = VBlank::Audio::Score

  # A tick is 15/14 of a frame at this tempo.
  private def score(exact_loop: true, **said)
    notes = [Score::Note.new(at: 0, key: :C4)]
    Score.new(tempo: 140, ticks_per_beat: 24, length: 7, exact_loop: exact_loop, parts: [Score::Part.new(notes: notes)], **said)
  end

  private def song_node(song) = VBlank::IR::Build.song(:tune, **song)

  def test_the_song_holds_the_exact_loop_in_frames
    song = score.to_song

    assert_equal 0r, song[:loop_start]
    assert_equal Rational(15, 2), song[:loop_length]
    assert_equal 8, song[:total_frames]
  end

  def test_a_score_that_does_not_ask_holds_nothing
    song = score(exact_loop: false).to_song

    refute song.key?(:loop_length)
    assert_nil VBlank::IR::Tunes.exact_loop(song_node(song))
  end

  def test_a_loop_of_whole_frames_has_nothing_to_count
    whole = Score.new(tempo: 150, ticks_per_beat: 24, length: 8, exact_loop: true,
                      parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4)])])

    assert_nil VBlank::IR::Tunes.exact_loop(song_node(whole.to_song))
  end

  def test_the_count_comes_round_where_the_half_frame_adds_up
    exact = VBlank::IR::Tunes.exact_loop(song_node(score.to_song))

    assert_equal 7, exact.whole
    assert_equal 0x8000, exact.fraction
    assert_equal 0, exact.first_fraction
  end

  def test_a_song_that_plays_once_does_not_come_round
    assert_nil VBlank::IR::Tunes.exact_loop(song_node(score(plays_once: true).to_song))
  end

  def test_the_setting_must_be_true_or_false
    assert_raises(ArgumentError) { score(exact_loop: 1).to_song }
  end
end
