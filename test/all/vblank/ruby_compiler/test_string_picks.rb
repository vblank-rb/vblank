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

  def test_a_string_made_from_itself_is_refused_in_each_way_of_writing_it
    refused("label = label + \"b\"", /keep a number and pick the String/) do
      screen :bitmap
      label = "a"
      game_loop { label = label + "b" }
    end
    refused("label << \"b\"", /keep a number and pick the String/) do
      screen :bitmap
      label = +"a"
      game_loop { label << "b" }
    end
    refused("label = \"\#{label}b\"", /keep a number and pick the String/) do
      screen :bitmap
      label = "a"
      game_loop { label = "#{label}b" }
    end
    refused("label = \"b\" + label under a test", /keep a number and pick the String/) do
      screen :bitmap
      hp = 0
      label = "a"
      game_loop do
        hp += 1
        label = "b" + label if hp > 1
      end
    end
  end

  def test_a_string_each_pass_made_longer_from_a_pick_of_that_pass_is_built
    agrees("msg = pick; msg += \"!\" each pass", reads: %i[hp sizes wins], passes: 6) do
      hp = 0
      sizes = 0
      wins = 0
      game_loop do
        hp += 1
        msg = hp.odd? ? "WIN" : "LOSE"
        msg += "!"
        sizes += msg.size
        wins += 1 if msg == "WIN!"
      end
    end
  end

  def test_an_array_item_and_a_field_made_longer_from_themselves_are_refused
    refused("names[0] += \"b\"", /keep a number and pick the String/) do
      names = ["a", "b"]
      game_loop { names[0] += "b" }
    end
    refused("item.label += \"b\"", /keep a number and pick the String/) do
      item = Struct.new(:label).new("a")
      game_loop { item.label += "b" }
    end
  end

  # More Strings than a signed byte can number: the table index of each place is two bytes then.
  MANY_STRINGS = Array.new(130) { |at| "S#{at}" }.freeze

  def test_a_game_picks_among_more_than_a_byte_of_strings
    agrees("MANY_STRINGS[n].size and == \"S129\"", reads: %i[n sizes hits], passes: 135) do
      screen :bitmap
      n = 0
      sizes = 0
      names = MANY_STRINGS.dup
      hits = 0
      game_loop do
        names[0] = "S0" if n == 200
        msg = names[n]
        sizes += msg.size
        hits += 1 if msg == "S129"
        hits += 100 if msg == "S5"
        draw_text msg, 10, 10, :white
        n = (n + 1) % 130
      end
    end
  end

  def test_a_string_kept_across_passes_is_one_of_more_than_a_byte_of_strings
    agrees("label = MANY_STRINGS[n] kept, read before it is given", reads: %i[n sizes hits], passes: 135) do
      n = 0
      sizes = 0
      hits = 0
      label = "S0"
      names = MANY_STRINGS.dup
      game_loop do
        names[0] = "S0" if n == 200
        sizes += label.size
        hits += 1 if label == "S129"
        label = names[n]
        n = (n + 1) % 130
      end
    end
  end

  def test_a_string_made_from_itself_that_does_not_grow_is_built
    agrees("label = label.upcase and a shorter label", reads: %i[hp sizes], passes: 6) do
      hp = 0
      sizes = 0
      label = "Ab"
      game_loop do
        hp += 1
        label = label.upcase
        label = "x" if hp == 3
        sizes += label.size
      end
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

  def test_a_picked_string_that_may_be_nil_is_given_a_string_by_or
    agrees("label = msg || \"NONE\"", reads: %i[hp nones sizes], passes: 8) do
      screen :bitmap
      hp = 0
      nones = 0
      sizes = 0
      game_loop do
        hp = (hp + 1) % 4
        msg = nil
        msg = "HI" if hp == 1
        msg = "THERE" if hp == 2
        label = msg || "NONE"
        nones += 1 if label == "NONE"
        sizes += label.size
        draw_text label, 10, 10, :white
      end
    end
  end

  def test_a_picked_string_that_may_be_nil_is_given_a_string_by_or_write
    agrees("msg ||= \"NONE\", with msg nil again later", reads: %i[hp nones nils sizes], passes: 8) do
      hp = 0
      nones = 0
      nils = 0
      sizes = 0
      game_loop do
        hp = (hp + 1) % 4
        msg = nil
        msg = "HI" if hp == 1
        msg ||= "NONE"
        nones += 1 if msg == "NONE"
        sizes += msg.size
        msg = nil if hp == 2
        nils += 1 if msg.nil?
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

  def test_an_array_item_picked_from_strings
    agrees("names[i] = \"LONGER\"; names[i].size", reads: %i[hp sizes lowers], passes: 8) do
      screen :bitmap
      hp = 0
      sizes = 0
      lowers = 0
      names = ["A", "BB", "CCC"]
      game_loop do
        hp = (hp + 1) % 4
        names[hp % 3] = "LONGER" if hp > 1
        names[0] = "BB" if hp == 0
        sizes += names[hp % 3].size
        lowers += 1 if names[1] == "BB"
        lowers += 10 if names[hp % 3] == names[0]
        draw_text names[hp % 3], 10, 10, :white
      end
    end
  end

  def test_an_array_item_given_a_string_after_a_read_is_read_again
    agrees("names[1] read, then given another String", reads: %i[hp early], passes: 8) do
      hp = 0
      early = 0
      names = ["A", "BB"]
      game_loop do
        hp = (hp + 1) % 4
        early += names[1].size
        names[1] = "LONGER" if hp == 2
      end
    end
  end

  def test_an_array_of_strings_read_past_its_end_is_nil
    agrees("names[5].nil?", reads: %i[hp nils], passes: 4) do
      hp = 0
      nils = 0
      names = ["A", "BB"]
      game_loop do
        hp = (hp + 1) % 4
        names[0] = "Z" if hp == 1
        nils += 1 if names[hp + 1].nil?
      end
    end
  end

  def test_an_array_of_strings_given_nil
    agrees("names[0] = nil", reads: %i[hp nils sizes], passes: 8) do
      hp = 0
      nils = sizes = 0
      names = ["A", "BB"]
      game_loop do
        hp = (hp + 1) % 4
        names[0] = nil if hp == 2
        names[0] = "CCC" if hp == 3
        nils += 1 if names[0].nil?
        sizes += names[0].size unless names[0].nil?
      end
    end
  end

  def test_an_array_of_strings_that_holds_nil
    agrees("names = [\"A\", nil]", reads: %i[hp nils sizes], passes: 8) do
      hp = 0
      nils = sizes = 0
      names = ["A", nil]
      game_loop do
        hp = (hp + 1) % 4
        names[1] = "DD" if hp == 2
        names[0] = nil if hp == 3
        nils += 1 if names[1].nil?
        nils += 10 if names[0].nil?
        sizes += names[1].size unless names[1].nil?
      end
    end
  end

  def test_push_pop_and_shift_on_an_array_of_strings
    agrees("names << x, pop, shift", reads: %i[hp sizes pops], passes: 12) do
      names = ["A", "BB"]
      hp = 0
      sizes = pops = 0
      game_loop do
        hp = (hp + 1) % 6
        names << "CCC" if hp == 1
        names.push("DDDD") if hp == 2
        pops += names.pop.size if hp == 4
        names.shift if hp == 5 && names.size > 1
        names.each { |name| sizes += name.size }
      end
    end
  end

  def test_include_index_and_equality_on_an_array_of_strings
    agrees("include?, index, ==", reads: %i[hp a b c], passes: 8) do
      names = ["A", "BB", "CCC"]
      others = ["A", "BB", "CCC"]
      hp = 0
      a = b = c = 0
      game_loop do
        hp = (hp + 1) % 4
        names[1] = "ZZ" if hp == 2
        others[1] = "ZZ" if hp == 3
        a += 1 if names.include?("ZZ")
        b += names.index("CCC") || 7
        c += 1 if names == others
      end
    end
  end

  def test_a_verb_on_an_array_of_strings_the_game_changes_is_refused
    refused("names.sort!", /`sort!` on an Array of Strings/) do
      names = ["B", "A"]
      game_loop { names[0] = "C" if pressed(:a); names.sort! }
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

  def test_a_string_field_of_an_object_made_as_the_game_plays
    agrees("StringPickBox.new in the loop, kept", reads: %i[hp sizes wins], passes: 10) do
      hp = 0
      sizes = 0
      wins = 0
      boxes = []
      game_loop do
        hp = (hp + 1) % 4
        box = StringPickBox.new
        box.msg = "WIN" if hp > 1
        boxes << box if boxes.size < 3
        boxes.each do |each|
          sizes += each.msg.size
          wins += 1 if each.msg == "WIN"
        end
      end
    end
  end

  def test_a_string_field_of_a_made_object_read_before_it_is_given_another_string_or_nil
    agrees("each.msg read, then given \"LONGER\" and nil", reads: %i[hp sizes nils], passes: 12) do
      hp = 0
      sizes = nils = 0
      boxes = []
      game_loop do
        hp = (hp + 1) % 5
        boxes << StringPickBox.new if boxes.size < 2
        boxes.each do |each|
          nils += 1 if each.msg.nil?
          sizes += each.msg.size unless each.msg.nil?
        end
        boxes[0].msg = "LONGER" if hp == 2
        boxes[1].msg = nil if hp == 3
      end
    end
  end
end

# An object of the game's own with one field the game gives one of two Strings.
class StringPickBox
  attr_accessor :msg
  def initialize = @msg = "LOSE"
end
