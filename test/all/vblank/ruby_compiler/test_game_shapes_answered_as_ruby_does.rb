# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Shapes of game code the compiler builds, each played as Ruby and as a game: the game answers as
# Ruby does. Nil places, jumps, sorts, loops, counting forms and frozen Hashes among them.

# A part that reads a field into a local, moves the field on in a method, then uses the local.
class ShapesNudgedHero
  def initialize
    @hero_x = 3
    @seen = 0
  end
  attr_reader :hero_x, :seen

  def nudge = @hero_x += 1

  def step
    x = @hero_x
    nudge
    @seen = x
  end
end

# An object with a field the game changes through a name it swaps.
class ShapesMarker
  def initialize(x) = @x = x
  attr_accessor :x
end

# A Struct a game freezes in setup.
ShapesFrozenPoint = Struct.new(:x)

# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestGameShapesAnsweredAsRubyDoes < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "ShapesNudgedHero", "ShapesFrozenPoint", "ShapesMarker"]

  # Ruby raises FrozenError where a frozen Hash is written: the game stops in Ruby's words.
  def test_a_change_to_a_frozen_hash_stops_the_game
    stops("frozen[:x] = 5", /can't modify frozen Hash: \{x: 1\} \(FrozenError\)/, on: COMPILER) do
      frozen = { x: 1 }.freeze
      turn = 0
      game_loop do
        turn += 1
        frozen[:x] = 5 if turn == 2
      end
    end
  end

  # The stop comes on the pass that reaches the write, not before and not never.
  def test_a_write_to_a_frozen_hash_on_a_pass_never_reached_plays_on
    agrees("frozen[:x] = 5 if turn == 99", reads: %i[turn], passes: 3, on: COMPILER) do
      frozen = { x: 1 }.freeze
      turn = 0
      game_loop do
        turn += 1
        frozen[:x] = 5 if turn == 99
      end
    end
  end

  def test_a_write_to_a_frozen_hash_does_not_stop_the_pass_before_it
    player = played_game(1) do
      frozen = { x: 1 }.freeze
      turn = 0
      game_loop do
        turn += 1
        frozen[:x] = 5 if turn == 2
      end
    end

    assert_equal 1, player[:turn]
  end

  def test_a_change_to_a_frozen_struct_stops_the_game
    stops("point.x = 4", /can't modify frozen ShapesFrozenPoint: #<struct ShapesFrozenPoint x=1> \(FrozenError\)/, on: COMPILER) do
      point = ShapesFrozenPoint.new(1).freeze
      turn = 0
      game_loop do
        turn += 1
        point.x = 4 if turn == 2
      end
    end
  end

  def test_a_frozen_struct_written_on_a_pass_never_reached_plays_on
    agrees("point.x = 4 if turn == 99", reads: %i[turn], passes: 3, on: COMPILER) do
      point = ShapesFrozenPoint.new(1).freeze
      turn = 0
      game_loop do
        turn += 1
        point.x = 4 if turn == 99
      end
    end
  end

  def test_a_change_by_a_word_to_a_frozen_hash_stops_the_game
    stops("frozen[:x] += 1", /can't modify frozen Hash: \{x: 1\} \(FrozenError\)/, on: COMPILER) do
      frozen = { x: 1 }.freeze
      turn = 0
      game_loop do
        turn += 1
        frozen[:x] += 1 if turn == 2
      end
    end
  end

  def test_a_name_given_nil_first_then_a_number_picks_the_number_or_the_other_side
    agrees("target || 7", reads: %i[first later], passes: 3, on: COMPILER) do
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
  end

  def test_nil_is_falsy_and_answers_nil_before_a_number_arrives
    agrees("if target, unless target, target.nil?", reads: %i[truthy unless_ran is_nil], passes: 2, on: COMPILER) do
      target = nil
      truthy = 0
      unless_ran = 0
      is_nil = 0
      game_loop do
        truthy = 1 if target
        unless_ran = 1 unless target
        is_nil = 1 if target.nil?
        target = 0 if truthy == 5
      end
    end
  end

  def test_a_name_compared_with_nil_answers_as_nil_does
    agrees("target == nil, nil != target", reads: %i[empty held], passes: 5, on: COMPILER) do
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
  end

  def test_shift_and_pop_hand_back_the_item_they_drop_as_the_answer_of_a_branch
    agrees("queue.empty? ? 0 : queue.shift", reads: %i[taken second], passes: 1, on: COMPILER) do
      queue = [5, 6, 7]
      taken = 0
      second = 0
      game_loop do
        taken = queue.empty? ? 0 : queue.shift
        second = if queue.empty?
                   0
                 else
                   queue.pop
                 end
      end
    end
  end

  def test_sort_with_a_block_sort_by_and_reverse_put_an_array_in_order
    agrees("sort!, sort! { }, sort_by!, sort!.reverse!", reads: %i[up down by_key turned], passes: 2,
           on: COMPILER) do
      up = [7, 3, 9, 3, 1]
      down = [7, 3, 9, 3, 1]
      by_key = [7, 3, 9, 3, 1]
      turned = [7, 3, 9, 3, 1]
      game_loop do
        up.sort!
        down.sort! { |a, b| b <=> a }
        by_key.sort_by! { |n| -n }
        turned.sort!.reverse!
      end
    end
  end

  def test_begin_end_while_above_the_loop_runs_its_body_first
    agrees("begin ... end while count > 5", reads: %i[total], passes: 2, on: COMPILER) do
      count = 0
      begin
        count += 1
      end while count > 5
      total = count
      game_loop { total += 0 }
    end
  end

  def test_case_in_with_a_pattern_on_a_number
    agrees("case hp in Integer => left if left > 3", reads: %i[hp seen], passes: 5, on: COMPILER) do
      hp = 5
      seen = 0
      game_loop do
        case hp
        in Integer => left if left > 3 then seen += 1
        else seen += 10
        end
        hp -= 1
      end
    end
  end

  def test_case_when_a_class_a_number_is_never
    agrees("case hp when String", reads: %i[hp seen], passes: 3, on: COMPILER) do
      hp = 5
      seen = 0
      game_loop do
        case hp
        when String then seen += 1
        end
        hp -= 1
      end
    end
  end

  def test_a_picked_symbol_and_an_if_with_no_else
    agrees("x = n == 0 ? :left : :right; y = if n == 0 then 1 end", reads: %i[n lefts ones], passes: 4,
           on: COMPILER) do
      n = 0
      lefts = 0
      ones = 0
      game_loop do
        x = n == 0 ? :left : :right
        y = if n == 0 then 1 end
        lefts += 1 if x == :left
        ones += y if y
        n += 1
      end
    end
  end

  def test_next_after_or_on_a_test
    agrees("(hp > 0) || next", reads: %i[hp passes], passes: 5, on: COMPILER) do
      hp = 3
      passes = 0
      game_loop do
        passes += 1
        (hp > 0) || next
        hp -= 1
      end
    end
  end

  def test_a_range_to_a_number_the_game_works_out
    agrees("(0...n).map { total += i }", reads: %i[n total], passes: 4, on: COMPILER) do
      n = 3
      total = 0
      game_loop do
        (0...n).map { |i| total += i }
        n += 1
      end
    end
  end

  def test_a_step_the_game_works_out
    agrees("0.step(10, by)", reads: %i[by total], passes: 4, on: COMPILER) do
      by = 1
      total = 0
      game_loop do
        0.step(10, by) { |i| total += i }
        by += 1
      end
    end
  end

  def test_break_under_a_test_of_a_number_in_a_counted_loop
    agrees("3.times { break if hp > k }", reads: %i[hp seen], passes: 5, on: COMPILER) do
      hp = 3
      seen = 0
      game_loop do
        hp -= 1
        3.times do |k|
          break if hp > k

          seen += 1
        end
      end
    end
  end

  def test_a_flag_left_nil_that_one_routine_tests_and_another_sets
    agrees("@open nil then true", reads: %i[seen], passes: 4, on: COMPILER) do
      seen = 0
      passes = 0
      func(:check_door) { seen += 1 if @open }
      func(:open_door) { @open = true }
      game_loop do
        passes += 1
        call :check_door
        call :open_door if passes == 2
      end
    end
  end

  # On an Array, and a name that holds either, these are Ruby.
  def test_a_for_over_an_array_the_game_changes
    agrees("for thing in things", reads: %i[total], passes: 3, on: COMPILER) do
      things = [1, 2, 3]
      total = 0
      game_loop do
        things << total
        for thing in things
          total += thing
        end
      end
    end
  end

  def test_unshift_and_rotate_on_an_array_the_game_changes
    agrees("xs.unshift, xs.rotate!", reads: %i[xs], passes: 4, on: COMPILER) do
      xs = [1, 2, 3]
      k = 0
      game_loop do
        xs.unshift(k)
        xs.rotate!
        xs.pop if xs.size > 5
        k += 1
      end
    end
  end

  def test_true_or_false_then_a_number_from_another_name
    agrees("ok = count", reads: %i[yes numbers total], passes: 4, on: COMPILER) do
      ok = true
      count = 0
      yes = 0
      numbers = 0
      total = 0
      game_loop do
        ok = count + 4 if count == 1
        yes += 1 if ok == true
        numbers += 1 if ok != true
        total += ok if ok != true
        count += 1
      end
    end
  end

  def test_a_name_set_from_a_field_keeps_it_when_a_method_moves_the_field_on
    agrees("x = @hero_x; nudge; @seen = x", reads: %i[seen hx], passes: 3, on: COMPILER) do
      hero = ShapesNudgedHero.new
      done = 0
      seen = 0
      hx = 0
      game_loop do
        if done == 0
          hero.step
          done = 1
        end
        seen = hero.seen
        hx = hero.hero_x
      end
    end
  end

  def test_one_number_given_to_two_names_at_once
    agrees("x = y = 0", reads: %i[x y], passes: 3, on: COMPILER) do
      x = y = 0
      game_loop do
        x += 1
        y += 2
      end
    end
  end

  def test_a_name_for_an_object_given_another_object
    agrees("marker = other", reads: %i[seen], passes: 3, on: COMPILER) do
      marker = ShapesNudgedHero.new
      other = ShapesNudgedHero.new
      other.nudge
      seen = 0
      n = 0
      game_loop do
        n += 1
        marker = other if n == 2
        seen = marker.hero_x
      end
    end
  end

  def test_sort_with_a_block_that_compares_another_way
    agrees("marks.sort! { (a <=> b) * 2 }", reads: %i[marks], passes: 2, on: COMPILER) do
      marks = [3, 1, 4]
      game_loop { marks.sort! { |a, b| (a <=> b) * 2 } }
    end
  end

  def test_the_spaceship_asked_by_a_lambda_the_game_calls
    agrees("ordered.call(a, 7)", reads: %i[kept], passes: 5, on: COMPILER) do
      ordered = ->(x, y) { x <=> y }
      a = 3
      kept = 0
      game_loop do
        a += 1
        kept = ordered.call(a, 7)
      end
    end
  end

  def test_find_on_numbers_the_game_works_out
    agrees("[a, b].find { |n| n > 5 }", reads: %i[first], passes: 4, on: COMPILER) do
      a = 3
      b = 7
      first = 0
      game_loop do
        a += 1
        first = [a, b].find { |n| n > 5 }
      end
    end
  end

  def test_break_with_a_value_in_a_while_the_game_runs
    agrees("got = while ... break 5", reads: %i[at got], passes: 3, on: COMPILER) do
      n = 3
      at = 0
      got = 0
      game_loop do
        at = 0
        got = while at < n
                break 5 if at == 2

                at += 1
              end
      end
    end
  end

  def test_next_out_of_the_game_loop_ends_the_pass
    agrees("next if n == 2", reads: %i[n seen], passes: 4, on: COMPILER) do
      n = 0
      seen = 0
      game_loop do
        n += 1
        next if n == 2

        seen += 1
      end
    end
  end

  def test_a_loop_reading_a_number_that_changes_each_pass
    agrees("loop do total += steps.next", reads: %i[total most], passes: 6, on: COMPILER) do
      most = 10
      total = 0
      steps = [3, 4, 5, 6].each
      game_loop do
        most += 1
        total = 0
        loop do
          total += steps.next
          break if total > most
        end
      end
    end
  end

  def test_each_counting_form_over_a_long_range
    agrees("upto, downto, step, each, for over 200 numbers", reads: %i[total], passes: 3, on: COMPILER) do
      a = 1
      total = 0
      game_loop do
        a += 1
        total = 0
        2.upto(201) { |i| total += i * a }
        201.downto(2) { |i| total += i * a }
        0.step(597, 3) { |i| total += i * a }
        (0...200).each { |i| total += i * a }
        for i in 0..199
          total += i * a
        end
      end
    end
  end

  # A `var` is not a Ruby value, so Ruby has no answer to check these against: they pin what the
  # compiler does, which the old tests pinned for the rewrite. A `var` in a Hash is a place the
  # game writes, and a frozen Hash stops the game as Ruby does.
  def test_vars_held_in_a_hash_are_changed_where_they_stand
    player = played_game(1) do
      ball = { x: var(:x, 1), y: var(:y, 1) }
      game_loop do
        ball[:x] = 5
        ball[:y] += 2
      end
    end

    assert_equal [5, 3], [player[:x], player[:y]]
  end

  def test_a_change_to_a_frozen_hash_of_vars_stops_the_game
    stops("frozen_ball[:x] = 5", /can't modify frozen Hash: .* \(FrozenError\)/, on: COMPILER) do
      ball = { x: var(:x, 1), y: var(:y, 1) }.freeze
      turn = 0
      game_loop do
        turn += 1
        ball[:x] = 5 if turn == 2
      end
    end
  end

  # `@a += b` on an instance variable that holds a `var`, read back: Ruby gives @a another number.
  def test_a_number_added_to_an_instance_variable_that_holds_a_var_from_a_local
    agrees("@a += b, b a local", reads: %i[seen], passes: 3, on: COMPILER) do
      @a = var :from_a, 1
      b = var :from_b, 2
      seen = 0
      game_loop do
        @a += b
        seen = @a
      end
    end
  end

  def test_a_number_added_to_an_instance_variable_that_holds_a_var_from_another_instance_variable
    agrees("@a += @b", reads: %i[seen], passes: 3, on: COMPILER) do
      @a = var :from_a, 1
      @b = var :from_b, 2
      seen = 0
      game_loop do
        @a += @b
        seen = @a
      end
    end
  end

  def test_a_number_added_to_an_instance_variable_from_a_copy_made_by_multiple_assignment
    agrees("a, b = @a, @b; @a += b", reads: %i[seen], passes: 3, on: COMPILER) do
      @a = var :from_a, 1
      @b = var :from_b, 2
      _a, b = @a, @b
      seen = 0
      game_loop do
        @a += b
        seen = @a
      end
    end
  end
  def test_a_splat_of_objects_and_the_length_of_its_rest
    agrees("marker, other, *rest = things", reads: %i[seen hx], passes: 3, on: COMPILER) do
      things = [ShapesMarker.new(1), ShapesMarker.new(2), :extra]
      marker, other, *rest = things
      seen = 0
      hx = 0
      game_loop do
        marker = other
        marker.x = 5
        seen = rest.length
        hx = other.x
      end
    end
  end

  def test_nil_stored_into_an_array_slot
    agrees("answers[pass] = nil", reads: %i[nils total], passes: 4, on: COMPILER) do
      answers = [-1, -1, -1, -1]
      pass = 0
      nils = 0
      total = 0
      game_loop do
        answers[pass] = nil if pass == 1
        nils = 0
        total = 0
        4.times do |k|
          nils += 1 if answers[k].nil?
          total += answers[k] || 100
        end
        pass += 1
      end
    end
  end

  # Ruby adds a key a Hash of vars lacks, as for any Hash.
  def test_a_key_a_hash_of_vars_lacks_is_added
    agrees("ball[:hq] = 2", reads: %i[seen], passes: 3, on: COMPILER) do
      ball = { hp: var(:hp, 5) }
      seen = 0
      game_loop do
        ball[:hq] = 2
        seen = ball[:hq]
      end
    end
  end
end
