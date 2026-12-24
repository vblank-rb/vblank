# frozen_string_literal: true

require "test_helper"

# A drop shown as a white sprite.
WhereDrop = Struct.new(:x, :y) do
  drawn_as :drop
end

# A scene that holds its drops in a written-out Array and never names them again.
class WhereLiteralScene < VBlank::Scene
  def initialize
    @drops = [WhereDrop.new(40, 40)]
  end

  def update; end
end

# The same, with the Array from `map`.
class WhereMapScene < VBlank::Scene
  def initialize
    @drops = [40].map { |x| WhereDrop.new(x, 40) }
  end

  def update; end
end

# The same, walked by the scene's update.
class WhereWalkedScene < VBlank::Scene
  def initialize
    @drops = [WhereDrop.new(40, 40)]
  end

  def update
    @drops.each { |drop| drop.y += 0 }
  end
end

# Where the drops of a game start, as a table above the game.
WHERE_STARTS = [WhereDrop.new(40, 40)]

# A scene that copies its drop from another.
class WhereCopyScene < VBlank::Scene
  def initialize
    @drops = [WhereDrop.new(40, 40).dup]
  end

  def update; end
end

# A scene with no drops.
class WhereEmptyScene < VBlank::Scene
  def update; end
end

# Which scene plays.
WhereClock = Struct.new(:passes)

# A tiled screen with a white drop and a blue ship, and whatever the block adds.
module WhereDropGame
  private def drop_game(console, &rest)
    VBlank.game("WHERE", consoles: [console]) do
      screen :tiled, backdrop: :black
      image(:drop, "#" => :white) { (["#" * 8] * 8).join("\n") }
      image(:ship, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      instance_exec(&rest)
    end
  end
end

# An Array of Structs drawn as sprites is drawn where setup made it, however it was made: in that
# scene, in that layer, and in front of the sprites declared before it and behind those after.
class TestDrawnArrayWhereMade < Minitest::Test
  include WhereDropGame

  WHITE = VBlank::Graphics::Color.resolve(:white)
  BLUE = VBlank::Graphics::Color.resolve(:blue)
  BLACK = VBlank::Graphics::Color.resolve(:black)

  # A pixel inside a drop, and a ship, at 40, 40.
  INSIDE = [44, 44].freeze

  def test_a_literal_made_by_a_scene_leaves_with_it
    assert_scene_drops_leave(WhereLiteralScene)
  end

  def test_an_array_from_map_made_by_a_scene_leaves_with_it
    assert_scene_drops_leave(WhereMapScene)
  end

  def test_a_literal_a_scene_walks_leaves_with_it
    assert_scene_drops_leave(WhereWalkedScene)
  end

  def test_a_literal_made_in_a_layer_is_in_it
    assert_equal BLUE, pixel(drop_game(game_console) do
      layers :back, :front
      drops = nil
      layer(:back) { drops = [WhereDrop.new(40, 40)] }
      layer(:front) { sprite :ship, image: :ship, at: [40, 40] }
      game_loop { drops.each { |drop| drop.y += 0 } }
    end)
  end

  def test_a_literal_is_behind_a_sprite_declared_after_it
    assert_behind_the_ship { [WhereDrop.new(40, 40)] }
  end

  def test_an_array_from_map_is_behind_a_sprite_declared_after_it
    assert_behind_the_ship { [40].map { |x| WhereDrop.new(x, 40) } }
  end

  def test_an_array_from_array_new_is_behind_a_sprite_declared_after_it
    assert_behind_the_ship { Array.new(1) { WhereDrop.new(40, 40) } }
  end

  def test_a_sum_of_arrays_is_behind_a_sprite_declared_after_it
    assert_behind_the_ship { [WhereDrop.new(40, 40)] + [WhereDrop.new(100, 40)] }
  end

  def test_a_dup_of_an_array_is_behind_a_sprite_declared_after_it
    assert_behind_the_ship { [WhereDrop.new(40, 40)].dup }
  end

  def test_a_dup_of_a_thing_made_by_a_scene_leaves_with_it
    assert_scene_drops_leave(WhereCopyScene)
  end

  def test_a_dup_of_a_thing_is_behind_a_sprite_declared_after_it
    assert_behind_the_ship { [WhereDrop.new(40, 40).dup] }
  end

  def test_a_clone_of_a_thing_is_behind_a_sprite_declared_after_it
    assert_behind_the_ship { [WhereDrop.new(40, 40).clone] }
  end

  def test_copies_of_a_table_of_starts_are_behind_a_sprite_declared_after_them
    assert_behind_the_ship { WHERE_STARTS.map(&:dup) }
  end

  def test_the_things_of_a_table_above_the_game_are_refused
    assert_premade_refused { game_loop {} }
  end

  def test_the_things_of_a_table_above_the_game_are_refused_where_a_walk_changes_them
    assert_premade_refused(at_line: true) { game_loop { @drops.each { |drop| drop.y += 1 } } }
  end

  def test_an_array_made_after_a_sprite_is_in_front_of_it
    assert_equal WHITE, pixel(drop_game(game_console) do
      sprite :ship, image: :ship, at: [40, 40]
      drops = [WhereDrop.new(40, 40)]
      game_loop {}
    end)
  end

  private def assert_premade_refused(at_line: false, &loop_of_game)
    game = drop_game(game_console) do
      @drops = WHERE_STARTS
      instance_exec(&loop_of_game)
    end
    error = assert_raises(VBlank::BuildError) { game.program(console: game_console) }

    assert_match(/made before the game started.*`@drops = STARTS\.map\(&:dup\)`/m, error.message)
    assert_match(/test_drawn_array_where_made\.rb:\d+: The Array/, error.message) if at_line
  end

  private def assert_behind_the_ship(&made)
    assert_equal BLUE, pixel(drop_game(game_console) do
      drops = made.call
      sprite :ship, image: :ship, at: [40, 40]
      game_loop {}
    end)
  end

  private def assert_scene_drops_leave(scene_class)
    game = drop_game(game_console) do
      clock = WhereClock.new(0)
      play = scene(scene_class)
      after = scene(WhereEmptyScene)
      game_loop do
        clock.passes += 1
        if clock.passes < 4
          play.update
        else
          after.update
        end
      end
    end

    assert_equal WHITE, pixel(game, frames: 3)
    assert_equal BLACK, pixel(game, frames: 12)
  end

  private def pixel(game, frames: 4)
    game_player.run(game.program(console: game_console), frames: frames).screen.pixel(*INSIDE)
  end
end
