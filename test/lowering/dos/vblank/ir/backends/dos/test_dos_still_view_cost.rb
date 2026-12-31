# frozen_string_literal: true

require "test_helper"
require "stringio"

# A SCREEN OF TILES THAT HOLDS STILL IS LAID ONCE (Runtime::Scenery::BUILT), in DOSBox's cycles.
#
# The card has no backgrounds and no sprites, so there is no console's game doing the same job to
# measure against: the budget is a frame of the plain screen with room to spare, since a game of
# two backgrounds and twenty sprites is what a console plays at the screen's own rate. Laying both
# backgrounds again takes about a frame by itself, so a pass that lays them when nothing behind the
# sprites changed cannot keep the budget.
class TestDOSStillViewCost < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  SPRITES = 20

  # The most of a frame a pass of the still game may be busy: about a fifth above what it is now,
  # most of it the sprites, drawn a pixel at a time.
  MOST_BUSY = 0.83

  STRIPE = (["#.#.#.#."] * 8).join("\n").freeze
  BLOCK = (["#" * 32] * 32).join("\n").freeze

  def test_a_still_view_under_twenty_sprites_is_not_laid_each_pass
    assert_still_view_kept(game)
  end

  def test_the_picture_is_the_interpreters
    DOS::CheckedRun.new.run(game.program(console: :dos), frames: 12)
  end

  private

  def assert_still_view_kept(game)
    profile = game.build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
                  .profile(out: StringIO.new, settle: 10, frames: 30)

    assert_equal({ 1 => 30 }, profile.passes_by_frames, "every pass takes one frame")
    assert_operator 1 - profile.idle_share, :<, MOST_BUSY, "a pass is busy for this much of a frame"
  end

  # Two backgrounds, the front one with holes, both told where they are each pass and staying there,
  # twenty sprites moving each pass, and a word written each pass, which on a screen of tiles is
  # sprites too.
  def game
    VBlank.game("STILLVIEW", consoles: %i[dos]) do
      screen :tiled, backdrop: :black
      layers :sky, :ground, :things
      image(:stripe, "#" => :blue, "." => :cyan) { STRIPE }
      image(:holes, "#" => :green, "." => :transparent) { STRIPE }
      image(:block, "#" => :red) { BLOCK }
      image(:nothing, "." => :transparent) { (["........"] * 8).join("\n") }
      tiles :sky_tiles, "#" => :stripe
      tiles :ground_tiles, "#" => :holes, "." => :nothing
      back = front = nil
      layer(:sky) { back = background :back, tiles: :sky_tiles, map: ["#" * 64] * 32 }
      layer(:ground) { front = background :front, tiles: :ground_tiles, map: (["." * 64] * 12) + (["#" * 64] * 20) }
      things = []
      layer(:things) do
        SPRITES.times { |i| things << sprite(:block, at: [(i % 5) * 60, (i / 5) * 44]) }
      end
      step = 0
      game_loop do
        step = (step + 1) & 15
        back.scroll_to 0, 0
        front.scroll_to 0, 0
        things.each_with_index { |thing, i| thing.x = ((i % 5) * 60) + step }
        layer(:things) { draw_text "READY", 4, 190, :white }
      end
    end
  end
end
