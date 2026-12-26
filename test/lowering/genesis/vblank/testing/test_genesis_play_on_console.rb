# frozen_string_literal: true

require "test_helper"
require "play_on_console_cases"

# A test's own `play` run on the Sega Genesis's build, as `rake test:consoles` runs it.
class TestGenesisPlayOnConsole < Minitest::Test
  include PlayOnConsoleCases

  CONSOLE = :genesis

  # Made before a Ractor runs a test, which cannot make it.
  VBlank::Testing::CartridgeCheckedPlayer.for(CONSOLE)

  # The cartridge stops where the model goes on, which is a fault of the game on this console.
  def test_a_cartridge_that_stops_fails_the_play_and_names_the_step
    failure = assert_raises(Minitest::Assertion) do
      play PlayConsoleGames::FAR_CAMERA do
        wait frames: 2
        press :a
        wait frames: 2
      end
    end

    assert_includes failure.message, "stopped"
    assert_includes failure.message, "moved the camera past"
    assert_includes failure.message, "step 2, press a"
  end

  def test_a_processor_fault_is_not_the_stop_the_test_expects
    @player_class = player_building(PlayConsoleGames::FAR_CAMERA)
    failure = assert_raises(Minitest::Assertion) do
      assert_raises(VBlank::IR::ProgramError) do
        play(PlayConsoleGames::FILLS_LATER) { hold :a, frames: 6 }
      end
    end

    assert_includes failure.message, "stopped, and not as the model did"
    assert_includes failure.message, "moved the camera past"
    assert_includes failure.message, "`trail` is full"
  end
end
