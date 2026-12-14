# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A name that holds a number on some passes and false on others is saved with which it held, so a
# load gives back false and not 0, and a number and not true. The answers are worked out by hand,
# since the Ruby run has no save memory.
class TestSaveOfANumberOrFalse < Minitest::Test
  include RubyAnswers

  def test_a_load_puts_back_false
    player = played_game(6, :compiled) do
      x = false
      files = save_data(:game) { keep x }
      m = false_after_load = number_after_load = 0
      game_loop do
        m += 1
        files[0].save if m == 2
        x = 4 if m == 3
        files[0].load if m == 4
        false_after_load += 1 if m >= 4 && x == false
        number_after_load += 1 if m >= 4 && x
      end
    end
    # False saved on pass 2, 4 held on pass 3, and the load on pass 4 puts false back.
    assert_equal [3, 0], [player[:false_after_load], player[:number_after_load]]
  end

  def test_a_load_puts_back_a_number
    player = played_game(6, :compiled) do
      x = false
      files = save_data(:game) { keep x }
      m = seen = 0
      game_loop do
        m += 1
        x = 4 if m == 1
        files[0].save if m == 2
        x = false if m == 3
        files[0].load if m == 4
        seen += x if m >= 4 && x
      end
    end
    # 4 saved on pass 2, false held on pass 3, and the load on pass 4 puts 4 back for passes 4 to 6.
    assert_equal 12, player[:seen]
  end
end
