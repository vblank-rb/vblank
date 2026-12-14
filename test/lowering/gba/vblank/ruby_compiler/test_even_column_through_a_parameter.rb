# frozen_string_literal: true

require "test_helper"

# A part that draws a number at the column its caller gives, as a port's lettering class does.
class ColumnLettering
  def initialize(build) = @b = build

  def figure(value, x, y) = @b.draw_number(value, x, y, digits: 2, font: :numerals)
end

# A column the game works out as `pairs * -2 + 40` is even whatever `pairs` holds, and stays
# provably even when it goes into a method as a parameter, so the tear-free screen can draw a
# number in pictures at it.
class TestEvenColumnThroughAParameter < Minitest::Test
  private def build(column_odd:)
    VBlank.build("EVENCOLUMN", console: :gba, plain_ruby: :compiled) do
      screen :bitmap, tear_free: true
      font :numerals, pictures: ("0".."9").to_h { |d|
        image :"num_#{d}", width: 4, height: 6, data: Array.new(24, :red)
        [d, :"num_#{d}"]
      }
      lettering = ColumnLettering.new(self)
      pairs = 0
      score = 47
      game_loop do
        pairs += 1
        lettering.figure(score, (pairs * -2) + (column_odd ? 41 : 40), 40)
      end
    end
  end

  def test_a_column_that_is_even_whatever_the_game_holds_builds_through_a_parameter
    assert build(column_odd: false)
  end

  def test_a_column_that_can_be_odd_is_refused_through_a_parameter
    error = assert_raises(VBlank::IR::Backends::GBA::LoweringError) { build(column_odd: true) }

    assert_includes error.message, "even column"
  end
end
