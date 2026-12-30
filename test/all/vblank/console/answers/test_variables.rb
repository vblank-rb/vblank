# frozen_string_literal: true

require "test_helper"
require "all/vblank/console/answer_cases"

# The verbs of the reference's variables page (.claude/dsl/variables.md) that a console answers on
# its own, one case each (AnswerCases says what a case is held to). The save verbs show what they
# keep by where a red mark stands.
class TestVariableAnswers < Minitest::Test
  include AnswerCases

  # The number a save starts with, with nothing saved yet.
  def test_save_var
    assert_answer :save_var, shows: { [41, 44] => :red }, without: mark_at_nought, stops: { ps1: "part of save memory" } do
      screen :tiled, backdrop: :blue
      image :mark, width: 8, height: 8, data: Array.new(64, :red)
      best = save_var(:best, 40)
      mark = sprite :mark, at: [0, 40]
      game_loop do
        mark.x = best
      end
    end
  end

  private def mark_at_nought
    proc do
      screen :tiled, backdrop: :blue
      image :mark, width: 8, height: 8, data: Array.new(64, :red)
      sprite :mark, at: [0, 40]
      game_loop {}
    end
  end

  # 40 is saved, the number is changed to nought, and loading brings 40 back.
  def test_save_data
    assert_answer :save_data, shows: { [41, 44] => :red }, without: forgotten_hearts, stops: { ps1: "part of save memory" } do
      screen :tiled, backdrop: :blue
      image :mark, width: 8, height: 8, data: Array.new(64, :red)
      hearts = 3
      file = save_data(:file) { keep hearts }
      mark = sprite :mark, at: [0, 40]
      pass = 0
      game_loop do
        pass += 1
        if pass == 1
          hearts = 40
          file[0].save
        end
        if pass == 2
          hearts = 0
          file[0].load
        end
        mark.x = hearts
      end
    end
  end

  # The same numbers with nothing to bring them back.
  private def forgotten_hearts
    proc do
      screen :tiled, backdrop: :blue
      image :mark, width: 8, height: 8, data: Array.new(64, :red)
      hearts = 3
      mark = sprite :mark, at: [0, 40]
      pass = 0
      game_loop do
        pass += 1
        hearts = 40 if pass == 1
        hearts = 0 if pass == 2
        mark.x = hearts
      end
    end
  end

  # What a list of things to keep names goes into the record it is given to.
  def test_save_list
    assert_answer :save_list, needs: :save_data, shows: { [41, 44] => :red }, without: forgotten_hearts,
                             stops: { ps1: "part of save memory" } do
      screen :tiled, backdrop: :blue
      image :mark, width: 8, height: 8, data: Array.new(64, :red)
      hearts = 3
      file = save_data(:file)
      kept = save_list
      kept.keep hearts
      kept.keep_in file
      mark = sprite :mark, at: [0, 40]
      pass = 0
      game_loop do
        pass += 1
        if pass == 1
          hearts = 40
          file[0].save
        end
        if pass == 2
          hearts = 0
          file[0].load
        end
        mark.x = hearts
      end
    end
  end
end
