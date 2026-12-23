# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A foe a game keeps in an Array and changes.
ArrayFoe = Struct.new(:x, :hp)

# A drop each of which shows as a sprite.
ArrayDrop = Struct.new(:x, :y) do
  drawn_as :drop
end

# A mover of the game's own class that places a sprite setup made, kept in a field.
class ArrayMover
  def initialize(sprite, x)
    @sprite = sprite
    @x = x
  end

  attr_reader :x

  def step
    @x += 1
    @sprite.x = @x
  end
end

# An actor of the game's own class, which moves itself.
class ArrayActor
  def initialize(x, speed)
    @x = x
    @speed = speed
  end

  attr_accessor :x, :speed

  def step = @x += @speed
end

# The Arrays of a game's objects that per-frame code changes or reads at a place it works out, on the plain Ruby
# compiler: a list of the slots of their class's room (RubyCompiler::ObjectArrayRoom), held to Ruby's own answers
# (RubyAnswers), names for one object included.
class TestObjectArrays < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "ArrayFoe", "ArrayActor", "ArrayDrop"]

  def test_an_item_read_and_changed_at_a_place_worked_out
    agrees("foes[n % 3].x += 10", reads: %i[a n], passes: 5, on: COMPILER) do
      foes = [ArrayFoe.new(1, 3), ArrayFoe.new(5, 2), ArrayFoe.new(9, 1)]
      a = 0
      n = 0
      game_loop do
        n += 1
        foes[n % 3].x += 10
        a = (a * 3) + foes[(n + 1) % 3].x + foes[-1].hp
      end
    end
  end

  def test_one_object_under_two_names
    agrees("first = foes[0]", reads: %i[a b], passes: 4, on: COMPILER) do
      foes = [ArrayFoe.new(1, 3), ArrayFoe.new(5, 2)]
      first = foes[0]
      a = 0
      b = 0
      n = 0
      game_loop do
        n += 1
        first.x += 1
        foes[n & 1].hp += 1
        a = foes[0].x
        b = first.hp
      end
    end
  end

  def test_one_object_twice_in_an_array_and_in_two_arrays
    agrees("twice", reads: %i[a b], passes: 4, on: COMPILER) do
      one = ArrayFoe.new(1, 3)
      foes = [one, ArrayFoe.new(5, 2), one]
      others = [one]
      a = 0
      b = 0
      n = 0
      game_loop do
        n += 1
        foes[(n * 2) % 3].x += n
        others[n & 0].hp += 1
        a = foes[2].x + foes[0].hp
        b = others[0].x
      end
    end
  end

  def test_objects_of_the_game_s_own_class
    agrees("actors.each(&:step)", reads: %i[a], passes: 4, on: COMPILER) do
      actors = [ArrayActor.new(1, 2), ArrayActor.new(3, 4)]
      a = 0
      n = 0
      game_loop do
        n += 1
        actors.each(&:step)
        actors[n & 1].speed += 1
        a = actors[0].x + (actors[1].x * 100)
      end
    end
  end

  def test_objects_made_and_added_each_pass
    agrees("foes << ArrayFoe.new", reads: %i[a n s], passes: 6, on: COMPILER, rooms: { ArrayFoe => 8 }) do
      foes = []
      a = 0
      n = 0
      s = 0
      game_loop do
        n += 1
        foes << ArrayFoe.new(n, 2) if n < 5
        foes.each { |foe| foe.hp += foe.x }
        a = 0
        foes.each { |foe| a += foe.hp }
        s = foes.size
      end
    end
  end

  def test_pop_shift_and_clear
    agrees("pop and shift", reads: %i[a b n s], passes: 7, on: COMPILER, rooms: { ArrayFoe => 6 }) do
      foes = [ArrayFoe.new(1, 1), ArrayFoe.new(2, 2)]
      a = 0
      b = 0
      n = 0
      s = 0
      game_loop do
        n += 1
        foes << ArrayFoe.new(n * 10, n)
        foes << ArrayFoe.new(n * 100, n) if n.odd?
        last = foes.pop
        a += last.x
        b += foes.shift.hp if foes.size > 2
        foes.shift if n == 4
        foes.clear if n == 6
        s = foes.size
      end
    end
  end

  # An object taken out of the Array and kept by another place stays that object, and its slot stays its own.
  def test_an_object_taken_out_and_kept
    agrees("@kept = foes.shift", reads: %i[a b n], passes: 8, on: COMPILER, rooms: { ArrayFoe => 4 }) do
      foes = [ArrayFoe.new(1, 1), ArrayFoe.new(2, 2)]
      kept = nil
      a = 0
      b = 0
      n = 0
      game_loop do
        n += 1
        kept = foes.shift if n == 2
        foes << ArrayFoe.new(n, n) if foes.size < 3
        foes.shift if foes.size == 3
        kept.x += 10 if n > 2
        a = n > 2 ? kept.x + kept.hp : 0
        b = foes[0].x + foes[-1].x
      end
    end
  end

  # A walk that adds to the Array asks its size on every round, as Ruby's `each` does.
  def test_a_walk_that_adds_to_the_array
    agrees("foes.each { foes << ... }", reads: %i[a s], passes: 4, on: COMPILER, rooms: { ArrayFoe => 8 }) do
      foes = [ArrayFoe.new(1, 1)]
      a = 0
      s = 0
      game_loop do
        foes.each { |foe| foes << ArrayFoe.new(foe.x + 1, 0) if foe.x.odd? && foes.size < 4 }
        a = 0
        foes.each_with_index { |foe, at| a += foe.x * (at + 1) }
        s = foes.size
      end
    end
  end

  # Ruby's walk goes by place and asks the size each round: a thing shifted out during it moves the others down, so
  # the walk passes over the one after it, and a thing added during it is walked.
  def test_a_walk_that_shifts_and_adds
    agrees("foes.each { foes.shift / foes << }", reads: %i[s t], passes: 10, on: COMPILER, rooms: { ArrayFoe => 16 }) do
      foes = []
      n = 0
      t = 0
      s = 0
      game_loop do
        n += 1
        foes << ArrayFoe.new(n * 13, n % 2) if foes.size < 4
        foes.each do |foe|
          t = ((t * 3) + foe.x) % 100_000
          foes.shift if foe.hp.zero? && n > 4
          foes << ArrayFoe.new(foe.x + 50, 1) if foes.size < 3 && n.odd?
        end
        s = foes.size
      end
    end
  end

  # The same, where routines the walk calls shift and add.
  def test_a_walk_that_calls_routines_that_shift_and_add
    agrees("call :drop / call :grow in foes.each", reads: %i[s t], passes: 10, on: COMPILER, rooms: { ArrayFoe => 16 }) do
      foes = []
      n = 0
      t = 0
      s = 0
      func(:drop) { foes.shift }
      func(:grow) { foes << ArrayFoe.new(n + 50, 1) if foes.size < 3 }
      game_loop do
        n += 1
        foes << ArrayFoe.new(n * 13, n % 2) if foes.size < 4
        foes.each do |foe|
          t = ((t * 3) + foe.x) % 100_000
          call :drop if foe.hp.zero? && n > 4
          call :grow if n.odd?
          t += foe.hp
        end
        s = foes.size
      end
    end
  end

  def test_an_item_written_over_frees_its_slot
    agrees("foes[i] = ArrayFoe.new", reads: %i[a n], passes: 8, on: COMPILER, rooms: { ArrayFoe => 4 }) do
      foes = [ArrayFoe.new(1, 1), ArrayFoe.new(2, 2)]
      kept = foes[1]
      a = 0
      n = 0
      game_loop do
        n += 1
        foes[n & 1] = ArrayFoe.new(n, n * 2)
        a = foes[0].x + foes[1].hp + kept.x
      end
    end
  end

  # The class's room holds as many objects as the Array has room for, and the default beside them, where the game gives
  # it no size; the Array is asked of before the line that makes the first object.
  def test_an_array_s_capacity_sizes_the_room
    agrees("Array.new(capacity: 12)", reads: %i[a n s], passes: 30, on: COMPILER) do
      foes = Array.new(capacity: 12)
      a = 0
      n = 0
      s = 0
      game_loop do
        n += 1
        foes.shift if foes.size == 12
        foes << ArrayFoe.new(n, n % 5)
        foes.delete_if do |foe|
          foe.x += foe.hp
          foe.hp.zero?
        end
        a = foes.empty? ? 0 : foes[0].x + foes[-1].x
        s = foes.size
      end
    end
  end

  # An object taken out keeps its slot until the pass ends, so a pass that takes every object out and adds as many
  # holds both at once: the room the Array's capacity gives has space for that.
  def test_every_object_taken_out_and_made_again_in_one_pass
    agrees("foes.clear; 10 more", reads: %i[a s], passes: 4, on: COMPILER) do
      foes = Array.new(capacity: 10)
      a = 0
      s = 0
      game_loop do
        a += 1
        foes.clear
        10.times { |at| foes << ArrayFoe.new(at + a, 1) }
        s = foes.size + foes[9].x
      end
    end
  end

  # An Array of drawn things is drawn (test_drawn_array_no_capacity.rb), and a thing of it
  # has no place to be read at.
  def test_a_thing_of_a_drawn_array_read_at_a_place_is_refused
    refused("drawn_as", /`\[\]` on the Array `drops` of things drawn as sprites/, on: :compiled) do
      screen :tiled
      image(:drop, "#" => :white) { Minitest::Test::SOLID_TILE }
      drops = [ArrayDrop.new(1, 2), ArrayDrop.new(3, 4)]
      a = 0
      game_loop do
        a += 1
        drops[a & 1].x += 1
      end
    end
  end

  # A field of an object in a room holds one of the sprites setup made, and a call on it is that sprite's. Ruby's
  # answer, pass by pass: B steps, then both (A 2, B 7); A, then both (A 4, B 8); B, then both (A 5, B 10), and the
  # Array turns round; B, then both (B 12, A 6).
  def test_objects_holding_sprites
    sprites = nil
    player = played_game(4, :compiled) do
      screen :tiled
      image(:ship, "#" => :white) { Minitest::Test::SOLID_TILE }
      one = sprite(:ship, at: [0, 0])
      two = sprite(:ship, at: [0, 20])
      sprites = [one, two]
      movers = [ArrayMover.new(one, 1), ArrayMover.new(two, 5)]
      n = 0
      game_loop do
        n += 1
        movers[n & 1].step
        movers.each(&:step)
        movers << movers.shift if n == 3
      end
    end
    assert_equal [6, 12], sprites.map { |each| player[each.x.name] }
  end

  def test_a_full_room_stops_the_game
    stops("too many", /The room for ArrayFoe objects is full/, passes: 6, on: COMPILER, rooms: { ArrayFoe => 3 }) do
      foes = []
      n = 0
      game_loop do
        n += 1
        foes << ArrayFoe.new(n, 1)
      end
    end
  end

  def test_a_place_past_the_end_stops_the_game
    stops("foes[n]", /The Array `foes` has no such item, so `\[\]` gives nil in Ruby/, passes: 4, on: COMPILER) do
      foes = [ArrayFoe.new(1, 1), ArrayFoe.new(2, 2)]
      n = 0
      a = 0
      game_loop do
        n += 1
        a += foes[n].x
      end
    end
  end

  # `==` asked of each item: of a Struct, whether its members are equal; of an object of the game's own class, whether
  # it is the same one.
  # rubocop:disable Performance/RedundantEqualityComparisonBlock -- the block is what is under test
  def test_walks_that_ask_each_item
    agrees("any? and find", reads: %i[a b c], passes: 4, on: COMPILER) do
      foes = [ArrayFoe.new(1, 1), ArrayFoe.new(2, 2)]
      actors = [ArrayActor.new(1, 2), ArrayActor.new(3, 4)]
      other = ArrayActor.new(1, 2)
      a = 0
      b = 0
      c = 0
      n = 0
      game_loop do
        n += 1
        foes[n & 1].x += 1
        a += 1 if foes.any? { |foe| foe == ArrayFoe.new(3, 2) }
        b += 1 if actors.any? { |actor| actor == actors[n & 1] }
        b += 10 if actors.any? { |actor| actor == other }
        c = foes.find { |foe| foe.x > 3 }&.hp || -1
      end
    end
  end
  # rubocop:enable Performance/RedundantEqualityComparisonBlock

  def test_what_is_not_built_is_refused_naming_it
    refused("max", /`max` on Array/, on: :compiled) do
      foes = [ArrayFoe.new(1, 1)]
      a = 0
      game_loop do
        foes[0].x += 1
        a = foes.max.x
      end
    end
    refused("include?", /`include\?` on Array/, on: :compiled) do
      foes = [ArrayFoe.new(1, 1)]
      a = 0
      game_loop do
        foes[0].x += 1
        a = 1 if foes.include?(foes[0])
      end
    end
    refused("two classes", /An Array that holds an ArrayFoe and an ArrayActor/, on: :compiled) do
      things = [ArrayFoe.new(1, 1), ArrayActor.new(1, 1)]
      a = 0
      game_loop do
        a += 1
        things[a & 1].x += 1
      end
    end
  end
end
