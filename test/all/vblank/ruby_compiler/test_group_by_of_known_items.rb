# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `group_by` with a block, on an Array that setup made, is the Hash of the items by what it gave.
class TestGroupByOfKnownItems < Minitest::Test
  include RubyAnswers

  def test_groups_walked_each_with_its_items
    agrees("written.group_by { ... }.each", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      written = (0...10).to_a
      game_loop do
        written.group_by { |at| at / 4 }.each do |chunk, items|
          items.each { |at| total += at * (chunk + 1) }
        end
      end
    end
  end

  def test_a_block_that_gives_a_number_the_game_works_out_is_refused
    refused("group_by by a played number", /`group_by`/) do
      total = 0
      game_loop do
        total += 1
        [1, 2, 3].group_by { |each| each + total }
      end
    end
  end
end
