# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

QuestionBall = Struct.new(:x, :speed)

# The questions game code asks of an Array that are not `find`, `any?`, `all?`, `count`, `sum`, `min` or `max` of the
# first walks (test_array_walks.rb): `none?`, `one?`, `find_index`, `index`, `max_by`, `min_by`, `delete`, `==` and the
# same questions of a Range of numbers. Each is held to Ruby's answer as every pass ends, on an Array that setup made and
# that the game changes, on one it only reads, and on one of objects. Where the answer is nil, the game tells it from a
# number as Ruby does.
class TestArrayQuestions < Minitest::Test
  include RubyAnswers

  QUESTION_NUMBERS = [3, 1, 4, 1, 5].freeze

  def test_none_and_one_of_numbers
    agrees("none? one?", reads: %i[a b c d e f], passes: 7, on: COMPILER) do
      xs = [5, 2, 8]
      n = 0
      a = b = c = d = e = f = 0
      game_loop do
        n += 1
        xs[1] = n
        a = xs.none? { |each| each > 7 } ? 1 : 0
        b = xs.none? ? 1 : 0
        c = QUESTION_NUMBERS.none? { |each| each > n } ? 1 : 0
        d = xs.one? { |each| each > 4 } ? 1 : 0
        e = QUESTION_NUMBERS.one? { |each| each == n } ? 1 : 0
        f = QUESTION_NUMBERS.one? { _1 > n } ? 1 : 0
      end
    end
  end

  def test_none_and_one_of_objects
    agrees("none? one? of balls", reads: %i[a b c], passes: 6, on: COMPILER) do
      balls = [QuestionBall.new(10, 1), QuestionBall.new(20, 3), QuestionBall.new(30, 2)]
      a = b = c = 0
      game_loop do
        balls.each { |ball| ball.x += ball.speed }
        a = balls.none? { |ball| ball.x > 33 } ? 1 : 0
        b = balls.one? { |ball| ball.x > 28 } ? 1 : 0
        c = balls.none? { |ball| ball.speed > 5 } ? 1 : 0
      end
    end
  end

  def test_find_index_and_index_of_numbers
    agrees("find_index index", reads: %i[a b c d e f g], passes: 7, on: COMPILER) do
      xs = [5, 2, 8, 2]
      n = 0
      a = b = c = d = e = f = g = 0
      game_loop do
        n += 1
        xs[1] = n
        a = xs.find_index { |each| each > 6 } || -1
        b = xs.index { |each| each == n } || -1
        c = xs.find_index(2) || -1
        d = xs.index(n + 1) || -1
        e = QUESTION_NUMBERS.find_index { |each| each > n } || -1
        f = QUESTION_NUMBERS.index(n) || -1
        g = QUESTION_NUMBERS.find_index(4)
      end
    end
  end

  def test_find_index_of_objects
    agrees("find_index of balls", reads: %i[a b], passes: 6, on: COMPILER) do
      balls = [QuestionBall.new(10, 1), QuestionBall.new(20, 3), QuestionBall.new(30, 2)]
      a = b = 0
      game_loop do
        balls.each { |ball| ball.x += ball.speed }
        a = balls.find_index { |ball| ball.x > 33 } || -1
        b = balls.index { |ball| ball.speed == 2 } || -1
      end
    end
  end

  # The index is used as a place, as the games use it.
  def test_a_found_index_is_a_place
    agrees("xs[xs.find_index]", reads: %i[a], passes: 6, on: COMPILER) do
      xs = [5, 2, 8, 9]
      ys = [10, 20, 30, 40]
      n = 0
      a = 0
      game_loop do
        n += 1
        xs[1] = n
        at = xs.find_index { |each| each > 7 }
        a += ys[at] if at
      end
    end
  end

  def test_max_by_and_min_by_keep_the_first_of_level_items
    agrees("max_by min_by", reads: %i[a b c d e f], passes: 7, on: COMPILER) do
      xs = [5, 2, 8, 2]
      n = 0
      a = b = c = d = e = f = 0
      game_loop do
        n += 1
        xs[1] = n
        a = xs.max_by { |each| (each - n).abs }
        b = xs.min_by { |each| (each - n).abs }
        c = QUESTION_NUMBERS.max_by { |each| (each - n).abs }
        d = QUESTION_NUMBERS.min_by { |each| (each - n).abs }
        e = xs.max_by { |each| each % 3 }
        f = xs.min_by { |each| each % 3 }
      end
    end
  end

  def test_max_by_and_min_by_of_objects
    agrees("max_by of balls", reads: %i[a b], passes: 6, on: COMPILER) do
      balls = [QuestionBall.new(10, 1), QuestionBall.new(20, 3), QuestionBall.new(30, 2)]
      a = b = 0
      game_loop do
        balls.each { |ball| ball.x += ball.speed }
        a = balls.max_by { |ball| (ball.x - 25).abs }.speed
        b = balls.min_by { |ball| (ball.x - 25).abs }.x
      end
    end
  end

  def test_max_by_and_min_by_of_fraction_keys
    agrees("fraction keys", reads: %i[a b c d e], passes: 7, on: COMPILER) do
      xs = [5, 2, 8, 2]
      n = 0
      a = b = c = d = e = 0
      game_loop do
        n += 1
        xs[1] = n
        a = xs.max_by { |each| (each - n) * 0.5 }
        b = xs.min_by { |each| (each - n) * 0.5 }
        c = QUESTION_NUMBERS.min_by { |each| (each - n).abs * 0.25 }
        d = xs.max_by { |each| each / 3.0 } || -1
        e = xs.min_by { |each| each * 1.5 - n }
      end
    end
  end

  def test_find_index_and_index_of_fractions
    agrees("find_index of fractions", reads: %i[a b c d], passes: 7, on: COMPILER) do
      xs = [0.5, 1.5, 2.25]
      n = 0
      a = b = c = d = 0
      game_loop do
        n += 1
        xs[1] = n * 0.5
        a = xs.find_index(1.5) || -1
        b = xs.index(2.25) || -1
        c = xs.find_index { |each| each > n * 0.5 } || -1
        d = xs.index { |each| each >= 1.0 } || -1
      end
    end
  end

  def test_the_best_of_nothing_is_nil
    agrees("emptied Array", reads: %i[a b c d e f], passes: 6, on: COMPILER) do
      xs = [5, 2, 8]
      n = 0
      a = b = c = d = e = f = 0
      game_loop do
        n += 1
        xs.clear if n == 3
        xs << n * 2 if n > 4
        a = xs.max_by { |each| each } || -1
        b = xs.min_by { |each| -each } || -1
        c = xs.find_index { |each| each > 1 } || -1
        d = xs.min || -1
        e = xs.max || -1
        f = xs.find { |each| each > 1 } || -1
      end
    end
  end

  def test_delete_takes_every_equal_item_out_and_gives_it
    agrees("delete", reads: %i[xs a b n], passes: 7, on: COMPILER) do
      xs = [5, 2, 8, 2, 5]
      n = 0
      a = b = 0
      game_loop do
        n += 1
        a = xs.delete(n) || -1
        xs << n + 1 if n.odd?
        b = xs.size
      end
    end
  end

  def test_arrays_are_equal_when_their_items_are
    agrees("==", reads: %i[a b c d e], passes: 7, on: COMPILER) do
      xs = [5, 2, 8]
      zs = [5, 2, 8]
      n = 0
      a = b = c = d = e = 0
      game_loop do
        n += 1
        zs[1] = n
        xs[1] = 4 if n > 4
        a = xs == zs ? 1 : 0
        b = xs != zs ? 1 : 0
        c = xs == [5, 4, 8] ? 1 : 0
        d = QUESTION_NUMBERS == xs ? 1 : 0
        e = xs == [5, 2] ? 1 : 0
      end
    end
  end

  def test_questions_of_a_range
    agrees("range", reads: %i[a b c d e f g h], passes: 8, on: COMPILER) do
      n = 0
      a = b = c = d = e = f = g = h = 0
      game_loop do
        n += 1
        a = (0...n).find { |i| i * i > 10 } || -1
        b = (0...n).any? { |i| i * i > 10 } ? 1 : 0
        c = (0...n).count { |i| i.odd? }
        d = (0...n).max_by { |i| (i - 3).abs } || -1
        e = (0..n).none? { |i| i > 6 } ? 1 : 0
        f = (0...n).all? { |i| i < 4 } ? 1 : 0
        g = (1..n).find_index { |i| i > 3 } || -1
        h = (0...n).min_by { |i| (i - 4).abs } || -1
      end
    end
  end

  def test_include_of_a_range_and_a_frozen_array_of_numbers
    agrees("include?", reads: %i[a b c d], passes: 8, on: COMPILER) do
      n = 0
      a = b = c = d = 0
      game_loop do
        n += 1
        a = (0...n).include?(3) ? 1 : 0
        b = (2..n).include?(n) ? 1 : 0
        c = QUESTION_NUMBERS.include?(n) ? 1 : 0
        d = QUESTION_NUMBERS.any? { |each| each == n } ? 1 : 0
      end
    end
  end

  # A Range both of whose ends are known is walked as a counted loop, which leaves where Ruby's walk does.
  def test_questions_of_a_range_with_known_ends
    agrees("known range", reads: %i[a b c d e f], passes: 8, on: COMPILER) do
      n = 0
      a = b = c = d = e = f = 0
      game_loop do
        n += 1
        a = (0...6).find { |i| i * 2 > n } || -1
        b = (1..9).find_index { |i| i * i > n * 3 } || -1
        c = (0..9).count { |i| i > n }
        d = (0...6).max_by { |i| (i - n).abs } || -1
        e = (2..5).none? { |i| i == n } ? 1 : 0
        f = (0...6).one? { |i| i > n } ? 1 : 0
      end
    end
  end

  def test_questions_of_flags_and_names
    agrees("flags and Symbols", reads: %i[a b c d e], passes: 6, on: COMPILER) do
      flags = [false, true, false]
      names = %i[idle walk run]
      n = 0
      a = b = c = d = e = 0
      game_loop do
        n += 1
        flags[n % 3] = !flags[n % 3]
        names[1] = n.odd? ? :walk : :jump
        a = flags.find_index(true) || -1
        b = flags.none? ? 1 : 0
        c = names.find_index(:jump) || -1
        d = names.index { |name| name == :run } || -1
        e = flags.one? { |flag| flag } ? 1 : 0
      end
    end
  end

  def test_delete_of_every_item_and_of_none
    agrees("delete all", reads: %i[a b c size], passes: 6, on: COMPILER) do
      xs = [2, 2, 2]
      n = 0
      a = b = c = size = 0
      game_loop do
        n += 1
        a = xs.delete(2) || -1
        b = xs.delete(3) || -1
        xs << 2 << 3 if n.even?
        c = xs.delete(n) || -1
        size = xs.size
      end
    end
  end

  def test_empty_arrays_are_equal
    agrees("== of empty Arrays", reads: %i[a b c], passes: 5, on: COMPILER) do
      xs = [1, 2]
      zs = [1, 2]
      n = 0
      a = b = c = 0
      game_loop do
        n += 1
        xs.clear if n == 2
        zs.clear if n == 2
        xs << n if n > 3
        a = xs == zs ? 1 : 0
        b = xs == [] ? 1 : 0
        c = zs != [] ? 1 : 0
      end
    end
  end

  def test_each_slice_hands_the_items_a_slice_holds
    agrees("each_slice", reads: %i[a b c], passes: 5, on: COMPILER) do
      xs = [1, 2, 3, 4, 5, 6]
      n = 0
      a = b = c = 0
      game_loop do
        n += 1
        xs[n % 6] += 1
        a = 0
        xs.each_slice(2) { |one, two| a = (a * 3) + (one * 2) - two }
        b = 0
        QUESTION_NUMBERS.first(4).each_slice(2) { |one, two| b += one * n + two }
        c = 0
        xs.each_slice(3) { |x, y, z| c += x * y - z }
      end
    end
  end

  def test_an_each_slice_with_a_short_last_slice_is_refused
    refused("each_slice(4) of 6", /`each_slice\(4\)` of 6 items, whose last slice is short/, on: :compiled) do
      xs = [1, 2, 3, 4, 5, 6]
      n = 0
      game_loop { xs.each_slice(4) { |a, b, c, d| n += a + b + c + d.to_i } }
    end
    refused("each_slice of one name", /given a block that does not take 2 names/, on: :compiled) do
      xs = [1, 2, 3, 4]
      n = 0
      game_loop { xs.each_slice(2) { |pair| n += pair.sum } }
    end
  end

  def test_tally_is_refused_in_words
    refused("tally", /`tally` makes a Hash/, on: :compiled) do
      n = 0
      game_loop do
        n += 1
        n = [n, 2, 2].tally[2]
      end
    end
  end

  def test_a_walk_without_a_block_is_refused
    refused("max_by with no block", /`max_by` given no block/, on: :compiled) do
      xs = [1, 2, 2]
      n = 0
      game_loop { n = xs.max_by.to_a.size }
    end
  end
end
