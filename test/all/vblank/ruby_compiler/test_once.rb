# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part for the tests below, made once and changed every pass.
class CompiledCounter
  def initialize(start = 0)
    @count = start
  end

  attr_reader :count

  def bump = @count += 1
end

# Parts made once in per-frame code on the plain Ruby compiler: `once { ... }`, and `@x ||= ...`
# on a place nothing else writes. The block or the right side runs as setup code the first time the
# build reaches the line, and every pass gets the same object back, as Ruby's own `@once[site] ||=`
# gives. A block that reads a value the game works out is refused for now.
class TestOnce < Minitest::Test
  include RubyAnswers

  def test_once_makes_a_part_one_time
    agrees("x = once { Counter.new }", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        counter = once { CompiledCounter.new }
        counter.bump
        m = counter.count
      end
    end
  end

  def test_once_reads_a_local_an_earlier_once_gave
    agrees("start = once { 10 }, once { Counter.new(start) }", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        start = once { 10 }
        counter = once { CompiledCounter.new(start) }
        counter.bump
        m = counter.count
      end
    end
  end

  def test_two_onces_make_two_parts
    agrees("two onces", reads: %i[m n], passes: 3, on: COMPILER) do
      m = n = 0
      game_loop do
        one = once { CompiledCounter.new }
        other = once { CompiledCounter.new(100) }
        one.bump
        m = one.count
        n = other.count
      end
    end
  end

  def test_an_instance_variable_or_write_makes_a_part_one_time
    agrees("@counter ||= Counter.new", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        counter = (@counter ||= CompiledCounter.new)
        counter.bump
        m = @counter.count
      end
    end
  end

  def test_a_once_that_reads_a_value_the_game_works_out_is_refused_for_now
    refused("once reading a played local", /`once` that reads `level`/, on: :compiled) do
      level = 1
      m = 0
      game_loop do
        level += 1
        counter = once { CompiledCounter.new(level) }
        m = counter.count
      end
    end
  end

  def test_a_once_that_changes_a_part_setup_made_is_refused_for_now
  refused("m = c.count, then once { c.bump }", /`once` that changes `c`, a part setup made/, on: :compiled) do
    c = CompiledCounter.new
    m = 0
    game_loop do
      m = c.count
      once { c.bump }
    end
  end
  refused("once { list << 1 }", /`once` that changes `list`/, on: :compiled) do
    list = []
    game_loop do
      once { list << 1 }
    end
  end
end

def test_a_once_that_draws_is_refused_for_now
    refused("once that draws", /`once` that changes the game/, on: :compiled) do
      game_loop do
        once { clear_screen(:black) }
      end
    end
  end
end
