# frozen_string_literal: true

require "test_helper"

# `draw_in_order` given a block inside a scene: the scene's sprites are ordered by the block's
# numbers, which read a number the game changes, as they are where the verb is written above the
# game's loop.
class TestDrawInOrderInAScene < Minitest::Test
  SPOTS = [[110, 70], [102, 62], [122, 78]].freeze
  PASSES = 14

  private def above_the_loop = proc do
    screen :tiled
    image(:red, "#" => :red) { "################\n" * 16 }
    image(:blue, "#" => :blue) { "################\n" * 16 }
    hero = sprite :red, at: [100, 60]
    guard = sprite :blue, at: [108, 64]
    lift = 0
    draw_in_order(hero, guard) { |thing| thing == hero ? thing.bottom + lift : thing.bottom }
    game_loop { lift = (lift + 3) % 12 }
  end

  private def in_a_scene = proc do
    screen :tiled
    image(:red, "#" => :red) { "################\n" * 16 }
    image(:blue, "#" => :blue) { "################\n" * 16 }
    hero = sprite :red, at: [100, 60]
    guard = sprite :blue, at: [108, 64]
    lift = 0
    room = 0
    scene :play do
      draw_in_order(hero, guard) { |thing| thing == hero ? thing.bottom + lift : thing.bottom }
    end
    scene(:idle) { lift = 0 }
    game_loop do
      lift = (lift + 3) % 12
      room = 1 if lift > 40
      call({ 0 => :play, 1 => :idle }, number: room)
    end
  end

  # The pixel at each of SPOTS as each pass begins, by pass.
  private def pixels_seen(&game)
    seen = []
    player = game_player
    player.each_vblank { seen << SPOTS.map { |x, y| player.screen.pixel(x, y) } }
    program = VBlank.game("ORDERED", consoles: [game_console], &game).program(console: game_console)
    player.run(program, frames: PASSES)
    seen
  end

  def test_a_scene_orders_its_sprites_as_the_verb_above_the_loop_does
    expected = pixels_seen(&above_the_loop)

    assert_operator expected.uniq.size, :>, 1, "the order must change as the game plays"
    assert_equal expected, pixels_seen(&in_a_scene)
  end
end
