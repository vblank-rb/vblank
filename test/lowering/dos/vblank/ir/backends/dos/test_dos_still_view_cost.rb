# frozen_string_literal: true

require "test_helper"
require "stringio"
require "dos_frame_cycles"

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

  # The most cycles a pass of the still game may take: about a fifth above what it takes now, most
  # of it the sprites, drawn a pixel at a time.
  MOST_CYCLES = 355_000

  STRIPE = (["#.#.#.#."] * 8).join("\n").freeze
  BLOCK = (["#" * 32] * 32).join("\n").freeze

  def test_a_still_view_under_twenty_sprites_is_not_laid_each_pass
    assert_still_view_kept(game)
  end

  # One sprite behind the front background, as a sun is behind the ground: that one is part of
  # the view, and the ones in front are not.
  def test_a_still_view_with_a_sprite_behind_a_background_is_not_laid_each_pass
    assert_still_view_kept(game(behind: true))
  end

  def test_the_picture_is_the_interpreters
    [false, true].each do |behind|
      DOS::CheckedRun.new.run(game(behind: behind).program(console: :dos), frames: 12)
    end
  end

  private

  def assert_still_view_kept(game)
    profile = game.build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
                  .profile(out: StringIO.new, settle: 10, frames: 30)

    assert_equal({ 1 => 30 }, profile.passes_by_frames, "every pass takes one frame")
    cycles = (1 - profile.idle_share) * DOSFrameCycles::PLAIN_SCREEN
    assert_operator cycles, :<, MOST_CYCLES, "a pass takes #{cycles.round} cycles"
  end

  # Two backgrounds, the front one with holes, both told where they are each pass and staying there,
  # twenty sprites moving each pass, and a word written each pass, which on a screen of tiles is
  # sprites too. +behind+ puts one more sprite behind the front background, told where it is each
  # pass and staying there.
  def game(behind: false)
    VBlank.game("STILLVIEW #{behind}", consoles: %i[dos]) do
      screen :tiled, backdrop: :black
      layers :sky, :between, :ground, :things
      image(:stripe, "#" => :blue, "." => :cyan) { STRIPE }
      image(:holes, "#" => :green, "." => :transparent) { STRIPE }
      image(:block, "#" => :red) { BLOCK }
      image(:nothing, "." => :transparent) { (["........"] * 8).join("\n") }
      tiles :sky_tiles, "#" => :stripe
      tiles :ground_tiles, "#" => :holes, "." => :nothing
      back = front = sun = nil
      layer(:sky) { back = background :back, tiles: :sky_tiles, map: ["#" * 64] * 32 }
      layer(:between) { sun = sprite :block, at: [144, 40] } if behind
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
        sun.move_to 144, 40 if sun
        things.each_with_index { |thing, i| thing.x = ((i % 5) * 60) + step }
        layer(:things) { draw_text "READY", 4, 190, :white }
      end
    end
  end
end
