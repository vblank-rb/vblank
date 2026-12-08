# frozen_string_literal: true

require "test_helper"
require "title_tune_games"

# How big a Genesis game's song table is. A tune of seven parts of different lengths, each looping on its own
# (Audio::Score::Part's `length:`), is more than a thousand notes. The table holds each note once for its first
# time round and once for every time after, and a note of a game that needs none of a note's swell, recording,
# wobble or shape words is NOTE_SHORT_BYTES long, not NOTE_BYTES, which together keep it under the 64 KB the
# player's places can name.
class TestGenesisShortNotes < Minitest::Test
  include TitleTuneGames

  Genesis = VBlank::IR::Backends::Genesis

  # The cartridge's data sections (the song table among them) of the tune's game.
  private def data_bytes = Genesis.new.build(title_tune_game).built.bytes.fetch(:data)

  def test_a_tune_of_parts_that_loop_on_their_own_fits_the_song_table
    # Before notes were short, this tune's table came to over 68,000 bytes and the build refused it.
    assert_operator data_bytes, :<, 60_000
  end

  def test_the_tune_plays_as_the_interpreter_does
    program = title_tune_game
    program.console = :genesis
    Genesis::CheckedRun.new.run(program, frames: 400)
  end

  # A note of a tune that has rests says the frame its rest comes on, and the part keeps one rest for them all, so the
  # table has no entry for a rest. The tune's table was over 45,000 bytes with its rests in it.
  def test_a_tune_keeps_no_rest_of_its_own_in_the_song_table
    assert Genesis::Music.note_ends?(title_tune_game)
    assert_operator data_bytes, :<, 32_000
  end

  def test_the_tune_plays_as_the_interpreter_does_while_the_music_volume_moves
    program = title_tune_game(volume: 50)
    program.console = :genesis
    Genesis::CheckedRun.new.run(program, frames: 400)
  end

  def test_the_tune_plays_as_the_interpreter_does_keeping_the_fraction_of_a_frame_its_loops_have
    program = title_tune_game(title_score(exact: true))
    program.console = :genesis
    assert Genesis::Music.note_ends?(program)
    Genesis::CheckedRun.new.run(program, frames: 400)
  end

  def test_a_tune_with_few_rests_keeps_them
    refute Genesis::Music.note_ends?(VBlank.game("FEW", consoles: %i[gba genesis]) do
      enable_sound
      song(:tune) { voice(:lead) { |v| v.note :C4, :quarter } }
      play_song :tune
      game_loop { nil }
    end.program)
  end

  def test_a_game_with_a_wobbling_note_keeps_notes_as_long_as_before
    shortened = Genesis::Music.short_notes?(title_tune_game)
    assert shortened, "a game of plain notes keeps them short"

    wobbling = VBlank.game "WOBBLY", consoles: %i[gba genesis] do
      enable_sound
      song(:tune) { voice(:lead) { |v| v.note :C4, :quarter, vibrato: { depth: 5 } } }
      play_song :tune
      game_loop { nil }
    end
    refute Genesis::Music.short_notes?(wobbling.program)
  end
end
