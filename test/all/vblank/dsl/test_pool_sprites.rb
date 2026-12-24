# frozen_string_literal: true

require "test_helper"

# The pools these tests play, shared with the Advance's cartridge's tests
# (test/lowering/gba/vblank/dsl/test_pool_sprites_cartridge.rb).
module PoolSpritesGames
  include SharedConstants

  GREEN = Color.resolve(:green)

  # A tiled program with an :ufo image (8x8 green) and an enemy pool that gets one instance at
  # each place in +spawns+ ([x, y] pairs). Its loop waits for the blank, and removes each
  # instance whose x is +removing_x+ when one is given.
  private def enemy_program(spawns:, removing_x: nil)
    game = VBlank.game("ENEMIES", consoles: [game_console]) do
      screen :tiled
      image(:ufo, "#" => :green) { "########\n" * 8 }
      enemies = pool :enemy, x: 0, y: 0, capacity: 8, image: :ufo
      spawns.each { |x, y| enemies.spawn x: x, y: y }
      if removing_x
        game_loop do
          wait_vblank
          enemies.each { |e| e.remove if e.x == removing_x }
        end
      else
        game_loop { wait_vblank }
      end
    end
    game.program(console: game_console)
  end

  # A pool takes its declared place among the sprites, the same rule two sprites follow:
  # declared later is in front. A red pool and a green sprite overlap at (44, 44); whichever
  # was declared second is the colour there, on the interpreter and on the console.
  private def overlap_program(pool_first:)
    game = VBlank.game("OVERLAP", consoles: [game_console]) do
      screen :tiled
      image(:red_square, "#" => :red) { "########\n" * 8 }
      image(:green_square, "#" => :green) { "########\n" * 8 }
      crowd = nil
      declare_pool = -> { crowd = pool :crowd, x: 0, y: 0, capacity: 1, image: :red_square }
      declare_pool.call if pool_first
      sprite :green_square, at: [40, 40]
      declare_pool.call unless pool_first
      placed = 0
      game_loop do
        if placed == 0
          crowd.spawn(x: 40, y: 40)
          placed = 1
        end
      end
    end
    game.program(console: game_console)
  end
end

# A spriteful pool: give a pool an image: and each live instance draws itself as a
# hardware sprite at its x/y (spawn shows one, remove hides it), and gains a collision
# box — overlaps? / the screen-edge tests / clamp_to_screen work per instance. Behind
# the scenes it's one hardware-sprite object per slot, bound to the field lists, drawn by
# the console's sprite hardware. Pinned on every run here, and on the Advance's cartridge in
# test/lowering/gba/vblank/dsl/test_pool_sprites_cartridge.rb.
class TestPoolSprites < Minitest::Test
  include PoolSpritesGames

  BLACK = 0

  def test_spawn_shows_a_sprite_per_live_instance
    prog = enemy_program(spawns: [[20, 20], [60, 40]])
    i = game_player.run(prog)
    assert_equal GREEN, i.screen.pixel(22, 22), "first instance's sprite drew at its x/y"
    assert_equal GREEN, i.screen.pixel(62, 42), "second instance's sprite drew at its x/y"
    assert_equal BLACK, i.screen.pixel(150, 100), "nowhere an instance isn't"
  end

  def test_remove_hides_an_instances_sprite
    prog = enemy_program(spawns: [[20, 20], [60, 40]], removing_x: 60)
    i = game_player.run(prog)
    assert_equal GREEN, i.screen.pixel(22, 22), "the kept instance still draws"
    assert_equal BLACK, i.screen.pixel(62, 42), "the removed instance's sprite is gone"
  end

  # overlaps? works on an instance (its box is its x/y plus the image's size): an
  # overlapping box registers a hit, a far one does not.
  def test_an_instance_collides_via_its_sprite_box
    game = VBlank.game("INSTANCEBOX", consoles: [game_console]) do
      screen :tiled
      image(:ufo, "#" => :green) { "########\n" * 8 }
      near_hit = 0
      far_hit = 0
      enemies = pool :enemy, x: 0, y: 0, capacity: 8, image: :ufo
      near = box(50, 50, 8, 8)
      far = box(150, 100, 8, 8)
      enemies.spawn x: 52, y: 52 # overlaps `near`, not `far`
      game_loop do
        wait_vblank
        enemies.each do |e|
          near_hit = 1 if e.overlaps?(near)
          far_hit = 1 if e.overlaps?(far)
        end
      end
    end
    i = game_player.run(game.program(console: game_console))
    assert_equal 1, i[:near_hit], "the instance overlapping the box registers a hit"
    assert_equal 0, i[:far_hit], "and doesn't false-positive on a far box"
  end

  # off_screen? works on an instance: one spawned past the edge removes itself, an
  # on-screen one stays.
  def test_off_screen_test_works_on_an_instance
    past_the_right_edge = VBlank::Console.described(game_console).screen_width + 60
    game = VBlank.game("OFFSCREEN", consoles: [game_console]) do
      screen :tiled
      image(:ufo, "#" => :green) { "########\n" * 8 }
      enemies = pool :enemy, x: 0, y: 0, capacity: 8, image: :ufo
      enemies.spawn x: past_the_right_edge, y: 60
      enemies.spawn x: 40, y: 60  # on screen
      game_loop do
        wait_vblank
        enemies.each { |e| e.remove if e.off_screen? }
      end
    end
    i = game_player.run(game.program(console: game_console), frames: 3)
    assert_equal 1, i[VBlank::DSL::Pool.count_var(:enemy)], "the off-screen instance was removed, the on-screen one kept"
  end

  # A pool declared inside a scene is scene-owned: its sprites show only while that scene
  # is the active state (the same gating scene-owned hardware sprites use).
  def test_a_scene_owned_pool_shows_only_while_its_scene_is_active
    game = VBlank.game("POOLTEST", consoles: [game_console]) do
      screen :tiled
      image(:ufo, "#" => :green) { "########\n" * 8 }
      state = 0
      scene :menu do
        # nothing drawn here
      end
      scene :play do
        wave = pool :enemy, x: 0, y: 0, capacity: 4, image: :ufo
        wave.spawn x: 50, y: 50 if wave.count == 0 # spawn once, when empty
      end
      game_loop do
        wait_vblank
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :menu, 1 => :play }, number: state)
      end
    end
    on_menu = game_player.run(game.program(console: game_console)) # state 0: the play pool is hidden
    assert_equal BLACK, on_menu.screen.pixel(52, 52), "the pool's sprites are hidden on the menu scene"

    # start on :play (state 1): the pool's sprite shows
    game_on_play = VBlank.game("POOLTEST", consoles: [game_console]) do
      screen :tiled
      image(:ufo, "#" => :green) { "########\n" * 8 }
      state = 1
      scene(:menu) {}
      scene :play do
        wave = pool :enemy, x: 0, y: 0, capacity: 4, image: :ufo
        wave.spawn x: 50, y: 50 if wave.count == 0
      end
      game_loop do
        wait_vblank
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :menu, 1 => :play }, number: state)
      end
    end
    on_play = game_player.run(game_on_play.program(console: game_console))
    assert_equal GREEN, on_play.screen.pixel(52, 52), "the pool's sprite shows while its scene is active"
  end

  # --- guardrails ---

  def test_a_spriteful_pool_needs_a_tiled_screen
    b = Builder.new
    err = assert_raises(ArgumentError) do
      b.instance_eval do
        screen :bitmap
        image(:ufo, "#" => :green) { "########\n" * 8 }
        pool :enemy, x: 0, y: 0, capacity: 8, image: :ufo
      end
    end
    assert_match(/tiled/i, err.message)
  end

  def test_a_spriteful_pool_needs_x_and_y_fields
    b = Builder.new
    err = assert_raises(ArgumentError) do
      b.instance_eval do
        screen :tiled
        image(:ufo, "#" => :green) { "########\n" * 8 }
        pool :enemy, hp: 3, capacity: 8, image: :ufo
      end
    end
    assert_match(/x:/, err.message)
  end

  def test_a_spriteful_pool_needs_a_defined_image
    b = Builder.new
    err = assert_raises(ArgumentError) do
      b.instance_eval do
        screen :tiled
        pool :enemy, x: 0, y: 0, capacity: 8, image: :missing
      end
    end
    assert_match(/image :missing/, err.message)
  end

  # --- where a pool stands among the sprites ---

  # Whether the overlap shows the sprite's green.
  private def green_in_front(prog) = game_player.run(prog, frames: 4).screen.pixel(44, 44) == GREEN

  def test_a_sprite_declared_after_a_pool_is_in_front_of_it
    assert green_in_front(overlap_program(pool_first: true))
  end

  def test_a_pool_declared_after_a_sprite_is_in_front_of_it
    refute green_in_front(overlap_program(pool_first: false))
  end
end
