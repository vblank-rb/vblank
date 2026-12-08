# frozen_string_literal: true

require "test_helper"
require "stringio"

CostQuestionBall = Struct.new(:x, :speed)

# The questions of an Array (RubyCompiler::ArrayWalks) cost on the Advance what the same question written as a loop by hand
# costs: the walk leaves as soon as the answer is decided, as a hand-written `break` does, so a long Array whose answer is
# in its first items costs a few rounds and not all of them. Each case is held in the profiler's samples a frame (lower
# is cheaper), against the loop a person writes, and where the answer is early, against the whole walk.
class TestArrayQuestionsCost < Minitest::Test
  def test_find_index_costs_a_loop_that_breaks
    walk = profiled do
      xs = Array.new(120, 0)
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 120
        xs[n] = 1
        a = xs.find_index { |each| each > 0 } || 0
      end
    end
    by_hand = profiled do
      xs = Array.new(120, 0)
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 120
        xs[n] = 1
        found = nil
        xs.each_with_index do |each, at|
          if each > 0
            found = at
            break
          end
        end
        a = found || 0
      end
    end

    assert_operator walk, :<=, by_hand
  end

  def test_find_index_leaves_early_where_the_answer_is_first
    early = profiled do
      xs = Array.new(120, 0)
      n = 0
      a = 0
      game_loop do
        n += 1
        xs[1] = n
        a = xs.find_index { |each| each > 0 } || 0
      end
    end
    late = profiled do
      xs = Array.new(120, 0)
      n = 0
      a = 0
      game_loop do
        n += 1
        xs[119] = n
        a = xs.find_index { |each| each > 0 } || 0
      end
    end

    assert_operator early * 2, :<, late
  end

  def test_none_and_one_cost_a_loop_that_breaks
    walk = profiled do
      xs = Array.new(120, 0)
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 120
        xs[n] = 1
        a = (xs.none? { |each| each > 0 } ? 1 : 0) + (xs.one? { |each| each > 0 } ? 2 : 0)
      end
    end
    by_hand = profiled do
      xs = Array.new(120, 0)
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 120
        xs[n] = 1
        none = true
        xs.each do |each|
          if each > 0
            none = false
            break
          end
        end
        seen = 0
        xs.each do |each|
          if each > 0
            seen += 1
            break if seen > 1
          end
        end
        a = (none ? 1 : 0) + (seen == 1 ? 2 : 0)
      end
    end

    assert_operator walk, :<=, by_hand
  end

  def test_max_by_costs_a_loop_that_keeps_the_best
    walk = profiled do
      xs = Array.new(60, 3)
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 60
        xs[n] = n
        a = xs.max_by { |each| (each - 30).abs } || 0
      end
    end
    by_hand = profiled do
      xs = Array.new(60, 3)
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 60
        xs[n] = n
        best = nil
        best_key = 0
        first = true
        xs.each do |each|
          key = (each - 30).abs
          if first || key > best_key
            best = each
            best_key = key
            first = false
          end
        end
        a = best || 0
      end
    end

    assert_operator walk, :<=, by_hand
  end

  def test_a_range_find_costs_a_loop_that_breaks
    walk = profiled do
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 100
        a = (0...100).find { |i| i * i > n * 20 } || 0
      end
    end
    by_hand = profiled do
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 100
        found = nil
        (0...100).each do |i|
          if i * i > n * 20
            found = i
            break
          end
        end
        a = found || 0
      end
    end

    assert_operator walk, :<=, by_hand
  end

  def test_equal_arrays_cost_a_loop_that_leaves_at_the_first_difference
    walk = profiled do
      xs = Array.new(60, 1)
      zs = Array.new(60, 1)
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 60
        zs[n] = 2
        zs[(n + 59) % 60] = 1
        a = xs == zs ? 1 : 0
      end
    end
    by_hand = profiled do
      xs = Array.new(60, 1)
      zs = Array.new(60, 1)
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 60
        zs[n] = 2
        zs[(n + 59) % 60] = 1
        same = true
        xs.each_with_index do |each, at|
          if each != zs[at]
            same = false
            break
          end
        end
        a = same ? 1 : 0
      end
    end

    assert_operator walk, :<=, by_hand
  end

  private

  def profiled(&game)
    rom = VBlank.build("COST", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::Diagnostics::Profiler.run(rom, frames: 30, picture: false).samples_per_frame
  end
end
