# frozen_string_literal: true

require "test_helper"
require "stringio"

# The warning for a test on a line of its own: given for that line alone, once, and not for a write
# that keeps a yes or no.
class TestWarningsOfDroppedTests < Minitest::Test
  Ply = Struct.new(:jumping, :depth) do
    def initialize(jumping: false, depth: 0) = super
  end

  class Board
    def initialize
      @plies = Array.new(4) { Ply.new }
      @level = 0
      @mine = 1
    end

    def yours? = @mine == 1

    def open_ply(depth, jumping)
      ply = @plies[@level]
      ply.jumping = jumping
      ply.depth = depth
    end

    def keep
      ply = @plies[@level]
      ply.jumping = yours?
      ply.depth = 1
    end

    def turn = @mine = 3 - @mine
    def deeper = @level = (@level + 1) % 4
    def jumping? = @plies[@level].jumping

    def weigh(count)
      count > 3
      @level = count % 4
    end
  end

  private def warnings_of(&game)
    out = StringIO.new
    VBlank.build("CASE", console: :gba, out: StringIO.new, err: out, &game)
    out.string.lines.grep(/A test on a line of its own/)
  end

  def test_a_yes_or_no_handed_to_a_method_and_kept_in_a_field_warns_of_nothing
    warnings = warnings_of do
      board = Board.new
      n = 0
      game_loop do
        board.open_ply(n, n > 3)
        n += 1
        draw_number 1, 0, 0, :white if board.jumping?
      end
    end

    assert_empty warnings
  end

  def test_a_yes_or_no_a_method_gives_kept_in_a_field_warns_of_nothing
    warnings = warnings_of do
      board = Board.new
      n = 0
      game_loop do
        board.turn
        board.keep
        board.deeper
        n += 1
        draw_number 1, 0, 0, :white if board.jumping?
      end
    end

    assert_empty warnings
  end

  def test_a_test_alone_in_a_method_called_twice_is_told_once
    warnings = warnings_of do
      board = Board.new
      n = 0
      game_loop do
        board.weigh(n)
        board.weigh(n + 1)
        n += 1
      end
    end

    assert_equal 1, warnings.size, warnings.join
  end
end
