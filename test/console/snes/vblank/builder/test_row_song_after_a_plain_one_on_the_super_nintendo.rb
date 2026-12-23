# frozen_string_literal: true

require "test_helper"

# On the Super Nintendo's sound timer, a song asked at a screen row after one asked plainly is the
# song playing from then on: a later hold and release go on with it.
class TestRowSongAfterAPlainOneOnTheSuperNintendo < Minitest::Test
  def test_a_row_song_after_a_plain_one_is_the_song_a_hold_goes_on_with
    assert game_player.run(game(row_on_pass: 30), frames: 120)
  end

  def test_a_row_song_asked_with_a_plain_one_leaves_the_plain_one_playing
    assert game_player.run(game(row_on_pass: 5), frames: 120)
  end

  # The plain ask is stamped as its pass ends, after the row, so the tune already playing is the
  # last one asked for, and plays on.
  def test_the_song_already_playing_asked_after_a_row_song_in_one_pass_is_heard
    assert game_player.run(game(row_on_pass: 30, then_plain: true), frames: 120)
  end

  # A `now: true` request between a row's song and a plain one in a pass sends the words asked so
  # far while the row's song is still held for its line.
  def test_the_song_already_playing_asked_after_a_call_and_a_row_song_is_heard
    assert game_player.run(ordered_game(%i[row plain_now plain]), frames: 120)
  end

  def test_the_song_already_playing_asked_before_and_after_an_effect_call_is_heard
    assert game_player.run(ordered_game(%i[row plain effect_now plain]), frames: 120)
  end

  def test_the_song_already_playing_asked_after_a_row_song_from_a_list_is_heard
    assert game_player.run(list_game, frames: 120)
  end

  # A game whose pass, on the thirtieth, asks what +asks+ names, in order: the other song at a row,
  # the tune already playing plainly or `now: true`, and an effect `now: true`.
  private def ordered_game(asks)
    chime = VBlank::Audio::Score.new(tempo: 150, ticks_per_beat: 24, length: 2, plays_once: true,
                                     parts: [VBlank::Audio::Score::Part.new(plays: :noise,
                                                                            notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5, length: 1)])])
    VBlank.game("ROWORDER", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 133)
      song(:tune) { |s| s.voice(:lead) { |v| 16.times { v.note :C5, :quarter } } }
      song(:other) { |s| s.voice(:lead) { |v| 16.times { v.note :G4, :quarter } } }
      sfx = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      game_loop do
        play_song :tune if count == 5
        asks.each do |ask|
          play_song :other, sent_after_rows: 200 if ask == :row && count == 30
          play_song :tune if ask == :plain && count == 30
          play_song :tune, now: true if ask == :plain_now && count == 30
          sfx.play :chime, now: true if ask == :effect_now && count == 30
        end
        count += 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  private def list_game
    tunes = %i[C5 G4].map do |key|
      VBlank::Audio::Score.new(tempo: 125, ticks_per_beat: 24, length: 96,
                               parts: [VBlank::Audio::Score::Part.new(notes: (0...96).step(8).map { |at| VBlank::Audio::Score::Note.new(at: at, key: key, length: 4) })])
    end
    VBlank.game("ROWLIST", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 133)
      music = songs :music, tunes
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 5
        music.play 1, sent_after_rows: 100 if count == 30
        music.play 0 if count == 30
        count += 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  private def game(row_on_pass:, then_plain: false)
    VBlank.game("ROWSONG", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 133)
      song(:tune) { |s| s.voice(:lead) { |v| 16.times { v.note :C5, :quarter } } }
      song(:other) { |s| s.voice(:lead) { |v| 16.times { v.note :G4, :quarter } } }
      count = var(:count, 0)
      game_loop do
        play_song :tune if count == 5
        play_song :other, sent_after_rows: 100 if count == row_on_pass
        play_song :tune if then_plain && count == row_on_pass
        hold_music if count == 60
        release_music if count == 70
        count += 1
        wait_vblank
      end
    end.program(console: :snes)
  end
end
