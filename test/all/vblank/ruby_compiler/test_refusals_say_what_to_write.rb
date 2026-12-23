# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# Lines a newcomer writes that the compiler does not build: each refusal says what to write
# in their place.
class TestRefusalsSayWhatToWrite < Minitest::Test
  include CompiledProgram

  private def refusal_of(&game)
    assert_raises(VBlank::RubyCompiler::Refused) { compiled_program(&game) }.message
  end

  def test_a_float_in_a_string_names_to_i
    message = refusal_of do
      screen :bitmap
      across = 0.0
      game_loop do
        across += 0.5
        draw_text "X #{across}", 8, 8, :white
      end
    end

    assert_includes message, 'write `#{across.to_i}`'
  end

  def test_a_string_made_in_play_inside_another_names_draw_number
    message = refusal_of do
      screen :bitmap
      score = 0
      game_loop do
        score += 1
        draw_text "SCORE #{score.to_s.rjust(3, "0")}", 8, 8, :white
      end
    end

    assert_includes message, "`draw_number` and `digits:` and `leading_zeros: true`"
  end

  def test_the_hour_of_a_time_setup_read_names_time_now_in_the_game_loop
    message = refusal_of do
      screen :bitmap
      started = Time.now
      game_loop do
        draw_number started.hour, 8, 8, :white
      end
    end

    assert_includes message, "write `Time.now.hour` in the game loop"
  end
end
