# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An Array of numbers whose size changes, or that may hold nil, kept in a save record is saved with
# its items and its size, and a load puts back both. The answers are worked out by hand, since the
# Ruby run has no save memory.
class TestSizedArrayKeptInASave < Minitest::Test
  include RubyAnswers

  def test_a_load_puts_back_the_items_and_the_size_the_save_held
    player = played_game(10, :compiled) do
      marks = Array.new(capacity: 6)
      files = save_data(:game) { keep marks }
      m = count = first = last = 0
      game_loop do
        m += 1
        marks << m * 10 if m < 4
        files[0].save if m == 4
        if m == 5
          marks << 55
          marks[0] = 1
        end
        files[0].load if m == 7
        count = marks.size
        first = marks[0]
        last = marks[marks.size - 1]
      end
    end
    # [10, 20, 30] saved on pass 4; pass 5 makes [1, 20, 30, 55]; the load on pass 7 puts [10, 20, 30] back.
    assert_equal [3, 10, 30], [player[:count], player[:first], player[:last]]
  end

  def test_a_load_puts_back_an_array_that_was_emptied
    player = played_game(10, :compiled) do
      marks = Array.new(capacity: 4)
      files = save_data(:game) { keep marks }
      m = count = 0
      game_loop do
        m += 1
        files[0].save if m == 2
        marks << m if m > 2 && m < 6
        files[0].load if m == 7
        count = marks.size
      end
    end
    assert_equal 0, player[:count]
  end

  def test_a_load_puts_back_an_array_of_mixed_kinds
    player = played_game(10, :compiled) do
      items = Array.new(capacity: 6)
      items << 1
      items << "B"
      items << true
      files = save_data(:game) { keep items }
      m = count = number = word = flag = 0
      game_loop do
        m += 1
        files[0].save if m == 3
        if m == 4
          items << 7
          items[0] = 99
          items[1] = false
        end
        files[0].load if m == 6
        count = items.size
        number = items[0] if items[0] == 1
        word = 1 if items[1] == "B"
        flag = 1 if items[2] == true
      end
    end
    # [1, "B", true] saved on pass 3; pass 4 makes [99, false, true, 7]; the load on pass 6 puts the save back.
    assert_equal [3, 1, 1, 1], [player[:count], player[:number], player[:word], player[:flag]]
  end

  def test_a_load_puts_back_words_with_a_number_in_them
    player = played_game(10, :compiled) do
      items = Array.new(capacity: 4)
      files = save_data(:game) { keep items }
      hp = m = count = shown = 0
      game_loop do
        m += 1
        hp += 1
        items << "HP #{hp}" if m < 3
        files[0].save if m == 3
        items << "HP #{hp}" if m == 4
        files[0].load if m == 6
        count = items.size
        shown = 1 if items[count - 1] == "HP 2"
      end
    end
    # ["HP 1", "HP 2"] saved on pass 3; pass 4 adds "HP 4"; the load on pass 6 puts the two back.
    assert_equal [2, 1], [player[:count], player[:shown]]
  end

  def test_a_load_puts_back_which_items_were_nil
    player = played_game(10, :compiled) do
      slots = [4, nil, 6]
      files = save_data(:game) { keep slots }
      m = hole = second = third = 0
      game_loop do
        m += 1
        files[0].save if m == 3
        slots[1] = 9 if m == 4
        slots[0] = nil if m == 5
        files[0].load if m == 7
        hole = slots[1].nil? ? 1 : 0
        second = slots[0] || 0
        third = slots[2]
      end
    end
    # [4, nil, 6] saved on pass 3; passes 4 and 5 make [nil, 9, 6]; the load on pass 7 puts the save back.
    assert_equal [1, 4, 6], [player[:hole], player[:second], player[:third]]
  end
end
