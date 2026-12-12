# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What a Hash the game keeps cannot do is refused saying what to write.
class TestHashCallsRefused < Minitest::Test
  include RubyAnswers

  def test_delete_says_to_give_the_key_a_value_that_means_none
    refused("h.delete(:b)", /`delete` on a Hash the game keeps cannot run.*means none/m) do
      screen :bitmap
      h = { a: 1, b: 2 }
      game_loop do
        h[:a] += 1
        h.delete(:b)
      end
    end
  end

  def test_dup_held_in_a_place_of_setup_is_a_copy
    agrees("c = h.dup, a place of setup", reads: %i[m o], passes: 4, on: COMPILER) do
      h = { a: 1, b: 2 }
      c = nil
      m = o = 0
      game_loop do
        h[:a] += 1
        c = h.dup
        h[:b] += 5
        m = c[:a] + c[:b]
        o = h[:b]
      end
    end
  end

  def test_a_key_the_game_works_out_says_to_write_each_key
    refused("h[at] += 1", /`\[\]=` at a key the game works out cannot run.*each key/m) do
      screen :bitmap
      h = { 0 => 1, 1 => 2 }
      at = 0
      game_loop do
        at = 1 - at
        h[at] += 1
      end
    end
  end
end
