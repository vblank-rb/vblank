# frozen_string_literal: true

require "test_helper"
require "stringio"

# A dot that starts at a whole number.
HalfStepDot = Struct.new(:x, :y)

# A field that starts whole and is given a fraction holds no true or false, so the build does not
# warn that a sum of it can stop the game for one.
class TestFractionIntoWholeWarnings < Minitest::Test
  private def warnings(&game)
    out = StringIO.new
    VBlank.build("HALF", console: game_console, out: out, err: out) do
      screen :bitmap
      instance_exec(&game)
    end
    out.string
  end

  def test_a_fraction_added_to_a_whole_field_warns_of_nothing
    said = warnings do
      dots = Array.new(capacity: 4)
      dots << HalfStepDot.new(1, 2)
      at = 0
      game_loop do
        dots.each do |dot|
          dot.x += 0.5
          at = dot.x
        end
        draw_rect_at at.floor, 2, 4, 4, :red
      end
    end

    refute_match(/true or false/, said)
  end

  def test_a_sum_of_a_place_that_is_given_true_is_still_warned_of
    said = warnings do
      seen = 1
      game_loop do
        seen = true if pressed(:a)
        seen = 0.5 if pressed(:b)
        draw_rect_at 2, 2, 4, 4, :red if seen + 1 > 1
      end
    end

    assert_match(/undefined method '\+' for true or false/, said)
  end
end
