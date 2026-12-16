# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A sprite whose line is in a branch the game plays does not exist, in Ruby, until that line runs.
# Its picture is not on the screen before then, and never where the line never runs.
class TestSpriteMadeInABranchPicture < Minitest::Test
  include CompiledProgram

  RED = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:red))

  # A bitmap sprite is copied onto the picture a pass after its line runs on every console.
  def test_a_bitmap_sprite_shows_only_after_its_line_runs
    assert_equal shown_from_pass(5), reds(:bitmap, 4)
  end

  def test_a_tiled_sprite_shows_only_after_its_line_runs
    assert_equal shown_from_pass(4 + framework_drawing_lag), reds(:tiled, 4)
  end

  def test_a_sprite_whose_line_never_runs_is_never_shown
    assert_equal [false] * 8, reds(:bitmap, 99)
    assert_equal [false] * 8, reds(:tiled, 99)
  end

  # The eight passes' answers when the picture first shows after +pass+ passes. A sprite is drawn
  # by the framework, so a console that draws it from the pass before shows it one pass later.
  private def shown_from_pass(pass) = (1..8).map { |frames| frames >= pass }

  # Whether pixel (19, 19), inside the sprite, is red after each of the first eight passes.
  private def reds(kind, making_pass)
    (1..8).map do |frames|
      program = compiled_program do
        screen kind
        image(:hero, "#" => :red) { (["#" * 8] * 8).join("\n") }
        hero = nil
        m = 0
        func :play do
          hero = sprite :hero, at: [16, 16] if m == making_pass
        end
        game_loop { m += 1; call :play }
      end
      game_player.run(program, frames: frames).screen.pixel(19, 19) == RED
    end
  end
end
