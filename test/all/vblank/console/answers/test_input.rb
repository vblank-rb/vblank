# frozen_string_literal: true

require "test_helper"
require "all/vblank/console/answer_cases"

# The verbs of the reference's input page (.claude/dsl/input.md) that a console answers on its own,
# one case each (AnswerCases says what a case is held to).
class TestInputAnswers < Minitest::Test
  include AnswerCases

  # With no button held it reads 0, so the mark stands 40 in. The other game is what a reading of
  # 100 would show.
  def test_pulled
    assert_answer :pulled, shows: { [41, 44] => :red }, without: mark_at_reading_held,
                           stops: { dos: "part of how far a trigger is pulled" } do
      screen :tiled, backdrop: :blue
      image :mark, width: 8, height: 8, data: Array.new(64, :red)
      mark = sprite :mark, at: [0, 40]
      game_loop do
        mark.x = pulled(:a) + 40
      end
    end
  end

  private def mark_at_reading_held
    proc do
      screen :tiled, backdrop: :blue
      image :mark, width: 8, height: 8, data: Array.new(64, :red)
      sprite :mark, at: [140, 40]
      game_loop {}
    end
  end
end
