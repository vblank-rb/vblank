# frozen_string_literal: true

require "test_helper"
require "painting_after_a_title_tests"

# A Color paints nothing while a tiled screen is up, and its tiles stay whole. The build warns of
# each line that is lost (test_ir_guardrail_loop_drawing_on_another_screen.rb).
class TestGBCPaintingOverTiles < Minitest::Test
  include PaintingAfterATitleGame

  VBlank::Testing::InRactors.share_constants(self)

  GBC = VBlank::IR::Backends::GBC

  def test_painting_over_the_tiles_leaves_them_as_they_are
    shown = GBC::HeadlessRun.new.run(painting_routine_game.program(console: :gbc), frames: 10).screen
    bare = painting_routine_game(paints: false).program(console: :gbc)

    assert_equal pixels(Reference.new.run(bare, frames: 10).screen), pixels(shown)
  end

  private def pixels(screen) = Array.new(144) { |y| Array.new(160) { |x| screen.pixel(x, y) } }
end
