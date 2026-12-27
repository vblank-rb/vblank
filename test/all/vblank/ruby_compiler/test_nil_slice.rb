# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Which reads past the end of an Array stop a game when a line of it takes no nil
# (RubyCompiler::NilSlice), and which still give nil.
class TestNilSlice < Minitest::Test
  # A move lands two places along for each square, so every move is on the board.
  module Board
    NEXTS = [1, 2, 3, 4, 5, 6, 7, 0].freeze
    def self.landing(square, way) = NEXTS[(square * 2) + way]
  end

  # Three places along for each square takes some moves past the end of the same board.
  module ShortBoard
    NEXTS = [1, 2, 3, 4, 5, 6, 7, 0].freeze
    def self.landing(square, way) = NEXTS[(square * 3) + way]
  end

  include RubyAnswers

  # A board game's shape: one method reads where a move lands from two places, one answer goes
  # through two names to `index`, which takes no nil, and the lines behind `index` are walked only
  # where it can be built. So the reading that refuses it never walks the write that brought the
  # nil. Only that read stops; the read beside it gives nil as Ruby does.
  def test_a_refused_line_stops_only_the_reads_its_nil_comes_from
    agrees("a read beside one refused", reads: %i[found hits ahead jumper], passes: 8, on: COMPILER) do
      seen = [0, 1, 2, 3, 4, 5, 6, 7]
      goals = [0, 1]
      items = [3, 4]
      at = way = found = hits = ahead = 0
      jumper = cursor = 1
      game_loop do
        step = goals.index(at & 1)
        way = step if step
        cursor = jumper
        spot = seen.index(cursor)
        if spot
          jumper = Board.landing(at & 3, way)
          found += 1
        end
        ahead = Board.landing(1, 1)
        other = items[at % 3]
        hits += 1 if other == 3
        at += 1
      end
    end
  end

  def test_the_read_behind_a_refused_line_stops_where_ruby_has_nil
    stops("the read behind a refused line", /has no such item/, passes: 6, on: COMPILER) do
      seen = [0, 1, 2, 3, 4, 5, 6, 7]
      goals = [0, 1]
      items = [3, 4]
      at = way = found = hits = ahead = 0
      jumper = cursor = 1
      game_loop do
        step = goals.index(at & 1)
        way = step if step
        cursor = jumper
        spot = seen.index(cursor)
        if spot
          jumper = ShortBoard.landing(at & 3, way)
          found += 1
        end
        ahead = ShortBoard.landing(1, 1)
        other = items[at % 3]
        hits += 1 if other == 3
        at += 1
      end
    end
  end
end
