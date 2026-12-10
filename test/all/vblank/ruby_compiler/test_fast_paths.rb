# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A game's own small value Struct that compares by its number.
CompiledRank = Struct.new(:value) do
  include Comparable

  def <=>(other) = value <=> other.value
end

# The constructs the games write by hand today, on the plain Ruby compiler: each answers as Ruby
# does, and costs what the console's own games pay for the job
# (docs/plain-ruby-compiler/prelude-and-fast-paths.md, "Fast paths come from what games write"):
# a clamp is one held number, `[a, b].max` builds no Array, and a test of bits is one mask.
class TestFastPaths < Minitest::Test
  include RubyAnswers

  def test_clamp_with_two_ends_a_range_or_one_end
    agrees("clamp spellings", reads: %i[a b c d e], passes: 4, on: COMPILER) do
      x = 5
      a = b = c = d = e = 0
      game_loop do
        x += 3
        a = x.clamp(0, 10)
        b = x.clamp(2..9)
        c = x.clamp(..9)
        d = x.clamp(12..)
        e = x.between?(8, 12) ? 1 : 0
      end
    end
  end

  def test_the_bigger_or_smaller_of_two_builds_no_array
    agrees("[a, b].max and min", reads: %i[m n], passes: 4, on: COMPILER) do
      x = 0
      m = n = 0
      game_loop do
        x += 2
        m = [x, 5].max
        n = [3, x, 6].min
      end
    end

    program = built_program(:compiled) do
      x = 0
      m = 0
      game_loop do
        x += 2
        m = [x, 5].max
      end
    end
    assert_empty program.walk.select { |node| node.kind.to_s.start_with?("list") }, "no list is made for [x, 5].max"
    assert_equal 1, program.walk.count { |node| node.kind == :clamped }, "[x, 5].max is one held number"
  end

  def test_tests_of_bits
    agrees("anybits?, allbits?, nobits?", reads: %i[m], passes: 8, on: COMPILER) do
      flags = 0
      m = 0
      game_loop do
        flags += 1
        m += 1 if flags.anybits?(0b101)
        m += 10 if flags.allbits?(0b011)
        m += 100 if flags.nobits?(0b110)
      end
    end
  end

  def test_comparable_on_a_game_struct
    agrees("rank < other", reads: %i[m], passes: 4, on: COMPILER) do
      mine = CompiledRank.new(0)
      theirs = CompiledRank.new(2)
      m = 0
      game_loop do
        mine.value += 1
        m += 1 if mine < theirs
        m += 10 if mine >= theirs
        m += 100 if mine == theirs
        m += 1000 if mine.between?(theirs, theirs)
      end
    end
  end
end
