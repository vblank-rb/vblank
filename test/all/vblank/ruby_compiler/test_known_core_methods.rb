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

# A part that Ruby's core methods ask: for a number, for how it compares, for what to add it to.
class KnownCoreAsked
  attr_reader :n, :step_by

  def initialize
    @n = 1
    @step_by = 2
  end

  def step = @n += 1
  def to_int = @n
  def to_str = "a" * @n
  def coerce(other) = [other, @n]
  def ==(other) = @n == other
end

# The same, answered from a number the game never changes.
class KnownCoreFixed
  def initialize = @n = 2
  def to_int = @n
  def coerce(other) = [other, @n]
  def ==(other) = @n == other
end

# One whose method reads a part that a constant holds, and one that counts as it is asked.
class KnownCoreCell
  attr_accessor :n

  def initialize = @n = 1
end

class KnownCoreCounter
  def initialize(cell) = @cell = cell
  def coerce(other) = [other, @cell.n += 1]
end

class KnownCoreByReader
  attr_reader :to_int

  def initialize = @to_int = 1
  def step = @to_int += 1
end

class KnownCoreByMaker
  attr_reader :to_int

  def size = @to_int ||= 4
end

# Core methods of values known while building (RubyCompiler::CoreEffects): run while building, so
# the cartridge holds the answer. And the ways of writing such values and handing them on: a splat,
# text with a known value in it, a keyword with a String for its name.
class TestKnownCoreMethods < Minitest::Test
  include RubyAnswers

  # Arrays of words known while building are Ruby's, and Ruby's set questions of two of them are answered as it
  # answers them: which items are in both, in one, or in the first alone.
  def test_the_set_questions_of_known_arrays
    agrees("known & | - uniq", reads: %i[both either only], passes: 2, on: COMPILER) do
      a = [1, 2, 3, 3]
      b = [3, 4, 2]
      both = 0
      either = 0
      only = 0
      game_loop do
        both += (a & b).sum
        either += (a | b).size
        only += (a - b).sum + a.uniq.size
      end
    end
  end

# `Array(x)` of what is known while building: nil is no items, an Array is itself, one word or number is the
# one item.
  def test_array_made_of_known_values
    agrees("known Array()", reads: %i[none many one word], passes: 2, on: COMPILER) do
      none = 0
      many = 0
      one = 0
      word = 0
      game_loop do
        none += Array(nil).size
        many += Array([4, 5, 6]).sum
        one += Array(7).first
        Array("ab").each { |each| word += each.size }
      end
    end
  end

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
    agrees("a played number", reads: %i[m n], passes: 3, on: COMPILER) { m = 0; n = 0; game_loop { m += 1; n += 1 if "n#{m}" == "n1" } }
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

  def test_a_rest_target_takes_what_is_left
    agrees("one, *rest", reads: %i[m], passes: 2, on: COMPILER) { m = 0; xs = [1, 2]; game_loop { one, *rest = xs; m += one + rest.size } }
  end

  def test_an_array_the_game_changes_taken_apart_is_refused
    refused("a, b = changed", /`one, two = xs`/, on: :compiled) { m = 0; xs = [1, 2]; game_loop { m += 1; xs[0] = m; one, two = xs; m += one + two } }
  end

  # Each asks the part a question that its own method answers, with a number the game changes.
  ASKED = {
    "a count" => proc { a = KnownCoreAsked.new; m = 0; game_loop { a.step; m = [1, 2, 3, 4].first(a).size } },
    "a shift" => proc { a = KnownCoreAsked.new; m = 0; game_loop { a.step; m = 1 << a } },
    "a sum" => proc { a = KnownCoreAsked.new; m = 0; game_loop { a.step; m = 1 + a } },
    "text made longer" => proc { a = KnownCoreAsked.new; m = 0; game_loop { a.step; m = ("a" * a).size } },
    "text joined" => proc { a = KnownCoreAsked.new; m = 0; game_loop { a.step; m = ("b" + a).size } },
    "an item looked for" => proc { a = KnownCoreAsked.new; m = 0; game_loop { a.step; m = [2].include?(a) ? 5 : 6 } },
    "a place looked for" => proc { a = KnownCoreAsked.new; m = 0; game_loop { a.step; m = [3, 2].index(a) || 7 } },
    "a Range" => proc { a = KnownCoreAsked.new; m = 0; game_loop { a.step; m = (1..3).cover?(a) ? 5 : 6 } },
    "a reader's answer" => proc { a = KnownCoreByReader.new; m = 0; game_loop { a.step; m = [1, 2, 3, 4].first(a).size } },
    "changed below" => proc { a = KnownCoreAsked.new; m = 0; game_loop { m = 1 + a; a.step } },
    "changed as it is asked" => proc { c = KnownCoreCell.new; a = KnownCoreCounter.new(c); m = 0; game_loop { m += 1 + a } }
  }.freeze

  ASKED.each do |name, game|
    define_method(:"test_a_core_method_that_asks_a_part_#{name.tr(' ', '_')}_is_refused") do
      refused(name, /handed a KnownCore(Asked|Counter|ByReader), whose own method answers/, on: :compiled, &game)
    end
  end

  # A number no line changes is asked while building, as the same line is above the game block.
  def test_a_core_method_that_asks_a_part_nothing_changes
    agrees("1 + fixed and its relatives", reads: %i[m n], passes: 3, on: COMPILER) do
      fixed = KnownCoreFixed.new
      other = KnownCorePart.new
      asked = KnownCoreAsked.new
      m = 0
      n = 0
      game_loop do
        asked.step
        m += 1 + fixed + [1, 2, 3].first(fixed).size + ([2].include?(fixed) ? 5 : 6) + (1 << fixed)
        n = (2 == asked ? 10 : 20) + (3 == other ? 1 : 2) + (3.equal?(asked) ? 1 : 2) + (3.is_a?(KnownCoreAsked) ? 1 : 2) + ([1].include?(other) ? 1 : 2)
      end
    end
  end

  # A make-once sets the field its method reads: refused, and never worked out as if it ran first.
  def test_a_core_method_that_asks_a_part_for_what_a_make_once_sets
    refused("[1, 2].first(maker)", /handed a KnownCoreByMaker, whose own method answers/, on: :compiled) do
      maker = KnownCoreByMaker.new
      m = 0
      k = 0
      game_loop do
        k += 1
        m = [1, 2, 3, 4, 5].first(maker).size if k > 2
        maker.size
      end
    end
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
