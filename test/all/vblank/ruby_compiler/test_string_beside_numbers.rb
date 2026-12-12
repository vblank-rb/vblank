# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A place that holds a String at one time and true or false or a whole number at another keeps the
# number, with the String's number in it where it holds a String, and a byte that says which kind
# it holds now (Kinds::Mixed). Every read asks the byte, as Ruby's does of the object.
StringBesideNumbersVerdict = Struct.new(:result)

class TestStringBesideNumbers < Minitest::Test
  include RubyAnswers

  def test_a_struct_field_given_a_string_then_a_number_then_a_string
    agrees("verdict.result = \"WIN\", then hp, then \"LOSE\"", reads: %i[hp wins loses sums drawn], passes: 10, on: COMPILER) do
      screen :bitmap
      hp = 3
      wins = loses = sums = drawn = 0
      game_loop do
        hp = (hp + 1) % 5
        verdict = StringBesideNumbersVerdict.new("WIN")
        verdict.result = hp if hp.odd?
        verdict.result = "LOSE" if hp == 4
        wins += 1 if verdict.result == "WIN"
        loses += 1 if verdict.result == "LOSE"
        sums += verdict.result if verdict.result == 1 || verdict.result == 3
        if verdict.result == "LOSE"
          draw_text verdict.result, 10, 10, :white
          drawn += 1
        end
        @kept = verdict
      end
    end
  end

  def test_a_kept_struct_field_starting_as_a_string_is_given_a_number
    agrees("@verdict.result starts \"WIN\", then hp, then \"WIN\"", reads: %i[hp wins sums], passes: 10, on: COMPILER) do
      @verdict = StringBesideNumbersVerdict.new("WIN")
      hp = 0
      wins = sums = 0
      game_loop do
        hp += 1
        wins += 1 if @verdict.result == "WIN"
        sums += @verdict.result if @verdict.result == 4
        @verdict.result = hp if hp == 4
        @verdict.result = "WIN" if hp == 7
      end
    end
  end

  def test_an_array_item_given_a_string_then_a_number
    agrees("slots[0] = \"A\", then 7, then \"A\"", reads: %i[hp as sevens drawn picked], passes: 10, on: COMPILER) do
      screen :bitmap
      slots = [0, 0]
      hp = 3
      as = sevens = drawn = picked = 0
      game_loop do
        hp = (hp + 1) % 5
        slots[0] = "A"
        slots[1] = hp
        slots[0] = 7 if hp == 2
        as += 1 if slots[0] == "A"
        sevens += slots[0] if slots[0] == 7
        if slots[0] == "A"
          draw_text slots[0], 10, 10, :white
          drawn += 1
        end
        case slots[0]
        when "A" then picked += 1
        when 7 then picked += 10
        end
        picked += 100 if slots[1] == hp
      end
    end
  end

  def test_an_array_of_strings_given_a_number
    agrees("names[1] = hp after [\"A\", \"B\"]", reads: %i[hp bs sums], passes: 10, on: COMPILER) do
      names = %w[A B]
      hp = 0
      bs = sums = 0
      game_loop do
        hp = (hp + 1) % 5
        names[1] = hp if hp.odd?
        names[1] = "B" if hp == 4
        bs += 1 if names[1] == "B"
        sums += names[1] if names[1] == 3
      end
    end
  end

  def test_an_array_that_starts_with_a_string_a_number_and_a_flag
    agrees("[1, \"B\", true]", reads: %i[hp bs trues nums], passes: 10, on: COMPILER) do
      items = [1, "B", true]
      hp = 0
      bs = trues = nums = 0
      game_loop do
        hp = (hp + 1) % 5
        items[hp % 3] = hp if hp == 3
        items[1] = "B" if hp == 4
        3.times do |i|
          bs += 1 if items[i] == "B"
          trues += 1 if items[i] == true
          nums += items[i] if items[i] == 3 || items[i] == 1
        end
      end
    end
  end

  def test_a_struct_field_given_a_number_then_a_string
    agrees("verdict.result = hp, then \"WIN\"", reads: %i[hp wins sums], passes: 10, on: COMPILER) do
      hp = 3
      wins = sums = 0
      game_loop do
        hp = (hp + 1) % 4
        verdict = StringBesideNumbersVerdict.new(hp)
        verdict.result = "WIN" if hp == 2
        verdict.result = true if hp == 3
        wins += 1 if verdict.result == "WIN"
        sums += verdict.result if verdict.result == 1
        sums += 10 if verdict.result == true
        @kept = verdict
      end
    end
  end

  def test_a_local_given_true_then_a_string
    agrees("shown = true, then \"HI\" under a test", reads: %i[hp hits trues sizes], passes: 8) do
      screen :bitmap
      hp = 3
      hits = 0
      trues = 0
      sizes = 0
      game_loop do
        hp = (hp + 1) % 4
        shown = true
        shown = "HI" if hp == 2
        shown = false if hp == 0
        hits += 1 if shown == "HI"
        trues += 1 if shown == true
        trues += 10 if shown
      end
    end
  end

  def test_a_local_given_a_number_then_a_string
    agrees("shown = hp, then \"LOW\" under a test", reads: %i[hp lows nines sizes], passes: 8) do
      hp = 3
      lows = 0
      nines = 0
      sizes = 0
      game_loop do
        hp = (hp + 1) % 5
        shown = hp
        shown = "LOW" if hp < 2
        lows += 1 if shown == "LOW"
        nines += shown + 9 if shown == hp
      end
    end
  end

  def test_a_local_given_a_string_then_a_number
    agrees("label = \"OK\", then hp under a test", reads: %i[hp oks sums], passes: 8) do
      hp = 3
      oks = 0
      sums = 0
      game_loop do
        hp = (hp + 1) % 5
        label = "OK"
        label = hp if hp.odd?
        oks += 1 if label == "OK"
        sums += label if label != "OK"
      end
    end
  end

  def test_a_string_kept_between_passes_that_is_then_given_a_number
    agrees("label kept above the loop, given hp", reads: %i[hp oks sums sizes], passes: 8) do
      hp = 3
      oks = 0
      sums = 0
      sizes = 0
      label = "OK"
      game_loop do
        hp = (hp + 1) % 5
        oks += 1 if label == "OK"
        sums += label + 1 if label != "OK"
        label = hp if hp == 2
        label = "OK" if hp == 4
      end
    end
  end

  def test_a_number_kept_between_passes_that_is_then_given_a_string
    agrees("count kept above the loop, given \"MANY\"", reads: %i[hp manys sums], passes: 8) do
      hp = 0
      manys = 0
      sums = 0
      count = 0
      game_loop do
        hp += 1
        count = hp if hp < 4
        count = "MANY" if hp == 5
        count = 1 if hp == 7
        manys += 1 if count == "MANY"
        sums += count + 1 if count != "MANY"
      end
    end
  end

  def test_two_picked_strings_and_a_number_are_given_to_one_place
    agrees("shown = \"A\", \"BB\" or hp", reads: %i[hp as bbs sizes], passes: 9) do
      hp = 0
      as = 0
      bbs = 0
      sizes = 0
      game_loop do
        hp += 1
        shown = hp
        shown = "A" if hp % 3 == 0
        shown = "BB" if hp % 3 == 1
        as += 1 if shown == "A"
        bbs += 1 if shown == "BB"
      end
    end
  end

  def test_two_places_that_hold_either_are_compared_with_each_other
    agrees("a == b, one holding a String", reads: %i[hp same], passes: 8) do
      hp = 0
      same = 0
      game_loop do
        hp = (hp + 1) % 4
        a = hp.odd? ? "ONE" : hp
        b = hp > 1 ? "ONE" : hp
        same += 1 if a == b
        same += 10 if a != b
      end
    end
  end

  def test_a_picked_string_is_compared_with_a_place_that_holds_either
    agrees("place == picked String", reads: %i[hp same], passes: 8) do
      hp = 0
      same = 0
      game_loop do
        hp = (hp + 1) % 4
        a = hp.odd? ? "ONE" : hp
        b = hp > 1 ? "ONE" : "TWO"
        same += 1 if a == b
        same += 10 if b == a
      end
    end
  end

  def test_the_place_is_drawn_where_it_holds_a_string
    agrees("draw_text shown under a test of it", reads: %i[hp sizes], passes: 8) do
      screen :bitmap
      hp = 0
      sizes = 0
      game_loop do
        hp = (hp + 1) % 4
        shown = hp
        shown = "HELLO" if hp == 2
        if shown == "HELLO"
          draw_text shown, 10, 10, :white
          sizes += 1
        end
      end
    end
  end

  def test_draw_text_of_a_number_stops_the_game_as_ruby_does
    stops("draw_text shown where shown holds a number", /draw_text draws words/, passes: 4) do
      screen :bitmap
      hp = 0
      game_loop do
        hp += 1
        shown = hp
        shown = "HELLO" if hp == 1
        draw_text shown, 10, 10, :white
      end
    end
  end

  def test_a_number_added_to_a_string_stops_the_game_as_ruby_does
    stops("shown + 1 where shown holds a String", /no implicit conversion of Integer into String/, passes: 4) do
      hp = 0
      total = 0
      game_loop do
        hp += 1
        shown = hp
        shown = "HELLO" if hp == 2
        total += shown + 1
      end
    end
  end

  def test_a_string_the_place_holds_added_to_a_number_stops_the_game_as_ruby_does
    stops("hp + shown where shown holds a String", /String can't be coerced into Integer/, passes: 4) do
      hp = 0
      total = 0
      game_loop do
        hp += 1
        shown = hp
        shown = "HELLO" if hp == 2
        total += hp + shown
      end
    end
  end

  def test_a_picked_string_given_to_a_place_that_holds_a_number
    agrees("shown = msg where msg is one of two Strings", reads: %i[hp bigs sizes], passes: 8) do
      hp = 0
      bigs = 0
      sizes = 0
      game_loop do
        hp = (hp + 1) % 4
        msg = hp > 1 ? "BIG" : "SMALL"
        shown = hp
        shown = msg if hp.odd?
        bigs += 1 if shown == "BIG"
      end
    end
  end

  def test_a_place_that_holds_nil_a_string_and_a_number
    agrees("msg = nil, \"X\", then hp", reads: %i[hp nils xs sums drawn], passes: 9) do
      screen :bitmap
      hp = 0
      nils = xs = sums = drawn = 0
      msg = nil
      game_loop do
        hp += 1
        msg = "X" if hp % 3 == 1
        msg = 4 if hp % 3 == 2
        msg = nil if hp % 3 == 0
        nils += 1 if msg.nil?
        xs += 1 if msg == "X"
        sums += msg if msg == 4
        if msg == "X"
          draw_text msg, 10, 10, :white
          drawn += 1
        end
      end
    end
  end

  def test_a_struct_field_that_holds_nil_a_string_and_a_number
    agrees("verdict.result = nil, \"X\", then hp", reads: %i[hp nils xs sums], passes: 9, on: COMPILER) do
      hp = 0
      nils = xs = sums = 0
      verdict = StringBesideNumbersVerdict.new(nil)
      game_loop do
        hp += 1
        verdict.result = "X" if hp % 3 == 1
        verdict.result = 4 if hp % 3 == 2
        verdict.result = nil if hp % 3 == 0
        nils += 1 if verdict.result.nil?
        xs += 1 if verdict.result == "X"
        sums += verdict.result if verdict.result == 4
      end
    end
  end

  def test_an_array_item_that_holds_nil_a_string_and_a_number
    agrees("slots[0] = nil, \"X\", then hp", reads: %i[hp nils xs sums], passes: 9, on: COMPILER) do
      slots = [nil, 0]
      hp = 0
      nils = xs = sums = 0
      game_loop do
        hp += 1
        slots[0] = "X" if hp % 3 == 1
        slots[0] = 4 if hp % 3 == 2
        slots[0] = nil if hp % 3 == 0
        nils += 1 if slots[0].nil?
        xs += 1 if slots[0] == "X"
        sums += slots[0] if slots[0] == 4
      end
    end
  end

  def test_a_number_then_nil_then_a_string
    agrees("shown = hp, then nil, then \"X\"", reads: %i[hp nils xs sums], passes: 9) do
      hp = 0
      nils = xs = sums = 0
      game_loop do
        hp += 1
        shown = hp
        shown = nil if hp % 3 == 0
        shown = "X" if hp % 3 == 1
        nils += 1 if shown.nil?
        xs += 1 if shown == "X"
        sums += shown if shown == 2
      end
    end
  end

  def test_a_picked_string_or_nil_given_to_a_field_that_holds_a_number
    agrees("verdict.result = picked String or nil", reads: %i[hp nils bigs sums], passes: 9, on: COMPILER) do
      hp = 0
      nils = bigs = sums = 0
      game_loop do
        hp += 1
        msg = hp > 4 ? "BIG" : nil
        verdict = StringBesideNumbersVerdict.new(hp)
        verdict.result = msg if hp.odd?
        nils += 1 if verdict.result.nil?
        bigs += 1 if verdict.result == "BIG"
        sums += verdict.result if verdict.result == hp
        @kept = verdict
      end
    end
  end

  def test_a_string_picked_or_nil_given_to_a_place_that_holds_a_number
    agrees("shown = hp, then a picked String or nil", reads: %i[hp nils bigs sums], passes: 9) do
      hp = 0
      nils = bigs = sums = 0
      game_loop do
        hp += 1
        msg = hp > 4 ? "BIG" : nil
        shown = hp
        shown = msg if hp.odd?
        nils += 1 if shown.nil?
        bigs += 1 if shown == "BIG"
        sums += shown if shown == hp
      end
    end
  end

  def test_a_string_grown_from_a_place_that_also_holds_a_number_is_refused
    refused("shown += \"b\"", /keep a number and pick the String/) do
      hp = 0
      shown = 0
      game_loop do
        hp += 1
        shown = "a" if hp == 1
        shown += "b" if hp > 1
      end
    end
  end
end
