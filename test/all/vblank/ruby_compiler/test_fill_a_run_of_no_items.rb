# frozen_string_literal: true

require "test_helper"

# `fill` over a run of no items works out nothing, so a value that reads another Array out of its
# range stops no game: Ruby gives nil for that read and the fill does nothing.
class TestFillARunOfNoItems < Minitest::Test
  private def filled_from_another_list(count_start, at_start)
    program = VBlank.game("FILLNONE", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      board = Array.new(8, 0)
      other = Array.new(2, 5)
      count = var :count, count_start
      at = var :at, at_start
      done = var :done, 0
      first = var :first, 0
      game_loop do
        board.fill other[at], from: 0, count: count
        done += 1
        other[1] = done
        first = board[0]
      end
    end.program(console: game_console)
    game_player.run(program, frames: 4)
  end

  def test_a_run_of_no_items_never_works_out_its_value
    assert_operator filled_from_another_list(0, 9)[:done], :>=, 3
  end

  def test_a_run_whose_value_reads_another_list_fills_it
    run = filled_from_another_list(3, 1)

    assert_equal run[:done] - 1, run[:first]
  end
end
