# frozen_string_literal: true

require "test_helper"

# An Array of tables walked by `each` is written out round by round however long it is, since each
# round names a table of its own, which a loop the game runs cannot.
class TestArrayOfTables < Minitest::Test
  def test_each_over_more_tables_than_a_walk_is_written_out_for_reads_each_one
    program = VBlank.game("TABLES", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      at = var :at, 0
      total = var :total, 0
      tables = Array.new(100) { |n| table :"row_#{n}", [n, n + 1, n + 2], width: :byte }
      game_loop do
        tables.each { |each_table| total += each_table[at] }
        at = (at + 1) % 3
      end
    end.program(console: game_console)
    run = game_player
    run.run(program, frames: 3)

    # Pass one reads item 0 of every table (0 to 99), pass two item 1, pass three item 2.
    assert_equal (0..99).sum + (1..100).sum + (2..101).sum, run[:total]
  end
end
