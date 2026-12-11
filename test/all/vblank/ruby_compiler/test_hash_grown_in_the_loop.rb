# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A Hash the game's loop makes itself, from a literal or `to_h`, can be given another key: it lives
# only while the pass is built, so Ruby's own work answers, as it does for a scene's dispatch.
class TestHashGrownInTheLoop < Minitest::Test
  include CompiledProgram

  def test_a_key_added_to_a_hash_made_in_the_loop_picks_the_scene
    program = compiled_program do
      screen :bitmap
      scene(:first) { fill_rect 0, 0, 4, 4, :white }
      scene(:second) { fill_rect 8, 0, 4, 4, :white }
      which = var :which, 1
      game_loop do
        scenes = 1.times.to_h { |k| [k, :first] }
        scenes[1] = :second
        call scenes, number: :which
      end
    end
    screen = game_player.run(program, frames: 2).screen
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    assert_equal white, screen.pixel(8, 0)
    refute_equal white, screen.pixel(0, 0)
  end

  # Whether the key is added is known only as the game plays; the Hash is read as it is built.
  def test_a_key_added_on_one_side_of_a_test_the_game_works_out_is_refused_naming_it
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      compiled_program do
        screen :bitmap
        n = var :n, 0
        game_loop do
          h = { a: 1 }
          h[:b] = 2 if n == 3
          fill_rect h.size * 10, 0, 4, 4, :white
        end
      end
    end

    assert_match(/test_hash_grown_in_the_loop.rb:\d+/, error.message)
  end

  def test_a_key_added_in_a_round_the_game_works_out_is_refused_naming_it
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      compiled_program do
        screen :bitmap
        n = var :n, 3
        game_loop do
          h = { a: 1 }
          n.times { |k| h[k] = 2 }
          fill_rect h.size * 10, 0, 4, 4, :white
        end
      end
    end

    assert_match(/test_hash_grown_in_the_loop.rb:\d+/, error.message)
  end
end
