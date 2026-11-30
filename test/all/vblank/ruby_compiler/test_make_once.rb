# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A foe a make-once makes.
class LazyFoe
  def initialize(x) = @x = x
  attr_accessor :x

  def move(by) = @x += by
end

# A part that keeps what it is asked for the first time, and tells what it keeps now.
class LazyPart
  def initialize
    @x = 3
    @own = LazyFoe.new(7)
  end

  attr_reader :foe, :number, :own

  def make_foe = @foe ||= LazyFoe.new(@x)
  def first_number(number) = @number ||= number
  def five = @number ||= 5
  def six = @number ||= 6
  def worked = @worked ||= (@number ? 4 : 5)
  def worked_by_reader = @read ||= (number ? 4 : 5)
end

# A part that holds the game, as many do, which no room holds.
class LazyField
  def initialize(game)
    @game = game
    @steps = 0
  end

  attr_reader :steps

  def step = @steps += 1
end

# A part a once makes, whose field holds nil first.
class LazySub
  def initialize = @n = nil
  attr_accessor :n
end

# `@x ||= ...` made once, held to Ruby's own answers: @x is nil until the pass the line first runs, and keeps
# what the first to run gave. Each case carries every pass's answer in its numbers.
class TestMakeOnce < Minitest::Test
  include RubyAnswers

  # --- nil until it runs ---

  def test_a_field_is_nil_until_its_make_once_runs_where_its_class_has_a_room
    agrees("@o ||= LazyFoe.new(3) if k > 3, beside another kept in a place", reads: %i[m], passes: 7, on: COMPILER) do
      part = LazyPart.new
      q = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        q = LazyFoe.new(k) if k == 2
        part.make_foe if k > 4
        @o ||= LazyFoe.new(3) if k > 3
        m = (m * 3) + (@o ? 1 : 2) + (q ? 10 : 20)
        m += part.foe.nil? ? 100 : 200
        m += part.foe&.x || 5
        m += (part.foe || part.own).x
        m += part.foe == q ? 1 : 2
      end
    end
  end

  def test_what_a_make_once_set_is_passed_into_other_places
    agrees("@o = @mk, x = @mk if k > 1, a parameter and a member", reads: %i[m], passes: 8, on: COMPILER) do
      part = LazyPart.new
      @o = nil
      @p = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        part.make_foe if k > 3
        @o = part.foe
        m = (m * 3) + (@o ? 1 : 2)
        x = nil
        x = part.foe if k > 1
        m += x ? 10 : 20
        y = k > 2 ? part.foe : part.own
        m += y&.x || 30
        @p, z = part.foe, 1
        m += (@p.nil? ? 100 : 200) + z
        m += part.first_number(part.foe ? 4 : 9)
        m = m % 100_003
      end
    end
  end

  def test_a_call_on_a_field_no_make_once_has_set_yet_stops_with_rubys_words
    stops("part.make_foe if k > 2; part.foe.x", /undefined method 'x' for nil \(NoMethodError\)/, passes: 2, on: COMPILER) do
      part = LazyPart.new
      k = 0
      m = 0
      game_loop do
        k += 1
        part.make_foe if k > 2
        m += part.foe.x
      end
    end
  end

  # --- two lines, or one with two right sides ---

  def test_the_first_of_two_lines_to_run_sets_the_field
    agrees("@n ||= 5 if k > 2; @n ||= 7", reads: %i[m], passes: 6, on: COMPILER) do
      one = LazyPart.new
      two = LazyPart.new
      foe = LazyFoe.new(5)
      other = LazyFoe.new(7)
      k = 0
      m = 0
      func(:late) { m += one.five }
      func(:first) { m += one.six }
      game_loop do
        k += 1
        @n ||= 5 if k > 2
        @n ||= 7
        m = (m * 3) + @n
        m += (k > 2 ? (@o ||= LazyFoe.new(5)) : (@o ||= LazyFoe.new(6))).x
        @f ||= foe if k > 2
        @f ||= other
        m += @f == other ? 1 : 2
        call :late if k > 2
        call :first
        m += k > 3 ? two.five : two.six
        m = m % 100_003
      end
    end
  end

  def test_one_line_reached_with_two_values_keeps_the_first_to_run
    agrees("first_number from two callers, and from a loop", reads: %i[m], passes: 6, on: COMPILER) do
      one = LazyPart.new
      two = LazyPart.new
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) + (k > 2 ? one.first_number(4) : one.first_number(5))
        [4, 5].each { |i| m += two.first_number(i) if i == 5 || k > 2 }
        3.times { |i| m += once { i } if i == 2 || k > 2 }
        x = 4
        m += (@q ||= x) if k > 2
        x = 5
        m += (@q ||= x)
        m = m % 100_003
      end
    end
  end

  # --- one that reads another ---

  def test_a_make_once_and_a_once_that_read_a_field_another_sets
    agrees("@mk ||= 4 if k > 3; @bx ||= (@mk ? 4 : 5)", reads: %i[m], passes: 7, on: COMPILER) do
      part = LazyPart.new
      other = LazyPart.new
      third = LazyPart.new
      fourth = LazyPart.new
      k = 0
      m = 0
      func(:ask) { m += once { other.number || 8 } }
      game_loop do
        k += 1
        @mk ||= 4 if k > 3
        @bx ||= (@mk ? 4 : 5)
        @by ||= @mk || 6
        m = (m * 3) + @bx + @by
        part.five if k > 2
        m += part.worked
        other.five if k > 2
        call :ask
        third.five if k > 4
        m += third.worked_by_reader
        fourth.five if k > 1
        m += once { fourth.number || 8 }
        m = m % 100_003
      end
    end
  end

  # What the line gives is worked out from the field it reads, set on one path to it and not on the other.
  def test_a_make_once_reached_after_the_field_it_reads_is_set_and_before
    agrees("if k > 4 then part.five; part.worked else part.worked end", reads: %i[m], passes: 7, on: COMPILER) do
      part = LazyPart.new
      k = 0
      m = 0
      game_loop do
        k += 1
        if k > 4
          part.five
          m = (m * 3) + part.worked + part.worked_by_reader
        else
          m = (m * 3) + part.worked + part.worked_by_reader
        end
      end
    end
  end

  # --- what stays one part made while building ---

  # Two lines written alike give the same part whichever runs first. The part holds the game, which no room
  # holds, so it is one made while building.
  def test_one_part_made_by_lines_written_alike_in_two_routines
    agrees("f = (@field ||= LazyField.new(self)) in two funcs", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      func(:one) do
        f = (@field ||= LazyField.new(self))
        f.step
        m += f.steps
      end
      func(:two) do
        f = (@field ||= LazyField.new(self))
        f.step
        m += f.steps * 2
      end
      game_loop do
        k += 1
        k.odd? ? call(:one) : call(:two)
      end
    end
  end

  # A `func` whose every call is after the make-once, through another `func` too, reads a part that is made.
  def test_a_routine_called_only_after_the_make_once_reads_its_part
    agrees("@field ||= LazyField.new(self); call :shown", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      func(:shown) { call :deep }
      func(:deep) { m += @field.steps }
      game_loop do
        k += 1
        if k > 2
          @field ||= LazyField.new(self)
          @field.step
          call :shown
        end
        m *= 2
      end
    end
  end

  def test_a_routine_also_called_before_the_make_once_reads_nil
    agrees("call :deep if k == 2, before @foe ||= on another path", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      func(:shown) { call :deep }
      func(:deep) { m += @foe ? 1 : 2 }
      game_loop do
        k += 1
        if k > 3
          @foe ||= LazyFoe.new(3)
          call :shown
        end
        call :deep if k == 2
        m *= 3
      end
    end
  end

  # --- a field of a part a once made ---

  def test_a_field_that_starts_nil_of_a_part_a_once_makes
    agrees("b = once { LazySub.new }; b.n = k if k > 2", reads: %i[m], passes: 5, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        b = once { LazySub.new }
        b.n = k > 2 ? k : nil
        m = (m * 3) + (b.n || 9)
      end
    end
  end

  # --- how many times the game is built ---

  # One build finds every field that is shared, however many there are.
  def test_fields_read_before_their_make_onces_cost_builds_once
    one = builds_of do |builds|
      builds << :built
      k = 0
      m = 0
      game_loop do
        k += 1
        m += @f0 || 1
        @f0 ||= 0 if k > 2
      end
    end
    twenty = builds_of do |builds|
      builds << :built
      k = 0
      m = 0
      game_loop do
        k += 1
        m += @f0 || 1
        @f0 ||= 0 if k > 2
        m += @f1 || 1
        @f1 ||= 1 if k > 2
        m += @f2 || 1
        @f2 ||= 2 if k > 2
        m += @f3 || 1
        @f3 ||= 3 if k > 2
        m += @f4 || 1
        @f4 ||= 4 if k > 2
        m += @f5 || 1
        @f5 ||= 5 if k > 2
        m += @f6 || 1
        @f6 ||= 6 if k > 2
        m += @f7 || 1
        @f7 ||= 7 if k > 2
        m += @f8 || 1
        @f8 ||= 8 if k > 2
        m += @f9 || 1
        @f9 ||= 9 if k > 2
        m += @f10 || 1
        @f10 ||= 10 if k > 2
        m += @f11 || 1
        @f11 ||= 11 if k > 2
        m += @f12 || 1
        @f12 ||= 12 if k > 2
        m += @f13 || 1
        @f13 ||= 13 if k > 2
        m += @f14 || 1
        @f14 ||= 14 if k > 2
        m += @f15 || 1
        @f15 ||= 15 if k > 2
        m += @f16 || 1
        @f16 ||= 16 if k > 2
        m += @f17 || 1
        @f17 ||= 17 if k > 2
        m += @f18 || 1
        @f18 ||= 18 if k > 2
        m += @f19 || 1
        @f19 ||= 19 if k > 2
      end
    end

    assert_operator one, :>, 1, "the game was not built again, so nothing was found"
    assert_operator twenty, :<=, one
  end

  # How many times the game is built, its setup run with an Array to note each in.
  private def builds_of(&game)
    builds = []
    noted = proc { instance_exec(builds, &game) }
    built_program(:compiled, &noted)
    builds.size
  end

  private def answer_parts = [*super, "LazyFoe", "LazyPart", "LazyField", "LazySub"]
end
