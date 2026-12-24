# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The right side of `||` and `&&` is worked out only where Ruby works it out, so an item of a list
# read there is not read at a place past the list's end that the left side rules out. A `list` is
# not Ruby, so each case plays the game on the compiler and asserts the answer Ruby gives for the
# same code with an Array, pass by pass where a pass changes it.
class TestJoinedTestReadsListItems < Minitest::Test
  include RubyAnswers

  def test_or_skips_the_read_once_the_left_decides
    player = played_game(2) do
      things = list :things, capacity: 4, full_of: 0
      i = 9
      seen = 0
      game_loop do
        seen = 1 if i >= 4 || things[i] == 0
        i += 1 if pressed(:a) # a write, so that i is a number the game keeps
      end
    end

    assert_equal 1, player[:seen]
  end

  def test_and_skips_the_read_once_the_left_rules_it_out
    player = played_game(2) do
      things = list :things, capacity: 4, full_of: 0
      things[1] = 7
      i = 9
      ok = true
      skipped = 1
      found = 0
      game_loop do
        skipped = 0 if i < 4 && things[i] == 0
        i = 1 if i == 9
        found = 1 if ok && things[i] == 7
      end
    end

    assert_equal [1, 1], [player[:skipped], player[:found]]
  end

  def test_unless_on_an_and
    player = played_game(2) do
      things = list :things, capacity: 4, full_of: 0
      i = 9
      seen = 0
      game_loop do
        seen = 1 unless i < 4 && things[i] == 0
        i += 1 if pressed(:a) # a write, so that i is a number the game keeps
      end
    end

    assert_equal 1, player[:seen]
  end

  def test_a_join_inside_another_test
    player = played_game(2) do
      things = list :things, capacity: 4, full_of: 0
      i = 9
      k = 0
      seen = 0
      other = 0
      game_loop do
        seen = 1 if k == 0 && (i >= 4 || things[i] == 0)
        other = 2 if k == 1 || (i < 4 && things[i] == 0)
        i += 1 if pressed(:a) # a write, so that i is a number the game keeps
        k += 1 if pressed(:a) # a write, so that k is a number the game keeps
      end
    end

    assert_equal [1, 0], [player[:seen], player[:other]]
  end

  def test_a_join_in_a_ternary_and_an_elsif
    player = played_game(2) do
      things = list :things, capacity: 4, full_of: 0
      i = 9
      k = 1
      picked = 0
      chosen = 0
      game_loop do
        picked = i < 4 && things[i] == 0 ? 1 : 2
        if k == 0
          chosen = 3
        elsif i < 4 && things[i] == 0
          chosen = 1
        else
          chosen = 2
        end
        i += 1 if pressed(:a) # a write, so that i is a number the game keeps
        k += 1 if pressed(:a) # a write, so that k is a number the game keeps
      end
    end

    assert_equal [2, 2], [player[:picked], player[:chosen]]
  end

  def test_a_join_kept_as_a_value
    player = played_game(2) do
      things = list :things, capacity: 4, full_of: 0
      i = 9
      by_and = 0
      by_or = 0
      game_loop do
        x = i < 4 && things[i] == 0
        by_and = x ? 1 : 2
        y = i >= 4 || things[i] == 0
        by_or = 1 if y
        i += 1 if pressed(:a) # a write, so that i is a number the game keeps
      end
    end

    assert_equal [2, 1], [player[:by_and], player[:by_or]]
  end

  def test_the_other_side_of_an_or_that_gives_an_item
    player = played_game(2) do
      things = list :things, capacity: 4, full_of: 3
      i = 9
      seen = 0
      game_loop do
        seen = (i >= 4 && 5) || things[i]
        i += 1 if pressed(:a) # a write, so that i is a number the game keeps
      end
    end

    assert_equal 5, player[:seen]
  end

  def test_a_while_and_an_until_on_a_join
    player = played_game(2) do
      things = list :things, capacity: 4, full_of: 0
      by_while = 0
      by_until = 0
      game_loop do
        j = 0
        j += 1 while j < 4 && things[j] == 0
        by_while = j
        j = 0
        j += 1 until j >= 4 || things[j] != 0
        by_until = j
      end
    end

    assert_equal [4, 4], [player[:by_while], player[:by_until]]
  end

  def test_a_place_the_game_works_out_and_a_negative_one
    player = played_game(3) do
      things = list :things, capacity: 4, full_of: 0
      k = 0
      j = 0
      n = -9
      picked = 0
      stepped = 0
      lowest = 0
      game_loop do
        k += 1
        kept = k > 1 ? 9 : 0
        picked += 1 if kept >= 4 || things[kept] == 0
        j += 9
        stepped += 1 if j >= 4 || things[j] == 0
        lowest = 1 if n < 0 || things[n] == 0
        n += 1 if pressed(:a) # a write, so that n is a number the game keeps
      end
    end

    assert_equal [3, 3, 1], [player[:picked], player[:stepped], player[:lowest]]
  end

  def test_a_place_worked_out_by_min
    player = played_game(3) do
      things = list :things, capacity: 4, full_of: 0
      k = 0
      seen = 0
      game_loop do
        k += 1
        j = [k * 3, 9].min
        seen += 1 if j >= 4 || things[j] == 0
      end
    end

    assert_equal 3, player[:seen]
  end

  def test_two_lists_and_a_table_on_the_right
    player = played_game(2) do
      a = list :a, capacity: 4, full_of: 0
      b = list :b, capacity: 20, full_of: 0
      t = table :t, [1, 2, 3, 4]
      i = 9
      two = 0
      count = 0
      by_table = 0
      game_loop do
        two = 1 if i >= 4 || (a[i] == 0 && b[i] == 0)
        count = 1 if i >= 4 || a[i] + 1 == 1
        by_table = 1 if i >= 4 || t[i] == 1
        i += 1 if pressed(:a) # a write, so that i is a number the game keeps
      end
    end

    assert_equal [1, 1, 1], [player[:two], player[:count], player[:by_table]]
  end

  # An item at a place written in the program, inside the list, is read on every pass, joined.
  def test_an_item_at_a_place_inside_the_list_is_still_read
    player = played_game(2) do
      things = list :things, capacity: 3, full_of: 5
      i = 9
      seen = 0
      game_loop do
        seen = 1 if i >= 4 || things[1] == 5
        i += 1 if pressed(:a) # a write, so that i is a number the game keeps
      end
    end

    assert_equal 1, player[:seen]
  end
end
