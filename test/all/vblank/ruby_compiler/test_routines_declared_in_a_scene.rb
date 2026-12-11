# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A `once_a_frame` or `each_pass` written in a scene's block declares a routine of the game, as a
# `func` there does, and the routine runs on the passes after it: the scene's block is game code,
# and the declaration is one of its lines.
class TestRoutinesDeclaredInAScene < Minitest::Test
  include RubyAnswers

  def test_a_once_a_frame_and_an_each_pass_written_in_a_scene_run
    player = played_game(4, :compiled) do
      mode = :play
      frames = 0
      steps = 0
      stood = 0
      scene(:play) do
        once_a_frame { frames += 1 }
        each_pass(:stepping) { steps += 2 }.start
      end
      scene(:still) { stood += 1 }
      game_loop do
        mode = :still if pressed(:a)
        call mode
      end
    end

    assert_operator player[:frames], :>=, 3
    assert_operator player[:steps], :>=, 6
  end
end
