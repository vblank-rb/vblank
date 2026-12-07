# frozen_string_literal: true

require "pack_first_color_solid_tests"

# A background told both `first_color_solid: true` and `cells_in_front: true`. A cell marked in
# front covers a sprite with its pixels of colour numbers 1 to 3, and a sprite shows over its
# colour 0 (Pan Docs, "BG Map Attributes": colour 0 is always behind the sprites). So the sprite
# shows at the pixels of place 0, which the cells draw in their bank's first colour. The run holds
# each build to the interpreter. A build that cannot draw the pair says so in words, and its run
# skips.
class TestPackBackgroundFirstColorInFrontOnTheColor < Minitest::Test
  include PackFirstColorSolidGames

  # Cell 0 of the screen is tile 1 of bank 0.
  CELL_PLACES = COLOR_VIDEO.fetch(1)

  def test_a_sprite_shows_at_place_zero_of_a_cell_in_front_and_is_hidden_elsewhere
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      # The game draws a green sprite of 8x8 at the top left, in front of the background.
      shown = game_player.run(solid_game(from, SOLID_SCREEN, cells_in_front: true), frames: 6).screen
      zero_pixels, other_pixels = (0...64).partition { |at| CELL_PLACES.fetch(at).zero? }
      colors = zero_pixels.map { |at| shown.pixel(at % 8, at / 8) }.uniq

      assert_equal 1, colors.length, "every pixel of place 0 shows the sprite"
      other_pixels.each { |at| refute_equal colors.first, shown.pixel(at % 8, at / 8) }
    end
  end
end
