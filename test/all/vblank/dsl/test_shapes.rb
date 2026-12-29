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

  def test_a_lit_that_is_not_true_or_false_is_refused
    assert_match(/lit: :no/, refusal { box size: 1, color: :red, lit: :no })
  end

  def test_a_lit_that_is_a_test_the_game_works_out_is_refused_as_the_other_options_are
    lines = { "box" => ->(on) { box size: 1, color: :red, lit: on },
              "disc" => ->(on) { disc radius: 1, height: 1, color: :red, lit: on },
              "ball" => ->(on) { ball radius: 1, color: :red, lit: on } }

    lines.each do |verb, line|
      b = VBlank::Builder.new
      on = b.var(:n, 0) > 3
      message = assert_raises(ArgumentError) { b.place(:room) { instance_exec(on, &line) } }.message

      assert_match(/`#{verb}` takes `lit:` as true or false.*a test the game works out/, message)
    end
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

  # A screen given `colors:` shows only those, and a lit shape draws its color darker too.
  def test_a_color_the_light_of_a_shape_made_is_named_as_such_with_the_ways_out
    error = assert_raises(VBlank::BuildError) { box_on_given_colors(lit: true) }

    assert_match(/made by the light of a shape/, error.message)
    assert_match(/`lit: false`, or use a screen without `colors:`/, error.message)
    refute_match(/on a face of a place/, error.message)
    assert_equal 1, error.message.scan("To fix this").size
    refute_match(/Add (it|them) to that list/, error.message)
    assert box_on_given_colors(lit: false)
  end

  # Where a color the game wrote is missing too, the one way out covers both.
  def test_a_color_of_the_games_own_missing_beside_a_lights_is_told_with_one_way_out
    error = assert_raises(VBlank::BuildError) { box_on_given_colors(lit: true, colors: %i[black]) }

    assert_equal 1, error.message.scan("To fix this").size
    assert_match(/screen without `colors:`, or give the shape `lit: false` and add the other colors/, error.message)
  end

  # The light of a turned shape draws each of its colors darker, which can take more colors than
  # a screen has where the shapes as drawn take few.
  def test_more_colors_than_the_screen_has_because_of_light_names_the_light_and_the_ways_out
    error = assert_raises(VBlank::BuildError) { turned_boxes_of_forty_colors(lit: true) }

    assert_match(/The light on shapes, which `sunlight` sets, makes 2\d\d of them/, error.message)
    assert_match(/give shapes `lit: false`, or use fewer colors/, error.message)
    assert_match(/`lit: false` on a `draw_place` line with `facing:` takes away only those/, error.message)
    refute_match(/switch to the single-buffered screen/, error.message)
    assert turned_boxes_of_forty_colors(lit: false)
  end

  # Shapes that are never turned take their colors as the place is declared, so only the shape's own
  # `lit:` takes them away.
  def test_too_many_colors_from_shapes_that_are_not_turned_offers_no_draw_place_setting
    error = assert_raises(VBlank::BuildError) { still_boxes_of_sixty_four_colors(lit: true) }

    assert_match(/The light on shapes, which `sunlight` sets, makes \d+ of them/, error.message)
    assert_match(/give shapes `lit: false`, or use fewer colors/, error.message)
    refute_match(/draw_place|facing/, error.message)
    assert still_boxes_of_sixty_four_colors(lit: false)
  end

  private def still_boxes_of_sixty_four_colors(lit:)
    VBlank.build("STILL", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap, tear_free: true
      place(:room) do
        64.times do |k|
          color = rgb(31 - ((k % 8) * 3), 31 - ((k / 8) * 3), (k * 7) % 32)
          box size: 0.3, at: [(k % 8) - 3.5, (k / 8) - 3.5, 0.0], color: color, lit: lit
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, -8.0]
      game_loop { draw_place :room, seen_by: eye }
    end
  end

  private def turned_boxes_of_forty_colors(lit:)
    VBlank.build("FORTY", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap, tear_free: true
      place(:room) do
        40.times do |k|
          color = rgb(31 - ((k % 8) * 3), 31 - ((k / 8) * 5), (k * 7) % 32)
          box size: 0.3, at: [(k % 8) - 4.0, (k / 8) - 2.5, 0.0], color: color
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, -8.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      game_loop { draw_place :room, seen_by: eye, facing: spin.facing, lit: lit }
    end
  end

  private def box_on_given_colors(lit:, colors: %i[black red])
    VBlank.build("GIVEN", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap, tear_free: true, colors: colors
      place(:room) { box size: 1, color: :red, lit: lit }
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop { draw_place :room, seen_by: eye }
    end
  end
end
