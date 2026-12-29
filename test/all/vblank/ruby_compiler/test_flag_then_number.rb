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

# Counts what it is handed, once a line has given the parameter another kind on some passes.
class FlagThenNumberCounter
  attr_reader :shut, :closed

  def initialize = @shut = @closed = @pass = 0

  def count_threes
    @pass += 1
    items = [1, 2, 3]
    items << (@pass == 2 || 0)
    found = items[@pass % 6]
    found ||= 3
    @shut += 1 if found == 3
  end

  def count_shut(open, pass)
    open = :ajar if pass % 3 == 1
    @shut += 1 if open == false
    @shut += 100 if open == :ajar
  end

  def count_each(turns, pass)
    turns.each do |turn|
      turn = false if pass % 3 == 1
      @shut += turn == false ? 1000 : turn
    end
  end

  def count_closed(turns, pass)
    turns = false if pass % 3 == 1
    @closed += turns == false ? 100 : turns
  end
end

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
    refused("answers.sort", /`sort` on an Array that holds whole numbers and true or false/) do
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

  # Asked before any line has given it a value: the byte that says nil is there from power-on.
  def test_a_name_that_setup_left_nil_is_nil_until_it_is_given_a_value
    agrees("n = nil, hp, true or text", reads: %i[hp nils truths], passes: 8, on: COMPILER) do
      n = nil
      w = nil
      hp = nils = truths = 0
      game_loop do
        hp += 1
        nils += (n.nil? ? 1 : 0) + (w.nil? ? 100 : 0)
        truths += (n ? 1 : 0) + (w ? 100 : 0)
        n = hp if hp == 3
        n = true if hp == 5
        w = hp if hp == 4
        w = "up" if hp == 6
      end
    end
  end

  # Each is asked above the lines that give it a second and a third kind, so the read must know of
  # both from the start.
  def test_a_place_is_asked_of_each_kind_that_a_later_line_gives_it
    agrees("a Symbol, text or a fraction, then a number, then nil", reads: %i[hp nils truths firsts], passes: 9, on: COMPILER) do
      mode = :idle
      word = "hi"
      half = 0.5
      hp = nils = truths = firsts = 0
      game_loop do
        hp += 1
        nils += (mode.nil? ? 1 : 0) + (word.nil? ? 10 : 0) + (half.nil? ? 100 : 0)
        truths += (mode ? 1 : 0) + (word ? 10 : 0) + (half ? 100 : 0)
        firsts += (mode == :idle ? 1 : 0) + (word == "hi" ? 10 : 0) + (half == 0.5 ? 100 : 0)
        mode = hp if hp == 3
        word = hp if hp == 4
        half = hp if hp == 5
        mode = nil if hp == 7
        word = nil if hp == 6
        half = nil if hp == 8
      end
    end
  end

  def test_an_array_item_is_asked_of_the_text_that_a_later_line_gives_it
    agrees("item = nil, hp, then text", reads: %i[hp nils truths ups], passes: 8, on: COMPILER) do
      items = [nil, 4, nil]
      hp = nils = truths = ups = 0
      game_loop do
        hp += 1
        item = items[hp % 3]
        nils += 1 if item.nil?
        truths += 1 if item
        ups += 1 if item == "up"
        items[0] = hp if hp == 2
        items[1] = "up" if hp == 3
        items[2] = "up" if hp == 4
      end
    end
  end

  # The fields of objects picked by a number the game works out: text, and a Symbol then a number
  # then nil, given below the lines that ask.
  def test_a_field_is_asked_of_each_kind_that_a_later_line_gives_it
    agrees("pairs[hp % 3] with a field given text, a Symbol, hp and nil", reads: %i[hp nils truths ups idles], passes: 12, on: COMPILER) do
      pairs = Array.new(3, capacity: 4) { FlagThenNumberPair.new(4, :idle) }
      hp = nils = truths = ups = idles = 0
      game_loop do
        hp += 1
        pair = pairs[hp % 3]
        nils += (pair.left.nil? ? 1 : 0) + (pair.right.nil? ? 100 : 0)
        truths += (pair.left ? 1 : 0) + (pair.right ? 100 : 0)
        ups += 1 if pair.left == "up"
        idles += 1 if pair.right == :idle
        pair.left = "up" if hp % 4 == 3
        pair.left = nil if hp % 7 == 5
        pair.right = hp if hp % 4 == 2
        pair.right = nil if hp % 7 == 6
      end
    end
  end

  # `case`, `===`, `in` and `is_a?` ask one question, of a place that holds each kind in turn.
  def test_the_class_of_a_place_that_mixes_kinds
    agrees("Integer, String, NilClass and the rest of true, false, hp, text and nil",
           reads: %i[whens cases patterns asked], passes: 12, on: COMPILER) do
      m = nil
      hp = whens = cases = patterns = asked = 0
      game_loop do
        hp += 1
        m = true if hp % 6 == 1
        m = false if hp % 6 == 2
        m = hp if hp % 6 == 3
        m = "hi" if hp % 6 == 4
        m = nil if hp % 6 == 5
        case m
        when Integer then whens += 1
        when String then whens += 10
        when TrueClass then whens += 100
        when NilClass then whens += 1000
        else whens += 10_000
        end
        cases += (Numeric === m ? 1 : 0) + (Comparable === m ? 10 : 0) + (FalseClass === m ? 100 : 0) + (Float === m ? 1000 : 0)
        case m
        in Integer | String then patterns += 1
        in FalseClass then patterns += 10
        else patterns += 100
        end
        asked += (m.is_a?(Integer) ? 1 : 0) + (m.is_a?(String) ? 10 : 0) + (m.is_a?(TrueClass) ? 100 : 0) + (m.kind_of?(Comparable) ? 1000 : 0)
      end
    end
  end

  def test_the_class_of_a_symbol_a_fraction_and_of_text_or_nil
    agrees("Symbol, Float and String of places that may be nil", reads: %i[names halves words], passes: 9, on: COMPILER) do
      name = :idle
      half = 0.5
      word = "up"
      hp = names = halves = words = 0
      game_loop do
        hp += 1
        name = hp if hp == 2
        name = nil if hp == 4
        name = :run if hp == 6
        half = 3 if hp == 3
        half = nil if hp == 5
        word = nil if hp == 4
        word = "hi" if hp == 7
        names += case name when Symbol then 1 when nil then 10 else 100 end
        halves += case half when Float then 1 when Numeric then 10 else 100 end
        words += case word when String then 1 when NilClass then 10 else 100 end
      end
    end
  end

  # The place's own number is not what says that it holds something: the number of a String or a
  # Symbol that stands for nil is one like any other.
  def test_text_a_symbol_or_a_fraction_that_may_be_nil_is_false_beside_another_kind
    agrees("word or nil, then hp, and asked if it is there", reads: %i[truths nils firsts], passes: 9, on: COMPILER) do
      hp = truths = nils = firsts = 0
      game_loop do
        hp += 1
        word = hp.odd? ? "up" : nil
        word = 4 if hp == 6
        name = hp.odd? ? :up : nil
        name = true if hp == 6
        half = hp.odd? ? 0.5 : nil
        half = 2 if hp == 6
        truths += (word ? 1 : 0) + (name ? 10 : 0) + (half ? 100 : 0)
        nils += (word.nil? ? 1 : 0) + (name.nil? ? 10 : 0) + (half.nil? ? 100 : 0)
        firsts += 1 if (word || 5) == 5
      end
    end
  end

  def test_an_item_given_a_symbol_or_nil_beside_a_number
    agrees("cells[hp % 3] = hp.even? ? :up : nil", reads: %i[there gone], passes: 9, on: COMPILER) do
      cells = [4, nil, nil]
      hp = there = gone = 0
      game_loop do
        hp += 1
        cells[hp % 3] = hp.even? ? :up : nil
        cells[0] = hp if hp == 6
        there += 1 if cells[(hp + 1) % 3]
        gone += 1 if cells[hp % 3].nil?
      end
    end
  end

  def test_a_flag_that_may_be_nil_keeps_its_nil_beside_a_number
    agrees("y = hp.even? ? flag_or_nil : hp", reads: %i[nils falses], passes: 12, on: COMPILER) do
      hp = nils = falses = 0
      game_loop do
        hp += 1
        flag = hp % 3 == 0 ? nil : hp > 5
        both = hp.even? ? flag : hp
        nils += 1 if both.nil?
        falses += 1 if both == false
      end
    end
  end

  def test_text_that_may_be_nil_is_compared_with_nil
    agrees("word != nil, word == nil", reads: %i[there gone], passes: 8, on: COMPILER) do
      word = "up"
      hp = there = gone = 0
      game_loop do
        hp += 1
        there += 1 if word != nil
        gone += 1 if word == nil
        word = nil if hp == 4
      end
    end
  end

  def test_an_array_of_nothing_but_nil_keeps_its_nils_beside_the_first_kind_it_is_given
    agrees("[nil, nil, nil] given a flag, text and a Symbol", reads: %i[flags words names], passes: 9, on: COMPILER) do
      flag_cells = [nil, nil, nil]
      word_cells = [nil, nil, nil]
      name_cells = [nil, nil, nil]
      hp = flags = words = names = 0
      game_loop do
        hp += 1
        flag_cells[1] = hp > 4 if hp == 3 || hp == 7
        word_cells[1] = "up" if hp == 4
        name_cells[1] = :up if hp == 5
        flags += (flag_cells[1].nil? ? 1 : 0) + (flag_cells[1] == false ? 10 : 0) + (flag_cells[hp % 3] ? 100 : 0)
        words += (word_cells[1].nil? ? 1 : 0) + (word_cells[1] == "up" ? 10 : 0) + (word_cells[hp % 3] ? 100 : 0)
        names += (name_cells[1].nil? ? 1 : 0) + (name_cells[1] == :up ? 10 : 0) + (name_cells[hp % 3] ? 100 : 0)
      end
    end
  end

  # Three Arrays whose first list is made before the line that shows what they hold.
  class CellKeeper
    attr_reader :there, :halves, :score, :nils, :firsts

    def initialize
      @hp = @there = @halves = @score = @nils = @firsts = 0
      @held = 3
      @cells = [nil, 3, nil]
      @quarters = [nil, nil, nil]
      @names = [3]
    end

    def tick
      @hp += 1
      @held = @hp % 4 == 1 ? nil : @hp
    end

    def step_cells
      @cells[@hp % 3] = @hp.even? ? @held : 0.5
      @there += 1 if @cells[@hp % 3]
      @halves += 1 if @cells[(@hp + 1) % 3] == 0.5
    end

    def step_quarters
      case @quarters[1]
      when 0, 3 then @score += 1
      when :up then @score += 2
      else @score += 5
      end
      @score += 10 unless @quarters[1]
      @quarters[1] = 0.25
      @quarters[1] = nil if @hp == 4
      @score += 100 if @quarters[1] == 0
      @score += 1000 if @quarters[1] == 0.25
    end

    def step_names
      @names.push(@hp.odd? ? "up" : nil) if @hp < 5
      @nils += @names.count(nil)
      @firsts += (@names.index(nil) || 0) + (@names.include?(nil) ? 10 : 0)
    end
  end

  def test_an_array_given_a_number_or_nil_and_a_fraction_on_one_line
    agrees("@cells[@hp % 3] = @hp.even? ? @held : 0.5", reads: %i[there halves], passes: 12, on: COMPILER) do
      keeper = CellKeeper.new
      there = halves = 0
      game_loop do
        keeper.tick
        keeper.step_cells
        there = keeper.there
        halves = keeper.halves
      end
    end
  end

  def test_an_array_of_nothing_but_nil_is_given_a_fraction_after_other_kinds_are_asked_of_it
    agrees("[nil, nil, nil] asked for 0, 3 and a Symbol, then given 0.25", reads: %i[score], passes: 9, on: COMPILER) do
      keeper = CellKeeper.new
      score = 0
      game_loop do
        keeper.tick
        keeper.step_quarters
        keeper.step_quarters
        score = keeper.score
      end
    end
  end

  def test_an_array_counts_its_nils_below_a_line_that_gives_it_text_or_nil
    agrees("@names.count(nil), @names.index(nil)", reads: %i[nils firsts], passes: 9, on: COMPILER) do
      keeper = CellKeeper.new
      nils = firsts = 0
      game_loop do
        keeper.tick
        keeper.step_names
        nils = keeper.nils
        firsts = keeper.firsts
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

  # A number that may be nil, read from one place and given to another beside a second kind, is
  # told from false there, whichever was given first.
  def test_an_array_item_given_a_number_that_may_be_nil_beside_false
    agrees("flags[i] = open && held", reads: %i[nils falses sum], passes: 13, on: COMPILER) do
      flags = Array.new(3, false, capacity: 8)
      passes = nils = falses = sum = 0
      held = 3
      game_loop do
        passes += 1
        held = passes % 4 == 1 ? nil : passes
        flags[passes % 3] = passes % 3 != 0 && held
        flags.pop if flags.size > 5
        flags << (passes % 5 > 2 ? held : false)
        nils += 1 if flags[passes % 3].nil?
        falses += 1 if flags.last == false
        nils += 100 if flags.last.nil?
        sum += flags[1] || 5
      end
    end
  end

  def test_a_struct_member_in_an_array_given_a_number_that_may_be_nil_beside_false
    agrees("pair.left = held, then false", reads: %i[nils falses sum], passes: 13, on: COMPILER) do
      pairs = Array.new(3, capacity: 6) { FlagThenNumberPair.new(false, 0) }
      passes = nils = falses = sum = 0
      held = 3
      game_loop do
        passes += 1
        held = passes % 4 == 1 ? nil : passes
        pair = pairs[passes % 3]
        pair.left = held
        pair.left = false if passes % 5 == 2
        pair.right = false
        pair.right = held if passes > 4
        nils += 1 if pair.left.nil?
        falses += 1 if pair.left == false
        nils += 100 if pair.right.nil?
        falses += 100 if pair.right == false
        sum += (pair.left || 5) + (pair.right || 6)
      end
    end
  end

  def test_a_number_that_may_be_nil_beside_a_symbol
    agrees("held or a Symbol", reads: %i[nils truths same], passes: 13, on: COMPILER) do
      passes = nils = truths = same = 0
      held = 3
      game_loop do
        passes += 1
        held = passes % 4 == 1 ? nil : passes
        a = passes.even? ? held : :up
        b = passes.even? ? :up : held
        nils += (a.nil? ? 1 : 0) + (b.nil? ? 100 : 0)
        truths += (a ? 1 : 0) + (b ? 100 : 0)
        same += (a == :up ? 1 : 0) + (b == :up ? 100 : 0)
      end
    end
  end

  def test_a_number_that_may_be_nil_beside_a_string
    agrees("held or a String", reads: %i[nils truths same], passes: 13, on: COMPILER) do
      passes = nils = truths = same = 0
      held = 3
      game_loop do
        passes += 1
        held = passes % 4 == 1 ? nil : passes
        a = passes.even? ? held : "hi"
        b = passes.even? ? "hi" : held
        nils += (a.nil? ? 1 : 0) + (b.nil? ? 100 : 0)
        truths += (a ? 1 : 0) + (b ? 100 : 0)
        same += (a == "hi" ? 1 : 0) + (b == "hi" ? 100 : 0)
      end
    end
  end

  def test_a_number_that_may_be_nil_beside_a_fraction
    agrees("held or a fraction", reads: %i[nils truths same], passes: 13, on: COMPILER) do
      passes = nils = truths = same = 0
      held = 3
      game_loop do
        passes += 1
        held = passes % 4 == 1 ? nil : passes
        a = passes.even? ? held : 0.5
        b = passes.even? ? 0.5 : held
        nils += (a.nil? ? 1 : 0) + (b.nil? ? 100 : 0)
        truths += (a ? 1 : 0) + (b ? 100 : 0)
        same += (a == 0.5 ? 1 : 0) + (b == 0.5 ? 100 : 0)
      end
    end
  end

  # An Array that per-frame code makes keeps the byte beside each item too, those it starts with
  # among them: the build that learns of the second kind fills the Array before the line that
  # gives it.
  def test_an_array_made_each_pass_given_a_flag_or_a_number_that_may_be_nil
    agrees("items = [1, 2]; items[0] = open && held", reads: %i[twos nils falses last], passes: 13, on: COMPILER) do
      passes = twos = nils = falses = last = 0
      held = 3
      game_loop do
        passes += 1
        held = passes % 4 == 1 ? nil : passes
        items = [1, 2]
        items[0] = (passes > 3 && held)
        twos += items[1] == 2 ? 1 : 100
        nils += 1 if items[0].nil?
        falses += 1 if items[0] == false
        items << (passes > 5 && held) if passes > 3
        twos += items[1] == 2 ? 1 : 100
        last += items.last ? items.size : 1000
      end
    end
  end

  def test_an_array_of_numbers_made_each_pass_given_true
    agrees("items = [1, 2, 3]; items << true", reads: %i[numbers flags truths total], passes: 9, on: COMPILER) do
      passes = numbers = flags = truths = total = 0
      game_loop do
        passes += 1
        items = [1, 2, 3]
        items << true if passes.odd?
        items.each { |item| item == true ? flags += 1 : numbers += item }
        truths += items.count(true) + (items.count(2) * 100)
        total += 1 if items[passes % 3].is_a?(Integer)
        total += 100 if items.last.is_a?(Integer)
      end
    end
  end

  def test_an_array_of_flags_symbols_or_numbers_made_each_pass_given_another_kind
    agrees("flags[0] = 4, names << 4, numbers[1] = text", reads: %i[flags names words], passes: 9, on: COMPILER) do
      passes = flags = names = words = 0
      game_loop do
        passes += 1
        opens = [true, false]
        opens[passes % 2] = passes
        flags += (opens[0] == true ? 1 : 0) + (opens[1] == false ? 10 : 0) + (opens.count(passes) * 100)
        ways = %i[up down]
        ways << passes if passes > 2
        names += (ways[0] == :up ? 1 : 0) + (ways.last == :down ? 10 : 0) + (ways.last == passes ? 100 : 0)
        numbers = [1, 2]
        numbers[1] = passes % 3 == 0 ? "ho" : passes
        words += (numbers[0] == 1 ? 1 : 0) + (numbers[1] == "ho" ? 10 : 0) + (numbers[1] == passes ? 100 : 0)
      end
    end
  end

  def test_an_array_of_numbers_and_nil_made_each_pass_given_true
    agrees("items = [1, nil, 3]; items << true", reads: %i[nils truths sizes], passes: 9, on: COMPILER) do
      passes = nils = truths = sizes = 0
      game_loop do
        passes += 1
        items = [1, nil, 3]
        items << true if passes.odd?
        items.each { |item| nils += 1 if item.nil? }
        truths += items.count(true) + (items.count(3) * 10) + (items.count(1) * 100)
        sizes += items.size
      end
    end
  end

  def test_an_array_of_nils_made_each_pass_given_a_fraction_that_may_be_nil
    agrees("items = [nil, nil]; items << half", reads: %i[nils halves], passes: 9, on: COMPILER) do
      passes = nils = halves = 0
      game_loop do
        passes += 1
        half = passes % 3 == 0 ? nil : 0.5
        items = [nil, nil]
        items[passes % 2] = half if passes.even?
        items << half if passes > 4
        nils += items.count(nil)
        halves += 1 if items.last == 0.5
      end
    end
  end

  # A read past the end gives nil, which is one more kind the byte may say.
  def test_a_read_that_may_be_past_the_end_of_an_array_of_either_kind
    agrees("found = items[at]; found ||= 3", reads: %i[threes], passes: 13, on: COMPILER) do
      counter = FlagThenNumberCounter.new
      threes = 0
      game_loop do
        counter.count_threes
        threes = counter.shut
      end
    end
  end

  # `&.` asks the byte whether the place is nil, whatever kinds it holds beside it.
  def test_a_call_with_safe_navigation_on_a_place_that_mixes_kinds
    agrees("@held&.is_a?(Integer)", reads: %i[kinds same nils sums], passes: 13, on: COMPILER) do
      box = FlagThenNumberBox.new(nil)
      passes = kinds = same = nils = sums = 0
      game_loop do
        passes += 1
        box.held = passes % 3 == 0 ? nil : (passes > 7 ? :up : passes)
        number = box.held&.is_a?(Integer)
        kinds += number ? 1 : (number.nil? ? 10 : 100)
        equal = box.held&.==(5)
        same += equal ? 1 : (equal.nil? ? 10 : 100)
        nils += 1 if box.held&.nil?.nil?
        nils += 10 if box.held&.is_a?(Symbol)
        sums += (box.held&.+(1) || 50) if passes < 8
      end
    end
  end

  # Two values that may be nil are equal where both are, however each keeps its nil.
  def test_nil_is_equal_to_a_place_that_mixes_kinds_and_is_nil_from_either_side
    agrees("nil == cell, text == cell", reads: %i[plain text], passes: 13, on: COMPILER) do
      box = FlagThenNumberBox.new(false)
      passes = plain = text = 0
      game_loop do
        passes += 1
        cell = box.held
        plain += (nil == cell ? 1 : 0) + (nil != cell ? 10 : 0) + (nil === cell ? 100 : 0) # rubocop:disable Style/NilComparison, Style/CaseEquality, Style/YodaCondition -- the sides are what is asked
        word = passes % 5 < 2 ? nil : "hi"
        text += (word == cell ? 1 : 0) + (cell == word ? 10 : 0) + (word != cell ? 100 : 0) + (word === cell ? 1000 : 0) # rubocop:disable Style/CaseEquality -- the same
        box.held = passes % 4 == 1 ? nil : passes if passes > 4
      end
    end
  end

  # The same of every pair that keeps its nil in two different ways, by `==`, `!=` and `when`.
  def test_two_values_that_may_be_nil_are_equal_where_both_are_nil
    agrees("held == word, held == mixed", reads: %i[words mixes states whens], passes: 13, on: COMPILER) do
      passes = words = mixes = states = whens = 0
      game_loop do
        passes += 1
        held = passes % 3 == 0 ? nil : passes
        word = passes.even? ? nil : "hi"
        name = passes.odd? ? nil : :up
        mixed = passes % 5 == 0 ? nil : (passes.even? ? :up : passes)
        words += (held == word ? 1 : 0) + (word == held ? 10 : 0) + (held != word ? 100 : 0)
        mixes += (held == mixed ? 1 : 0) + (held != mixed ? 100 : 0)
        states += (name == mixed ? 1 : 0) + (name != mixed ? 100 : 0)
        case held
        when word then whens += 1
        when mixed then whens += 10
        else whens += 100
        end
        case mixed
        when word then whens += 1000
        when name then whens += 10_000
        when held then whens += 100_000
        end
      end
    end
  end

  def test_a_range_is_asked_of_a_place_that_mixes_kinds
    agrees("case held when 1..4", reads: %i[runs flags halves], passes: 13, on: COMPILER) do
      passes = runs = flags = halves = 0
      game_loop do
        passes += 1
        held = passes % 3 == 0 ? nil : (passes > 9 ? true : passes)
        case held
        when 1..4 then runs += 1
        when nil then runs += 10
        else runs += 100
        end
        flags += (1..4) === (passes % 3 == 0 || passes) ? 1 : 10 # rubocop:disable Style/CaseEquality -- a `when`'s own question
        half = passes.even? ? 1.5 : (passes % 3 == 0 ? :up : passes)
        halves += 1 if (1..2) === half # rubocop:disable Style/CaseEquality -- the same
      end
    end
  end

  def test_an_array_the_game_only_reads_is_searched_for_a_place_that_mixes_kinds
    agrees("[1, 2, :up, nil].include?(held)", reads: %i[found plain], passes: 13, on: COMPILER) do
      passes = found = plain = 0
      game_loop do
        passes += 1
        held = passes % 3 == 0 ? nil : (passes > 9 ? :up : passes)
        held = true if passes == 5
        found += 1 if [1, 2, :up, nil].include?(held)
        plain += 1 if [5, 7, true].include?(held)
      end
    end
  end

  # The numbers inside such a text are kept in lists of their own beside the items.
  def test_text_with_a_number_in_it_is_put_in_an_array_made_in_the_pass
    agrees("a << \"n\#{passes}\"", reads: %i[pushed written walked moved], passes: 9, on: COMPILER) do
      passes = pushed = written = walked = moved = 0
      game_loop do
        passes += 1
        items = [1, 2]
        items << "n#{passes}-#{passes * 2}"
        items[0] = "m#{passes + 1}"
        pushed += 1 if items[2] == "n3-6"
        written += 1 if items[0] == "m5"
        items.each { |item| walked += 1 if ["n4-8", "m7"].include?(item) }
        others = [3]
        others << items[2]
        items[2] = "z#{passes}"
        moved += others[1] == "n2-4" ? 1 : 0
        moved += items.pop == "z6" ? 10 : 0
      end
    end
  end

  def test_an_array_of_several_kinds_is_searched_for_a_number_that_may_be_nil
    agrees("[1, nil, name].include?(turn)", reads: %i[found missed], passes: 13, on: COMPILER) do
      passes = found = missed = 0
      game_loop do
        passes += 1
        turn = passes % 4 == 1 ? nil : passes % 3
        with_nil = [1, nil]
        with_nil << (passes > 3 ? "hi" : nil)
        found += 1 if with_nil.include?(turn)
        without = [1, 2]
        without << (passes > 3 ? "hi" : 7)
        missed += 1 unless without.include?(turn)
      end
    end
  end

  # A String that may be nil is one `compact` may drop, which the build cannot count yet.
  def test_compact_of_a_string_that_may_be_nil_is_refused
    refused("[name, 1].compact", /`compact` of an Array.*\(`name`\).*`name` can hold nil or a String here\..*test `name` for nil first/m) do
      passes = kept = 0
      game_loop do
        passes += 1
        name = nil
        name = "hi" if passes > 3
        kept += [name, 1].compact.size
      end
    end
  end

  # The way that refusal names: the item tested for nil, and an Array made in each case.
  def test_a_string_that_may_be_nil_is_tested_first_in_place_of_compact
    agrees("[name, 1] or [1], by name", reads: %i[kept], passes: 6) do
      passes = kept = 0
      game_loop do
        passes += 1
        name = nil
        name = "hi" if passes > 3
        kept += name.nil? ? [1].size : [name, 1].size
      end
    end
  end

  # The refusal names every kind of value the item can hold, never only the nil.
  def test_compact_names_what_an_item_that_may_be_nil_can_hold
    says = ->(held) { /`thing` can hold #{held} here\..*test `thing` for nil first/m }
    refused("[number or nil].compact", says["nil or a whole number"]) do
      passes = kept = 0
      game_loop do
        passes += 1
        thing = nil
        thing = passes if passes > 3
        kept += [thing, 1].compact.size
      end
    end
    refused("[fraction or nil].compact", says["nil or a fraction"]) do
      passes = kept = 0
      game_loop do
        passes += 1
        thing = nil
        thing = passes / 2.0 if passes > 3
        kept += [thing, 1].compact.size
      end
    end
    refused("[flag or nil].compact", says["nil, true or false"]) do
      passes = kept = 0
      game_loop do
        passes += 1
        thing = nil
        thing = passes > 4 if passes > 3
        kept += [thing, 1].compact.size
      end
    end
    refused("[Symbol or nil].compact", says["nil or a Symbol"]) do
      passes = kept = 0
      game_loop do
        passes += 1
        thing = nil
        thing = :up if passes > 3
        kept += [thing, 1].compact.size
      end
    end
    refused("[number, String or nil].compact", says["nil or values of more than one kind"]) do
      passes = kept = 0
      game_loop do
        passes += 1
        thing = nil
        thing = passes > 5 ? 7 : "hi" if passes > 3
        kept += [thing, 1].compact.size
      end
    end
  end

  # The second round of the loop is refused, and the line after it still reads what that round made.
  def test_a_line_that_reads_an_array_a_refused_line_made_is_no_second_error
    refused("[items[1], items[0]] of two kinds", /holds a value of more than one kind/) do
      passes = met = 0
      game_loop do
        passes += 1
        items = nil
        2.times do |i|
          items = i == 0 ? [1, 2] : [items[1], items[0]]
          items << "x"
        end
        met += items[0] == passes ? 10 : 0
      end
    end
  end

  # The parameter's own copy keeps its kind in a byte, written with it on each call: the byte of the
  # call before would say that the new value is a Symbol.
  def test_a_parameter_of_a_method_or_a_block_given_another_kind_there
    agrees("def count_shut(open)", reads: %i[shut closed], passes: 13, on: COMPILER) do
      counter = FlagThenNumberCounter.new
      turns = [1, 2]
      passes = shut = closed = 0
      game_loop do
        passes += 1
        counter.count_shut(passes.odd?, passes)
        counter.count_closed(passes % 4, passes)
        turns[passes % 2] = passes
        counter.count_each(turns, passes)
        shut = counter.shut
        closed = counter.closed
      end
    end
  end
end
