# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `approach!` on a number a game keeps changes that number, as PLAIN_RUBY.md says.
class TestApproachBangOnANumber < Minitest::Test
  include CompiledProgram

  def test_a_kept_number_approaches_its_target_in_place_each_pass
    program = compiled_program do
      screen :bitmap
      fading = 100
      game_loop do
        fading.approach!(0, 30)
        fill_rect fading, 0, 4, 4, :white
      end
    end
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))
    [[1, 70], [3, 10], [5, 0]].each do |frames, x|
      screen = game_player.run(program, frames: frames).screen
      assert_equal white, screen.pixel(x, 0), "after #{frames} passes the box is at #{x}"
    end
  end

  # Whether the number changes is known only as the game plays, which a number built in is not.
  def test_a_number_approached_on_one_side_of_a_test_the_game_works_out_is_refused_naming_the_line
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      compiled_program do
        screen :bitmap
        n = var :n, 3
        game_loop do
          x = 100
          x.approach!(0, 30) if n == 3
          fill_rect x, 0, 4, 4, :white
        end
      end
    end

    assert_match(/test_approach_bang_on_a_number.rb:\d+/, error.message)
  end

  def test_a_number_approached_in_a_round_the_game_works_out_is_refused_naming_the_line
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      compiled_program do
        screen :bitmap
        n = var :n, 3
        game_loop do
          x = 100
          n.times { x.approach!(0, 30) }
          fill_rect x, 0, 4, 4, :white
        end
      end
    end

    assert_match(/test_approach_bang_on_a_number.rb:\d+/, error.message)
  end
end
