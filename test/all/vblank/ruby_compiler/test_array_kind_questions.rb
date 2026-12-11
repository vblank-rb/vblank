# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The class an Array answers to: `is_a?`, `kind_of?`, `instance_of?`, `Array ===
# dots` and `dots.class == Array`, naming Enumerable too, of an Array setup made and no line
# changes.
class TestArrayKindQuestions < Minitest::Test
  include RubyAnswers

  def test_class_questions_of_an_array_setup_made
    agrees("is_a?, instance_of?, Enumerable, class ==", reads: %i[a b c d e f], passes: 2) do
      dots = [3, 4]
      n = 0
      a = b = c = d = e = f = 0
      game_loop do
        n += 1
        a = dots.is_a?(Array) ? 1 : 2
        b = dots.kind_of?(Enumerable) ? 1 : 2
        c = dots.instance_of?(Array) ? 1 : 2
        d = dots.instance_of?(Hash) ? 1 : 2
        e = dots.class == Array ? 1 : 2
        f = Enumerable === dots ? n : 2 # rubocop:disable Style/CaseEquality
      end
    end
  end
end
