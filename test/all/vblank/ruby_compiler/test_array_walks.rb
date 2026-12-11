# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Items a game keeps in a setup Array and walks while it plays: a Data, a Struct and a class of its own.
WalkGlyph = Data.define(:name, :first_cell)
WalkBall = Struct.new(:x, :speed)

class WalkFlipper
  def initialize(at) = @at = at
  attr_accessor :at
end

# Pokemon Pinball's shape: a method of a part finds one Data of a constant by a Symbol it is handed.
WALK_DRAWN_GLYPHS = [WalkGlyph.new(name: :letter, first_cell: 0), WalkGlyph.new(name: :digit, first_cell: 10)].freeze

# A part whose reader is named as an Array's changing method.
class WalkStack
  def initialize(top) = @top = top
  def pop = @top
end

class WalkDrawer
  def initialize = @cell = 0
  attr_reader :cell

  def draw_at(name, value)
    glyph = WALK_DRAWN_GLYPHS.find { |candidate| candidate.name == name }
    @cell = glyph.first_cell + value
  end
end

# The simple walks of a setup Array the plain Ruby compiler builds in per-frame code (RubyCompiler::Loops): `find`,
# `any?`, `all?`, `count`, `sum`, `min` and `max`, given a block and, where Ruby allows, none.
class TestArrayWalks < Minitest::Test
  include RubyAnswers

  WALK_NUMBERS = [3, 1, 4, 1, 5].freeze
  WALK_STEPS = [[:add, 2], [:sub, 1], [:add, 5]].freeze
  # A record of steps in words, as data read from a file holds them, and a Hash keyed by its steps.
  WALK_RECORD = [["set", "speed", 3], ["if", ["field", "x"], [["return"]], []], ["add", "x", 1]].freeze
  WALK_COSTS = { ["set", "speed", 3] => 4, ["add", "x", 1] => 2 }.freeze
  WALK_GLYPHS = [WalkGlyph.new(name: :letter, first_cell: 0), WalkGlyph.new(name: :digit, first_cell: 10)].freeze

  def test_find_of_known_numbers
    agrees("find", reads: %i[a b n], passes: 6, on: COMPILER) do
      n = 0
      a = 0
      b = 0
      game_loop do
        n += 1
        a = WALK_NUMBERS.find { |each| each > n } || -1
        b = WALK_NUMBERS.find { |each| each == 4 }
      end
    end
  end

  def test_find_of_data_by_symbol
    agrees("find a glyph", reads: %i[cell], passes: 2, on: COMPILER) do
      cell = 0
      game_loop do
        glyph = WALK_GLYPHS.find { |candidate| candidate.name == :digit }
        cell = glyph.first_cell + 3
      end
    end
  end

  def test_any_all_count_of_known_numbers
    agrees("any? all? count", reads: %i[a b c d e f n], passes: 6, on: COMPILER) do
      n = 0
      a = b = c = d = e = f = 0
      game_loop do
        n += 1
        a = WALK_NUMBERS.any? { |each| each > n } ? 1 : 0
        b = WALK_NUMBERS.all? { |each| each < n } ? 1 : 0
        c = WALK_NUMBERS.count { |each| each >= n }
        d = WALK_NUMBERS.count
        e = WALK_NUMBERS.any? ? 1 : 0
        f = WALK_NUMBERS.count(n)
      end
    end
  end

  def test_sum_min_max_of_known_numbers
    agrees("sum min max", reads: %i[a b c d e f g n], passes: 4, on: COMPILER) do
      n = 0
      a = b = c = d = e = f = g = 0
      game_loop do
        n += 1
        a = WALK_NUMBERS.sum
        b = WALK_NUMBERS.sum { |each| each * n }
        c = WALK_NUMBERS.min
        d = WALK_NUMBERS.max
        e = WALK_NUMBERS.min { |one, other| (one - n).abs <=> (other - n).abs }
        f = WALK_NUMBERS.max { |one, other| (one - n).abs <=> (other - n).abs }
        g = WALK_NUMBERS.sum(n)
      end
    end
  end

  def test_walks_of_numbers_the_game_changes
    agrees("changed numbers", reads: %i[a b c d e f g h], passes: 6, on: COMPILER) do
      xs = [5, 2, 8]
      a = b = c = d = e = f = g = h = 0
      game_loop do
        xs[1] += 3
        a = xs.find { |each| each > 9 } || -1
        b = xs.any? { |each| each > 12 } ? 1 : 0
        c = xs.all? { |each| each > 4 } ? 1 : 0
        d = xs.count { |each| each.even? }
        e = xs.sum { |each| each * 2 }
        f = xs.min
        g = xs.max
        h = xs.sum
      end
    end
  end

  def test_walks_of_structs_the_game_changes
    agrees("balls", reads: %i[a b c d e f g], passes: 6, on: COMPILER) do
      balls = [WalkBall.new(10, 1), WalkBall.new(20, 3), WalkBall.new(30, 2)]
      a = b = c = d = e = f = g = 0
      game_loop do
        balls.each { |ball| ball.x += ball.speed }
        fast = balls.find { |ball| ball.x > 33 }
        a = fast ? fast.speed : -1
        b = balls.any? { |ball| ball.x > 40 } ? 1 : 0
        c = balls.all? { |ball| ball.x > 15 } ? 1 : 0
        d = balls.count { |ball| ball.speed > 1 }
        e = balls.sum { |ball| ball.x }
        f = balls.min { |one, other| (one.x - 35).abs <=> (other.x - 35).abs }.speed
        g = balls.max { |one, other| (one.x - 35).abs <=> (other.x - 35).abs }.speed
      end
    end
  end

  def test_walks_of_own_objects
    agrees("flippers", reads: %i[a b c], passes: 4, on: COMPILER) do
      flippers = [WalkFlipper.new(4), WalkFlipper.new(9)]
      a = b = c = 0
      game_loop do
        flippers[0].at += 2
        a = flippers.find { |flipper| flipper.at > 7 }.at
        b = flippers.count { |flipper| flipper.at.odd? }
        c = flippers.sum { |flipper| flipper.at }
      end
    end
  end

  # Items the game works out: each walk stops where Ruby's does, on a test the game decides, though the console walks
  # such an Array as rounds written out one after another.
  def test_walks_of_items_the_game_works_out_stop_where_ruby_stops
    agrees("[x, y, z].find", reads: %i[a b d], passes: 6, on: COMPILER) do
      x = y = z = a = b = d = 0
      game_loop do
        x += 1
        y += 2
        z += 3
        a = [x, y, z].find { |v| v > 6 } || -1
        b = [x, y, z].count { |v| v.odd? }
        d = [y, z].any? { |v| v > 8 } ? 1 : 0
      end
    end
  end

  # Objects of two classes, which the game cannot read at a place it works out: a walk of them stops where Ruby's does
  # on a test the game decides, its rounds written out and left by a flag, never by a loop the game runs.
  def test_walks_of_objects_of_two_classes_stop_where_ruby_stops
    agrees("mixed.find", reads: %i[a b], passes: 6, on: COMPILER) do
      mixed = [WalkFlipper.new(3), WalkBall.new(5, 1), WalkFlipper.new(8)]
      k = a = b = 0
      game_loop do
        k += 1
        found = mixed.find { |one| one.is_a?(WalkFlipper) && one.at > k }
        a = found ? found.at : -1
        b = mixed.any? { |one| one.is_a?(WalkBall) && one.x > k } ? 1 : 0
      end
    end
  end

  # A setup Array cut and joined in per-frame code (`drop`, `take`, `+`, `[]` of a range) is a setup Array, walked as one.
  def test_setup_arrays_cut_and_joined
    agrees("drop and + of setup Arrays", reads: %i[a b], passes: 3, on: COMPILER) do
      a = b = 0
      game_loop do
        (WALK_STEPS.drop(1) + WALK_STEPS.take(1)).each { |(op, by)| a = op == :add ? a + by : a - by }
        WALK_STEPS[1..].each { |(_, by)| b += by }
        b += 10 if WALK_STEPS.drop(3).empty?
      end
    end
  end

  # Questions per-frame code asks of setup's data made of words, numbers and Arrays of them (`==`, `include?`, a
  # Hash read at an Array) ask no method of the game's, so they are worked out while building.
  def test_questions_of_setup_data_in_words
    agrees("== and include? of a record", reads: %i[a b], passes: 3, on: COMPILER) do
      a = b = 0
      game_loop do
        WALK_RECORD.each do |step|
          a += 1 if step == ["add", "x", 1]
          a += 10 if step[2] == [["return"]]
          b += WALK_COSTS.fetch(step, 0)
          b += 100 if WALK_RECORD.include?(step) && %w[set add].include?(step.first)
        end
      end
    end
  end

  # A class given to `all?`, `any?`, `none?` or `one?` asks each item only Ruby's own `===` of a class, so of setup's data in
  # words the answer is worked out while building, as a block's would be.
  def test_a_class_given_to_the_questions_of_setup_data_in_words
    agrees("all?(Integer) of a record", reads: %i[a b], passes: 3, on: COMPILER) do
      a = b = 0
      game_loop do
        WALK_RECORD.each do |step|
          a += 1 if step.all?(String)
          a += 10 if step.any?(Integer)
          b += 1 if step.none?(Array)
          b += 10 if step.one?(Integer)
        end
        b += 100 if WALK_NUMBERS.all?(Integer)
      end
    end
  end

  def test_walks_of_an_empty_array
    agrees("empty", reads: %i[a b c d e f g], passes: 2, on: COMPILER) do
      none = []
      a = b = c = d = e = f = g = 0
      game_loop do
        a = none.find { |each| each > 0 } ? 1 : 0
        b = none.any? { |each| each > 0 } ? 1 : 0
        c = none.all? { |each| each > 0 } ? 1 : 0
        d = none.count { |each| each > 0 }
        e = none.sum { |each| each }
        f = none.min ? 1 : 0
        g = none.max ? 1 : 0
      end
    end
  end

  def test_find_in_a_method_as_pinball_writes_it
    agrees("glyph drawer", reads: %i[cell], passes: 2, on: COMPILER) do
      drawer = WalkDrawer.new
      cell = 0
      game_loop do
        drawer.draw_at(:digit, 3)
        cell = drawer.cell
      end
    end
  end

  def test_blocks_named_by_it_numbers_and_symbols
    agrees("it, _1, &:odd?", reads: %i[a b c d e], passes: 4, on: COMPILER) do
      glyphs = [WalkGlyph.new(name: :letter, first_cell: 0), WalkGlyph.new(name: :digit, first_cell: 3)]
      n = 0
      a = b = c = d = e = 0
      game_loop do
        n += 1
        a = glyphs.find { it.first_cell > n }&.first_cell || -1
        b = WALK_NUMBERS.count { _1 > n }
        c = WALK_NUMBERS.count(&:odd?)
        d = WALK_NUMBERS.detect { |each| each > n } || -1
        e = WALK_NUMBERS.sum(n) { |each| each * 2 }
      end
    end
  end

  def test_walks_under_a_played_test_and_in_a_played_loop
    agrees("under tests", reads: %i[a b c], passes: 6, on: COMPILER) do
      xs = [5, 2, 8]
      balls = [WalkBall.new(10, 1), WalkBall.new(20, 3)]
      n = 0
      a = b = c = 0
      game_loop do
        n += 1
        xs[0] = n
        a = xs.count { |each| each > 4 } if n.odd?
        n.times { b += xs.sum { |each| each } }
        c = balls.find { |ball| ball.x > n * 4 }&.speed || -1 if n > 2
      end
    end
  end

  def test_two_walks_on_one_line_and_a_walk_in_a_walk
    agrees("two and nested", reads: %i[a b], passes: 4, on: COMPILER) do
      xs = [5, 2, 8]
      n = 0
      a = b = 0
      game_loop do
        n += 1
        xs[1] = n
        a = xs.count { |each| each > n } + xs.sum { |each| each - n }
        b = xs.count { |each| xs.any? { |other| other > each } }
      end
    end
  end

  def test_walks_of_an_array_that_may_hold_nil
    agrees("nils", reads: %i[a b c], passes: 4, on: COMPILER) do
      slots = [nil, 3]
      n = 0
      a = b = c = 0
      game_loop do
        n += 1
        slots[0] = n.odd? ? n : nil
        a = slots.any? ? 1 : 0
        b = slots.all? ? 1 : 0
        c = slots.count(3)
      end
    end
  end

  # `<<` on a number shifts it, and a part's own `pop` reads it: neither changes an Array, so neither is refused.
  def test_a_call_named_as_an_array_change_that_changes_none_is_built
    agrees("shift and own pop", reads: %i[a b], passes: 3, on: COMPILER) do
      stacks = [WalkStack.new(1), WalkStack.new(4)]
      n = 0
      a = b = 0
      game_loop do
        n += 1
        a = WALK_NUMBERS.count { |each| (each << 1) > n + 3 }
        b = stacks.count { |stack| stack.pop > n }
      end
    end
  end

  # A `find` by `_1`, an empty block, `count(nil)`, and a `next` or `break` that leaves a loop inside the block, not it.
  def test_edges_of_names_and_bodies
    agrees("edges", reads: %i[a b c d n], passes: 3, on: COMPILER) do
      n = 0
      a = b = c = d = 0
      game_loop do
        n += 1
        a = WALK_NUMBERS.find { _1 > n } || -1
        b = WALK_NUMBERS.count {}
        c = WALK_NUMBERS.count(nil)
        d = WALK_NUMBERS.count do |each|
          seen = 0
          3.times do |at|
            next if at.zero?
            break if at > n

            seen += 1
          end
          each + seen > 4
        end
      end
    end
  end

  # A walk written where a `while` goes round: the build walks the body more than once, and a walk's own locals (its answer)
  # start new each time.
  def test_a_walk_in_a_loop_the_build_walks_twice
    agrees("find in a while that changes an Array", reads: %i[b c], passes: 4, on: COMPILER) do
      xs = [7, 4, 3, 0]
      b = c = 0
      game_loop do
        i = 0
        while i < xs.size && xs[i] > 2
          i += 1
          xs[0] += 1
          b = WALK_NUMBERS.find { |each| each == i } || 3
          c = WALK_NUMBERS.any? { |each| each > i + 2 } ? i : -1
        end
      end
    end
  end

  def test_an_array_of_structs_walked_with_each_before_the_game_loop
    agrees("each of Structs in setup", reads: %i[count total n], passes: 4, on: COMPILER) do
      sparks = [WalkBall.new(1, 5), WalkBall.new(2, 7)]
      count = 0
      total = 0
      sparks.each do |spark|
        count += 1
        total += spark.speed
      end
      n = 0
      game_loop do
        n += count + total
      end
    end
  end

  def test_a_block_that_changes_the_game_is_refused
    refused("count that adds", /test_array_walks.rb:\d+: A block given to `count` that changes the game cannot run on the console\./, on: :compiled) do
      xs = [1, 2]
      n = 0
      game_loop { n = xs.count { |each| (n += each) > 2 } }
    end
    refused("a local of the pass, one scope out", /A block given to `count` that changes the game/, on: :compiled) do
      xs = [1, 2]
      game_loop do
        k = 0
        xs.count { |each| (k += each) > 2 }
      end
    end
    refused("a local in a block inside the block", /A block given to `all\?` that changes the game/, on: :compiled) do
      xs = [1, 2]
      game_loop do
        k = 0
        xs.all? { |each| 2.times { k += each }.positive? }
      end
    end
    refused("find that sets a field", /A block given to `find` that changes the game/, on: :compiled) do
      balls = [WalkBall.new(1, 2)]
      game_loop { balls.find { |ball| ball.x = 3 } }
    end
    refused("sum that adds to an item", /A block given to `sum` that changes the game/, on: :compiled) do
      xs = [1, 2]
      game_loop { xs.sum { |each| xs[0] += each } }
    end
    refused("any? that grows an Array",/A block given to `any\?` that changes the game/, on: :compiled) do
      xs = [1, 2]
      game_loop { xs.any? { |each| xs << each } }
    end
  end

  def test_a_jump_out_of_the_block_is_refused
    refused("next", /`next` in a block given to `find`/, on: :compiled) do
      n = 0
      game_loop { n = WALK_NUMBERS.find { |each| next true if each > 3 } || 0 }
    end
    refused("names", /A block that takes `\|one, other\|`, given to `find`/, on: :compiled) do
      n = 0
      game_loop { n = WALK_NUMBERS.find { |one, other| one > 3 } || 0 }
    end
    refused("min by _1", /A block that takes `.*`, given to `min`/, on: :compiled) do
      n = 0
      game_loop { n = WALK_NUMBERS.min { _1 <=> _2 } }
    end
    refused("min of no names", /A block that takes `no names`, given to `max`/, on: :compiled) do
      n = 0
      game_loop { n = WALK_NUMBERS.max { 0 } }
    end
    refused("find taking apart", /A block that takes `\|\(one, other\)\|`, given to `find`/, on: :compiled) do
      n = 0
      game_loop { n = WALK_NUMBERS.find { |(one, other)| one > 3 } || 0 }
    end
    refused("find by _1 and _2", /A block that takes `.*`, given to `find`/, on: :compiled) do
      n = 0
      game_loop { n = WALK_NUMBERS.find { _1 > _2.to_i } || 0 }
    end
    refused("return", /`return` in a block given to `any\?`/, on: :compiled) do
      n = 0
      game_loop { n = WALK_NUMBERS.any? { |each| return if each > 3 } ? 1 : 0 }
    end
  end
end
