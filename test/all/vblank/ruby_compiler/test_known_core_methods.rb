# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A value with a Range and an Array known while building.
KnownCoreLayout = Data.define(:width) do
  def floor_x = (8..(width - 8))
  def start = [width / 2, 24]
end

# A part that takes positions and names.
class KnownCorePart
  def initialize = @x = @y = 0
  attr_reader :y
  attr_accessor :x

  def move_to(x, y)
    @x = x
    @y = y
  end
end

# Core methods of values known while building (RubyCompiler::CoreEffects): run while building, so
# the cartridge holds the answer. And the ways of writing such values and handing them on: a splat,
# text with a known value in it, a keyword with a String for its name.
class TestKnownCoreMethods < Minitest::Test
  include RubyAnswers

  def test_a_range
    agrees("known Range", reads: %i[m n k], on: COMPILER) do
      layout = KnownCoreLayout.new(100)
      m = 0
      n = 0
      k = 0
      game_loop do
        m += layout.floor_x.min + layout.floor_x.max + layout.floor_x.begin + (1...4).end
        n += 1 if (1...4).include?(4) # rubocop:disable Performance/RangeInclude -- the method tried
        n += 10 if (1..4).cover?(4) && (2..3).member?(3) && (1..9) === 3 # rubocop:disable Style/CaseEquality, Performance/RangeInclude -- the methods tried
        k += (1...9).size + (1..9).count + (1..4).sum + (3..5).first + (3..5).last
        k += 1000 if (1..2).is_a?(Range) && !(1..2).nil?
        k += 100 if (1...9).exclude_end? && (1..2) == (1..2) && (1..2).eql?(1..2)
      end
    end
  end

  # `min` of an empty Range is nil, and an endless one has no `max`.
  def test_a_range_with_no_answer
    agrees("empty Range", reads: %i[m], on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        m += 10 if (5..1).min.nil?
      end
    end
    stops("endless Range", /cannot get the maximum of endless range|RangeError/, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        m = (1..).max if m > 1
      end
    end
  end

  # A Range of no whole numbers is left alone: its count may never end.
  def test_a_range_of_other_ends_is_refused
    refused("endless count", /`count` on Range cannot/, on: :compiled) { m = 0; game_loop { m = (1..).count } }
    refused("a..e", /`min` on Range cannot/, on: :compiled) { m = 0; game_loop { m += 1; m += 1 if ("a".."e").min == "a" } }
  end

  def test_numbers
    agrees("known numbers", reads: %i[m n], on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        m += 7.5.ceil + 7.5.floor + -7.5.to_i + 2.5.round + -7.5.truncate + 3.to_f.to_i
        n += 5.succ + 5.pred + 12.gcd(18) + 4.lcm(6) + 5.bit_length + 7.pow(2) + 9.to_i
      end
    end
  end

  def test_text
    agrees("known text", reads: %i[m n], on: COMPILER) do
      m = 0
      n = 0
      name = "ab"
      game_loop do
        m += ("#\n" * 8).size + (name + "cd").length + name.upcase.size
        m += 100 if name.upcase == "AB" && :a.to_s == "a" && "a".to_sym == :a && 5.to_s == "5"
        n += 1 if name.include?("b") && name.start_with?("a") && !name.empty? && "Z".ord == 90
      end
    end
  end

  def test_text_with_a_known_value_in_it
    agrees("known interpolation", reads: %i[m], on: COMPILER) do
      m = 0
      number = 4
      @word = "w"
      game_loop do
        m += 1000 if "a#@word" == "aw" # rubocop:disable Style/VariableInterpolation -- the spelling tried
        m += 1 if "n#{number}#{:x}#{nil}#{}" == "n4x"
        m += 10 if :"n#{number}" == :n4
        m += 100 if <<~ART == "..\n##\n"
          ..
          ##
        ART
      end
    end
  end

  # A game's own `to_s` would be per-frame code.
  def test_text_with_another_value_in_it_is_refused
    refused("a played number", /A String with an Integer the game works out in it/, on: :compiled) { m = 0; n = 0; game_loop { m += 1; n += 1 if "n#{m}" == "n1" } }
    refused("a Range", /A String with a Range in it/, on: :compiled) { m = 0; game_loop { m += 1 if "#{1..2}" == "1..2" } } # rubocop:disable Style/RedundantInterpolation -- what is refused
  end

  def test_a_splat
    agrees("a splat", reads: %i[m n], passes: 3, on: COMPILER) do
      layout = KnownCoreLayout.new(100)
      part = KnownCorePart.new
      m = 0
      n = 0
      game_loop do
        m += 1
        part.move_to(*layout.start) if m == 1
        part.move_to(*[m, m + 1], *nil) if m > 1
        m += 1 if m == 2
        n = (n * 100) + part.x + part.y
      end
    end
  end

  # Each item is as it was when Ruby made the Array.
  def test_a_splat_of_numbers_that_change_in_the_call
    agrees("a splat, then a change", reads: %i[m n], passes: 3, on: COMPILER) do
      part = KnownCorePart.new
      m = 0
      n = 0
      game_loop do
        spot = [m, m + 1]
        m += 5
        part.move_to(*spot)
        n = (n * 100) + part.x + part.y
      end
    end
  end

  def test_a_splat_of_what_is_no_array_is_refused
    refused("*number", /`\*m`/, on: :compiled) { part = KnownCorePart.new; m = 0; game_loop { m += 1; part.move_to(*m, 1) } }
  end

  # An Array is taken apart into names: nil for an item it has not.
  def test_an_array_taken_apart
    agrees("a, b = known", reads: %i[m n], passes: 4, on: COMPILER) do
      layout = KnownCoreLayout.new(100)
      spots = [[1, 2], [3, 4, 5], [6]].freeze
      part = KnownCorePart.new
      m = 0
      n = 0
      game_loop do
        col, row = layout.start
        spots.each do |spot|
          one, two = spot
          n += one
          n += 100 if two.nil?
        end
        pair = [m, m + 1]
        m += 5
        before, after = pair
        part.x, n = pair if m > 10
        m += col + row + before + after
      end
    end
  end

  def test_names_and_the_rest_are_refused
    refused("one, *rest", /`one, \*rest = xs`/, on: :compiled) { m = 0; xs = [1, 2]; game_loop { one, *rest = xs; m += one + rest.size } }
  end

  def test_an_array_the_game_changes_taken_apart_is_refused
    refused("a, b = changed", /`one, two = xs`/, on: :compiled) { m = 0; xs = [1, 2]; game_loop { m += 1; xs[0] = m; one, two = xs; m += one + two } }
  end

  # A String is a keyword's name in an image's letters.
  def test_a_keyword_named_by_a_string
    game = VBlank.game("LETTERS", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      game_loop do
        tiles :backdrop, "#" => :dark
      end
    end

    error = assert_raises(ArgumentError) { game.program }
    assert_match(/there is no image named :dark|:dark/, error.message)
  end
end
