# frozen_string_literal: true

require "test_helper"
require "differential"

# The crowds these tests play, shared with the Advance's cartridge's tests
# (test/lowering/gba/vblank/dsl/test_pool_drawing_order_cartridge.rb).
module PoolDrawingOrderGames
  include SharedConstants

  COLORS = %i[red green blue].freeze
  SQUARE = ("########\n" * 8).freeze

  RED = 0
  GREEN = 1
  BLUE = 2

  # A tiled game with a pool of coloured squares. The script is the game loop's body, handed
  # the pool and a counter of the passes so far; after it, every live thing takes the colour
  # its tag names.
  private def crowd_program(script:, capacity: 3, on_full: :drop)
    game = VBlank.game("CROWD", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      COLORS.each { |color| image(:"#{color}_square", "#" => color) { SQUARE } }
      crowd = pool :crowd, x: 0, y: 0, tag: 0, capacity: capacity, on_full: on_full,
                           facing: COLORS.to_h { |color| [color, :"#{color}_square"] }
      step = 0
      game_loop do
        script.call(crowd, step)
        crowd.each { |thing| thing.face COLORS, showing: thing.tag }
        step += 1
      end
    end
    game.program(console: game_console)
  end

  # Two squares spawned together, red first.
  private def first_spawned_crowd
    crowd_program(script: lambda { |crowd, step|
      if step == 0
        crowd.spawn x: 40, y: 40, tag: RED
        crowd.spawn x: 44, y: 44, tag: GREEN
      end
    })
  end

  # The slot a removed thing gave back is the next one handed out, so the thing spawned last
  # lands in the slot the very first thing had.
  private def freed_slot_crowd
    crowd_program(script: lambda { |crowd, step|
      if step == 0
        crowd.spawn x: 200, y: 100, tag: BLUE
        crowd.spawn x: 40, y: 40, tag: RED
      end
      if step == 1
        crowd.each { |thing| thing.remove if thing.tag == BLUE }
      end
      crowd.spawn x: 44, y: 44, tag: GREEN if step == 2
    })
  end

  # Three deep, after the slots have been shuffled: each is in front of every one spawned
  # after it.
  private def three_deep_crowd
    crowd_program(capacity: 4, script: lambda { |crowd, step|
      if step == 0
        crowd.spawn x: 200, y: 100, tag: BLUE
        crowd.spawn x: 200, y: 120, tag: BLUE
        crowd.spawn x: 40, y: 40, tag: GREEN
      end
      if step == 1
        crowd.each { |thing| thing.remove if thing.x == 200 }
      end
      if step == 2
        crowd.spawn x: 42, y: 42, tag: RED
        crowd.spawn x: 44, y: 44, tag: BLUE
      end
    })
  end

  # A full pool that reuses its oldest thing makes it the newest, so it goes behind.
  private def recycled_crowd
    crowd_program(capacity: 2, on_full: :recycle_oldest, script: lambda { |crowd, step|
      if step == 0
        crowd.spawn x: 200, y: 100, tag: BLUE
        crowd.spawn x: 40, y: 40, tag: RED
      end
      crowd.spawn x: 44, y: 44, tag: GREEN if step == 2
    })
  end

  # Removing the thing in front shows the one behind it, where it was.
  private def front_removed_crowd
    crowd_program(script: lambda { |crowd, step|
      if step == 0
        crowd.spawn x: 40, y: 40, tag: RED
        crowd.spawn x: 44, y: 44, tag: GREEN
      end
      if step == 2
        crowd.each { |thing| thing.remove if thing.tag == RED }
      end
    })
  end
end

# Which of two overlapping things in one pool is in front: the one spawned first. That is
# the order a walk goes in too, and like the walk it does not depend on which slot a thing
# landed in — a slot freed and taken again says nothing about when its thing came.
#
# Every test spawns 8x8 squares that overlap by half and reads the pixel where they both
# lie. A thing's colour is its `tag` field, so a test says which thing is which without
# knowing a slot. The same crowds on the Advance's cartridge, read in the emulator, are in
# test/lowering/gba/vblank/dsl/test_pool_drawing_order_cartridge.rb.
class TestPoolDrawingOrder < Minitest::Test
  include Differential
  include PoolDrawingOrderGames

  # The colour name at (x, y) once the script has played out, or the pixel's number where no
  # colour names it.
  private def color_at(prog, x, y)
    seen = game_player.run(prog, frames: 12).screen.pixel(x, y)
    COLORS.find { |color| Color.resolve(color) == seen } || seen
  end

  def test_the_first_spawned_is_in_front
    prog = first_spawned_crowd

    assert_equal :red, color_at(prog, 45, 45), "where both lie, the older one shows"
    assert_equal :green, color_at(prog, 50, 50), "and the newer one is drawn behind it"
  end

  def test_a_thing_spawned_into_a_freed_slot_is_still_behind_an_older_one
    prog = freed_slot_crowd

    assert_equal :red, color_at(prog, 45, 45), "the older one is in front, whatever slot the newer took"
    assert_equal :green, color_at(prog, 50, 50)
  end

  def test_three_overlapping_things_stack_oldest_in_front
    prog = three_deep_crowd

    assert_equal :green, color_at(prog, 45, 45), "all three lie here: the oldest shows"
    assert_equal :red, color_at(prog, 49, 49), "past the oldest, the second shows over the third"
    assert_equal :blue, color_at(prog, 51, 51), "and the newest shows only where it lies alone"
  end

  def test_a_recycled_thing_goes_behind_the_ones_that_were_already_there
    prog = recycled_crowd

    assert_equal :red, color_at(prog, 45, 45)
    assert_equal :green, color_at(prog, 50, 50)
  end

  def test_removing_the_front_one_shows_the_one_behind
    prog = front_removed_crowd

    assert_equal :green, color_at(prog, 45, 45)
    assert_equal 0, color_at(prog, 41, 41), "nothing is left where only the removed one was"
  end

  # --- what moves with a thing when its place in the order does ---

  OWN = %i[transparent red green].freeze
  HURT = %i[transparent yellow white].freeze

  # Two ships; the newer is told to draw with other colours, and then the older one leaves,
  # so the newer moves up to the front place.
  private def recolored_program
    game = VBlank.game("POOLTEST", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      image :ship, width: 8, height: 8, data: Array.new(64, :red), colors: OWN
      colors :hurt, HURT
      ships = pool :ship, x: 0, y: 0, capacity: 2, image: :ship
      step = 0
      game_loop do
        if step == 0
          ships.spawn x: 40, y: 40
          ships.spawn x: 80, y: 40
        end
        ships.each do |ship|
          ship.draw_with :hurt if ship.x == 80
          ship.remove if step == 2 && ship.x == 40
        end
        step += 1
      end
    end
    game.program(console: game_console)
  end

  def test_a_thing_keeps_its_colors_when_an_older_one_leaves
    i = game_player.run(recolored_program, frames: 6)

    assert_equal Color.resolve(:yellow), i.screen.pixel(81, 41), "the hurt ship is still the hurt one"
    assert_equal 0, i.screen.pixel(41, 41), "and the ship that left is gone"
    assert_backends_agree(recolored_program, frames: 2)
    assert_backends_agree(recolored_program, frames: 6)
  end

  # A thing moved by a `once_a_frame` body is moved in the gap before the frame is drawn, so
  # the picture shows where it is now and not where it was a frame ago.
  def test_a_thing_moved_between_frames_is_drawn_where_it_now_is
    game = VBlank.game("POOLTEST", consoles: [game_console], plain_ruby: :compiled) do
      screen :tiled
      image(:red_square, "#" => :red) { SQUARE }
      crowd = pool :crowd, x: 0, y: 0, capacity: 2, image: :red_square
      crowd.spawn x: 10, y: 40
      once_a_frame { crowd.each { |thing| thing.x += 3 } }
      game_loop {}
    end
    i = game_player.run(game.program(console: game_console), frames: 5)

    assert_equal i.pool(:crowd, :x).compact, i.sprites(:crowd).map(&:x)
    assert_backends_agree(game.program(console: game_console), frames: 5)
  end
end
