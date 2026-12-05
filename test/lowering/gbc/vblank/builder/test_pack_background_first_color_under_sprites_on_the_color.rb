# frozen_string_literal: true

require "pack_first_color_solid_tests"

# A sprite behind a background told `first_color_solid: true`. The Color draws a sprite behind the
# background only where the background's colour number is 0 (Pan Docs, "BG Map Attributes": colour
# 0 is always behind the sprites), so the sprite shows at the pixels of place 0, which the
# background now draws in its first colour, and is hidden behind every other. The interpreter
# paints place 0 under every sprite to agree, and the run holds the cartridge to it every pass.
class TestPackBackgroundFirstColorUnderSpritesOnTheColor < Minitest::Test
  include PackFirstColorSolidGames

  # Cell 0 of the screen is tile 1 of bank 0.
  CELL_PLACES = COLOR_VIDEO.fetch(1)

  def test_a_sprite_behind_shows_at_place_zero_and_is_hidden_elsewhere
    Dir.mktmpdir do |folder|
      from = color_original(folder, SOLID_SCREEN)
      without = game_player.run(solid_game(from, SOLID_SCREEN), frames: 6).screen
      with = game_player.run(solid_game(from, SOLID_SCREEN, sprite_behind: true), frames: 6).screen
      zero_pixels, other_pixels = (0...64).partition { |at| CELL_PLACES.fetch(at).zero? }
      sprite_colors = zero_pixels.map { |at| with.pixel(at % 8, at / 8) }.uniq

      assert_equal 1, sprite_colors.length, "every pixel of place 0 shows the sprite"
      zero_pixels.each { |at| refute_equal without.pixel(at % 8, at / 8), with.pixel(at % 8, at / 8) }
      other_pixels.each { |at| assert_equal without.pixel(at % 8, at / 8), with.pixel(at % 8, at / 8) }
    end
  end
end
