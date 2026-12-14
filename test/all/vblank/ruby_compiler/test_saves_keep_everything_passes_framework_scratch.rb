# frozen_string_literal: true

require "test_helper"

# What the framework makes for its own drawing work is never the game's state:
# `saves_keep_everything` does not ask a record to keep it.
class TestSavesKeepEverythingPassesFrameworkScratch < Minitest::Test
  class Bar
    def initialize(build)
      @bar = build.redraw_on_change(:bar) { build.fill_rect 0, 0, 240, 40, :red }
      @bar.changed
    end

    def tick(pass)
      @bar.changed if pass == 2
      @bar.draw
    end
  end

  class View
    def initialize(build)
      @bar = Bar.new(build)
    end

    def tick(pass) = @bar.tick(pass)
  end

  def test_a_redraw_on_change_picture_is_not_asked_to_be_kept
    game = VBlank.game("PICSAVE", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      clear_screen :black
      pass = 0
      view = View.new(self)
      hearts = 3
      save_data(:file) { keep hearts, pass }
      saves_keep_everything
      game_loop do
        pass += 1
        view.tick(pass)
      end
    end

    assert game.program(console: game_console)
  end
end
