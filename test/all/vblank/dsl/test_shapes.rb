# frozen_string_literal: true

require "test_helper"

# The friendly errors of the shapes a place's block names: `box`, `disc` and `ball`. What they
# draw is in test/console/gba/vblank/dsl/test_shapes_on_the_advance.rb.
class TestShapes < Minitest::Test
  private def build(&shape)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap, tear_free: true
      image :wall, width: 2, height: 2, data: [:red] * 4
      place(:room, &shape)
    end
    b.finalize_program
    b.program
  end

  private def refusal(&shape) = assert_raises(ArgumentError) { build(&shape) }.message

  def test_a_shape_with_no_size_is_refused
    assert_match(/disc with radius: 0\b/, refusal { disc radius: 0, height: 1, color: :red })
    assert_match(/disc with height: -1/, refusal { disc radius: 1, height: -1, color: :red })
    assert_match(/ball with radius: 0\b/, refusal { ball radius: 0, color: :red })
    assert_match(/box with size: \[1, 0, 1\]/, refusal { box size: [1, 0, 1], color: :red })
    assert_match(/box with size: \[1, 1\]/, refusal { box size: [1, 1], color: :red })
  end

  def test_a_shape_with_too_few_or_too_many_sides_is_refused
    [2, 65, 8.5].each do |sides|
      message = refusal { disc radius: 1, height: 1, sides: sides, color: :red }

      assert_match(/sides: #{Regexp.escape(sides.to_s)}/, message)
      assert_match(/from 3 to 64/, message)
    end
    assert_match(/from 3 to 64/, refusal { ball radius: 1, sides: 2, color: :red })
  end

  def test_a_shape_at_a_spot_that_is_not_three_numbers_is_refused
    assert_match(/box with at: \[1, 2\]/, refusal { box size: 1, at: [1, 2], color: :red })
  end

  def test_a_shape_that_reaches_past_a_place_is_refused
    message = refusal { ball radius: 10, at: [8185, 0, 0], color: :red }

    assert_match(/a point of a ball/, message)
    assert_match(/-8191 to 8191/, message)
  end

  def test_a_shape_with_neither_a_color_nor_a_picture_is_refused
    assert_match(/box with no color: and no picture:/, refusal { box size: 1 })
    assert_match(/disc with no color: and no picture:/, refusal { disc radius: 1, height: 1 })
    assert_match(/ball with no color:/, refusal { ball radius: 1 })
  end

  def test_a_box_with_both_a_color_and_a_picture_is_refused
    assert_match(/color: and picture:/, refusal { box size: 1, color: :red, picture: :wall })
  end

  def test_a_ball_with_a_picture_is_refused
    assert_match(/A ball has one color/, refusal { ball radius: 1, picture: :wall })
  end

  def test_a_shape_whose_picture_is_not_declared_is_refused
    assert_match(/a face of a box with the picture :nothing/, refusal { box size: 1, picture: :nothing })
  end

  # A place too big for the console's memory is told to use fewer sides.
  def test_a_place_with_too_many_points_for_the_memory_says_how_to_make_it_smaller
    errors = StringIO.new
    assert_raises(VBlank::BuildError) do
      VBlank.build("BIG", console: :gba, out: StringIO.new, err: errors) do
        screen :bitmap, tear_free: true
        place(:room) { 8.times { |k| ball radius: 1, at: [k * 3, 0, 20], sides: 64, color: :red } }
        eye = viewer :eye, at: [0.0, 0.0, 0.0]
        game_loop { draw_place :room, seen_by: eye }
      end
    end

    assert_match(/fewer `sides:`/, errors.string)
  end
end
