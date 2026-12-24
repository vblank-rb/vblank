# frozen_string_literal: true

require "test_helper"

# A game's tests stop where its build stops. Every run's player checks a test's program the way
# VBlank.build checks a game before it makes anything (Testing::BuildChecks), so a slip the build
# refuses in plain words is refused in the same words here, naming the verb and the line, rather
# than reaching a lowering and failing far from the line.
class TestCheckedPlayer < Minitest::Test
  # A sound's loudness is a setting written in the program; a variable there is the author's slip.
  def test_a_game_number_where_a_verb_takes_a_written_one_is_refused_naming_the_verb
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      loudness = 10
      game_loop do
        loudness += 1 if pressed(:a) # a write, so that loudness is a number the game keeps
        beep 440, volume: loudness
        wait_vblank
      end
    end
    b.finalize_program

    error = assert_raises(VBlank::IR::Guardrails::ValidationError) { game_player.run(b.program, frames: 2) }

    assert_match(/`beep`/, error.message)
    assert_match(/test_checked_player\.rb:\d+/, error.message, "it names the line the author wrote")
    assert_match(/works out as it runs/, error.message)
  end

  # A program built for one console and played on the run of another plays that console's loop order
  # against the other's cartridge, so hidden numbers and sprites are a pass apart and the test fails
  # far from its cause. The interpreter's run is the answer key and plays any; a computer build's
  # run as the Advance refuses another console's program like any other.
  def test_a_game_built_for_another_console_is_refused_naming_the_test
    other = game_console == :gba ? :gbc : :gba
    program = VBlank.game("OTHER", consoles: [other]) do
      screen :bitmap
      game_loop { wait_vblank }
    end.program(console: other)
    return game_player.run(program, frames: 2) if game_player.is_a?(VBlank::Testing::InterpreterPlayer)

    error = assert_raises(VBlank::Testing::BuildChecks::BuiltForAnotherConsole) { game_player.run(program, frames: 2) }

    assert_match(/test_checked_player\.rb:\d+/, error.message, "it names the test")
    assert_match(/game_console/, error.message, "it says what to build for")
  end
end
