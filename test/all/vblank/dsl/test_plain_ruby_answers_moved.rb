# frozen_string_literal: true

require "test_helper"

# Games from the old front end's tests (test_plain_ruby*.rb), written as a game writes them, with
# plain numbers and Arrays where those tests held `var` and `list` handles. Each plays on the
# compiler and checks the variables it leaves, as Ruby would leave them.
class TestPlainRubyAnswersMoved < Minitest::Test
  private def played(frames: 3, &block)
    builder = Builder.new
    builder.instance_eval(&block)
    builder.finalize_program
    player = game_player
    player.run(builder.program, frames: frames)
    player
  end

  # `&&` and `||` ask the right side only where the left has not decided it: an index past the
  # end of an Array is read only where the guard before it holds.
  def test_the_right_of_and_skips_an_array_read_the_left_rules_out
    player = played(frames: 2) do
      things = [0, 7, 0, 0]
      i = 9
      skipped = 1
      found = 0
      game_loop do
        skipped = 0 if i < 4 && things[i] == 0
        i = 1 if i == 9
        found = 1 if things[i] == 7
      end
    end

    assert_equal [1, 1], [player[:skipped], player[:found]]
  end

  def test_the_right_of_or_skips_an_array_read_the_left_decides
    player = played(frames: 1) do
      things = [0, 0, 0, 0]
      i = 9
      seen = 0
      game_loop { seen = 1 if i >= 4 || things[i] == 0 }
    end

    assert_equal 1, player[:seen]
  end

  def test_multiple_assignment_from_instance_variables_keeps_going_later
    player = played do
      @a = 1
      @b = 2
      a, b = @a, @b
      game_loop do
        a += 1
        @a += b
      end
    end

    assert_equal [4, 7], [player[:a], player[:a_2]]
  end

  def test_a_game_number_kept_in_a_hash_or_array_is_changed_where_it_stands
    player = played(frames: 1) do
      ball = { x: 1, y: 1 }
      pair = [1, 1]
      game_loop do
        ball[:x] = 5
        ball[:y] += 2
        pair[0] = 7
        pair[1] -= 1
      end
    end

    assert_equal [5, 3, [7, 0]], [player[:ball_x], player[:ball_y], player.list(:pair)]
  end

  def test_two_names_given_one_number_are_two_variables
    player = played do
      x = y = 0
      game_loop do
        x += 1
        y += 2
      end
    end

    assert_equal [3, 6], [player[:x], player[:y]]
  end

  def test_a_name_compared_with_nil_answers_as_nil_does
    game = proc do
      target = nil
      passes = 0
      empty = 0
      held = 0
      game_loop do
        passes += 1
        target = 5 if passes == 3
        empty = target == nil ? 1 : 0
        held = nil != target ? 1 : 0
      end
    end

    before = played(frames: 2, &game)
    after = played(frames: 4, &game)

    assert_equal [1, 0], [before[:empty], before[:held]]
    assert_equal [0, 1], [after[:empty], after[:held]]
  end

  def test_or_on_a_name_that_may_hold_nil_picks_the_number_or_the_other_side
    player = played(frames: 2) do
      target = nil
      first = 0
      later = 0
      passes = 0
      game_loop do
        passes += 1
        first = target || 7 if passes == 1
        target = 3
        later = target || 7
      end
    end

    assert_equal [7, 3], [player[:first], player[:later]]
  end

  def test_nil_clears_a_name_in_game_code
    player = played(frames: 3) do
      target = 5
      passes = 0
      still = 0
      game_loop do
        passes += 1
        target = nil if passes == 2
        still = passes if target
      end
    end

    assert_equal 1, player[:still]
  end

  def test_case_takes_a_splatted_list_written_out
    player = played(frames: 1) do
      n = 10
      picked = 0
      game_loop do
        picked = case n
                 when 0..2 then 1
                 when 5, 7 then 2
                 when *[9, 10] then 3
                 else 4
                 end
      end
    end

    assert_equal 3, player[:picked]
  end

  def test_begin_end_while_runs_its_body_first
    player = played(frames: 1) do
      count = 0
      total = 0
      game_loop do
        count = 0
        begin
          count += 1
        end while count > 5
        total = count
      end
    end

    assert_equal 1, player[:total]
  end

  def test_a_game_number_swapped_through_multiple_assignment_in_a_hash_slot
    player = played do
      ball = { hp: 5 }
      hero_x = 1
      n = 3
      game_loop do
        ball[:hp], hero_x = n, n + 1
      end
    end

    assert_equal [3, 4], [player[:ball_hp], player[:hero_x]]
  end

  def test_questions_about_an_array_of_game_numbers_give_rubys_answers
    player = played(frames: 1) do
      a = 3
      b = 7
      low = 0
      high = 0
      game_loop do
        a += 0
        b += 0
        low, high = [b, a].minmax
      end
    end

    assert_equal [3, 7], [player[:low], player[:high]]
  end

  def test_sort_puts_an_array_in_order_as_ruby_does
    player = played(frames: 2) do
      up = [7, 3, 9, 3, 1]
      down = [7, 3, 9, 3, 1]
      by_key = [7, 3, 9, 3, 1]
      game_loop do
        up.sort!
        down.sort! { |a, b| b <=> a }
        by_key.sort_by! { |n| -n }
      end
    end

    assert_equal [1, 3, 3, 7, 9], player.list(:up)
    assert_equal [9, 7, 3, 3, 1], player.list(:down)
    assert_equal [9, 7, 3, 3, 1], player.list(:by_key)
  end

  def test_shift_and_pop_hand_back_the_item_they_drop
    player = played(frames: 1) do
      queue = Array.new(capacity: 8)
      front = 0
      back = 0
      ends = 0
      game_loop do
        queue << 5
        queue.push 6
        queue << 7
        front = queue.shift
        back = queue.pop
        ends = queue.first + queue.last
      end
    end

    assert_equal [5, 7, 12, [6]], [player[:front], player[:back], player[:ends], player.list(:queue)]
  end

  def test_a_range_of_game_numbers_still_builds
    player = played(frames: 1) do
      low = 2
      high = 9
      kept = 0
      game_loop do
        low += 1
        high += 1
        span = (low..high)
        kept = span.end - span.begin
      end
    end

    assert_equal 7, player[:kept]
  end

  def test_begin_end_while_on_a_game_number_goes_round_as_ruby_does
    game = proc do
      limit = 3
      seen = 0
      game_loop do
        n = 0
        begin
          n += 1
        end while n < limit
        seen = n
        limit = 0
      end
    end

    assert_equal 3, played(frames: 1, &game)[:seen]
    assert_equal 1, played(frames: 2, &game)[:seen]
  end

  def test_math_sqrt_of_a_constant
    player = played(frames: 1) do
      shown = 0
      game_loop { shown = Math.sqrt(16).to_i }
    end

    assert_equal 4, player[:shown]
  end

  # Ruby works out a slot target's index before the right side is written to anything, so
  # `xs[i], i = 7, 0` writes slot 1 and then sets i.
  def test_a_slot_index_in_a_multiple_assignment_is_worked_out_before_the_writes
    player = played(frames: 1) do
      xs = [0, 0, 0]
      i = 1
      first = 9
      second = 9
      third = 9
      game_loop do
        xs[i], i = 7, 0
        first = xs[0]
        second = xs[1]
        third = i
      end
    end

    assert_equal [0, 7, 0], [player[:first], player[:second], player[:third]]
  end

  def test_minmax_of_three_numbers_the_game_changes
    player = played(frames: 2) do
      a = 3
      b = 7
      low = 0
      high = 0
      game_loop do
        a += 0
        b += 0
        low, high = [a, a, -a].minmax
      end
    end

    assert_equal [-3, 3], [player[:low], player[:high]]
  end

  def test_minmax_of_numbers_the_game_never_changes
    player = played(frames: 1) do
      a = 3
      low = 0
      high = 0
      game_loop do
        low, high = [a, a, -a].minmax
      end
    end

    assert_equal [-3, 3], [player[:low], player[:high]]
  end

  # `tap` hands the number to the block and answers the number; the block's changes stay.
  def test_tap_on_a_number_runs_its_block_once_inside_a_branch
    counted = lambda do |written|
      player = played(frames: written) do
        hp = 5
        seen = 0
        game_loop do
          n = 0
          list = [1, 2, 3]
          if hp > 3
            0.tap { n += 10 }
            list.each { |item| n += item }
          end
          seen = n
          hp -= 3
        end
      end
      player[:seen]
    end

    assert_equal [16, 0], [counted.call(1), counted.call(2)]
  end

  def test_tap_answers_the_number_it_was_given
    player = played(frames: 1) do
      got = 0
      bumped = 0
      game_loop do
        got = 7.tap { |number| bumped = number + 1 }
      end
    end

    assert_equal [7, 8], [player[:got], player[:bumped]]
  end

  # A name set from an item holds the number read then. A method that moves the place on
  # afterward, with the place an Array of one number the game changes, leaves it.
  class PlaceMover
    def move_on(place) = place[0] += 1
  end

  def test_a_name_set_from_an_item_keeps_it_when_a_method_moves_the_place_on
    player = played(frames: 2) do
      def bump(place) = place[0] += 1
      packed = [10, 20, 30]
      at = [0]
      seen = 0
      game_loop do
        at[0] = 0
        flags = packed[at[0]]
        bump(at)
        seen = flags
      end
    end

    assert_equal [10, 1], [player[:seen], player.list(:at).first]
  end

  def test_a_name_set_from_an_item_keeps_it_when_an_objects_method_moves_the_place_on
    player = played(frames: 2) do
      mover = PlaceMover.new
      packed = [10, 20, 30]
      at = [0]
      seen = 0
      game_loop do
        at[0] = 0
        flags = packed[at[0]]
        mover.move_on(at)
        seen = flags
      end
    end

    assert_equal [10, 1], [player[:seen], player.list(:at).first]
  end

  # `f` set inside the line holds the 10 read before the call later in the line moves the place
  # on, so the line adds 10, 0 and 10.
  def test_a_name_set_inside_a_line_keeps_it_when_a_call_later_in_the_line_moves_the_place_on
    player = played(frames: 2) do
      def bump(place)
        place[0] += 1
        0
      end
      packed = [10, 20, 30]
      at = [0]
      total = 0
      game_loop do
        at[0] = 0
        total = (f = packed[at[0]]) + bump(at) + f
      end
    end

    assert_equal [20, 1], [player[:total], player.list(:at).first]
  end

  # A method that moves the place on before it reads its argument still reads the number the
  # argument was set to.
  def test_a_name_handed_to_a_method_keeps_its_number_when_the_method_moves_its_source_first
    player = played(frames: 2) do
      def bump_then_give(place, item)
        place[0] += 1
        item
      end
      packed = [10, 20, 30]
      at = [0]
      seen = 0
      game_loop do
        at[0] = 0
        item = packed[at[0]]
        seen = bump_then_give(at, item)
      end
    end

    assert_equal [10, 1], [player[:seen], player.list(:at).first]
  end

  # `held` is set on one side of an `if` in the first round of a loop, before a call moves the
  # place on; the second round reads it on the other side and gets the 10.
  def test_a_name_set_on_one_round_keeps_its_number_on_the_other_side_of_an_if_next_round
    player = played(frames: 2) do
      def bump(place) = place[0] += 1
      packed = [10, 20, 30]
      at = [0]
      seen = 0
      game_loop do
        at[0] = 0
        round = 0
        held = 0
        while round < 2
          if round == 0
            held = packed[at[0]]
            bump(at)
          else
            seen = held
          end
          round += 1
        end
      end
    end

    assert_equal 10, player[:seen]
  end

  # Calls that cannot move the place `flags` was read from leave it: a method that writes nothing,
  # a routine that writes another name, an object's method handed another place, and a method that
  # moves it on the other side of an `if` from the read.
  def test_a_name_read_across_calls_that_cannot_change_it_keeps_its_number
    player = played(frames: 2) do
      def tile_of(code) = code + 1
      def bump(place) = place[0] += 1
      mover = PlaceMover.new
      packed = [10, 20, 30]
      at = [0]
      other = [0]
      seen = 0
      sided = 0
      func(:step_other) { other[0] += 1 }
      game_loop do
        flags = packed[at[0]]
        tile_of(3)
        call :step_other
        mover.move_on(other)
        seen = flags
        held = packed[at[0]]
        if other[0] > 100
          bump(at)
        else
          sided = held
        end
      end
    end

    assert_equal [10, 10, 4], [player[:seen], player[:sided], player.list(:other).first]
  end

  def test_the_spaceship_of_game_numbers_gives_minus_one_zero_or_one
    player = played(frames: 2) do
      a = 3
      b = 7
      before = 9
      after = 9
      same = 9
      first = 0
      game_loop do
        a += 0
        before = a <=> b
        after = b <=> a
        same = a <=> 3
        first = [b, a].sort.first
      end
    end

    assert_equal [-1, 1, 0, 3], [player[:before], player[:after], player[:same], player[:first]]
  end

  def test_shift_and_pop_answer_a_branch_and_leave_the_rest
    player = played(frames: 1) do
      queue = [5, 6, 7]
      taken = 0
      second = 0
      game_loop do
        taken = queue.empty? ? 0 : queue.shift
        second = if queue.empty? then 0 else queue.pop end
      end
    end

    assert_equal [5, 7, [6]], [player[:taken], player[:second], player.list(:queue)]
  end
end
