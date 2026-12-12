# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct whose fields start as whole numbers.
KindSpark = Struct.new(:y, :vy)

# A field or an Array item that holds whole numbers and is then given a fraction holds fractions
# from the start, which is Ruby's answer wherever a line only adds and compares. Where a line asks
# what the value IS (a divide, a remainder, the words it is drawn as), Ruby's answer for 3 is not
# the one for 3.0, so the place keeps each number as the kind it was given (a FRACTION byte beside
# it).
class TestFractionFieldsKind < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "KindSpark"]

  def test_a_whole_field_divided_is_a_whole_answer
    agrees("s.y = 3, then 0.5; s.y / 2", reads: %i[n wholes halves], passes: 6, on: COMPILER) do
      sparks = Array.new(capacity: 2)
      n = wholes = halves = 0
      game_loop do
        n += 1
        sparks << KindSpark.new(0, 0) if sparks.size < 1
        sparks.each do |s|
          s.y = 3
          s.y = 0.5 if n == 4
          wholes += 1 if s.y / 2 == 1
          halves += 1 if s.y / 2 == 0.25
        end
      end
    end
  end

  def test_a_field_copied_into_a_local_then_remaindered
    agrees("m = s.y; m % 2", reads: %i[n wholes halves], passes: 6, on: COMPILER) do
      sparks = Array.new(capacity: 2)
      n = wholes = halves = 0
      game_loop do
        n += 1
        sparks << KindSpark.new(0, 0) if sparks.size < 1
        sparks.each do |s|
          s.y = 3
          s.y = 0.5 if n == 4
          m = s.y
          wholes += 1 if (m % 2).is_a?(Integer)
          halves += 1 if m % 2 == 0.5
        end
      end
    end
  end

  def test_a_field_that_is_only_added_to_and_compared_stays_a_fraction
    agrees("s.y += 0.5 then compared", reads: %i[n lows highs], passes: 6, on: COMPILER) do
      sparks = Array.new(capacity: 2)
      n = lows = highs = 0
      game_loop do
        n += 1
        sparks << KindSpark.new(0, 0) if sparks.size < 1
        sparks.each do |s|
          s.y += 0.5
          lows += 1 if s.y < 2
          highs += 1 if s.y >= 2
        end
      end
    end
  end

  def test_a_field_given_through_a_local_that_adds_is_divided
    agrees("m = s.y + 1; m / 2", reads: %i[n wholes halves], passes: 6, on: COMPILER) do
      sparks = Array.new(capacity: 2)
      n = wholes = halves = 0
      game_loop do
        n += 1
        sparks << KindSpark.new(0, 0) if sparks.size < 1
        sparks.each do |s|
          s.y = 3
          s.y = 0.5 if n == 4
          m = s.y + 1
          wholes += 1 if m / 2 == 2
          halves += 1 if m / 2 == 0.75
        end
      end
    end
  end

  def test_a_field_drawn_in_words_is_refused_where_it_may_be_a_fraction
    refused("draw_text of s.vy", /may be a whole number or a fraction/, on: :compiled) do
      screen :bitmap
      sparks = Array.new(capacity: 2)
      n = 0
      game_loop do
        n += 1
        sparks << KindSpark.new(0, 0) if sparks.size < 1
        sparks.each do |s|
          s.vy = 0
          s.vy = 0.5 if n == 4
          draw_text "#{s.vy}", 10, 10, :white
        end
      end
    end
  end

  def test_a_whole_item_divided_is_a_whole_answer
    agrees("speeds << 3, then 0.5; speeds[0] / 2", reads: %i[n wholes halves], passes: 6, on: COMPILER) do
      speeds = Array.new(capacity: 4)
      n = wholes = halves = 0
      game_loop do
        n += 1
        speeds.clear
        speeds << 3
        speeds << 0.5 if n == 4
        wholes += 1 if speeds[0] / 2 == 1
        halves += 1 if speeds[-1] / 2 == 0.25
      end
    end
  end

  def test_an_item_copied_into_a_local_then_remaindered
    agrees("m = speeds[0]; m % 2", reads: %i[n wholes halves], passes: 6, on: COMPILER) do
      speeds = [3, 3]
      n = wholes = halves = 0
      game_loop do
        n += 1
        speeds[1] = 0.5 if n == 4
        m = speeds[0]
        wholes += 1 if (m % 2).is_a?(Integer)
        k = speeds[1]
        halves += 1 if k % 2 == 0.5
      end
    end
  end

  def test_an_item_drawn_in_words_is_refused_where_it_may_be_a_fraction
    refused("draw_text of speeds[0]", /may be a whole number or a fraction/, on: :compiled) do
      screen :bitmap
      speeds = [0, 0]
      n = 0
      game_loop do
        n += 1
        speeds[0] = 0.5 if n == 4
        draw_text "#{speeds[0]}", 10, 10, :white
      end
    end
  end

  def test_setup_left_whole_numbers_beside_fractions
    agrees("q = [1, 2.5]; q[0] / 2", reads: %i[n wholes halves], passes: 4, on: COMPILER) do
      q = [1, 2.5]
      n = wholes = halves = 0
      game_loop do
        n += 1
        q[1] = 3 if n == 2
        wholes += 1 if q[0] / 2 == 0
        halves += 1 if q[1] / 2 == 1
      end
    end
  end

  def test_a_fraction_written_by_index_into_whole_numbers
    agrees("q = [1]; q[0] = 1.5, then 3 / 2", reads: %i[n wholes halves], passes: 6, on: COMPILER) do
      q = [3]
      n = wholes = halves = 0
      game_loop do
        n += 1
        q[0] = 1.5 if n == 3
        wholes += 1 if q[0] / 2 == 1
        halves += 1 if q[0] / 2 == 0.75
      end
    end
  end

  def test_an_item_only_added_to_and_compared_stays_a_fraction
    agrees("speeds[0] += 0.5 then compared", reads: %i[n lows highs], passes: 6, on: COMPILER) do
      speeds = [0, 0]
      n = lows = highs = 0
      game_loop do
        n += 1
        speeds[0] += 0.5
        lows += 1 if speeds[0] < 2
        highs += 1 if speeds[0] >= 2
      end
    end
  end
end
