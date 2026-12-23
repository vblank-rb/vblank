# frozen_string_literal: true

require "first_color_solid_picture_games"

# `image ..., places:, colors: :list, first_color_solid: true` on the Game Boy Color: place 0 of the
# picture shows the list's first colour, as a background's does. A field and a bar of such pictures
# share one palette and agree at every step. The run holds the cartridge to the interpreter.
class TestImageFirstColorSolidOnTheColor < Minitest::Test
  include FirstColorSolidPictureGames

  def test_solid_pictures_show_place_zero_in_the_lists_first_color
    assert_shows(field_solid: true, bar_solid: true)
  end

  def test_pictures_not_told_show_the_backdrop_at_place_zero
    assert_shows(field_solid: false, bar_solid: false)
  end

  def test_a_solid_field_and_a_bar_not_told_each_show_their_own_place_zero
    assert_shows(field_solid: true, bar_solid: false)
  end

  def test_a_field_not_told_and_a_solid_bar_each_show_their_own_place_zero
    assert_shows(field_solid: false, bar_solid: true)
  end

  # The field's tiles are solid ones and, when +mixed+, plain ones beside them, all from the one
  # list :sea. The colors its step shows are the list's own, then STEPS.
  private def field_of_one_list(mixed:, &each_pass)
    compiled_game("Solid pictures of one list") do
      screen :tiled
      colors :sea, OWN
      STEPS.each_with_index { |step, at| colors :"step#{at}", step }
      image :water, width: 8, height: 8, places: PLACES, colors: :sea, first_color_solid: true
      image :plain, width: 8, height: 8, places: PLACES, colors: :sea
      tiles :ground, "#" => :water, "." => (mixed ? :plain : :water)
      field = background :field, tiles: :ground, map: Array.new(32) { "#." * 16 }
      step = var :step, 0
      game_loop do
        instance_exec(field, step, &each_pass)
        wait_vblank
        step = (step + 1) % 3
      end
    end
  end

  private def assert_shows_each_step(program, mixed:)
    (2..8).each do |frames|
      screen = game_player.run(program, frames: frames).screen
      tiles = [0, 8].map { |left| (0...8).map { |x| screen.pixel(left + x, 1) } }
      expected = [OWN, *STEPS].map do |colors|
        [place_row(colors), place_row(mixed ? [:black, *colors.drop(1)] : colors)]
      end

      assert_includes expected, tiles, "after #{frames} frames"
    end
  end

  def test_solid_pictures_follow_the_list_they_are_drawn_from
    [false, true].each do |mixed|
      program = field_of_one_list(mixed: mixed) do |field, step|
        field.draw_with({ sea: :sea })
        recolor :sea, %i[step0 step1], showing: step
      end

      assert_shows_each_step(program, mixed: mixed)
    end
  end

  def test_solid_and_plain_pictures_of_one_list_change_together_with_draw_with
    program = field_of_one_list(mixed: true) { |field, step| field.draw_with({ sea: %i[step0 step1] }, showing: step) }

    assert_shows_each_step(program, mixed: true)
  end

  def test_solid_and_plain_pictures_of_one_list_take_one_list_name_in_draw_with
    program = field_of_one_list(mixed: true) { |field, step| field.draw_with %i[step0 step1], showing: step }

    assert_shows_each_step(program, mixed: true)
  end

  private def assert_shows(field_solid:, bar_solid:)
    program = solid_picture_game(field_solid: field_solid, bar_solid: bar_solid)
    (2..8).each do |frames|
      field, bar = tiles_shown(program, frames)
      shown = [OWN, *STEPS]
      expected = shown.map do |colors|
        [field_solid, bar_solid].map { |solid| place_row(solid ? colors : [:black, *colors.drop(1)]) }
      end

      assert_includes expected, [field, bar], "after #{frames} frames"
    end
  end
end
