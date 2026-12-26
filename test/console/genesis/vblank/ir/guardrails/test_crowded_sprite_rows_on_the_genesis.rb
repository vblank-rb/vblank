# frozen_string_literal: true

require "test_helper"
require "crowded_build_checks"

class TestCrowdedSpriteRowsOnTheGenesis < Minitest::Test
  include CrowdedBuildChecks

  private def console = :genesis

  private def block_size = [32, 8]

  private def block_step = 28

  private def blocks_that_fit = 10

  private def pieces_past_limit = 21

  # A sprite of two pictures takes the most places of the sprite table in the one drawn with the
  # most pieces, which need not be the wider: here 3 pieces of 8x32, against 1 piece of 32x32.
  def test_the_sprite_table_counts_the_picture_drawn_with_the_most_pieces
    test = self
    game = proc do
      screen :tiled
      image(:square, "#" => :red) { test.lit(32, 32).join("\n") }
      image(:pole, "#" => :green) { test.lit(8, 96).join("\n") }
      27.times { |i| sprite :"one#{i}", at: [(i % 14) * 22, (i / 14) * 112], facing: { up: :square, down: :pole } }
      game_loop {}
    end

    assert_match(/take 81 places in the sprite table/, findings(game).map(&:message).join("\n"))
  end
end
