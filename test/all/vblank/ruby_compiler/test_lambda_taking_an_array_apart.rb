# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A lambda parameter written `(a, b)` takes the Array it is handed apart, as a block's does.
class TestLambdaTakingAnArrayApart < Minitest::Test
  include RubyAnswers

  CELL = [3, 4].freeze

  def test_a_lambda_takes_a_known_pair_apart
    agrees("->((a, b))", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      add = ->((a, b)) { m += (a * 10) + b }
      game_loop do
        add.call(CELL)
        add.call([1, 2])
      end
    end
  end

  def test_a_lambda_takes_a_pair_apart_beside_a_plain_name
    agrees("->(n, (a, b))", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      add = ->(n, (a, b)) { m += n + (a * 10) + b }
      game_loop do
        add.call(m, CELL)
      end
    end
  end
end
