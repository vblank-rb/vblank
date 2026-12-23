# frozen_string_literal: true

require "test_helper"
require "stringio"

# A walker shown as a white sprite.
SizedWalker = Struct.new(:x, :y) do
  drawn_as :walker
end

# A walker with pictures for each way it faces.
SizedTurner = Struct.new(:x, :y) do
  drawn_as facing: { right: %i[walker walker], left: %i[walker walker] }, rate: 4
end

# An Array of Structs drawn as sprites that the game wrote with no `capacity:`, so its size is
# the number of things setup put in it. Ruby holds those things, so they are on the screen.
class TestDrawnArrayNoCapacity < Minitest::Test
  WHITE = VBlank::Graphics::Color.resolve(:white)
  BLACK = VBlank::Graphics::Color.resolve(:black)

  def test_an_array_written_as_its_things
    shown = play do
      walkers = [SizedWalker.new(40, 40), SizedWalker.new(100, 40)]
      game_loop { walkers.each { |walker| walker.x += 1 } }
    end

    assert_equal WHITE, shown.pixel(50, 44)
    assert_equal WHITE, shown.pixel(110, 44)
  end

  def test_an_array_that_map_makes
    shown = play do
      walkers = [40, 100].map { |x| SizedWalker.new(x, 40) }
      game_loop { walkers.each { |walker| walker.x += 1 } }
    end

    assert_equal WHITE, shown.pixel(110, 44)
  end

  def test_an_array_no_line_of_the_game_loop_names
    shown = play do
      walkers = [SizedWalker.new(40, 40)]
      game_loop {}
    end

    assert_equal WHITE, shown.pixel(44, 44)
  end

  def test_an_array_filled_in_setup_from_empty
    shown = play do
      walkers = []
      walkers << SizedWalker.new(40, 40)
      game_loop {}
    end

    assert_equal WHITE, shown.pixel(44, 44)
  end

  def test_each_thing_answers_its_verbs
    shown = play do
      walkers = [SizedTurner.new(40, 40)]
      post = sprite(:walker, at: [46, 44])
      mark = sprite(:walker, at: [0, 100])
      game_loop do
        walkers.each do |walker|
          walker.face :left
          walker.move :right
          mark.x = 120 if walker.overlaps?(post)
        end
      end
    end

    assert_equal WHITE, shown.pixel(53, 41), "the walker moved right"
    assert_equal WHITE, shown.pixel(124, 104), "the walker overlaps the post"
  end

  def test_blocked_by_and_put_in_layer_in_setup
    shown = play do
      tiles :walls, "#" => :walker, solid: ["#"]
      wall = background(:wall, tiles: :walls, map: ["        #"] * 8)
      layers :back, :front
      walkers = [SizedWalker.new(40, 40)]
      walkers.blocked_by wall
      walkers.put_in_layer :front
      game_loop { walkers.each { |walker| walker.move :right, 2 } }
    end

    assert_equal WHITE, shown.pixel(50, 44)
  end

  def test_a_thing_taken_out_of_it
    shown = play do
      walkers = [SizedWalker.new(40, 40), SizedWalker.new(100, 40)]
      game_loop { walkers.delete_if { |walker| walker.x == 40 } }
    end

    assert_equal BLACK, shown.pixel(44, 44)
    assert_equal WHITE, shown.pixel(104, 44)
  end

  # The console sets aside its sprites before the game starts, so an Array the game adds to says
  # how many it can hold.
  def test_an_array_the_game_adds_to_must_say_its_capacity
    message = refusal do
      walkers = [SizedWalker.new(40, 40)]
      game_loop { walkers << SizedWalker.new(10, 10) if walkers.size < 2 }
    end

    assert_match(/Array `walkers`.*capacity/m, message)
  end

  private def play(&block)
    game_player.run(game(&block).program(console: game_console), frames: 8).screen
  end

  private def game(&block)
    VBlank.game("SIZED", consoles: [game_console]) do
      screen :tiled, backdrop: :black
      image(:walker, "#" => :white) { (["#" * 8] * 8).join("\n") }
      instance_exec(&block)
    end
  end

  private def refusal(&block)
    error = assert_raises(StandardError) do
      VBlank.build("SIZED", console: game_console, out: StringIO.new, err: StringIO.new) do
        screen :tiled
        image(:walker, "#" => :white) { (["#" * 8] * 8).join("\n") }
        instance_exec(&block)
      end
    end
    error.message
  end
end
