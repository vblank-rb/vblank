# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A String made with `#{}` from a String the game picks, which may be nil (nil interpolates as
# nothing), and one made with a number the game works out in it.
class TestStringTemplates < Minitest::Test
  include RubyAnswers

  def test_a_picked_string_that_may_be_nil_interpolates_as_nothing
    agrees("\"Hi #{name}\" where name may be nil", reads: %i[hp bobs bares sizes drawn], passes: 9) do
      screen :bitmap
      hp = 0
      bobs = bares = sizes = drawn = 0
      game_loop do
        hp += 1
        name = hp % 3 == 0 ? nil : (hp.odd? ? "BOB" : "AL")
        greeting = "Hi #{name}!"
        bobs += 1 if greeting == "Hi BOB!"
        bares += 1 if greeting == "Hi !"
        sizes += greeting.size
        draw_text greeting, 10, 10, :white
        drawn += 1
      end
    end
  end

  def test_a_place_given_words_with_a_number_in_them_is_drawn_and_sized
    agrees("label = \"HP \#{hp}\" or \"DEAD\"", reads: %i[hp sizes drawn], passes: 12) do
      screen :bitmap
      hp = 12
      sizes = drawn = 0
      game_loop do
        hp = (hp - 5) % 13
        label = "DEAD"
        label = "HP #{hp}" if hp > 3
        sizes += label.size
        draw_text label, 10, 10, :white
        drawn += 1
      end
    end
  end

  def test_words_with_a_number_in_them_are_compared_with_a_fixed_string
    agrees("label == \"HP 12\"", reads: %i[hp twelves deads bigs], passes: 12) do
      hp = 12
      twelves = deads = bigs = 0
      game_loop do
        hp = (hp - 5) % 13
        label = "DEAD"
        label = "HP #{hp}" if hp > 3
        twelves += 1 if label == "HP 12"
        deads += 1 if label == "DEAD"
        bigs += 1 if label != "HP 7" && label != "DEAD"
        bigs += 10 if label == "HP 012"
      end
    end
  end

  def test_two_places_that_hold_words_with_numbers_are_compared
    agrees("a == b, both made from templates", reads: %i[hp same], passes: 12) do
      hp = 12
      same = 0
      game_loop do
        hp = (hp - 5) % 13
        a = "HP #{hp}"
        b = "HP #{hp}"
        b = "HP #{hp - 1}" if hp.odd?
        c = "XP #{hp}"
        same += 1 if a == b
        same += 10 if a == c
        same += 100 if a != b
      end
    end
  end

  def test_words_with_a_number_in_them_are_copied_to_another_place
    agrees("b = a where a holds words with a number", reads: %i[hp sizes same], passes: 10) do
      screen :bitmap
      hp = 0
      sizes = same = 0
      game_loop do
        hp += 3
        a = "N"
        a = "HP #{hp}" if hp > 5
        b = a
        a = "ZZ" if hp > 20
        sizes += b.size
        same += 1 if b == "HP 9"
        draw_text b, 10, 10, :white
      end
    end
  end

  def test_words_with_a_number_in_them_are_picked_by_a_test_on_the_same_line
    agrees("label = hp > 5 ? \"HP \#{hp}\" : \"LOW \#{hp}\"", reads: %i[hp sizes lows], passes: 10) do
      hp = 0
      sizes = lows = 0
      game_loop do
        hp += 1
        label = hp > 5 ? "HP #{hp}" : "LOW #{hp}"
        sizes += label.size
        lows += 1 if label == "LOW 3"
      end
    end
  end

  def test_a_place_that_keeps_words_with_a_number_from_one_pass_to_the_next
    agrees("label kept above the loop", reads: %i[hp sizes], passes: 10) do
      screen :bitmap
      hp = 0
      sizes = 0
      label = "NONE"
      game_loop do
        hp += 1
        sizes += label.size
        draw_text label, 10, 10, :white
        label = "N #{hp * 7}" if hp % 3 == 0
      end
    end
  end

  def test_a_field_given_words_with_a_number_in_them
    agrees("box.msg = \"HP \#{hp}\" or \"DEAD\"", reads: %i[hp sizes twelves drawn], passes: 12) do
      screen :bitmap
      hp = 12
      sizes = twelves = drawn = 0
      box = StringTemplateBox.new
      game_loop do
        hp = (hp - 5) % 13
        box.msg = hp > 3 ? "HP #{hp}" : "DEAD"
        sizes += box.msg.size
        twelves += 1 if box.msg == "HP 12"
        draw_text box.msg, 10, 10, :white
        drawn += 1
      end
    end
  end

  def test_the_field_of_an_object_made_as_the_game_plays_keeps_its_numbers
    agrees("boxes << StringTemplateBox.new; box.msg = \"HP \#{hp}\"", reads: %i[hp sizes sevens], passes: 12) do
      hp = 0
      sizes = sevens = 0
      boxes = []
      game_loop do
        hp += 1
        box = StringTemplateBox.new
        box.msg = "HP #{hp}" if hp.odd?
        boxes << box if boxes.size < 3
        boxes.each do |each|
          sizes += each.msg.size
          sevens += 1 if each.msg == "HP 7"
        end
      end
    end
  end

  def test_an_item_given_words_with_a_number_in_them
    agrees("names[hp % 3] = \"HP \#{hp}\"", reads: %i[hp sizes picked drawn], passes: 12) do
      screen :bitmap
      hp = 0
      sizes = picked = drawn = 0
      names = ["A", "BB", "CCC"]
      game_loop do
        hp += 1
        names[hp % 3] = "HP #{hp}" if hp > 2
        sizes += names[hp % 3].size
        picked += 1 if names[hp % 3] == "HP 7"
        draw_text names[hp % 3], 10, 10, :white
        drawn += 1
      end
    end
  end

  def test_an_item_added_to_an_array_as_words_with_a_number_in_them
    agrees("lines << \"HP \#{hp}\"", reads: %i[hp sizes fives], passes: 8) do
      hp = 0
      sizes = fives = 0
      lines = ["START"]
      game_loop do
        hp += 1
        lines << "HP #{hp}" if lines.size < 5
        lines.each { |line| sizes += line.size }
        fives += 1 if lines.include?("HP 3")
        lines.shift if hp == 6
      end
    end
  end

  def test_items_that_are_words_with_a_number_in_them_move_with_their_numbers
    agrees("lines.reverse!, rotate!, shift, pop, unshift", reads: %i[hp sizes sevens firsts], passes: 12) do
      screen :bitmap
      hp = 0
      sizes = sevens = firsts = 0
      lines = ["A"]
      game_loop do
        hp += 1
        lines << "HP #{hp * 3}" if lines.size < 4
        lines.reverse! if hp % 4 == 0
        lines.rotate!(1) if hp % 5 == 0
        sizes += lines.first.size
        sevens += 1 if lines.last == "HP 21"
        firsts += 1 if lines.first == "HP 9"
        draw_text lines.last, 10, 10, :white
        lines.shift if hp % 6 == 0
        lines.pop if hp % 7 == 0
        lines.unshift("HP #{hp}") if hp % 9 == 0 && lines.size < 4
      end
    end
  end

  def test_a_field_given_a_number_then_words_with_a_number_in_them
    agrees("box.msg = hp, then \"HP \#{hp}\"", reads: %i[hp nums texts drawn], passes: 12, on: COMPILER) do
      screen :bitmap
      hp = 3
      nums = texts = drawn = 0
      box = StringTemplateBox.new
      game_loop do
        hp = (hp + 1) % 6
        box.msg = hp
        box.msg = "HP #{hp}" if hp > 3
        nums += box.msg if box.msg == 2
        texts += 1 if box.msg == "HP 4"
        if box.msg == "HP 5"
          draw_text box.msg, 10, 10, :white
          drawn += 1
        end
      end
    end
  end

  def test_an_item_given_a_number_then_words_with_a_number_in_them
    agrees("slots[0] = hp, then \"HP \#{hp}\"", reads: %i[hp nums texts drawn], passes: 12, on: COMPILER) do
      screen :bitmap
      slots = [0, 0]
      hp = 3
      nums = texts = drawn = 0
      game_loop do
        hp = (hp + 1) % 6
        slots[0] = hp
        slots[0] = "HP #{hp}" if hp > 3
        nums += slots[0] if slots[0] == 2
        texts += 1 if slots[0] == "HP 4"
        if slots[0] == "HP 5"
          draw_text slots[0], 10, 10, :white
          drawn += 1
        end
      end
    end
  end

  def test_a_local_given_a_number_then_words_with_a_number_in_them
    agrees("x = hp, then \"HP \#{hp}\"", reads: %i[hp nums texts drawn], passes: 12, on: COMPILER) do
      screen :bitmap
      hp = 3
      nums = texts = drawn = 0
      game_loop do
        hp = (hp + 1) % 6
        x = hp
        x = "HP #{hp}" if hp > 3
        nums += x if x == 2
        texts += 1 if x == "HP 4"
        if x == "HP 5"
          draw_text x, 10, 10, :white
          drawn += 1
        end
      end
    end
  end

  def test_nil_alone_in_a_template_is_empty
    agrees("\"#{name}\" where name may be nil", reads: %i[hp empties longs], passes: 8) do
      hp = 0
      empties = longs = 0
      game_loop do
        hp += 1
        name = hp.even? ? nil : "LONG"
        text = "#{name}"
        empties += 1 if text == ""
        longs += text.size
      end
    end
  end
end

# An object of the game's own with one field the game gives words with a number in them.
class StringTemplateBox
  attr_accessor :msg
  def initialize = @msg = "NONE"
end
