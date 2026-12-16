# frozen_string_literal: true

require "test_helper"
require "recorded_row_games"

# A song's recorded notes are looked up in the sound program by the number of their row of the pitch
# table. Up to 256 rows that number is a byte, and each field of the row is read from a table of its
# own by it; more rows keep the pointer worked out from the number
# (SoundProgram::LanesAt#split_rows?). Both are held to the interpreter pass by pass.
class TestSNESRecordedRowTables < Minitest::Test
  include RecordedRowGames

  SNES = VBlank::IR::Backends::SNES
  LanesAt = SNES::Runtime::SoundProgram::LanesAt

  private def lanes_with(rows) = LanesAt.new(*([nil] * LanesAt.members.size)).with(rows: Array.new(rows))

  def test_the_rows_are_read_by_tables_up_to_two_hundred_and_fifty_six_of_them
    assert_predicate lanes_with(256), :split_rows?, "256 rows, a byte each"
    refute_predicate lanes_with(257), :split_rows?, "257 rows"
  end

  def test_a_song_of_two_hundred_and_forty_rows_agrees_with_the_interpreter
    program = recorded_rows_game(60).program(console: :snes)

    assert_operator SNES::CheckedRun.new.run(program, frames: 700).audio.size, :>, 0
  end

  def test_a_song_of_two_hundred_and_sixty_rows_agrees_with_the_interpreter
    program = recorded_rows_game(65).program(console: :snes)

    assert_operator SNES::CheckedRun.new.run(program, frames: 760).audio.size, :>, 0
  end
end
