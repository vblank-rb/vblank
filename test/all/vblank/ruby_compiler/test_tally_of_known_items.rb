# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `tally` of an Array of numbers or words setup made and no line changes: Ruby counts it
# while the game builds, as it does `uniq`, and the Hash it gives is read at a key.
class TestTallyOfKnownItems < Minitest::Test
  include RubyAnswers

  def test_tally_read_at_keys
    agrees("[..].tally[k]", reads: %i[a b c d], passes: 3) do
      n = 0
      a = b = c = d = 0
      game_loop do
        n += 1
        a = [1, 2, 2].tally[2]
        b = %i[x y x x].tally[:x]
        c = %i[x y].tally[:z].nil? ? 1 : 2
        d = [4, 4, 5].tally.size + n
      end
    end
  end

  def test_tally_of_numbers_the_game_works_out_is_refused
    refused("[a, b].tally", /`tally` makes a Hash of counts/) do
      a = 3
      n = 0
      game_loop do
        a += 1
        n = [a, 7].tally[7]
      end
    end
  end
end
