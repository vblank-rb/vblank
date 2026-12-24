# frozen_string_literal: true

require "test_helper"
require "stringio"

# Small sprites on a painted screen on the Super Nintendo. Each sprite is put back where it was last
# drawn, what it covers is kept, and it is drawn again, all by the processor into the copy of
# the screen in work RAM (Runtime::Paint). Where no sprite changed and nothing was painted since,
# that work gives the picture that is there, so none of it is done (IR::Nodes::If#sprite_repaint).
class TestSNESPaintedSpriteCost < Minitest::Test
  HEART = ".#.#.\n#####\n#####\n.###.\n..#.."
  POST = (["####"] * 6).join("\n")
  PLACES = [[:heart, 125, 100], [:post, 88, 100], [:post, 164, 100]].freeze
  # Two whole turns of the 16 passes the game takes to go there and back, so that where in a turn
  # the measure starts does not change it.
  FRAMES = 32
  # Where a sprite that moves starts across the eight columns of a tile. Its cost is the dearest.
  STARTS = (0...8)

  # A frame of the console: 262 lines of 1364 master clocks (fullsnes, "PPU Timing").
  CLOCKS_A_FRAME = 357_368

  # The game of the figures: +count+ of the sprites over a cleared screen, moved a pixel right and
  # back each pass with +moving+, each +start+ pixels right of its place. The game with none works
  # out the same place, so the two differ only in the sprites.
  private def sprite_game(count, moving: false, start: 0)
    places = PLACES.map { |name, x, y| [name, x + start, y] }
    heart = HEART
    post = POST
    VBlank.game("SPRITES #{count}#{' MOVE' if moving}", consoles: %i[snes]) do
      screen :bitmap
      image(:heart, "." => :transparent, "#" => :red) { heart }
      image(:post, "#" => rgb(20, 18, 6)) { post }
      clear_screen rgb(4, 6, 14)
      shown = places.first(count).map { |name, x, y| sprite(name, at: [x, y]) }
      step = var :step, 0
      across = var :across, 0
      game_loop do
        step += 1
        across = step % 16
        if moving
          shown.each_with_index { |each, i| each.x = places[i][1] + across }
        end
      end
    end
  end

  # The clocks a pass is awake for, one pass a frame.
  private def clocks(count, moving: false, start: 0)
    game = sprite_game(count, moving: moving, start: start)
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    out = StringIO.new
    profile = rom.profile(out: out, frames: FRAMES, settle: 10)
    (1 - profile.idle_share) * CLOCKS_A_FRAME
  end

  private def sprite_clocks(count, moving: false)
    starts = moving ? STARTS : [0]
    starts.map { |start| clocks(count, moving: moving, start: start) }.max - clocks(0)
  end

  # The least a sprite that does not move can cost is a look at what it was drawn from: its place,
  # its picture and whether it is shown, a few reads and compares each of the processor's 6 to 8
  # clocks a byte. The budget is that for each sprite and a few hundred clocks to look at the
  # screen, far under putting one sprite back (which is over 20,000).
  MOST_CLOCKS_ONE_STILL = 3_000
  MOST_CLOCKS_THREE_STILL = 6_000

  def test_one_sprite_that_does_not_move_costs_almost_nothing
    cost = sprite_clocks(1)

    assert_operator cost, :<, MOST_CLOCKS_ONE_STILL, "one still sprite costs #{cost.round} clocks a pass"
  end

  def test_three_sprites_that_do_not_move_cost_almost_nothing
    cost = sprite_clocks(3)

    assert_operator cost, :<, MOST_CLOCKS_THREE_STILL, "three still sprites cost #{cost.round} clocks a pass"
  end

  # A sprite that moves a pixel is put back, saved and drawn: a patch of the screen each way, in
  # tiles. The budget is what that work was measured to cost here, with a few parts in a hundred
  # over, so that making it dearer fails; it is far from the least possible (about 20,000 clocks
  # for one sprite and 50,000 for three), which would take painting the pictures by code made for
  # each.
  MOST_CLOCKS_ONE_MOVING = 68_000
  MOST_CLOCKS_THREE_MOVING = 212_000

  def test_a_sprite_that_moves_costs_what_its_patch_of_the_screen_takes
    cost = sprite_clocks(1, moving: true)

    assert_operator cost, :<, MOST_CLOCKS_ONE_MOVING, "one moving sprite costs #{cost.round} clocks a pass"
  end

  def test_three_sprites_that_move_cost_what_their_patches_take
    cost = sprite_clocks(3, moving: true)

    assert_operator cost, :<, MOST_CLOCKS_THREE_MOVING, "three moving sprites cost #{cost.round} clocks a pass"
  end
end
