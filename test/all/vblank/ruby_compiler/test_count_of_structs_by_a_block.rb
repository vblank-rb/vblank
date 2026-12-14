# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `count`, `any?`, `all?`, `none?` and `sum` of an Array of Structs, given a block, answer by
# the block as Ruby does, not by how many things there are.
class TestCountOfStructsByABlock < Minitest::Test
  include RubyAnswers

  Guard = Struct.new(:x)

  def test_count_by_a_block
    agrees("count by block", reads: %i[far all], passes: 4) do
      guards = [Guard.new(0), Guard.new(10), Guard.new(3)]
      far = all = 0
      game_loop do
        guards[0].x += 4
        far = guards.count { |g| g.x > 5 }
        all += guards.count
      end
    end
  end

  def test_any_all_none_by_a_block
    agrees("any all none", reads: %i[some every no], passes: 4) do
      guards = [Guard.new(0), Guard.new(10), Guard.new(3)]
      some = every = no = 0
      game_loop do
        guards[0].x += 4
        some += 1 if guards.any? { |g| g.x > 12 }
        every += 1 if guards.all? { |g| g.x > 2 }
        no += 1 if guards.none? { |g| g.x > 20 }
      end
    end
  end

  def test_sum_by_a_block
    agrees("sum by block", reads: %i[total], passes: 4) do
      guards = [Guard.new(0), Guard.new(10), Guard.new(3)]
      total = 0
      game_loop do
        guards[0].x += 4
        total += guards.sum { |g| g.x * 2 }
      end
    end
  end
end
