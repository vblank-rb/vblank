# frozen_string_literal: true

require "minitest/autorun"
require_relative "../checkers/search"

# What the computer chooses, with no screen.
class SearchTest < Minitest::Test
  EASY = 1
  NORMAL = 3
  HARD = 5

  def test_it_takes_two_pieces_in_place_of_one
    position = theirs(<<~BOARD)
      ........
      ..w...w.
      ...r...r
      ........
      .....r..
      ........
      ........
      ........
    BOARD

    assert_equal [Squares.at(1, 2), Squares::DOWN], choice(position, NORMAL)
  end

  # To go down gives a man away. To go left is safe.
  def test_it_does_not_give_a_man_away
    position = theirs(<<~BOARD)
      ........
      ........
      ........
      ..w.....
      ........
      ....r...
      ........
      ........
    BOARD

    16.times do |first|
      assert_equal [Squares.at(3, 2), Squares::LEFT], choice(position, NORMAL, first * 8)
    end
  end

  # Your one man stands on the edge. A king in front of it, with another behind, shuts it in.
  def test_it_does_the_last_move_that_wins
    position = theirs(<<~BOARD)
      ........
      ........
      ........
      W.W.....
      ........
      r.......
      ........
      ........
    BOARD
    square, way = choice(position, NORMAL)
    position.play square, way, false

    assert position.stuck?, "you can still move on\n#{position}"
  end

  # It looks at fewer moves than a search of every move does, and must choose one as good.
  def test_it_finds_the_same_score_as_a_search_of_every_move
    random = Random.new(3)
    30.times do
      position = random_position(random)
      next if position.stuck?

      square, way = choice(position, 3, random.rand(128))
      jumping = position.must_jump?
      best = every_move(position, 3)
      yours = position.yours?
      position.play square, way, jumping
      reached = every_move(position, position.yours? == yours ? 3 : 2)

      assert_equal best, reached, "on\n#{position}"
    end
  end

  # Ten games each, of twenty points.
  def test_normal_beats_easy = assert_operator(points(NORMAL, EASY), :>, 12)
  def test_hard_beats_normal = assert_operator(points(HARD, NORMAL), :>, 12)

  private

  def theirs(text) = Position.drawn(text, yours: false)

  def choice(position, depth, first = 0)
    search = Search.new
    search.start position, depth, first
    search.step until search.done?
    [search.square, search.way]
  end

  def random_position(random)
    position = Position.new
    random.rand(6..60).times do
      jumping = position.must_jump?
      break if position.stuck?

      moves = 32.times.to_a.product([0, 1, 2, 3]).select { |square, way| position.allowed?(square, way, jumping) }
      square, way = moves.sample(random: random)
      position.play square, way, jumping
      position.keep_moves
    end
    position
  end

  # The score with best play, with nothing left out. Losing counts the same however late.
  def every_move(position, depth)
    jumping = position.must_jump?
    return position.score if depth <= 0 && !jumping

    yours = position.yours?
    scores = 32.times.to_a.product([0, 1, 2, 3]).filter_map do |square, way|
      next unless position.allowed?(square, way, jumping)

      position.play square, way, jumping
      score = every_move(position, position.yours? == yours ? depth : depth - 1)
      position.take_back
      score
    end
    return (yours ? Search::WON : -Search::WON) if scores.empty?

    yours ? scores.min : scores.max
  end

  # Ten games, five from each side: two points for a win and one for a draw.
  def points(depth, other_depth)
    random = Random.new(11)
    10.times.sum do |game|
      mine_is_yours = game.even?
      position = Position.new
      turns = 0
      until position.stuck? || turns > 160
        mine = position.yours? == mine_is_yours
        square, way = choice(position, mine ? depth : other_depth, random.rand(128))
        position.play square, way, position.must_jump?
        position.keep_moves
        turns += 1
      end
      next 1 unless position.stuck?

      position.yours? == mine_is_yours ? 0 : 2
    end
  end
end
