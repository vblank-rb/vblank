# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A pool whose things change which layer they are in while the game runs (Pool#put_in_layer), in a
# room of one background every console shows: a blue arch over the left half of the screen. Two
# red guards stand across its edge, so each has a pixel under the arch and one over the backdrop.
# Rooms of two backgrounds, and the cartridge read back, are in
# test/console/gba/vblank/dsl/test_pool_layer_choice_on_the_advance.rb.
class TestPoolLayerChoice < Minitest::Test
  include CompiledProgram

  RED = VBlank::Graphics::Color.resolve(:red)
  BLUE = VBlank::Graphics::Color.resolve(:blue)

  # Each guard's two pixels: under the arch, then clear of it.
  GUARDS = [[[100, 66], [108, 66]], [[100, 98], [108, 98]]].freeze

  private def program(&) = compiled_program(&)

  private def arch(depth)
    program do
      screen :tiled, backdrop: :black
      image(:arch, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:guy, "#" => :red) { (["#" * 16] * 8).join("\n") }
      tiles :arches, "#" => :arch
      layers :walking, :scenery, :upper
      layer(:scenery) { background :arch_bg, tiles: :arches, map: (0...18).map { ("#" * 13) + (" " * 7) } }
      guards = layer(:upper) { pool :guards, x: 0, y: 0, capacity: 4, image: :guy }
      guards.spawn x: 96, y: 64
      guards.spawn x: 96, y: 96
      floor = depth
      game_loop do
        floor += 1 if pressed(:a) # a write, so that floor is a number the game keeps
        guards.put_in_layer %i[upper walking], showing: floor
      end
    end
  end

  private def pixels(prog)
    screen = game_player.run(prog, frames: 3).screen
    GUARDS.map { |under, clear| [screen.pixel(*under), screen.pixel(*clear)] }
  end

  def test_in_front_of_the_arch_every_guard_shows_whole
    assert_equal [[RED, RED]] * 2, pixels(arch(0))
  end

  def test_behind_the_arch_every_guard_is_covered_where_it_stands_under_it
    assert_equal [[BLUE, RED]] * 2, pixels(arch(1))
  end

  # The number picks from the list it was given with, and one outside that list is the layer the
  # pool was declared in, however many other lists the pool is given.
  def test_a_number_outside_the_list_is_the_declared_layer_and_not_one_of_another_list
    program = program do
      screen :tiled, backdrop: :black
      image(:arch, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:guy, "#" => :red) { (["#" * 16] * 8).join("\n") }
      tiles :arches, "#" => :arch
      layers :walking, :scenery, :upper
      layer(:scenery) { background :arch_bg, tiles: :arches, map: (0...18).map { ("#" * 13) + (" " * 7) } }
      guards = layer(:upper) { pool :guards, x: 0, y: 0, capacity: 4, image: :guy }
      guards.spawn x: 96, y: 64
      guards.spawn x: 96, y: 96
      floor = -3
      game_loop do
        floor += 1 # -2 to 3, a pass each
        floor < 3 ? guards.put_in_layer(%i[upper walking], showing: floor) : guards.put_in_layer(%i[walking upper], showing: floor)
      end
    end
    covered = []
    player = game_player
    player.each_vblank { covered << ([player.screen.pixel(100, 66), player.screen.pixel(108, 66)] == [BLUE, RED]) }
    player.run(program, frames: 9)

    assert_equal 1, covered.count(true), "the guards are behind the arch for the pass that picks 1 alone"
  end

  # A roll of the dice is rolled once for a pick: rolled again after it was tested, it could name a
  # layer of the list kept beside this one.
  def test_a_roll_picks_from_its_own_list_alone
    program = program do
      screen :tiled, backdrop: :black
      image(:arch, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:guy, "#" => :red) { (["#" * 16] * 8).join("\n") }
      tiles :arches, "#" => :arch
      layers :walking, :scenery, :upper
      layer(:scenery) { background :arch_bg, tiles: :arches, map: (0...18).map { ("#" * 13) + (" " * 7) } }
      guards = layer(:upper) { pool :guards, x: 0, y: 0, capacity: 4, image: :guy }
      guards.spawn x: 96, y: 64
      turn = 0
      game_loop do
        turn += 1
        turn < 200 ? guards.put_in_layer(%i[upper upper], showing: rand(0..3)) : guards.put_in_layer(%i[walking walking], showing: turn)
      end
    end
    shown = []
    player = game_player
    player.each_vblank { shown << player.screen.pixel(100, 66) if player[:turn] > 1 }
    player.run(program, frames: 40)

    assert_equal [RED], shown.uniq
  end

  # --- what it refuses ---

  def test_a_layer_the_stack_does_not_have_is_refused_naming_the_pool
    error = assert_raises(ArgumentError) do
      program do
        screen :tiled
        image(:guy, "#" => :red) { (["#" * 8] * 8).join("\n") }
        layers :ground, :upper
        guards = layer(:upper) { pool :guards, x: 0, y: 0, capacity: 4, image: :guy }
        game_loop { guards.put_in_layer :stairz }
      end
    end

    assert_match(/The pool :guards/, error.message)
    assert_match(/no layer of that name/, error.message)
  end

  def test_a_pool_that_draws_nothing_is_told_it_has_nothing_to_move
    error = assert_raises(ArgumentError) do
      program do
        screen :tiled
        layers :ground, :upper
        bullets = pool :bullets, x: 0, y: 0, capacity: 4
        game_loop { bullets.put_in_layer :ground }
      end
    end

    assert_match(/draw nothing/, error.message)
  end
end
