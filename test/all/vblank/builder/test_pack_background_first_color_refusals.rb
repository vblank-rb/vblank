# frozen_string_literal: true

require "test_helper"
require "pack_background_tests"

# `first_color_solid: true` on a background from the data pack that the Color's palettes of four
# colours cannot keep: the build says so in words naming the setting, whichever console it is for.
class TestPackBackgroundFirstColorRefusals < Minitest::Test
  include PackBackgroundGames

  private def refusal_of(folder, **settings)
    words = [ADVANCE_CELL.(1), ADVANCE_CELL.(2)]
    from = original(folder, :gba, advance_tiles, words)
    b = VBlank::Builder.new
    assert_raises(ArgumentError) do
      b.instance_eval do
        screen :tiled
        pack = data_pack from: from, version: "1" do |slots|
          slots.tiles :video, at: TILES_AT, count: 4, colors: 16
          slots.numbers :map, at: MAP_AT, count: words.length, width: :half, signed: false
          slots.colors :palette, at: COLORS_AT, count: 32
        end
        background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: 2, **settings
      end
    end
  end

  def test_tiles_of_sixteen_colours_are_refused_naming_the_setting
    Dir.mktmpdir do |folder|
      error = refusal_of(folder, first_color_solid: true)

      assert_includes error.message, "first_color_solid: true"
      assert_includes error.message, "16 colours"
    end
  end

  def test_a_setting_that_is_not_true_or_false_is_refused
    Dir.mktmpdir do |folder|
      error = refusal_of(folder, first_color_solid: :yes)

      assert_includes error.message, "first_color_solid:"
    end
  end
end
