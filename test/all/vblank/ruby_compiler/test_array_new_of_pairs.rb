# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `Array.new(count) { [name, handle] }.to_h` makes a Hash of what the game wrote, as Ruby does.
class TestArrayNewOfPairs < Minitest::Test
  include CompiledProgram

  def test_a_hash_made_of_pairs_from_array_new_picks_the_scene
    program = compiled_program do
      screen :bitmap
      scene(:first) { fill_rect 0, 0, 4, 4, :white }
      scene(:second) { fill_rect 8, 0, 4, 4, :white }
      which = 1
      names = %i[first second]
      scenes = Array.new(2) { |at| [at, names[at]] }.to_h
      game_loop do
        call scenes, number: which
        which += 1 if pressed(:start) # a write, so that which is a number the game keeps
      end
    end
    screen = game_player.run(program, frames: 2).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    assert_equal white, screen.pixel(8, 0)
    refute_equal white, screen.pixel(0, 0)
  end

  # The same Hash made where the game plays, in a scene.
  def test_a_hash_of_pairs_made_in_a_scene_body_is_read_there
    program = compiled_program do
      screen :bitmap
      scene(:first) { fill_rect 0, 0, 4, 4, :white }
      scene :second do
        marks = Array.new(2) { |at| [at, 8 * at] }.to_h
        fill_rect marks[1], 0, 4, 4, :white
      end
      which = 1
      game_loop do
        call({ 0 => :first, 1 => :second }, number: which)
        which += 1 if pressed(:start) # a write, so that which is a number the game keeps
      end
    end
    screen = game_player.run(program, frames: 2).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    assert_equal white, screen.pixel(8, 0)
  end
end
