# frozen_string_literal: true

require "test_helper"
require "stringio"

# Per-frame walks of an Array that answer one value cost on the Advance (RubyCompiler::ArrayWalks), against the same
# walk written by hand as an `each`: what a person would write to ask the same question, and a plain counted loop on the
# console. A walk built from `find`, `count` or `min` costs that, and no more.
class TestArrayWalksCost < Minitest::Test
  WalkCostBall = Struct.new(:x, :speed)

  def test_find_in_numbers_costs_an_each_that_breaks
    walk = emitted_size do
      xs = [5, 2, 8, 1]
      n = 0
      a = 0
      game_loop do
        n += 1
        xs[1] = n
        a = xs.find { |each| each > 6 } || -1
      end
    end
    by_hand = emitted_size do
      xs = [5, 2, 8, 1]
      n = 0
      a = 0
      game_loop do
        n += 1
        xs[1] = n
        found = nil
        xs.each do |each|
          if each > 6
            found = each
            break
          end
        end
        a = found || -1
      end
    end

    assert_operator walk, :<=, by_hand
  end

  def test_a_long_walk_runs_as_an_each_that_breaks
    walk = profiled do
      xs = Array.new(120, 0)
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 120
        xs[n] = 1
        a = xs.count { |each| each > 0 } + (xs.find { |each| each > 0 } || 0)
      end
    end
    by_hand = profiled do
      xs = Array.new(120, 0)
      n = 0
      a = 0
      game_loop do
        n = (n + 1) % 120
        xs[n] = 1
        counted = 0
        xs.each { |each| counted += 1 if each > 0 }
        found = nil
        xs.each do |each|
          if each > 0
            found = each
            break
          end
        end
        a = counted + (found || 0)
      end
    end

    assert_operator walk, :<=, by_hand
  end

  # The walk answers into a local of its own, which the line then puts in `fast`, so the walk by hand does too: keeping
  # one of several objects in a local is two words copied, whatever made it.
  def test_walks_of_objects_cost_an_each_written_out
    walk = emitted_size do
      balls = [WalkCostBall.new(10, 1), WalkCostBall.new(20, 3), WalkCostBall.new(30, 2)]
      a = 0
      game_loop do
        balls.each { |ball| ball.x += ball.speed }
        fast = balls.find { |ball| ball.x > 33 }
        a = (fast ? fast.speed : -1) + balls.count { |ball| ball.x > 30 }
      end
    end
    by_hand = emitted_size do
      balls = [WalkCostBall.new(10, 1), WalkCostBall.new(20, 3), WalkCostBall.new(30, 2)]
      a = 0
      game_loop do
        balls.each { |ball| ball.x += ball.speed }
        found = nil
        done = false
        balls.each do |ball|
          if !done && ball.x > 33
            found = ball
            done = true
          end
        end
        fast = found
        counted = 0
        balls.each { |ball| counted += 1 if ball.x > 30 }
        a = (fast ? fast.speed : -1) + counted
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

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
