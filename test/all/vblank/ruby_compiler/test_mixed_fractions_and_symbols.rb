# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

MixedSymbolBox = Struct.new(:mode)

# A place that holds a Symbol at one time and true or false or a whole number at another keeps the
# number (a Symbol's number is the one a Symbol place keeps), and a byte beside it that says which
# it holds now (Kinds::Mixed). A Symbol is never equal to a number or to true or false.
class TestMixedFractionsAndSymbols < Minitest::Test
  include RubyAnswers

  def test_a_local_given_a_number_then_a_symbol
    agrees("x = hp, then x = :idle", reads: %i[hp idles nums nots], passes: 10) do
      hp = 0
      idles = nums = nots = 0
      game_loop do
        hp = (hp + 1) % 5
        x = hp
        x = :idle if hp == 2
        x = :run if hp == 3
        idles += 1 if x == :idle
        nums += x if x == 4
        nots += 1 if x != :run && x != 4
        nots += 10 if x == 1
      end
    end
  end

  def test_a_local_given_a_symbol_then_true
    agrees("x = :idle, then x = true", reads: %i[hp trues idles], passes: 10) do
      hp = 0
      trues = idles = 0
      game_loop do
        hp = (hp + 1) % 4
        x = :idle
        x = true if hp == 2
        trues += 1 if x == true
        idles += 1 if x == :idle
        idles += 10 if x
      end
    end
  end

  def test_a_kept_local_that_starts_as_a_symbol_is_given_a_number
    agrees("mode = :idle above the loop, then 3", reads: %i[hp idles threes], passes: 10) do
      hp = 0
      idles = threes = 0
      mode = :idle
      game_loop do
        hp += 1
        mode = 3 if hp == 4
        mode = :idle if hp == 7
        idles += 1 if mode == :idle
        threes += mode if mode == 3
      end
    end
  end

  def test_two_places_that_hold_either_are_compared
    agrees("a == b, one holding a Symbol", reads: %i[hp same], passes: 8) do
      hp = 0
      same = 0
      game_loop do
        hp = (hp + 1) % 4
        a = hp.odd? ? :on : hp
        b = hp > 1 ? :on : hp
        same += 1 if a == b
        same += 10 if a != b
      end
    end
  end

  def test_a_symbol_added_to_a_number_stops_the_game
    stops("x + 1 where x holds a Symbol", /no implicit conversion|undefined method/, passes: 4) do
      hp = 0
      total = 0
      game_loop do
        hp += 1
        x = hp
        x = :idle if hp == 2
        total += x + 1
      end
    end
  end

  def test_a_struct_field_given_a_symbol_then_a_number
    agrees("box.mode = :idle, then hp", reads: %i[hp idles sums], passes: 10, on: COMPILER) do
      hp = 3
      idles = sums = 0
      game_loop do
        hp = (hp + 1) % 5
        box = MixedSymbolBox.new(:idle)
        box.mode = hp if hp.odd?
        idles += 1 if box.mode == :idle
        sums += box.mode if box.mode == 3
        @kept = box
      end
    end
  end

  def test_an_array_item_given_a_symbol_then_a_number
    agrees("slots[0] = :idle, then hp", reads: %i[hp idles sums], passes: 10, on: COMPILER) do
      slots = [0, 0]
      hp = 3
      idles = sums = 0
      game_loop do
        hp = (hp + 1) % 5
        slots[0] = :idle
        slots[1] = hp
        slots[0] = 7 if hp == 2
        idles += 1 if slots[0] == :idle
        sums += slots[0] if slots[0] == 7
      end
    end
  end

  def test_an_array_that_starts_with_a_symbol_a_number_and_a_flag
    agrees("[1, :a, true]", reads: %i[hp as trues nums], passes: 10, on: COMPILER) do
      items = [1, :a, true]
      hp = 0
      as = trues = nums = 0
      game_loop do
        hp = (hp + 1) % 5
        items[hp % 3] = hp if hp == 3
        items[1] = :a if hp == 4
        3.times do |i|
          as += 1 if items[i] == :a
          trues += 1 if items[i] == true
          nums += items[i] if items[i] == 3 || items[i] == 1
        end
      end
    end
  end
end
