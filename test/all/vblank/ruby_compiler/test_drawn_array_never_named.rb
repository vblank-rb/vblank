# frozen_string_literal: true

require "test_helper"

# A drop shown as a white sprite.
UnnamedDrop = Struct.new(:x, :y) do
  drawn_as :drop
end

# Where drops start, kept above the game.
UNNAMED_STARTS = [UnnamedDrop.new(40, 40)].freeze

# A scene that fills its drops as it is made and never names them again.
class UnnamedDropScene < VBlank::Scene
  def initialize
    @drops = Array.new(capacity: 4)
    @drops << UnnamedDrop.new(40, 40)
  end

  def update; end
end

# A tiled screen with a drop's picture, and whatever the block adds.
module UnnamedDropGame
  private def drop_game(console, &rest)
    VBlank.game("UNNAMED", consoles: [console]) do
      screen :tiled, backdrop: :black
      image(:drop, "#" => :white) { (["#" * 8] * 8).join("\n") }
      instance_exec(&rest)
    end
  end
end

# An Array of Structs drawn as sprites that setup fills and no line of the game names: Ruby holds
# the things, so they are on the screen.
class TestDrawnArrayNeverNamed < Minitest::Test
  include UnnamedDropGame

  WHITE = VBlank::Graphics::Color.resolve(:white)
  BLACK = VBlank::Graphics::Color.resolve(:black)

  # A pixel inside a drop at 40, 40.
  INSIDE = [44, 44].freeze

  def test_an_array_setup_added_to
    assert_equal WHITE, pixel(drop_game(game_console) do
      drops = Array.new(capacity: 4)
      drops << UnnamedDrop.new(40, 40)
      game_loop {}
    end)
  end

  def test_an_array_made_with_its_things
    assert_equal WHITE, pixel(drop_game(game_console) do
      drops = Array.new(1, capacity: 4) { UnnamedDrop.new(40, 40) }
      game_loop {}
    end)
  end

  def test_an_array_an_object_of_the_game_holds
    assert_equal WHITE, pixel(drop_game(game_console) do
      held = { drops: Array.new(capacity: 4) }
      held[:drops] << UnnamedDrop.new(40, 40)
      game_loop {}
    end)
  end

  def test_an_array_of_a_scene_class
    assert_equal WHITE, pixel(drop_game(game_console) do
      play = scene(UnnamedDropScene)
      game_loop { play.update }
    end)
  end

  def test_an_array_in_a_draw_order
    assert_equal WHITE, pixel(drop_game(game_console) do
      drops = Array.new(capacity: 4)
      drops << UnnamedDrop.new(40, 40)
      post = sprite(:drop, at: [100, 40])
      draw_in_order(post, drops) { |thing| thing.y }
      game_loop {}
    end)
  end

  # What setup holds is drawn, so an Array setup only reads to fill another is on the screen.
  def test_an_array_setup_only_reads_to_fill_another
    assert_equal WHITE, pixel(drop_game(game_console) do
      starts = [UnnamedDrop.new(40, 40)]
      drops = Array.new(capacity: 4)
      starts.each { |start| drops << UnnamedDrop.new(start.x + 64, start.y) }
      game_loop {}
    end)
  end

  # A constant above the game is made before setup, so it is a table that setup reads.
  def test_a_constant_above_the_game_is_a_table_not_drawn
    assert_equal BLACK, pixel(drop_game(game_console) do
      drops = Array.new(capacity: 4)
      UNNAMED_STARTS.each { |start| drops << UnnamedDrop.new(start.x + 64, start.y) }
      game_loop {}
    end)
  end

  # Ruby drops an Array nothing holds, so it is not shown.
  def test_an_array_nothing_holds_is_not_drawn
    assert_equal BLACK, pixel(drop_game(game_console) do
      fill = lambda do
        drops = Array.new(capacity: 4)
        drops << UnnamedDrop.new(40, 40)
        nil
      end
      fill.call
      game_loop {}
    end)
  end

  # An Array with nothing in it that no line names adds nothing to the program.
  def test_an_empty_array_never_named_costs_nothing
    without = drop_game(game_console) { game_loop {} }
    with = drop_game(game_console) do
      drops = Array.new(capacity: 4)
      game_loop {}
    end

    assert_equal without.program(console: game_console).to_h, with.program(console: game_console).to_h
  end

  private def pixel(game)
    game_player.run(game.program(console: game_console), frames: 4).screen.pixel(*INSIDE)
  end
end
