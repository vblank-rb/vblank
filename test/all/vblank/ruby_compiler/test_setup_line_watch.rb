# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The lines of the game block that setup is watched on (SetupParts#watching_lines).
class TestSetupLineWatch < Minitest::Test
  include RubyAnswers

  # `table = {` holds no work: Ruby reports the statement at the line of its first lambda, so the
  # watch that ends where the next statement starts must follow it there.
  def test_a_hash_of_lambdas_after_a_line_with_a_block
    agrees("a hash of lambdas after `name = call { }`", reads: %i[total], passes: 2, on: COMPILER) do
      doubled = [1, 2].map { |each| each * 2 }
      table = {
        one: -> { 1 },
        two: -> { 2 }
      }
      total = var :total, doubled.sum + table.fetch(:two).call
      game_loop { total += 1 }
    end
  end
end
