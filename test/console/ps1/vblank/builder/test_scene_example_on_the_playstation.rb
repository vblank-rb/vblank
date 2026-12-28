# frozen_string_literal: true

require "test_helper"
require "written_examples"
require "tmpdir"

# The complete example under "What a PlayStation game looks like" on the PlayStation's page: it
# builds as it is written and draws the scene it tells of, a board with pieces on it seen by a
# camera that moves, and a line of text over it.
class TestSceneExampleOnThePlayStation < Minitest::Test
  include WrittenExamples

  # The example names a game with a constant of Object, which only the main Ractor may set.
  runs_on_the_main_ractor!

  SECTION = /^## What a PlayStation game looks like\n.*?(?=^## )/m

  def test_the_example_draws_the_board_the_pieces_and_the_text
    colors = colors_after(2)

    { orange: 2000, gray: 2000, red: 300, white: 300 }.each do |color, least|
      assert_operator colors.flatten.count(VBlank::Testing.shown(color)), :>=, least, "#{color} on screen"
    end
    letters = colors[8...16].sum { |row| row[100...220].count(VBlank::Testing.shown(:white)) }
    assert_operator letters, :>=, 50, "the line of text at the top"
  end

  def test_the_camera_of_the_example_moves
    refute_equal colors_after(2), colors_after(60)
  end

  # The screen of the example after +frames+, a row of colors for each line.
  private def colors_after(frames)
    screen = played(frames).screen
    Array.new(screen.height) { |y| Array.new(screen.width) { |x| screen.pixel(x, y) } }
  end

  private def played(frames)
    section = VBlank.root.join(".claude/dsl/playstation.md").read[SECTION]
    example = ruby_examples(section.to_s).fetch(0)
    before = constants_of_object
    Dir.mktmpdir do |folder|
      path = File.join(folder, "board.rb")
      File.write(path, example.code)
      game_player.run(whole_game(path).program, frames: frames)
    end
  ensure
    forget_constants_since(before) if before
  end
end
