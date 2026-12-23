# frozen_string_literal: true

require "test_helper"
require "sprite_over_picture_games"

# A Super Nintendo's mosaic has no switch for sprites, so its games name `sprites: false`.
class TestSpriteOverPictureInBlocksOnTheSuperNintendo < Minitest::Test
  include SpriteOverPictureGames

  def test_a_sprite_over_the_picture_stays_whole_as_the_picture_goes_in_blocks
    [false, true].each do |tear_free|
      played = game_player.run(blocks_under_sprite_program(tear_free: tear_free, sprites: false), frames: 6)

      assert_sprite_whole_over_blocks(played.screen)
    end
  end
end
