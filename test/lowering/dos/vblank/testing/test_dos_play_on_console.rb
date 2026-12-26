# frozen_string_literal: true

require "test_helper"
require "play_on_console_cases"

# A test's own `play` run on DOS's build, as `rake test:consoles` runs it.
class TestDosPlayOnConsole < Minitest::Test
  include PlayOnConsoleCases

  CONSOLE = :dos

  def test_a_picture_drawn_after_the_pass_gets_each_press_in_its_own_pass
    play PlayConsoleGames::TURNED_BOARD do
      wait frames: 5
      hold :a, frames: 1
      wait frames: 3
      press :b
      hold :a, frames: 2
      press :b
      wait frames: 2
      assert_equal 43, game[:x]
    end

    assert_equal 1, console_plays_checked
  end

  # Made before a Ractor runs a test, which cannot make it.
  VBlank::Testing::CartridgeCheckedPlayer.for(CONSOLE)
end
