# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `each_with_index` given no block, on an Array the game wrote, pairs each item with its place, so
# `to_h { |name, at| ... }` after it makes a Hash as Ruby does.
class TestEachWithIndexWithoutBlock < Minitest::Test
  include CompiledProgram

  def test_to_h_after_each_with_index_picks_the_scene_by_its_place
    program = compiled_program do
      screen :bitmap
      scene(:first) { fill_rect 0, 0, 4, 4, :white }
      scene(:second) { fill_rect 8, 0, 4, 4, :white }
      which = 1
      names = %i[first second]
      game_loop do
        call names.each_with_index.to_h { |name, at| [at, name] }, number: which
        which += 1 if pressed(:start) # a write, so that which is a number the game keeps
      end
    end
    screen = game_player.run(program, frames: 2).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    assert_equal white, screen.pixel(8, 0)
    refute_equal white, screen.pixel(0, 0)
  end
end
