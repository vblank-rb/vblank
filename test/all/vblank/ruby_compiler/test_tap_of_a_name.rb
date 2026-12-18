# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `tap` on a name or a text a game holds, as `:"glow_#{n}".tap { |list| ... }` does while a part is
# built: the block is walked once, handed the name, and the name is the answer.
class TestTapOfAName < Minitest::Test
  include RubyAnswers

  def test_tap_hands_the_block_a_name_and_gives_the_name_back
    agrees("tap of a Symbol and of a String", reads: %i[a b c d], passes: 3) do
      name = :glow
      text = "star"
      n = 0
      a = b = c = d = 0
      game_loop do
        n += 1
        a = n
        got = name.tap { |given| b = given == :glow ? n : 9 }
        c = got == :glow ? n : 8
        d = text.tap { |given| a = given == "star" ? n + 10 : 7 }.size
      end
    end
  end
end
