# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `Array.new(count) { sprite ... }` makes a sprite for each place, as Ruby makes one object for each
# place; the Array of them is the game's to read, as `(0...count).map` is.
class TestArrayNewOfSprites < Minitest::Test
  include CompiledProgram

  def test_a_sprite_made_for_each_place_of_array_new_is_shown_and_can_be_moved
    program = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      shown = 0
      scene :one do
        dots = Array.new(3) { |n| sprite :"p#{n}", image: :dot, at: [8 + (n * 16), 16] }
        dots[1].x = 100
      end
      game_loop do
        call({ 0 => :one }, number: shown)
        shown += 1 if pressed(:start) # a write, so that shown is a number the game keeps
      end
    end
    screen = game_player.run(program, frames: 3).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    assert_equal white, screen.pixel(10, 18)
    assert_equal white, screen.pixel(102, 18)
    refute_equal white, screen.pixel(26, 18)
  end
end
