# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Loop forms held to Ruby's answers: `for` over an Array the game keeps, a `step` the game works
# out, `map` of a Range that ends at a game number, `next` on an Enumerator, and a value given by
# `break` out of a `while`.
class TestLoopForms < Minitest::Test
  include RubyAnswers

  def test_for_over_an_array_the_game_keeps
    agrees("for m in marks", reads: %i[total last], passes: 6) do
      marks = Array.new(capacity: 4)
      total = 0
      last = 0
      game_loop do
        marks << total + 1 if marks.size < 4
        marks.shift if total > 20
        for m in marks do total += m end
        last = m
      end
    end
  end

  def test_for_over_an_empty_array_the_game_keeps
    agrees("for m in marks, none yet", reads: %i[total], passes: 3) do
      marks = Array.new(capacity: 4)
      total = 0
      game_loop do
        for m in marks do total += 1 end
        total += 10
      end
    end
  end

  def test_a_step_the_game_works_out
    agrees("0.step(10, by)", reads: %i[total n], passes: 8) do
      by = -4
      total = 0
      n = 0
      game_loop do
        by += 1
        by = -4 if by == 0
        0.step(10, by) { |i| total += i; n += 1 }
        10.step(-3, by) { |i| total += i * 2; n += 1 }
        1.step(by * 3, 2) { |i| total += i }
      end
    end
  end

  def test_a_step_of_zero_stops
    stops("0.step(10, by), by reaches 0", /./, passes: 4) do
      by = 2
      total = 0
      game_loop do
        by -= 1
        0.step(10, by) { |i| total += i }
      end
    end
  end

  def test_map_of_a_range_that_ends_at_a_game_number
    agrees("(0...n).map", reads: %i[total sizes last], passes: 6) do
      n = 0
      total = 0
      sizes = 0
      last = 0
      game_loop do
        n += 1
        squares = (0...n).map { |i| i * i + n }
        total += squares.sum
        sizes += squares.size
        last = squares.last || 0
        (0..n).map { |i| total += 1 }
      end
    end
  end

  def test_next_on_an_enumerator_in_a_pass
    agrees("steps.next", reads: %i[total], passes: 3) do
      steps = [1, 20, 300].each
      total = 0
      game_loop do
        total += steps.next
      end
    end
  end

  def test_next_on_an_enumerator_past_its_end_stops
    stops("steps.next past the end", /iteration reached an end/, passes: 4) do
      steps = [1, 2, 3].each
      total = 0
      game_loop do
        total += steps.next
      end
    end
  end

  def test_next_on_an_enumerator_in_a_loop_ends_the_loop_at_the_end
    agrees("loop do steps.next end", reads: %i[total pass_total], passes: 4) do
      steps = [1, 2, 3].each
      hp = 3
      total = 0
      pass_total = 0
      game_loop do
        hp -= 1
        pass_total = 0
        loop do
          break if hp > 5
          item = steps.next
          total += item
          pass_total += item
        end
        pass_total += 100
      end
    end
  end

  def test_break_with_a_value_out_of_a_while
    agrees("found = while ... break 5 end", reads: %i[got], passes: 6) do
      at = 0
      found = 0
      got = 0
      round = 0
      game_loop do
        round += 1
        at = 0
        found = while at < round
                  at += 1
                  break at * 10 if at > 3
                end
        got = found.nil? ? -1 : found
      end
    end
  end
end
