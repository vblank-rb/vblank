# frozen_string_literal: true

require "first_color_solid_picture_games"

# A field and a bar of solid pictures from one list take one palette, so seven other lists still fit
# a Color's eight; and a sprite behind the field shows at the pixels of place 0.
class TestImageFirstColorSolidPalettes < Minitest::Test
  include FirstColorSolidPictureGames

  OTHERS = [%i[red blue yellow], %i[green blue yellow], %i[blue yellow cyan], %i[yellow cyan magenta],
            %i[cyan magenta white], %i[magenta white red], %i[white red yellow]].freeze

  def test_a_solid_field_and_bar_take_one_palette
    game_player.run(solid_picture_game(field_solid: true, bar_solid: true, others: OTHERS), frames: 8)
  end

  def test_a_sprite_behind_a_field_of_solid_pictures_shows_at_place_zero
    program = solid_picture_game(field_solid: true, bar_solid: true, sprite_behind: true, walked: false)
    screen = game_player.run(program, frames: 6).screen

    assert_equal Color.resolve(:green), screen.pixel(0, 1), "place 0 lets the sprite through"
    assert_equal Color.resolve(:red), screen.pixel(2, 1)
  end
end
