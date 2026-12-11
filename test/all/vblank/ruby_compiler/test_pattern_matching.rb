# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `case value in pattern`: a Struct matched by its fields and by position, a number bound by its
# class or tested by value, and what the patterns do not build.
PatternPoint = Struct.new(:x, :y, :vy)

class TestPatternMatching < Minitest::Test
  include RubyAnswers

  def test_a_struct_matched_by_fields_and_by_position
    agrees("in { x: }, in [first, *], in { x:, y: } and in [a, b, c]", reads: %i[a b c d], passes: 3) do
      score = 0
      one = PatternPoint.new(score, 0, 0)
      two = PatternPoint.new(score, 5, 6)
      a = b = c = d = 0
      game_loop do
        score += 1
        case one
        in { x: } then a = x
        end
        case one
        in [first, *] then b = first
        end
        case two
        in { x:, y: } then c = x + y
        end
        case two
        in [p, q, r] then d = p + q + r
        end
      end
    end
  end

  def test_a_number_bound_by_its_class_and_tested_by_value
    agrees("in Integer => n, in 0 | 1, in 2..4, in String", reads: %i[a b c], passes: 8) do
      n = a = b = c = 0
      game_loop do
        n += 1
        case n
        in 0 | 1 then a += 1
        in 2..4 then a += 10
        in Integer => big then a += big
        end
        case n
        in String then b += 1
        in Float then b += 2
        in Integer => whole then b += whole
        end
        c = case n
            in 3 then 30
            in Integer then 1
            end
      end
    end
  end

  def test_the_first_matching_pattern_wins_and_else_is_taken_last
    agrees("in { x: 1 }, in { x: Integer => n } and else", reads: %i[a b], passes: 4) do
      score = 0
      point = PatternPoint.new(score, 0, 0)
      a = b = 0
      game_loop do
        score += 1
        case point
        in { x: 1 } then a += 100
        in { x: 2 | 3 } then a += 10
        else a += 1
        end
        case point
        in { z: } then b += z
        in { x: Integer => n } then b += n
        end
      end
    end
  end

  def test_an_array_written_out_matched_by_position
    agrees("in [1, n], in [_, _, _]", reads: %i[a b], passes: 3) do
      score = 0
      a = b = 0
      game_loop do
        score += 1
        case [1, score]
        in [1, n] then a += n
        end
        case [score, 2, 3]
        in [_, _] then b += 100
        in [_, _, last] then b += last
        end
      end
    end
  end

  def test_no_pattern_matching_stops_the_game
    stops("case n in 0", /NoMatchingPatternError/, passes: 3) do
      n = 0
      game_loop do
        n += 1
        case n
        in 0 then n += 0
        end
      end
    end
  end

  def test_a_guard_is_asked_where_the_pattern_matched
    agrees("in Integer => n if n > 2, in [a, 1] if a > 1", reads: %i[a b], passes: 6) do
      hp = 5
      a = b = 0
      game_loop do
        hp -= 1
        case hp
        in Integer => n if n > 2 then a += 10 + n
        in Integer => n then a += n
        end
        case [hp, 1]
        in [x, 1] if x > 1 then b += x
        in [x, _] then b += 100 + x
        end
      end
    end
  end

  def test_unless_on_a_pattern_is_refused
    refused("in Integer => n unless n > 1", /A pattern with `unless`/) do
      n = m = 0
      game_loop do
        n += 1
        case n
        in Integer => big unless big > 1 then m += 1
        else m += 2
        end
      end
    end
  end

  def test_a_find_pattern_is_refused
    refused("in [*, 3, *]", /A find pattern/) do
      m = 0
      game_loop do
        m += 1
        case [1, 3, m]
        in [*, 3, *] then m += 1
        else m += 2
        end
      end
    end
  end

  # `pattern => name` holds what the pattern matched, and only where it matched: a name is bound
  # only on the side where every test of its pattern holds.
  def test_a_name_is_not_bound_where_the_pattern_failed
    agrees("in 0..3 => n, in { x: 0..2 => n }, in [1, n]", reads: %i[n m k a], passes: 6) do
      score = 0
      n = m = k = 100
      a = 0
      point = PatternPoint.new(0, 0, 0)
      game_loop do
        score += 1
        point.x = score
        case score
        in 0..3 => n then a += 1
        else a += 2
        end
        case point
        in { x: 0..2 => m } then a += 10
        else a += 20
        end
        case [score, score + 10]
        in [1, k] then a += 100
        else a += 200
        end
      end
    end
  end
end
