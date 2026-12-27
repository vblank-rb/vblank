# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A drop drawn as a sprite, counting how often a walk has met it.
JumpDrop = Struct.new(:x, :y, :hits) { drawn_as :drop }

# Counts drops in a method whose last line is the walk, so the walk's value is the method's.
class JumpCounter
  attr_reader :seen

  def initialize = @seen = 0

  def count(drops)
    drops.each do |drop|
      break if drop.x == 3

      @seen += drop.x
    end
  end
end

# `next` in a walk of an Array of Structs drawn as sprites goes on to the next thing, as in Ruby.
class TestDrawnWalkJumps < Minitest::Test
  include RubyAnswers

  def test_next_goes_on_to_the_next_thing
    agrees("next in each", reads: %i[n seen total], passes: 6, on: COMPILER) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 4)
      n = 0
      seen = 0
      total = 0
      game_loop do
        n += 1
        drops << JumpDrop.new(8 * n, 20 * n, 0) if drops.size < 3
        drops.each do |drop|
          next if drop.y < 40

          drop.hits += 1
          next unless drop.hits > 1

          seen += drop.x
        end
        total = 0
        drops.each { |drop| total += (drop.hits * 100) + drop.y }
        drops.delete_if { |drop| drop.hits > 2 }
      end
    end
  end

  def test_next_leaves_the_count_of_each_with_index_and_reverse_each_right
    agrees("next in each_with_index and reverse_each", reads: %i[at_sum order], passes: 3, on: COMPILER) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 4)
      at_sum = 0
      order = 0
      game_loop do
        drops << JumpDrop.new(drops.size + 1, 30, 0) if drops.size < 4
        drops.each_with_index do |drop, at|
          next if drop.x == 2

          at_sum += at * drop.x
        end
        order = 0
        drops.reverse_each do |drop|
          next if drop.x == 3

          order = (order * 10) + drop.x
        end
      end
    end
  end

  def test_next_in_a_walk_that_adds_to_its_own_array
    agrees("next where the walk pushes", reads: %i[visits marked], passes: 3, on: COMPILER) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 6)
      drops << JumpDrop.new(1, 10, 0)
      visits = 0
      marked = 0
      game_loop do
        drops.each do |drop|
          visits += 1
          drops << JumpDrop.new(drop.x + 1, 10, 0) if drops.size < 5
          next if drop.x < 3

          marked += drop.x
        end
      end
    end
  end

  def test_next_in_nested_walks_leaves_its_own_walk_alone
    agrees("next in a walk in a walk", reads: %i[pairs outer], passes: 4, on: COMPILER) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 3)
      shots = Array.new(capacity: 3)
      pairs = 0
      outer = 0
      game_loop do
        drops << JumpDrop.new(drops.size, 30, 0) if drops.size < 3
        shots << JumpDrop.new(shots.size + 4, 60, 0) if shots.size < 3
        drops.each do |drop|
          next if drop.x == 1

          shots.each do |shot|
            next if shot.x == 5

            pairs += drop.x + shot.x
          end
          outer += 1
        end
      end
    end
  end

  # Shots that take out the drops they meet: the walk of the shots removes from another Array.
  def test_next_in_a_walk_that_takes_things_out
    agrees("next beside a removal", reads: %i[hits left], passes: 8, on: COMPILER) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 4)
      shots = Array.new(capacity: 3)
      made = 0
      hits = 0
      left = 0
      game_loop do
        made += 1
        drops << JumpDrop.new(made & 7, 30, 0) if drops.size < 4
        shots << JumpDrop.new((made & 1) + 3, 60, 0) if shots.size < 3
        shots.each do |shot|
          shot.hits += 1
          next if shot.hits < 2

          drops.delete_if { |drop| drop.x == shot.x }
          hits += 1
        end
        shots.delete_if { |shot| shot.hits > 2 }
        left = 0
        drops.each { |drop| left = (left * 10) + drop.x }
      end
    end
  end

  def test_break_ends_the_walk
    agrees("break in each, each_with_index and reverse_each", reads: %i[seen at_last order counted], passes: 4, on: COMPILER) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 4)
      seen = 0
      at_last = 0
      order = 0
      counter = JumpCounter.new
      counted = 0
      game_loop do
        drops << JumpDrop.new(drops.size + 1, 30, 0) if drops.size < 4
        counter.count(drops)
        counted = counter.seen
        drops.each do |drop|
          break if drop.x == 3

          seen += drop.x
        end
        drops.each_with_index do |drop, at|
          break if drop.x == 3

          at_last = at
        end
        order = 0
        drops.reverse_each do |drop|
          order = (order * 10) + drop.x
          break if drop.x == 2
        end
      end
    end
  end

  # A walk left early inside a loop of the game's, and one on its own: a `break` leaves the walk
  # and never the loop around it.
  def test_break_in_a_walk_inside_a_loop_leaves_the_walk_alone
    agrees("break in a walk in times", reads: %i[seen alone rounds], passes: 4, on: COMPILER) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 4)
      seen = 0
      alone = 0
      rounds = 0
      turns = 2
      game_loop do
        drops << JumpDrop.new(drops.size + 1, 30, 0) if drops.size < 4
        turns = 5 - turns
        turns.times do
          drops.each do |drop|
            break if drop.x == 3

            seen += drop.x
          end
          rounds += 1
        end
        drops.each do |drop|
          break if drop.x == 2

          alone += drop.x
        end
      end
    end
  end

  def test_break_and_next_in_one_walk_and_in_nested_walks
    agrees("break and next, nested", reads: %i[pairs outer made], passes: 6, on: COMPILER) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 4)
      shots = Array.new(capacity: 4)
      pairs = 0
      outer = 0
      made = 0
      game_loop do
        made += 1
        drops << JumpDrop.new(made & 7, 30, 0) if drops.size < 4
        shots << JumpDrop.new(made & 3, 60, 0) if shots.size < 4
        drops.each do |drop|
          next if drop.x == 1
          break if drop.x == 4

          shots.each do |shot|
            next if shot.x == 0
            break if shot.x == 3

            pairs += drop.x + shot.x
          end
          outer += 1
        end
        drops.delete_if { |drop| drop.x == (made & 3) }
        shots.shift if shots.size == 4
      end
    end
  end

  def test_break_in_a_walk_that_adds_to_its_own_array
    agrees("break where the walk pushes", reads: %i[visits], passes: 3, on: COMPILER) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 6)
      drops << JumpDrop.new(1, 10, 0)
      visits = 0
      game_loop do
        drops.each do |drop|
          visits = (visits * 10) + drop.x
          drops << JumpDrop.new(drop.x + 1, 10, 0) if drops.size < 5
          break if drop.x == 3
        end
      end
    end
  end

  def test_break_out_of_a_walk_whose_value_is_used_is_refused
    refused("found = drops.each { break }", /`break` in a walk of an Array drawn as sprites, whose value is used/) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 2)
      drops << JumpDrop.new(1, 10, 0)
      n = 0
      game_loop do
        found = drops.each { |drop| break if drop.x == 1 }
        n += 1 if found
      end
    end
  end

  # Each shape a `next` is written in: the ones built as a test, and the ones that stay a jump.
  def test_next_in_each_shape_it_is_written_in
    agrees("shapes of next", reads: %i[sum other], passes: 3, on: COMPILER) do
      screen :tiled
      image(:drop, "#" => :white) { "########\n" * 8 }
      drops = Array.new(capacity: 6)
      list = [1, 2, 3, 4, 5, 6]
      sum = 0
      other = 0
      game_loop do
        drops << JumpDrop.new(drops.size + 1, 30, 0) if drops.size < 6
        list << list.shift
        drops.each do |drop|
          if drop.x == 1
            other += 1
            next
          elsif drop.x == 2
            next
          else
            sum += 1
          end
          if drop.x > 3
            next if drop.x == 4
          end
          sum += drop.x * 10
          case drop.x
          when 5 then next
          end
          other += drop.x
          next if drop.x == 6
        end
        list.each do |x|
          if x > 4
            other += 100
            next if x == 6
            other += 1000
            next
          end
          next unless x != 2

          sum += x * 1000
        end
      end
    end
  end
end
