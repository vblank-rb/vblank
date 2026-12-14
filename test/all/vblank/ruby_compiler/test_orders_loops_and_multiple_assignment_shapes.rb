# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

OrdersShapesThing = Struct.new(:x)

# Shapes the old rewrite's suite tested: Ruby's order on numbers the game works out (`sort`,
# `<=>`, `max_by`), a `begin ... end while` body that runs first, and a multiple assignment into a
# Hash slot and an attribute. Each is held to Ruby's answer each pass.
class TestOrdersLoopsAndMultipleAssignmentShapes < Minitest::Test
  include RubyAnswers

  def test_sort_of_game_numbers_then_first
    agrees("sort first", reads: %i[first], passes: 6, on: COMPILER) do
      a = 3
      b = 7
      first = 0
      game_loop do
        a += 1
        first = [b, a].sort.first
      end
    end
  end

  def test_the_spaceship_on_numbers_and_arrays_of_them
    agrees("<=>", reads: %i[below level above flipped decided broken level_rows], passes: 2, on: COMPILER) do
      a = -3
      below = level = above = flipped = decided = broken = level_rows = 9
      game_loop do
        a += 0
        below = a <=> -7
        level = a <=> -3
        above = a <=> 2
        flipped = 2 <=> a
        decided = [a, 5] <=> [-4, 9]
        broken = [a, 5] <=> [-3, 9]
        level_rows = [a, 5] <=> [-3, 5]
      end
    end
  end

  def test_max_by_of_game_numbers
    agrees("max_by", reads: %i[kept], passes: 6, on: COMPILER) do
      a = 3
      kept = 0
      game_loop do
        a += 4
        kept = [a, 7].max_by { |n| n }
      end
    end
  end

  def test_begin_end_while_runs_its_body_first
    agrees("begin end while", reads: %i[total], passes: 2, on: COMPILER) do
      count = 0
      total = 0
      game_loop do
        count = 0
        begin
          count += 1
        end while count > 5 # rubocop:disable Style/WhileUntilModifier -- the case
        total = count
      end
    end
  end

  def test_begin_end_while_on_a_number_the_game_changes
    agrees("begin while a game number", reads: %i[seen], passes: 3, on: COMPILER) do
      limit = 3
      seen = 0
      game_loop do
        n = 0
        begin
          n += 1
        end while n < limit # rubocop:disable Style/WhileUntilModifier -- the case
        seen = n
        limit = 0
      end
    end
  end

  def test_multiple_assignment_into_a_hash_slot_and_an_attribute
    agrees("a, b = into slot and attribute", reads: %i[hp hero_x], passes: 2, on: COMPILER) do
      ball = { hp: 5 }
      hero = OrdersShapesThing.new(1)
      n = 3
      hp = hero_x = 0
      game_loop do
        ball[:hp], hero.x = n, n + 1
        hp = ball[:hp]
        hero_x = hero.x
      end
    end
  end
end
