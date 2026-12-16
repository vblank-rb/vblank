# frozen_string_literal: true

require "test_helper"

# A song with notes that name the chip's own attenuation (`attenuation:` on a Score::Note), played by each run that plays
# games as the Genesis: the game as C, JavaScript and Ruby are checked against the interpreter's sound log after every
# pass (game_player), so a player that does not log the attenuation as the interpreter does fails. The Genesis cartridge's
# own register is in test/lowering/genesis/vblank/ir/backends/genesis/test_genesis_song_attenuation.rb.
class TestNoteAttenuationOnTheGenesis < Minitest::Test
  Score = VBlank::Audio::Score
  NoteFall = VBlank::Audio::NoteFall

  TEMPO = 3240

  private def game(notes, plays: nil)
    score = Score.new(tempo: TEMPO, ticks_per_beat: 1, length: 20, plays_once: true,
                      parts: [Score::Part.new(notes: notes, plays: plays)])
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count.write_value count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  private def voices_of(audio) = audio.select { |entry| entry.first == :voice && entry[3].positive? }

  def test_a_square_note_that_names_an_attenuation_logs_it
    note = Score::Note.new(at: 0, key: :A4, attenuation: 8)
    voices = voices_of(game_player.run(game([note]), frames: 12).audio)

    assert_equal [NoteFall.attenuating(8)], voices.map { |voice| voice[10] }
    assert_equal [2], voices.map { |voice| voice[4] }
  end

  def test_an_attenuation_that_falls_logs_both
    note = Score::Note.new(at: 0, key: :A4, attenuation: 5, fall: { steps: 2, every: 2, after: 3 })
    voices = voices_of(game_player.run(game([note]), frames: 12).audio)

    assert_equal [NoteFall.new(steps: 2, after: 853, every: 569, attenuation: 5)], voices.map { |voice| voice[10] }
  end

  def test_a_drum_hit_that_names_an_attenuation_logs_it
    note = Score::Note.new(at: 0, key: :C4, attenuation: 11)
    voices = voices_of(game_player.run(game([note], plays: :noise), frames: 12).audio)

    assert_equal [NoteFall.attenuating(11)], voices.map { |voice| voice[10] }
  end

  def test_notes_that_name_an_attenuation_beside_ones_that_do_not
    notes = [Score::Note.new(at: 0, key: :A4, attenuation: 13), Score::Note.new(at: 3, key: :C5, volume: 9),
             Score::Note.new(at: 6, key: :A4, fall: { steps: 1, every: 1 }), Score::Note.new(at: 9, key: :A4, attenuation: 13)]
    voices = voices_of(game_player.run(game(notes), frames: 20).audio)

    assert_equal [13, nil, nil, 13], voices.map { |voice| voice[10]&.attenuation }
  end
end
