# frozen_string_literal: true

require "test_helper"

# What `image ..., first_color_solid: true` refuses: a console that draws colour 0 of a background
# see-through, a sprite that shows such a picture, and settings it cannot read.
class TestImageFirstColorSolidRefusals < Minitest::Test
  LIST = %i[yellow red green blue].freeze

  private def build(console, list: LIST, shown_by_sprite: false, **settings)
    colors_of_list = list
    shows_sprite = shown_by_sprite
    given = { width: 8, height: 8, places: Array.new(64, 0), colors: :sea, first_color_solid: true }.merge(settings)
    program = VBlank.game("Solid", consoles: [console]) do
      screen :tiled
      colors :sea, colors_of_list
      image :water, **given.compact
      tiles :ground, "#" => :water
      background :field, tiles: :ground, map: ["#" * 32] * 32
      sprite :fish, at: [8, 8], image: :water if shows_sprite
      game_loop { wait_vblank }
    end.program(console: console)
    VBlank::IR::ProgramChecks.findings_for!(program).raise_on_error!
  end

  %i[gba snes genesis ps1].each do |console|
    define_method("test_a_#{console}_refuses_it_as_it_refuses_it_on_a_background") do
      error = assert_raises(VBlank::IR::Guardrails::ValidationError) { build(console) }

      assert_includes error.message, "first_color_solid: true"
      assert_includes error.message, VBlank::Console.described(console).title
    end
  end

  def test_a_sprite_that_shows_such_a_picture_is_refused
    error = assert_raises(ArgumentError) { build(:gbc, shown_by_sprite: true) }

    assert_match(/:water.*see-through/m, error.message)
  end

  def test_a_value_that_is_not_true_or_false_is_refused
    error = assert_raises(ArgumentError) { build(:gbc, first_color_solid: :yes) }

    assert_includes error.message, "first_color_solid: :yes"
  end

  def test_a_picture_not_given_a_list_by_name_is_refused
    error = assert_raises(ArgumentError) { build(:gbc, colors: LIST) }

    assert_includes error.message, "a list of colors by name"
  end

  def test_a_picture_not_given_places_is_refused
    error = assert_raises(ArgumentError) { build(:gbc, places: nil, data: Array.new(64, :red)) }

    assert_includes error.message, "places:"
  end
end
