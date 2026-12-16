# frozen_string_literal: true

require "test_helper"

# A song with notes that fall by a set number of attenuation steps every tick (`fall:` on a Score::Note), played by
# each run that plays games as the Genesis: the game as C, JavaScript and Ruby are checked against the interpreter's
# sound log after every pass (game_player), so a player that does not log the fall as the interpreter does fails. The
# Genesis cartridge's own register is in test/lowering/genesis/vblank/ir/backends/genesis/test_genesis_song_falls.rb.
class TestNoteFallOnTheGenesis < Minitest::Test
  Score = VBlank::Audio::Score
  NoteFall = VBlank::Audio::NoteFall

  # 54 ticks a second, so a tick is 10/9 of a frame.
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

  def test_a_square_note_that_falls_logs_its_fall
    note = Score::Note.new(at: 0, key: :A4, volume: 15, fall: { steps: 4, every: 1 })
    voices = voices_of(game_player.run(game([note]), frames: 12).audio)

    assert_equal [NoteFall.new(steps: 4, after: 284, every: 284)], voices.map { |voice| voice[10] }
  end

  def test_a_note_that_falls_late_and_one_that_does_not_each_log_what_they_say
    notes = [Score::Note.new(at: 0, key: :A4, volume: 15, fall: { steps: 2, every: 2, after: 3 }),
             Score::Note.new(at: 5, key: :C5, volume: 9)]
    voices = voices_of(game_player.run(game(notes), frames: 12).audio)

    assert_equal [NoteFall.new(steps: 2, after: 853, every: 569), nil], voices.map { |voice| voice[10] }
  end

  def test_a_drum_hit_that_falls_logs_its_fall
    note = Score::Note.new(at: 0, key: :C4, volume: 15, fall: { steps: 4, every: 1 })
    voices = voices_of(game_player.run(game([note], plays: :noise), frames: 12).audio)

    assert_equal [NoteFall.new(steps: 4, after: 284, every: 284)], voices.map { |voice| voice[10] }
  end

  def test_two_notes_that_fall_alike_and_one_that_falls_otherwise_each_keep_their_own
    notes = [Score::Note.new(at: 0, key: :A4, volume: 15, fall: { steps: 4, every: 1 }),
             Score::Note.new(at: 2, key: :A4, volume: 15, fall: { steps: 1, every: 1 }),
             Score::Note.new(at: 4, key: :A4, volume: 15, fall: { steps: 4, every: 1 })]
    voices = voices_of(game_player.run(game(notes), frames: 12).audio)

    assert_equal [4, 1, 4], voices.map { |voice| voice[10].steps }
  end
end
