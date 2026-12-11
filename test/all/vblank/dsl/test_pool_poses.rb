# frozen_string_literal: true

require "test_helper"

# The games these tests play, shared with the Advance cartridge's own tests of the same poses
# (test/lowering/gba/vblank/dsl/test_pool_poses_cartridge.rb).
module PoolPosesGames
  include SharedConstants

  # A tiled game with four 8x8 pictures and a pool of guards, one at (20, 20) and one at
  # (60, 20) where +two+ is true. A guard at 20 faces left and one at 60 faces right every
  # frame where +turning+ is true. The pool takes +pool_opts+.
  private def guards_program(two: false, turning: false, **pool_opts)
    game = VBlank.game("GUARDS", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      image(:left1, "#" => :red) { "########\n" * 8 }
      image(:left2, "#" => :blue) { "########\n" * 8 }
      image(:right1, "#" => :green) { "########\n" * 8 }
      image(:right2, "#" => :yellow) { "########\n" * 8 }
      guards = pool :guard, x: 0, y: 0, capacity: 8, **pool_opts
      guards.spawn x: 20, y: 20
      guards.spawn x: 60, y: 20 if two
      if turning
        game_loop do
          wait_vblank
          guards.each { |g| if g.x == 20 then g.face :left else g.face :right end }
        end
      else
        game_loop { wait_vblank }
      end
    end
    game.program(console: game_console)
  end

  # A pool declared inside a scene, which is where a game with screens declares its cast. A
  # scene's body is built after the game loop that runs it, and the pool steps its frames
  # all the same.
  private def scene_pool_program
    game = VBlank.game("POOLSCENE", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      image(:left1, "#" => :red) { "########\n" * 8 }
      image(:left2, "#" => :blue) { "########\n" * 8 }
      var :state, 0
      placed = 0
      scene :play do
        guards = pool :guard, x: 0, y: 0, capacity: 8, frames: %i[left1 left2], rate: 2
        if placed == 0
          guards.spawn x: 20, y: 20
          placed = 1
        end
      end
      game_loop { call({ 0 => :play }, number: :state) }
    end
    game.program(console: game_console)
  end
end

# A pooled thing faces and animates, each instance on its own.
#
# A pool given `image:` draws every live instance as a hardware sprite, which is one line for
# a game with a cast. Every instance used to be stuck on the picture it was declared with, so
# ten enemies were ten identical statues and a game that wanted them to walk had to declare ten
# sprites by hand and keep their state in parallel lists — the exact thing `pool` exists to
# prevent.
#
# So `facing:` and `frames:` mean on a pool what they already mean on a sprite, spelled the same
# way, and `face` is the same verb on the row handle. What is new underneath is that the
# direction and the place in the cycle are per instance: a hidden slot beside the fields, the
# pool's own bookkeeping rather than something to declare. The same poses on the Advance's
# cartridge are in test/lowering/gba/vblank/dsl/test_pool_poses_cartridge.rb.
class TestPoolPoses < Minitest::Test
  include PoolPosesGames

  RED = Color.resolve(:red)
  BLUE = Color.resolve(:blue)
  GREEN = Color.resolve(:green)
  YELLOW = Color.resolve(:yellow)
  BLACK = 0

  # --- facing, per instance ---

  def test_two_instances_face_two_ways
    prog = guards_program(two: true, turning: true, facing: { left: :left1, right: :right1 })

    screen = game_player.run(prog).screen
    assert_equal RED, screen.pixel(22, 22), "the one at 20 faces left"
    assert_equal GREEN, screen.pixel(62, 22), "the one at 60 faces right, in the same frame"
  end

  def test_an_instance_starts_facing_the_first_direction
    prog = guards_program(facing: { left: :left1, right: :right1 })

    assert_equal RED, game_player.run(prog).screen.pixel(22, 22),
                 "an instance nobody has turned faces the first direction given"
  end

  # A slot reused by a later spawn must not still be facing whatever the last instance in it
  # was facing — which is the bug a per-slot field invites and the reason spawn resets it.
  def test_a_reused_slot_starts_facing_the_first_direction_again
    game = VBlank.game("REUSEDSLOT", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      image(:left1, "#" => :red) { "########\n" * 8 }
      image(:right1, "#" => :green) { "########\n" * 8 }
      guards = pool :guard, x: 0, y: 0, capacity: 8, facing: { left: :left1, right: :right1 }
      guards.spawn x: 20, y: 20
      turned = 0
      game_loop do
        wait_vblank
        if turned == 0
          guards.each { |g| g.face :right; g.remove }
          guards.spawn x: 20, y: 20
          turned = 1
        end
      end
    end
    prog = game.program(console: game_console)

    assert_equal RED, game_player.run(prog).screen.pixel(22, 22),
                 "the new instance faces left, not the right the old one was turned to"
  end

  # --- animating ---

  def test_a_pooled_instance_cycles_its_frames
    prog = guards_program(frames: %i[left1 left2], rate: 2)

    # Two pictures at a rate of two: each is shown for two frames, then the cycle wraps.
    # Its poses are placed as far behind as the framework draws (Testing#framework_drawing_lag).
    assert_equal RED, game_player.run(prog, frames: 1 + framework_drawing_lag).screen.pixel(22, 22)
    assert_equal BLUE, game_player.run(prog, frames: 2 + framework_drawing_lag).screen.pixel(22, 22)
    assert_equal RED, game_player.run(prog, frames: 4 + framework_drawing_lag).screen.pixel(22, 22), "and it wraps"
  end

  def test_a_pool_declared_inside_a_scene_cycles_its_frames
    prog = scene_pool_program
    # As far behind as the framework draws (Testing#framework_drawing_lag).
    shown = ((1 + framework_drawing_lag)..(6 + framework_drawing_lag)).map { |frames| game_player.run(prog, frames: frames).sprites(:guard).map(&:picture) }

    assert_equal [[:left1], [:left2], [:left2], [:left1], [:left1], [:left2]], shown
  end

  # The one that decides whether the composition layer is usable for a cast: a walk cycle
  # per direction, chosen per instance.
  def test_two_instances_walk_in_two_directions_at_once
    prog = guards_program(two: true, turning: true, facing: { left: %i[left1 left2], right: %i[right1 right2] }, rate: 2)

    # As far behind as the framework draws (Testing#framework_drawing_lag).
    early = game_player.run(prog, frames: 1 + framework_drawing_lag).screen
    assert_equal RED, early.pixel(22, 22), "the left one is on its first frame"
    assert_equal GREEN, early.pixel(62, 22), "the right one is on its own first frame"

    later = game_player.run(prog, frames: 2 + framework_drawing_lag).screen
    assert_equal BLUE, later.pixel(22, 22), "the left one stepped to its second frame"
    assert_equal YELLOW, later.pixel(62, 22), "and the right one to its own"
  end

  # Instances spawned at different moments sit at different points in the same cycle, which
  # is what stops a pool of them pulsing as one.
  def test_instances_spawned_at_different_moments_are_out_of_step
    game = VBlank.game("OUTOFSTEP", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      image(:left1, "#" => :red) { "########\n" * 8 }
      image(:left2, "#" => :blue) { "########\n" * 8 }
      image(:right1, "#" => :green) { "########\n" * 8 }
      image(:right2, "#" => :yellow) { "########\n" * 8 }
      guards = pool :guard, x: 0, y: 0, capacity: 8, frames: %i[left1 left2 right1 right2], rate: 1
      guards.spawn x: 20, y: 20
      later = 0
      game_loop do
        wait_vblank
        later += 1
        guards.spawn x: 60, y: 20 if later == 2
      end
    end
    prog = game.program(console: game_console)

    screen = game_player.run(prog, frames: 5).screen
    refute_equal screen.pixel(22, 22), screen.pixel(62, 22),
                 "the one spawned later is at a different point in the cycle"
  end

  # --- friendly errors ---

  def test_two_sources_of_pictures_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      guards_program(image: :left1, facing: { left: :left1 })
    end
    assert_match(/:guard/, error.message)
    assert_match(/image:/, error.message)
    assert_match(/facing:/, error.message)
  end

  def test_facing_a_direction_the_pool_does_not_have_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      game = VBlank.game("FACEUP", consoles: [game_console], plain_ruby: :compiled) do
        screen :tiled
        image(:left1, "#" => :red) { "########\n" * 8 }
        image(:right1, "#" => :green) { "########\n" * 8 }
        guards = pool :guard, x: 0, y: 0, capacity: 8, facing: { left: :left1, right: :right1 }
        game_loop { wait_vblank; guards.each { |g| g.face :up } }
      end
      game.program(console: game_console)
    end
    assert_match(/:guard/, error.message)
    assert_match(/:up/, error.message)
    assert_match(/left, right/, error.message, "it says which directions there are")
  end

  def test_facing_at_all_on_a_pool_with_no_pictures_is_a_friendly_error
    b = Builder.new
    error = assert_raises(ArgumentError) do
      b.instance_eval do
        screen :tiled
        sparks = pool :spark, x: 0, y: 0, capacity: 4
        game_loop { wait_vblank; sparks.each { |s| s.face :left } }
      end
    end
    assert_match(/:spark/, error.message)
    assert_match(/facing:/, error.message, "it says what would give it directions")
  end

  def test_an_animation_with_no_rate_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      guards_program(frames: %i[left1 left2])
    end
    assert_match(/pool :guard/, error.message, "it says pool, not sprite")
    assert_match(/rate:/, error.message)
  end
end
