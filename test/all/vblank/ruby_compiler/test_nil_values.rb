# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Small values the game keeps, or nil: a Struct, a Data, a class whose fields only `initialize` sets.
FlaggedSpot = Struct.new(:x, :y) do
  def +(other) = FlaggedSpot.new(x + other.x, y + other.y)
  def sum = x + y
end

FlaggedMark = Data.define(:level, :lit, :mood)

class FlaggedBox
  def initialize(n)
    @n = n
    @half = 0.5
  end

  attr_reader :n, :half

  def bigger = FlaggedBox.new(@n + 1)
  def ==(other) = other.is_a?(FlaggedBox) && other.n % 3 == @n % 3
end

FlaggedPair = Struct.new(:spot, :n)

class FlaggedPart
  def initialize
    @spot = nil
    @last = FlaggedSpot.new(1, 1)
  end

  attr_accessor :spot, :last

  def move(by) = @spot = @spot ? @spot + by : by
  def found(k) = k.even? ? FlaggedSpot.new(k, 0) : nil
  def pick(one) = one || @last
end

# nil beside an object kept by value: a flag beside its fields, and no room.
class TestNilValues < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, *Object.constants.grep(/\AFlagged/).map(&:to_s)]

  # The case, which must build with no room for its objects.
  private def kept_by_value(name, reads:, passes: 12, &game)
    agrees(name, reads: reads, passes: passes, on: COMPILER, &game)
    lists = built_program(:compiled, &game).walk.select { |node| node.kind == :list_new }
    assert_empty lists.map(&:name), "#{name}: it has a room"
  end

  def test_a_place_that_starts_nil
    kept_by_value("@target = nil, then a FlaggedSpot", reads: %i[log]) do
      @target = nil
      k = log = 0
      game_loop do
        k += 1
        log += @target ? @target.sum : 1
        @target = FlaggedSpot.new(k, 2) if k == 2
        @target = @target + FlaggedSpot.new(1, 1) if @target && k < 6
        @target = nil if k == 7
        @target ||= FlaggedSpot.new(0, 50) if k > 9
        log += @target&.x || 100
        log += 1000 if @target.nil?
        log %= 100_003
      end
    end
  end

  def test_a_place_that_starts_with_one
    kept_by_value("spot = FlaggedSpot.new, then nil", reads: %i[log]) do
      spot = FlaggedSpot.new(3, 4)
      k = log = 0
      game_loop do
        k += 1
        spot = k % 4 == 0 ? nil : FlaggedSpot.new(k, 1)
        spot = spot + spot if spot
        other = spot
        spot = nil if k == 5
        log = ((log * 2) + (other ? other.sum : 7) + (spot ? spot.y : 3)) % 100_003
      end
    end
  end

  def test_fields_of_every_plain_kind
    kept_by_value("a Data with a number, a flag and a Symbol", reads: %i[log]) do
      @mark = nil
      @box = nil
      k = log = 0
      game_loop do
        k += 1
        @mark = FlaggedMark.new(k, k.even?, :calm) if k % 3 == 1
        @mark = @mark&.with(mood: :wild)
        @mark = nil if k == 8
        @box = @box ? @box.bigger : FlaggedBox.new(k) if k > 2
        @box = nil if k % 5 == 0
        log *= 2
        log += 1 if @mark&.lit
        log += 2 if @mark && @mark.mood == :wild
        log += (@box&.n || 9)
        log += 4 if @box && @box.half > 0.25
        log %= 100_003
      end
    end
  end

  def test_what_every_object_is_asked
    kept_by_value("==, is_a?, case, nil?", reads: %i[log]) do
      @one = nil
      @two = FlaggedSpot.new(1, 2)
      k = log = 0
      game_loop do
        k += 1
        @one = FlaggedSpot.new(k % 3, 2) if k % 2 == 0
        @one = nil if k % 5 == 0
        @two = nil if k == 6
        @two = FlaggedSpot.new(0, 2) if k == 8
        log *= 2
        log += 1 if @one == @two
        log += 2 if @one != FlaggedSpot.new(2, 2)
        log += 4 if @one.is_a?(FlaggedSpot)
        log += 8 if @one.nil?
        log += 16 if @one == nil
        log += 32 if !@two
        log += 64 if @one.eql?(@two)
        log += 128 if @one == 3
        case @one
        when FlaggedSpot then log += 5
        when nil then log += 7
        end
        case @two
        when @one then log += 11
        end
        log %= 1_000_003
      end
    end
  end

  def test_a_class_with_its_own_equality
    agrees("FlaggedBox ==", reads: %i[log], passes: 14, on: COMPILER) do
      @one = nil
      @two = nil
      k = log = 0
      game_loop do
        k += 1
        @one = FlaggedBox.new(k) if k % 2 == 0
        @two = FlaggedBox.new(k * 2) if k % 3 == 0
        @one = nil if k == 7
        @two = nil if k == 11
        log *= 2
        log += 1 if @one == @two
        log += 2 if @one != @two
        log += 4 if @two == FlaggedBox.new(1)
        log += 8 if FlaggedBox.new(2) == @two
        log += 16 if FlaggedPair.new(@one, 1) == FlaggedPair.new(@two, 1)
        case @one
        when @two then log += 32
        end
        log %= 1_000_003
      end
    end
  end

  def test_parameters_answers_and_a_part_that_keeps_one
    kept_by_value("part.move, part.found, part.pick", reads: %i[log]) do
      part = FlaggedPart.new
      k = log = 0
      game_loop do
        k += 1
        part.move(FlaggedSpot.new(k, 1)) if k > 2
        found = part.found(k)
        log += found ? found.x : 5
        log += part.pick(found).sum
        part.last = found if found
        part.spot = nil if k == 6
        part.spot = part.found(k) if k == 9
        log += part.spot&.sum || 11
        log %= 100_003
      end
    end
  end

  def test_locals_set_on_some_paths_loops_and_swaps
    kept_by_value("spot set under a test in a loop", reads: %i[log]) do
      @a = nil
      @b = FlaggedSpot.new(5, 6)
      k = log = 0
      game_loop do
        k += 1
        if k > 3
          spot = FlaggedSpot.new(k, k)
        end
        i = 0
        while i < 3
          spot = spot ? spot + FlaggedSpot.new(i, 1) : nil
          spot = nil if i == 1 && k == 6
          i += 1
        end
        @a, @b = @b, @a
        @b = spot if k % 4 == 0
        x = @a
        @a = nil if k == 8
        log = ((log * 2) + (spot ? spot.sum : 1) + (x&.x || 2) + (@a ? 3 : 4)) % 100_003
      end
    end
  end

  # The read before a later write in the same line is the value as it was.
  def test_a_value_read_before_it_is_changed
    kept_by_value("@a&.sum + (@a = nil; 1)", reads: %i[log]) do
      @a = nil
      k = log = 0
      game_loop do
        k += 1
        @a = FlaggedSpot.new(k, 2)
        was = @a
        log += was.sum + ((@a = k.even? ? nil : FlaggedSpot.new(1, 1)) ? 1 : 2)
        log += was ? was.sum : 0
        log += @a&.sum || 40
        log %= 100_003
      end
    end
  end

  def test_one_changed_after_it_is_made_is_in_a_room
    agrees("@a.x = 3 on a place that may be nil", reads: %i[log], passes: 40, on: COMPILER) do
      @a = nil
      @b = nil
      k = log = 0
      game_loop do
        k += 1
        @a = FlaggedSpot.new(k, 2) if k % 3 == 0
        @b = @a
        @a.x += 1 if @a
        @a = nil if k % 7 == 0
        log = ((log * 2) + (@b ? @b.x : 3)) % 100_003
      end
    end
  end

  def test_one_asked_which_object_it_is_is_in_a_room
    agrees("@a.equal?(@b)", reads: %i[log], passes: 40, on: COMPILER) do
      @a = nil
      @b = nil
      k = log = 0
      game_loop do
        k += 1
        @a = FlaggedSpot.new(k, 2) if k % 3 == 0
        @b = @a if k % 4 == 0
        @a = nil if k % 7 == 0
        log = ((log * 2) + (@a.equal?(@b) ? 1 : 2)) % 100_003
      end
    end
  end

  def test_one_given_an_object_of_another_class_too
    agrees("@a = FlaggedSpot, FlaggedBox or nil", reads: %i[log], passes: 60, on: COMPILER) do
      @a = nil
      k = log = 0
      game_loop do
        k += 1
        @a = FlaggedSpot.new(k, 2) if k % 3 == 0
        @a = FlaggedBox.new(k) if k % 5 == 0
        @a = nil if k % 7 == 0
        log = ((log * 2) + (@a.is_a?(FlaggedSpot) ? @a.sum : 1) + (@a.is_a?(FlaggedBox) ? @a.n : 1)) % 100_003
      end
    end
  end

  def test_held_in_a_field_of_another_value
    agrees("FlaggedPair.new(nil or a spot, k)", reads: %i[log], passes: 20, on: COMPILER) do
      @pair = FlaggedPair.new(nil, 1)
      k = log = 0
      game_loop do
        k += 1
        @pair = FlaggedPair.new(k.even? ? FlaggedSpot.new(k, 1) : nil, k)
        spot = @pair.spot
        log = ((log * 2) + (spot ? spot.sum : 1) + (@pair.spot&.x || 5)) % 100_003
      end
    end
  end

  def test_nil_called_stops_in_rubys_words
    stops("@a.sum on nil", /undefined method 'sum' for nil/, passes: 8, on: COMPILER) do
      @a = nil
      k = m = 0
      game_loop do
        k += 1
        @a = FlaggedSpot.new(k, 1) if k == 1
        @a = nil if k == 5
        m += @a.sum
      end
    end
  end
end
