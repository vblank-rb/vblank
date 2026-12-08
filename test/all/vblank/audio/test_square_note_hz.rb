# frozen_string_literal: true

require "test_helper"

# A note on a square voice that names its pitch in hertz (`hz:` on a Score::Note), for a pitch between the keys. The
# interpreter's sound log holds the hertz as written; a console rounds it to the nearest pitch its own voice can make.
class TestSquareNoteHz < Minitest::Test
  Score = VBlank::Audio::Score

  TEMPO = 3240

  private def score(*notes, plays: nil)
    Score.new(tempo: TEMPO, ticks_per_beat: 1, length: 20, plays_once: true,
              parts: [Score::Part.new(notes: notes, plays: plays)])
  end

  private def game_of(song, console: nil)
    options = console ? VBlank::Cartridge::Options.new(console: console) : VBlank::Cartridge::Options.new
    b = VBlank::Builder.new(options: options)
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [song]
      game_loop do
        music.play 0
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  private def voices_of(song, console: nil)
    Reference.new.run(game_of(song, console: console), frames: 6).audio.select { |entry| entry.first == :voice && entry[3].positive? }
  end

  def test_a_square_note_plays_the_pitch_it_names
    voice = voices_of(score(Score::Note.new(at: 0, hz: 443.9))).first

    assert_in_delta 443.9, voice[3], 0.001
  end

  def test_the_same_note_plays_on_every_console_that_plays_a_square
    %i[gba gbc snes genesis ps1].each do |console|
      assert_equal 1, voices_of(score(Score::Note.new(at: 0, hz: 443.9)), console: console).size, console.to_s
    end
  end

  def test_a_note_with_a_key_and_hz_is_refused
    error = assert_raises(ArgumentError) { score(Score::Note.new(at: 0, key: :A4, hz: 443.9)).to_song }
    assert_match(/hz/, error.message)
  end

  def test_an_hz_that_is_not_a_positive_number_is_refused
    [0, -5, "loud"].each do |bad|
      assert_raises(ArgumentError, bad.inspect) { score(Score::Note.new(at: 0, hz: bad)).to_song }
    end
  end

  def test_the_wave_voice_cannot_name_one
    error = assert_raises(ArgumentError) { score(Score::Note.new(at: 0, hz: 443.9), plays: :sawtooth).to_song }
    assert_match(/hz/, error.message)
  end
end
