# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The bit tests (`anybits?`, `allbits?`, `nobits?`) and the other whole-number questions on a number
# the compiler knows when it builds, such as the place an Array's item is at as a loop hands it out:
# the game answers as Ruby does (RubyAnswers).
class TestIndexBitTests < Minitest::Test
  include RubyAnswers

  def test_bit_tests_of_the_place_each_with_index_hands_out
    agrees("each_with_index, index.anybits?/allbits?/nobits?", reads: %i[m], passes: 5, on: COMPILER) do
      xs = Array.new(4, 0)
      m = 0
      game_loop do
        xs.each_with_index do |item, i|
          m += (i.anybits?(2) ? 1 : 0) + (i.allbits?(3) ? 10 : 0) + (i.nobits?(1) ? 100 : 0) + item
        end
      end
    end
  end

  # The speech-box shape: an Array of sprites made in setup, each placed by a bit of its own place.
  def test_a_sprite_is_placed_by_a_bit_of_its_place_in_the_array
    corners = nil
    player = played_game(2, :compiled) do
      screen :tiled
      image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
      corners = Array.new(4) { sprite(:dot, at: [0, 0]) }
      @corners = corners
      game_loop do
        @corners.each_with_index do |corner, place|
          corner.x = place.anybits?(1) ? 100 : 20
          corner.y = place.allbits?(3) ? 90 : 10
        end
      end
    end

    assert_equal([[20, 10], [100, 10], [20, 10], [100, 90]], corners.map { |corner| [player[corner.x.name], player[corner.y.name]] })
  end

  def test_bit_tests_of_each_kind_of_known_number
    agrees("each.with_index, times, upto, step, block param", reads: %i[m], passes: 5, on: COMPILER) do
      xs = Array.new(4, 0)
      m = 0
      game_loop do
        xs.each.with_index { |_, i| m += i.anybits?(1) ? 1 : 2 }
        4.times { |i| m += i.allbits?(2) ? 10 : 20 }
        0.upto(3) { |i| m += i.nobits?(1) ? 100 : 200 }
        3.downto(0) { |i| m += i.anybits?(2) ? 1000 : 2000 }
      end
    end
  end

  def test_other_whole_number_questions_of_a_known_number
    agrees("even?, odd?, zero?, abs, clamp, positive? of an index", reads: %i[m], passes: 5, on: COMPILER) do
      xs = Array.new(4, 0)
      m = 0
      game_loop do
        xs.each_with_index do |_, i|
          m += (i.even? ? 1 : 2) + (i.odd? ? 10 : 20) + (i.zero? ? 100 : 200) + (i - 2).abs + i.clamp(1, 2) + (i.positive? ? 1000 : 0)
        end
      end
    end
  end
  # A known number tested against a number the game works out has no known answer: Ruby's own bit test would
  # have to take the handle as its mask.
  def test_a_known_number_tested_against_a_played_mask
    agrees("5.anybits?(m)", reads: %i[n], passes: 6, on: COMPILER) do
      m = n = 0
      game_loop do
        m += 1
        n += 1 if 5.anybits?(m)
      end
    end
  end
end
