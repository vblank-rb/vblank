# frozen_string_literal: true

require "test_helper"

# How much of the Genesis's 64 KB song table a song that comes round takes. The table holds a part's notes once for
# the first time round and once for every time after, and for a song that loops from where a note starts, the later
# notes are the first's last ones, so they are named there and not written twice (SongTable#song_words).
class TestGenesisSongTableSize < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score

  # A tick is a frame at 3600 beats a minute.
  NOTES = 2100

  private def program_with(notes, loop_from: nil)
    parts = [Score::Part.new(notes: notes)]
    score = Score.new(tempo: 3600, ticks_per_beat: 1, length: notes.size + 4, loop_from: loop_from, parts: parts)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [score]
      game_loop do
        music.play 0
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  private def notes(count) = Array.new(count) { |tick| Score::Note.new(at: tick, key: 40 + (tick % 12)) }

  def test_a_song_of_two_thousand_notes_that_loops_from_its_start_is_built_and_played
    run = Genesis::CheckedRun.new.run(program_with(notes(NOTES)), frames: 40)

    assert_operator run.audio.count { |entry| entry.first == :note && entry[2].positive? }, :>=, 30
  end

  def test_a_song_that_loops_from_a_later_note_is_built_and_played
    run = Genesis::CheckedRun.new.run(program_with(notes(NOTES), loop_from: 10), frames: 40)

    assert_operator run.audio.count { |entry| entry.first == :note && entry[2].positive? }, :>=, 30
  end

  def test_a_song_of_more_than_the_table_holds_is_still_refused
    error = assert_raises(VBlank::BuildError) { Genesis::CheckedRun.new.run(program_with(notes(20_000)), frames: 4) }

    assert_match(/song table/, error.message)
  end
end
