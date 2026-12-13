# frozen_string_literal: true

require "test_helper"

# A hand-made block given to `Builder#instance_eval` is built as a game is.
class TestCompiledBlocks < Minitest::Test
  OVER = 2

  # A number the scenes change themselves, and a `case` in the loop that picks the scene by it,
  # written on a Builder made by hand: the compiler knows `state` is written only after a second
  # round of the build.
  def test_a_state_changed_inside_scenes_picks_them_on_a_builder_made_by_hand
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      state = 0
      step = 0
      ran_title = 0
      ran_play = 0
      ran_over = 0
      scene(:title) do
        ran_title += 1
        state = 1 if step == 2
      end
      scene(:play) do
        ran_play += 1
        state = OVER if step == 5
      end
      scene(:over) do
        ran_over += 1
        state = 0 if step == 8
      end
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        when OVER then call :over
        end
        step += 1
      end
    end
    builder.finalize_program
    played = game_player.run(builder.program, frames: 10)

    assert_equal [4, 3, 3], [played[:ran_title], played[:ran_play], played[:ran_over]]
  end
end
