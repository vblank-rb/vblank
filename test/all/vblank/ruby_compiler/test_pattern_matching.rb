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

  def test_an_unless_guard_is_asked_where_the_pattern_matched
    agrees("in Integer => n unless n > 1", reads: %i[m], passes: 5) do
      n = m = 0
      game_loop do
        n += 1
        case n
        in Integer => big unless big > 2 then m += 1
        else m += 10
        end
      end
    end
  end

  def test_a_find_pattern_looks_for_the_items_anywhere_in_the_array
    agrees("in [*, 3, *], in [*, 3, 4, *]", reads: %i[m k], passes: 6) do
      m = k = 0
      game_loop do
        m += 1
        case [1, 3, m]
        in [*, 3, *] then m += 1
        else m += 2
        end
        case [m, 3, 4]
        in [*, 3, 4, *] then k += 1
        else k += 10
        end
      end
    end
  end

  def test_a_find_pattern_with_a_name_inside_binds_from_the_first_place_it_matches
    agrees("in [*, x, *], in [*, 3 => n, *], in [*, 1, x, *]", reads: %i[a b c], passes: 6) do
      m = a = b = c = 0
      game_loop do
        m += 1
        case [m, 3, 4, m]
        in [*, 3 => n, 4, *] then a += n * 10 + m
        end
        case [m, 7, 3]
        in [*, 3 => n, *] then b += n
        in [*, x, *] then b += 100 + x
        end
        case [m, 1, m + 1, 1, 9]
        in [*, 1, x, *] if x > 4 then c += x
        in [*, 1, x, *] then c += 1000 + x
        end
      end
    end
  end

  def test_a_find_pattern_naming_the_items_around_is_refused_where_their_number_is_the_games
    refused("in [*before, 3, *]", /find pattern/) do
      m = 0
      game_loop do
        m += 1
        case [1, 3, m]
        in [*before, 3, *] then m += 1
        end
      end
    end
  end

  def test_a_name_for_the_items_the_pattern_leaves_over
    agrees("in [first, *rest]", reads: %i[a b c], passes: 4) do
      m = a = b = c = 0
      game_loop do
        m += 1
        case [m, 2, 3, 4]
        in [first, *rest] then a = first + rest.size + rest.sum
        end
        case [1, m, 5]
        in [_, *middle, last] then b = middle.sum + last
        end
        case [m, 2]
        in [x, y, *none] then c = 100
        else c += 1
        end
      end
    end
  end

  def test_a_pinned_value_is_tested_as_a_when_is
    agrees("in ^n, in ^(n + 1)", reads: %i[a b], passes: 6) do
      n = 3
      m = a = b = 0
      game_loop do
        m += 1
        case m
        in ^n then a += 1
        else a += 10
        end
        case m
        in ^(n + 1) then b += 1
        else b += 10
        end
      end
    end
  end

  def test_the_members_a_struct_pattern_does_not_name
    agrees("in { x:, **rest }, in { x:, y:, vy:, **nil }", reads: %i[a b], passes: 3) do
      one = PatternPoint.new(1, 2, 3)
      a = b = 0
      game_loop do
        case one
        in { x:, **rest } then a += x + rest[:y] + rest[:vy]
        end
        case one
        in { x:, y:, **nil } then b += 100
        in { x:, y:, vy:, **nil } then b += 1
        end
      end
    end
  end

  def test_a_rest_of_members_the_game_works_out
    agrees("in { x:, **rest } where the members change", reads: %i[a b], passes: 4) do
      one = PatternPoint.new(1, 2, 3)
      a = b = 0
      game_loop do
        one.y += 1
        one.vy += 2
        case one
        in { x:, **rest }
          one.y += 10
          a = x + rest[:y] + rest[:vy]
          b = rest.size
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
