# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A place that holds true or false and is then given a whole number is one of two kinds, so the
# console keeps a number and a byte that says which kind it holds now. Every read asks the byte, as
# Ruby's does of the object.

# An object of the game's own with one field the game gives true or false and then a number.
class FlagThenNumberBox
  def initialize(held) = @held = held
  attr_accessor :held
end

# The same as a Struct member.
FlagThenNumberPair = Struct.new(:left, :right)

class TestFlagThenNumber < Minitest::Test
  include RubyAnswers

  def test_a_local_given_a_flag_then_a_number_is_tested_each_pass
    agrees("alive = hp after alive = true", reads: %i[hp ups], passes: 8) do
      hp = 3
      ups = 0
      alive = true
      game_loop do
        hp = (hp + 1) % 4
        alive = hp if hp.odd?
        alive = false if hp == 0
        ups += 1 if alive
      end
    end
  end

  def test_a_number_the_place_holds_is_compared
    agrees("alive == 3 and alive == true", reads: %i[hp threes trues], passes: 8) do
      hp = 3
      threes = 0
      trues = 0
      alive = true
      game_loop do
        hp = (hp + 1) % 5
        alive = hp > 2 ? hp : hp.zero?
        threes += 1 if alive == 3
        trues += 1 if alive == true
      end
    end
  end

  def test_arithmetic_on_the_number_it_holds
    agrees("alive + 1 where alive holds a number", reads: %i[hp total], passes: 8) do
      hp = 0
      total = 0
      alive = false
      game_loop do
        hp += 1
        alive = hp
        total += alive + 1
        alive = false if hp.even?
        total += 100 if alive == false
      end
    end
  end

  # A number is true in Ruby whatever it is, so 0 is true and only false is not.
  def test_zero_is_true_and_false_is_not
    agrees("!alive, unless alive", reads: %i[hp truths nots unlesses], passes: 8) do
      hp = 3
      truths = 0
      nots = 0
      unlesses = 0
      alive = true
      game_loop do
        hp = (hp + 1) % 4
        alive = hp.odd? ? hp : false
        alive = 0 if hp == 2
        truths += 1 if alive
        nots += 1 if !alive
        unlesses += 1 unless alive
      end
    end
  end

  def test_the_flag_has_no_plus
    stops("alive + 1 where alive holds false", /undefined method '[+]' for true or false/, passes: 4) do
      hp = 3
      total = 0
      alive = false
      game_loop do
        hp -= 1
        alive = hp
        alive = false if hp < 2
        total = alive + 1
      end
    end
  end

  def test_a_field_of_an_object_given_a_flag_then_a_number
    agrees("box.held = true, then = hp", reads: %i[hp trues threes total], passes: 10, on: COMPILER) do
      hp = 3
      trues = threes = total = 0
      game_loop do
        hp = (hp + 1) % 5
        box = FlagThenNumberBox.new(true)
        box.held = hp if hp.odd?
        box.held = hp == 2 if hp.even?
        trues += 1 if box.held == true
        threes += 1 if box.held == 3
        total += box.held + 1 if box.held == 1
        total += 10 unless box.held
        @kept = box
      end
    end
  end

  def test_a_field_that_keeps_what_it_holds_from_one_pass_to_the_next
    agrees("@box.held holds a number or a flag from the pass before", reads: %i[hp trues numbers], passes: 10, on: COMPILER) do
      @box = FlagThenNumberBox.new(false)
      hp = 3
      trues = numbers = 0
      game_loop do
        hp = (hp + 1) % 5
        trues += 1 if @box.held == true
        numbers += @box.held if @box.held == 3 || @box.held == 1
        @box.held = hp > 2 ? hp : hp == 2
        @box = FlagThenNumberBox.new(@box.held) if hp == 0
      end
    end
  end

  def test_a_member_of_a_struct_given_a_flag_then_a_number
    agrees("pair.left = true, then = hp", reads: %i[hp trues twos total], passes: 10, on: COMPILER) do
      hp = 3
      trues = twos = total = 0
      game_loop do
        hp = (hp + 1) % 5
        pair = FlagThenNumberPair.new(true, hp)
        pair.left = hp if hp.odd?
        pair.left = false if hp == 2
        trues += 1 if pair.left == true
        twos += 1 if pair.left == 2
        total += pair.left + pair.right if pair.left == 3
        total += 100 unless pair.left
        @kept = pair
      end
    end
  end

  def test_an_array_item_given_a_flag_then_a_number
    agrees("answers[0] = hp == 1, then = hp", reads: %i[hp trues threes total], passes: 10, on: COMPILER) do
      answers = [0, 0]
      hp = 3
      trues = threes = total = 0
      game_loop do
        hp = (hp + 1) % 5
        answers[0] = hp == 1
        answers[1] = hp
        answers[0] = hp if hp == 3
        trues += 1 if answers[0] == true
        threes += 1 if answers[0] == 3
        total += answers[0] + answers[1] if answers[0] == 3
        total += 100 unless answers[0]
        total += answers[1]
      end
    end
  end

  # Ruby reads the left side of `+` before the right side writes the same item, so the sum holds the
  # item as it was.
  def test_an_item_read_before_the_same_item_is_written_in_one_sum
    agrees("answers[0] + (answers[0] = 5)", reads: %i[hp total], passes: 8, on: COMPILER) do
      answers = [0, 0]
      hp = 3
      total = 0
      game_loop do
        hp = (hp + 1) % 5
        answers[0] = hp == 1
        answers[0] = hp if hp > 2
        total += answers[0] + (answers[0] = 5) if hp > 2
      end
    end
  end

  def test_an_array_of_flags_given_a_number
    agrees("flags[0] = hp, after [true, false]", reads: %i[hp trues falses total], passes: 10, on: COMPILER) do
      flags = [true, false]
      hp = 3
      trues = falses = total = 0
      game_loop do
        hp = (hp + 1) % 5
        flags[1] = hp if hp.odd?
        flags[0] = false if hp == 0
        trues += 1 if flags[0] == true
        falses += 1 if flags[1] == false
        total += flags[1] if flags[1] == 3
      end
    end
  end

  def test_an_item_of_an_array_reads_and_writes_into_a_local_that_holds_either
    agrees("one = answers[0]; answers[1] = one", reads: %i[hp trues threes], passes: 10, on: COMPILER) do
      answers = [0, 0, 0]
      hp = 3
      trues = threes = 0
      game_loop do
        hp = (hp + 1) % 5
        answers[0] = hp > 2 ? hp : hp == 2
        one = answers[0]
        answers[1] = one
        trues += 1 if answers[1] == true
        threes += 1 if answers[1] == 3
      end
    end
  end

  def test_two_places_that_hold_either_are_compared_with_each_other
    agrees("a == b, a != b", reads: %i[hp same differ], passes: 12, on: COMPILER) do
      hp = 3
      same = differ = 0
      a = true
      b = 0
      game_loop do
        hp = (hp + 1) % 5
        a = hp if hp.odd?
        a = hp == 2 if hp.even?
        b = hp > 2 ? hp : hp.zero?
        same += 1 if a == b
        differ += 1 if a != b
      end
    end
  end

  def test_a_place_that_holds_either_is_compared_with_an_item_that_does
    agrees("a == answers[0]", reads: %i[hp same], passes: 12, on: COMPILER) do
      answers = [0, 0]
      hp = 3
      same = 0
      a = false
      game_loop do
        hp = (hp + 1) % 5
        a = hp == 1
        a = hp if hp == 3
        answers[0] = hp > 2 ? hp : hp == 2
        same += 1 if a == answers[0]
      end
    end
  end

  def test_a_number_added_to_a_place_that_holds_false_stops_as_ruby_does
    stops("total + alive where alive holds false", /true or false can't be coerced into Integer/, passes: 4) do
      hp = 3
      total = 0
      alive = true
      game_loop do
        hp -= 1
        alive = hp
        alive = false if hp < 2
        total = total + alive
      end
    end
  end

  def test_a_number_ordered_against_a_place_that_holds_true_stops_as_ruby_does
    stops("total < alive where alive holds true", /comparison of Integer with true or false failed/, passes: 4) do
      hp = 3
      total = 0
      alive = 0
      game_loop do
        hp -= 1
        alive = hp > 1
        alive = hp if hp == 3
        total += 1 if total < alive
      end
    end
  end

  def test_the_flag_side_of_an_array_item_has_no_plus
    stops("answers[0] + 1 where it holds false", /undefined method '[+]' for true or false/, passes: 4) do
      answers = [3, 3]
      hp = 3
      total = 0
      game_loop do
        hp -= 1
        answers[0] = hp > 1
        answers[1] = hp
        total = answers[0] + 1
      end
    end
  end

  def test_a_field_that_holds_false_has_no_plus
    stops("pair.left + 1 where it holds false", /undefined method '[+]' for true or false/, passes: 4) do
      hp = 3
      total = 0
      game_loop do
        hp -= 1
        pair = FlagThenNumberPair.new(hp, 0)
        pair.left = hp > 1
        total = pair.left + 1
        @kept = pair
      end
    end
  end

  def test_a_verb_that_would_read_every_item_of_such_an_array_is_refused
    refused("answers.sort", /`sort` on an Array that holds true or false, then whole numbers/) do
      answers = [0, 0]
      hp = 3
      total = 0
      game_loop do
        hp -= 1
        answers[0] = hp > 1
        total = answers.sort.size
      end
    end
  end

  def test_an_array_that_starts_with_both_kinds
    agrees("[true, 1, false]", reads: %i[hp trues nums falses], passes: 10, on: COMPILER) do
      items = [true, 7, false, 0]
      hp = 0
      trues = nums = falses = 0
      game_loop do
        hp = (hp + 1) % 5
        items[hp % 4] = hp if hp == 3
        items[1] = false if hp == 4
        4.times do |i|
          trues += 1 if items[i] == true
          falses += 1 if items[i] == false
          nums += items[i] if items[i].is_a?(Integer)
        end
      end
    end
  end

  def test_push_pop_shift_and_unshift_on_an_array_of_either_kind
    agrees("items << x, pop, shift, unshift", reads: %i[hp trues nums popped], passes: 14, on: COMPILER) do
      items = [true, 7, false]
      hp = 0
      trues = nums = popped = 0
      game_loop do
        hp = (hp + 1) % 7
        items << hp if hp == 1
        items.push(hp == 2) if hp == 2
        items.unshift(hp) if hp == 3
        items.unshift(false) if hp == 4
        popped += 1 if hp == 5 && items.pop == true
        items.shift if hp == 6
        items.pop if hp == 0 && items.size > 4
        items.size.times do |i|
          trues += 1 if items[i] == true
          nums += items[i] if items[i].is_a?(Integer)
        end
      end
    end
  end

  def test_an_array_of_either_kind_is_reversed_rotated_and_cleared
    agrees("reverse!, rotate!, clear", reads: %i[hp trues nums], passes: 12, on: COMPILER) do
      items = [true, 7, false, 2]
      hp = 0
      trues = nums = 0
      game_loop do
        hp = (hp + 1) % 6
        items.reverse! if hp == 1
        items.rotate! if hp == 2
        items.clear if hp == 4
        items << true << hp if hp == 5
        items.size.times do |i|
          trues += 1 if items[i] == true
          nums += items[i] if items[i].is_a?(Integer)
        end
      end
    end
  end

  def test_each_and_each_with_index_on_an_array_of_either_kind
    agrees("items.each, each_with_index", reads: %i[hp trues nums], passes: 8, on: COMPILER) do
      items = [true, 7, false]
      hp = 0
      trues = nums = 0
      game_loop do
        hp = (hp + 1) % 4
        items[hp % 3] = hp == 2 if hp.odd?
        items[1] = hp if hp == 2
        items.each do |item|
          trues += 1 if item == true
          nums += item if item.is_a?(Integer)
        end
        items.each_with_index { |item, i| nums += 10 * i if item == false }
      end
    end
  end

  def test_count_any_all_and_find_on_an_array_of_either_kind
    agrees("count, any?, all?, find", reads: %i[hp a b c d], passes: 8, on: COMPILER) do
      items = [true, 7, false]
      hp = 0
      a = b = c = d = 0
      game_loop do
        hp = (hp + 1) % 4
        items[0] = hp if hp.odd?
        items[2] = hp == 2 if hp.even?
        a += items.count { |item| item == true }
        b += 1 if items.any? { |item| item == 7 }
        c += 1 if items.all? { |item| item != 3 }
        d += 1 if items.find { |item| item == true }
      end
    end
  end

  def test_include_and_index_on_an_array_of_either_kind
    agrees("include?, index", reads: %i[hp a b c], passes: 8, on: COMPILER) do
      items = [true, 7, false]
      hp = 0
      a = b = c = 0
      game_loop do
        hp = (hp + 1) % 4
        items[0] = hp if hp.odd?
        items[2] = hp == 2 if hp.even?
        a += 1 if items.include?(true)
        b += 1 if items.include?(3)
        c += items.index(false) || 5
      end
    end
  end

  def test_sum_of_an_array_of_either_kind_adds_the_numbers
    agrees("sum while only numbers", reads: %i[hp total], passes: 8, on: COMPILER) do
      items = [3, 7, 1]
      hp = 0
      total = 0
      game_loop do
        hp = (hp + 1) % 4
        items[1] = hp
        items[0] = true if hp == 9
        total += items.sum
      end
    end
  end

  def test_sum_of_an_array_of_either_kind_stops_at_a_flag
    stops("sum of [true, 7]", /true or false can't be coerced into Integer/, passes: 6, on: COMPILER) do
      items = [3, 7, 1]
      hp = 0
      total = 0
      game_loop do
        hp = (hp + 1) % 4
        items[hp % 3] = true if hp == 3
        total += items.sum
      end
    end
  end

  def test_two_arrays_of_either_kind_are_compared_item_by_item
    agrees("items == others", reads: %i[hp same differ], passes: 10, on: COMPILER) do
      items = [true, 7, false]
      others = [true, 7, false]
      hp = 0
      same = differ = 0
      game_loop do
        hp = (hp + 1) % 5
        items[0] = hp if hp == 2
        others[0] = hp if hp == 3
        others[0] = hp > 2 if hp == 4
        items[2] = hp == 4 if hp == 4
        same += 1 if items == others
        differ += 1 if items != others
      end
    end
  end

  def test_an_array_that_starts_with_both_kinds_and_nil
    agrees("[true, 1, nil]", reads: %i[hp trues nums nils], passes: 10, on: COMPILER) do
      items = [true, 7, nil]
      hp = 0
      trues = nums = nils = 0
      game_loop do
        hp = (hp + 1) % 5
        items[2] = hp if hp == 3
        items[0] = nil if hp == 4
        3.times do |i|
          trues += 1 if items[i] == true
          nils += 1 if items[i].nil?
          nums += items[i] if items[i].is_a?(Integer)
        end
      end
    end
  end

  def test_an_empty_array_whose_first_item_is_either_kind
    agrees("items = []; items << true; items[0] = hp", reads: %i[hp trues nums n], passes: 10, on: COMPILER) do
      items = []
      hp = 0
      trues = nums = n = 0
      game_loop do
        hp = (hp + 1) % 5
        items << (hp.odd? ? hp : hp == 2) if items.size < 3
        n = items.size
        items.size.times do |i|
          trues += 1 if items[i] == true
          nums += items[i] if items[i].is_a?(Integer)
        end
      end
    end
  end

  def test_a_field_of_an_object_nothing_keeps
    agrees("box.held = hp, box never kept", reads: %i[hp trues], passes: 8) do
      hp = 3
      trues = 0
      game_loop do
        hp = (hp + 1) % 4
        box = FlagThenNumberBox.new(true)
        box.held = hp if hp.odd?
        trues += 1 if box.held == true
      end
    end
  end

  def test_a_field_of_the_one_object_setup_made
    agrees("@box.held = hp, then = false", reads: %i[hp trues], passes: 8) do
      @box = FlagThenNumberBox.new(true)
      hp = 3
      trues = 0
      game_loop do
        hp = (hp + 1) % 4
        @box.held = hp if hp.odd?
        @box.held = false if hp == 0
        trues += 1 if @box.held == true
      end
    end
  end

  # A place that started as true or false is held as a byte, a number beside it needs more than
  # that.
  def test_a_big_number_in_a_field_that_started_as_a_flag
    agrees("box.held = hp * 100 after true", reads: %i[hp total], passes: 8) do
      hp = 3
      total = 0
      game_loop do
        hp = (hp + 1) % 5
        box = FlagThenNumberBox.new(true)
        box.held = hp * 100 if hp.odd?
        total += box.held if box.held == 300
        total += box.held + 1 if box.held == 100
        @kept = box
      end
    end
  end

  def test_a_big_number_in_an_array_of_flags
    agrees("flags[0] = hp * 100 after [true, false]", reads: %i[hp total], passes: 8) do
      flags = [true, false]
      hp = 3
      total = 0
      game_loop do
        hp = (hp + 1) % 5
        flags[0] = hp * 100 if hp.odd?
        flags[0] = true if hp.zero?
        total += flags[0] if flags[0] == 300
        total += flags[0] + 1 if flags[0] == 100
      end
    end
  end

  def test_a_local_given_true_a_number_and_nil_is_asked_each_kind
    agrees("alive = true, hp, nil", reads: %i[hp nils nums flags nots], passes: 8) do
      hp = 0
      nils = 0
      nums = 0
      flags = 0
      nots = 0
      game_loop do
        hp = (hp + 1) % 4
        alive = true
        alive = hp if hp == 1
        alive = nil if hp == 2
        nils += 1 if alive.nil?
        nums += alive if alive.is_a?(Integer)
        flags += 1 if alive == true
        nots += 1 unless alive
        nils += 10 if alive == nil
        nums += 100 if alive == 1
        nots += 100 if alive != nil
      end
    end
  end

  def test_a_local_that_starts_nil_then_is_given_true_and_a_number
    agrees("alive = nil, true, hp", reads: %i[hp nils nums flags], passes: 8) do
      hp = 0
      nils = 0
      nums = 0
      flags = 0
      game_loop do
        hp = (hp + 1) % 4
        alive = nil
        alive = true if hp == 1
        alive = hp if hp == 3
        nils += 1 if alive.nil?
        nums += alive if alive == 3
        flags += 1 if alive == true
      end
    end
  end

  def test_a_number_added_to_a_place_that_may_be_nil_stops_the_game
    stops("1 + alive where alive is nil", /nil can't be coerced into Integer/, passes: 4) do
      hp = 0
      total = 0
      game_loop do
        hp += 1
        alive = true
        alive = hp if hp == 1
        alive = nil if hp == 2
        total += 1 + alive
      end
    end
  end

  def test_a_field_given_true_a_number_and_nil_is_asked_each_kind
    agrees("box.held = true, hp, nil", reads: %i[hp nils nums flags total], passes: 10, on: COMPILER) do
      hp = 0
      nils = nums = flags = total = 0
      game_loop do
        hp = (hp + 1) % 5
        box = FlagThenNumberBox.new(true)
        box.held = hp if hp == 1 || hp == 3
        box.held = nil if hp == 2
        nils += 1 if box.held.nil?
        nils += 10 if box.held == nil
        flags += 1 if box.held == true
        nums += 1 if box.held == 3
        total += box.held + 1 if box.held == 1
        total += 100 if box.held
        @kept = box
      end
    end
  end

  def test_a_struct_member_given_true_a_number_and_nil_is_asked_each_kind
    agrees("pair.left = true, hp, nil", reads: %i[hp nils nums flags total], passes: 10, on: COMPILER) do
      hp = 0
      nils = nums = flags = total = 0
      game_loop do
        hp = (hp + 1) % 5
        pair = FlagThenNumberPair.new(true, hp)
        pair.left = hp if hp == 1 || hp == 3
        pair.left = nil if hp == 2
        nils += 1 if pair.left.nil?
        nils += 10 if pair.left == nil
        flags += 1 if pair.left == true
        nums += 1 if pair.left == 3
        total += pair.left + 1 if pair.left == 1
        total += 100 if pair.left
        @kept = pair
      end
    end
  end

  def test_a_number_added_to_a_field_that_is_nil_stops_the_game
    stops("1 + box.held where held is nil", /nil can't be coerced into Integer/, passes: 4, on: COMPILER) do
      hp = 0
      total = 0
      game_loop do
        hp += 1
        box = FlagThenNumberBox.new(true)
        box.held = hp if hp == 1
        box.held = nil if hp == 2
        total += 1 + box.held
        @kept = box
      end
    end
  end

  def test_an_array_item_given_true_a_number_and_nil_is_asked_each_kind
    agrees("answers[0] = true, hp, nil", reads: %i[hp nils nums flags total], passes: 10, on: COMPILER) do
      answers = [0, 0]
      hp = 0
      nils = nums = flags = total = 0
      game_loop do
        hp = (hp + 1) % 5
        answers[0] = hp if hp == 1 || hp == 3
        answers[0] = nil if hp == 2
        answers[0] = true if hp == 4
        nils += 1 if answers[0].nil?
        nils += 10 if answers[0] == nil
        flags += 1 if answers[0] == true
        nums += 1 if answers[0] == 3
        total += answers[0] + 1 if answers[0] == 1
        total += 100 if answers[0]
      end
    end
  end

  def test_a_number_added_to_an_array_item_that_is_nil_stops_the_game
    stops("1 + answers[0] where it is nil", /nil can't be coerced into Integer/, passes: 4, on: COMPILER) do
      answers = [0, 0]
      hp = 0
      total = 0
      game_loop do
        hp += 1
        answers[0] = hp if hp == 1
        answers[0] = nil if hp == 2
        total += 1 + answers[0]
      end
    end
  end

  def test_a_field_that_starts_nil_then_is_given_true_and_a_number
    agrees("box.held = nil, true, hp", reads: %i[hp nils nums flags], passes: 10, on: COMPILER) do
      hp = 0
      nils = nums = flags = 0
      game_loop do
        hp = (hp + 1) % 5
        box = FlagThenNumberBox.new(nil)
        box.held = true if hp == 1
        box.held = hp if hp == 3
        nils += 1 if box.held.nil?
        flags += 1 if box.held == true
        nums += box.held if box.held == 3
        @kept = box
      end
    end
  end

  def test_an_array_of_flags_given_a_number_then_nil
    agrees("flags[0] = hp, then nil", reads: %i[hp nils nums trues], passes: 10, on: COMPILER) do
      flags = [false, true]
      hp = 0
      nils = nums = trues = 0
      game_loop do
        hp = (hp + 1) % 5
        flags[0] = hp if hp == 3
        flags[0] = nil if hp == 2
        flags[0] = true if hp == 4
        nils += 1 if flags[0].nil?
        trues += 1 if flags[0] == true
        nums += flags[0] if flags[0] == 3
      end
    end
  end

  def test_two_places_that_may_be_nil_are_compared_with_each_other
    agrees("a == b, a != b where either may be nil", reads: %i[hp same differ], passes: 20, on: COMPILER) do
      hp = 0
      same = differ = 0
      a = true
      b = 0
      game_loop do
        hp = (hp + 1) % 7
        a = hp if hp.odd?
        a = hp == 2 if hp == 2
        a = nil if hp == 4
        b = hp > 2 ? hp : hp.zero?
        b = nil if hp == 5 || hp == 4
        same += 1 if a == b
        differ += 1 if a != b
      end
    end
  end

  def test_an_array_of_flags_given_nil_before_any_number
    agrees("flags[0] = nil, then a number", reads: %i[hp nils nums trues], passes: 10, on: COMPILER) do
      flags = [false, true]
      hp = 0
      nils = nums = trues = 0
      game_loop do
        hp = (hp + 1) % 5
        flags[0] = nil if hp == 2
        flags[0] = hp if hp == 3
        flags[0] = true if hp == 4
        nils += 1 if flags[0].nil?
        trues += 1 if flags[0] == true
        nums += flags[0] if flags[0] == 3
      end
    end
  end
end
