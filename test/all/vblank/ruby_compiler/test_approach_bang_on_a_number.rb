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

  # Whether the number changes is known only as the game plays, so it is kept in a variable.
  def test_a_number_approached_on_one_side_of_a_test_the_game_works_out_changes_on_that_side_only
    [[3, 70], [4, 100]].each do |n, x|
      program = compiled_program do
        screen :bitmap
        count = var :count, n
        game_loop do
          at = 100
          at.approach!(0, 30) if count == 3
          fill_rect at, 0, 4, 4, :white
        end
      end

      assert_equal white, game_player.run(program, frames: 2).screen.pixel(x, 0), "n = #{n}"
    end
  end

  def test_a_number_approached_in_a_round_the_game_works_out_changes_once_a_round
    program = compiled_program do
      screen :bitmap
      count = var :count, 3
      game_loop do
        at = 100
        count.times { at.approach!(0, 30) }
        fill_rect at, 0, 4, 4, :white
      end
    end

    assert_equal white, game_player.run(program, frames: 2).screen.pixel(10, 0)
  end

  private def white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))
end
