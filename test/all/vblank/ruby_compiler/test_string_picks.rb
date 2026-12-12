# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A String the game picks as it plays from Strings it knows when it is built. Ruby's own String is
# one object that changes, so the console keeps which of the known Strings the place holds, and a
# read that needs the words asks it.
class TestStringPicks < Minitest::Test
  include RubyAnswers

  def test_a_local_picked_from_two_strings_is_compared_and_measured
    agrees("msg == \"WIN\", msg.size", reads: %i[hp wins sizes], passes: 8) do
      screen :bitmap
      hp = 3
      wins = 0
      sizes = 0
      game_loop do
        hp = (hp + 1) % 5
        msg = hp > 2 ? "WIN" : "LOSE"
        wins += 1 if msg == "WIN"
        sizes += msg.size
        draw_text msg, 10, 10, :white
      end
    end
  end

  def test_a_local_set_under_a_test_after_a_first_string
    agrees("label = \"LOW\" if hp < 2", reads: %i[hp lows sizes], passes: 8) do
      screen :bitmap
      hp = 3
      lows = 0
      sizes = 0
      game_loop do
        hp = (hp + 1) % 4
        label = "OK"
        label = "LOW" if hp < 2
        lows += 1 if label == "LOW"
        lows += 10 if label != "OK"
        sizes += label.length
        draw_text label, 10, 10, :white
      end
    end
  end

  def test_a_string_kept_between_passes_and_changed_by_a_test
    agrees("label kept above the loop", reads: %i[hp lows sizes], passes: 8) do
      screen :bitmap
      hp = 3
      lows = 0
      sizes = 0
      label = "OK"
      game_loop do
        hp = (hp + 1) % 4
        label = "LOW" if hp < 2
        label = "OK" if hp == 3
        lows += 1 if label == "LOW"
        sizes += label.size
      end
    end
  end

  def test_two_picked_strings_are_compared_with_each_other
    agrees("a == b of two picked Strings", reads: %i[hp same], passes: 8) do
      hp = 0
      same = 0
      game_loop do
        hp = (hp + 1) % 4
        a = hp.odd? ? "ONE" : "TWO"
        b = hp > 1 ? "ONE" : "TWO"
        same += 1 if a == b
      end
    end
  end

  def test_a_case_on_a_picked_string
    agrees("case msg when \"WIN\"", reads: %i[hp wins losses others], passes: 8) do
      hp = 0
      wins = 0
      losses = 0
      others = 0
      game_loop do
        hp = (hp + 1) % 4
        msg = hp > 2 ? "WIN" : "LOSE"
        msg = "DRAW" if hp == 1
        case msg
        when "WIN" then wins += 1
        when "LOSE" then losses += 1
        else others += 1
        end
      end
    end
  end

  def test_a_string_made_from_a_picked_one_is_measured
    agrees("(msg + \"!\").size", reads: %i[hp sizes], passes: 8) do
      hp = 0
      sizes = 0
      game_loop do
        hp = (hp + 1) % 3
        msg = hp > 1 ? "WIN" : "LOSE"
        sizes += (msg + "!").size
      end
    end
  end

  def test_a_picked_string_is_never_a_string_it_cannot_hold
    agrees("msg == \"OTHER\" is false, != is true", reads: %i[hp equals differs], passes: 4) do
      hp = 0
      equals = 0
      differs = 0
      game_loop do
        hp = (hp + 1) % 2
        msg = hp == 1 ? "A" : "B"
        equals += 1 if msg == "OTHER"
        differs += 1 if msg != "OTHER"
      end
    end
  end

  def test_a_string_given_after_a_read_is_read_again
    agrees("label read, then given another String, read again", reads: %i[hp early late], passes: 8) do
      screen :bitmap
      hp = 3
      early = 0
      late = 0
      label = "OK"
      game_loop do
        hp = (hp + 1) % 4
        early += label.size
        draw_text label, 10, 10, :white
        label = "LOW" if hp < 2
        label = "CRITICAL" if hp == 0
        late += label.size
        late += 100 if label == "CRITICAL"
      end
    end
  end

  def test_a_string_that_grows_without_end_says_what_to_write
    refused("label += \"b\" in a loop", /keep a number and pick the String/) do
      screen :bitmap
      label = "a"
      game_loop { label += "b" }
    end
  end

  def test_a_string_kept_across_passes_and_read_before_a_later_write
    agrees("b = label before label = \"LOW\"", reads: %i[hp sizes], passes: 8) do
      hp = 3
      sizes = 0
      label = "OK"
      game_loop do
        hp = (hp + 1) % 4
        sizes += label.size
        label = "LOW" if hp < 2
      end
    end
  end

  def test_a_picked_string_that_may_be_nil_is_asked
    agrees("msg = nil, then a String", reads: %i[hp nils sizes presents], passes: 8) do
      screen :bitmap
      hp = 0
      nils = 0
      sizes = 0
      presents = 0
      game_loop do
        hp = (hp + 1) % 4
        msg = nil
        msg = "HI" if hp == 1
        msg = "THERE" if hp == 2
        nils += 1 if msg.nil?
        presents += 1 if msg
        sizes += msg.size if msg
        nils += 10 if msg == nil
        presents += 10 if msg == "HI"
        draw_text msg, 10, 10, :white if msg
      end
    end
  end

  def test_a_string_kept_across_passes_may_be_given_nil
    agrees("label kept, then nil", reads: %i[hp nils sizes], passes: 8) do
      hp = 0
      nils = 0
      sizes = 0
      label = "OK"
      game_loop do
        hp = (hp + 1) % 4
        label = nil if hp == 2
        label = "BACK" if hp == 3
        nils += 1 if label.nil?
        sizes += label.size unless label.nil?
      end
    end
  end

  def test_a_picked_string_that_is_nil_stops_the_game_where_it_is_drawn
    stops("draw_text nil", /draw_text draws words/, passes: 3) do
      screen :bitmap
      hp = 0
      game_loop do
        hp += 1
        msg = nil
        msg = "HI" if hp == 1
        draw_text msg, 10, 10, :white
      end
    end
  end

  def test_a_picked_string_that_may_be_nil_is_asked_with_a_safe_call
    agrees("msg&.size || 0", reads: %i[hp sizes], passes: 6) do
      hp = 0
      sizes = 0
      game_loop do
        hp = (hp + 1) % 3
        msg = nil
        msg = "HELLO" if hp == 1
        sizes += msg&.size || 0
      end
    end
  end

  def test_a_field_picked_from_two_strings
    agrees("@msg of an object", reads: %i[hp sizes wins], passes: 8) do
      hp = 0
      sizes = 0
      wins = 0
      box = StringPickBox.new
      game_loop do
        hp = (hp + 1) % 4
        box.msg = hp > 2 ? "WIN" : "LOSE"
        sizes += box.msg.size
        wins += 1 if box.msg == "WIN"
      end
    end
  end
end

# An object of the game's own with one field the game gives one of two Strings.
class StringPickBox
  attr_accessor :msg
  def initialize = @msg = "LOSE"
end
