# frozen_string_literal: true

require "test_helper"

# What `sunlight` refuses. What it draws is in test/shape_games.rb (ShapeGames::SunlightTests),
# played by each console that draws a place.
class TestSunlight < Minitest::Test
  def test_a_second_light_is_refused
    assert_refused(/a game has one light/i) do
      sunlight from: [0, 1, 0]
      sunlight color: :yellow
    end
  end

  def test_a_light_after_a_place_is_refused
    assert_refused(/before the first `place`/) do
      place(:thing) { box size: 1.0, color: :white }
      sunlight color: :yellow
    end
  end

  def test_a_light_from_nowhere_is_refused
    assert_refused(/points nowhere/) { sunlight from: [0, 0, 0] }
  end

  def test_a_light_from_something_that_is_not_three_numbers_is_refused
    assert_refused(/three numbers/) { sunlight from: :left }
    assert_refused(/three numbers/) { sunlight from: [1, 2] }
    assert_refused(/the game works out/) { sunlight from: [var(:x, 1), 1, 0] }
  end

  def test_a_color_of_light_that_is_no_color_is_refused
    assert_refused(/sunlight color: :blurple is not a color/) { sunlight color: :blurple }
    assert_refused(/sunlight everywhere: 3\.5 is not a color/) { sunlight everywhere: 3.5 }
  end

  def test_a_colored_light_on_a_shape_under_a_shading_is_refused
    assert_refused(/place :thing .* a gray/m) do
      sunlight color: :yellow
      shading :fade, colors: %i[white black], levels: [[0, 1]] * 4
      place(:thing, shading: :fade) { box size: 1.0, color: :white }
    end
  end

  private def assert_refused(phrase, &lines)
    error = assert_raises(ArgumentError) { VBlank::Builder.new.instance_eval(&lines) }

    assert_match(phrase, error.message)
  end
end
