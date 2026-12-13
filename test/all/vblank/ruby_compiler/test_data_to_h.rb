# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The numbers a Data record keeps, handed on as keywords.
DataSteps = Data.define(:first, :second)

# `to_h` of a Data record that setup made is the Hash of its members, as Ruby makes it.
class TestDataToH < Minitest::Test
  include RubyAnswers

  def test_a_record_spread_as_keywords_into_a_method_of_the_game
    agrees("**record.to_h", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      record = DataSteps.new(first: 2, second: 5)
      add = ->(first:, second:) { first + second }
      game_loop { total += add.call(**record.to_h) }
    end
  end

  def test_a_record_taken_apart_in_a_hash
    agrees("record.to_h[:second]", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      record = DataSteps.new(first: 2, second: 5)
      game_loop { total += record.to_h[:second] }
    end
  end

  def test_to_h_given_a_block_stays_refused
    refused("record.to_h { ... }", /`to_h`/) do
      total = 0
      record = DataSteps.new(first: 2, second: 5)
      game_loop { total += record.to_h { |name, number| [name, number + 1] }[:second] }
    end
  end
end
