# frozen_string_literal: true

require "test_helper"

# A counted loop that reads its turn number as `i % n` and `i / n` is given a column and a row
# stepped beside the turn (IR::StepsBesideTurn). What the game sees must not change: every turn's
# column and row are the remainder and quotient, whatever else the loop does.
class TestTurnReadAsColumnAndRow < Minitest::Test
  private def final_values(program)
    interpreter = VBlank::IR::Backends::Reference.new.run(program, frames: 2)
    %i[cols rows].to_h { |name| [name, interpreter[name]] }
  end

  def test_a_grid_walked_in_one_loop_reads_each_turns_column_and_row
    game = VBlank.game("GRID", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      cols = var :cols, 0
      rows = var :rows, 0
      game_loop do
        cols = 0
        rows = 0
        360.times do |i|
          cols = (cols * 31 + i % 20) & 0xFFFFF
          rows = (rows * 31 + i / 20) & 0xFFFFF
        end
      end
    end
    expected_cols = (0...360).reduce(0) { |sum, i| (sum * 31 + i % 20) & 0xFFFFF }
    expected_rows = (0...360).reduce(0) { |sum, i| (sum * 31 + i / 20) & 0xFFFFF }

    assert_equal({ cols: expected_cols, rows: expected_rows }, final_values(game.program(console: game_console)))
    game_player.run(game.program(console: game_console), frames: 2)
  end

  def test_a_loop_that_skips_a_turn_with_next_still_reads_each_turns_column_and_row
    game = VBlank.game("GRID NEXT", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      cols = var :cols, 0
      rows = var :rows, 0
      game_loop do
        cols = 0
        rows = 0
        100.times do |i|
          next if i % 3 == 0

          cols = (cols * 31 + i % 7) & 0xFFFFF
          rows = (rows * 31 + i / 7) & 0xFFFFF
        end
      end
    end
    expected_cols = (0...100).reject { |i| (i % 3).zero? }.reduce(0) { |sum, i| (sum * 31 + i % 7) & 0xFFFFF }
    expected_rows = (0...100).reject { |i| (i % 3).zero? }.reduce(0) { |sum, i| (sum * 31 + i / 7) & 0xFFFFF }

    assert_equal({ cols: expected_cols, rows: expected_rows }, final_values(game.program(console: game_console)))
    game_player.run(game.program(console: game_console), frames: 2)
  end

  def test_a_loop_that_divides_by_two_different_numbers_reads_each_turns_answers
    game = VBlank.game("GRID TWO", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      cols = var :cols, 0
      rows = var :rows, 0
      game_loop do
        cols = 0
        rows = 0
        200.times do |i|
          cols = (cols * 31 + i % 20) & 0xFFFFF
          rows = (rows * 31 + i / 8) & 0xFFFFF
        end
      end
    end
    expected_cols = (0...200).reduce(0) { |sum, i| (sum * 31 + i % 20) & 0xFFFFF }
    expected_rows = (0...200).reduce(0) { |sum, i| (sum * 31 + i / 8) & 0xFFFFF }

    assert_equal({ cols: expected_cols, rows: expected_rows }, final_values(game.program(console: game_console)))
    game_player.run(game.program(console: game_console), frames: 2)
  end

  def test_a_loop_inside_a_loop_reads_each_loops_own_column_and_row
    game = VBlank.game("GRID NESTED", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      cols = var :cols, 0
      rows = var :rows, 0
      game_loop do
        cols = 0
        rows = 0
        3.times do |i|
          cols = (cols * 31 + i % 2) & 0xFFFFF
          70.times do |j|
            cols = (cols * 31 + j % 5) & 0xFFFFF
            rows = (rows * 31 + j / 5 + i) & 0xFFFFF
          end
        end
      end
    end
    cols = 0
    rows = 0
    3.times do |i|
      cols = (cols * 31 + i % 2) & 0xFFFFF
      70.times do |j|
        cols = (cols * 31 + j % 5) & 0xFFFFF
        rows = (rows * 31 + j / 5 + i) & 0xFFFFF
      end
    end

    assert_equal({ cols: cols, rows: rows }, final_values(game.program(console: game_console)))
    game_player.run(game.program(console: game_console), frames: 2)
  end

  # A power of two is a mask or a shift on every console already, so no column or row is stepped
  # for it.
  def test_a_loop_that_divides_by_a_power_of_two_is_left_alone
    game = VBlank.game("GRID EIGHT", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      cols = var :cols, 0
      rows = var :rows, 0
      game_loop do
        cols = 0
        rows = 0
        100.times do |i|
          cols = (cols * 31 + i % 8) & 0xFFFFF
          rows = (rows * 31 + i / 8) & 0xFFFFF
        end
      end
    end
    names = game.program(console: game_console).walk.filter_map do |node|
      node.name if node.kind == :var_ref
    end

    assert_empty names.select { |name| name.to_s.match?(/_column_of_|_row_of_/) }
    game_player.run(game.program(console: game_console), frames: 2)
  end

  # A lowering that keeps a place by the pair reads the steps back (StepsBesideTurn.stepped_by): the
  # loop with a column and a row, and nothing for a loop with only a column or one never stepped.
  def test_a_loop_given_a_column_and_a_row_says_which_they_are
    program = VBlank.game("STEPPED", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      cols = var :cols, 0
      rows = var :rows, 0
      game_loop do
        360.times do |i|
          cols = i % 20
          rows = i / 20
        end
      end
    end.program(console: game_console)

    stepped = VBlank::IR::StepsBesideTurn.stepped_by(program.walk.find { |node| node.kind == :repeat })
    assert_equal 20, stepped.size
    assert_match(/_column_of_20\z/, stepped.column.to_s)
    assert_match(/_row_of_20\z/, stepped.row.to_s)
  end

  def test_a_loop_reading_only_a_remainder_has_no_stepped_pair
    program = VBlank.game("COLUMN ONLY", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      cols = var :cols, 0
      game_loop do
        360.times { |i| cols = i % 20 }
      end
    end.program(console: game_console)

    assert_nil VBlank::IR::StepsBesideTurn.stepped_by(program.walk.find { |node| node.kind == :repeat })
  end
end
