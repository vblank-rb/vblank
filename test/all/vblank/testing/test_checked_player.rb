# frozen_string_literal: true

require "test_helper"

# A game's tests stop where its build stops. Every run's player checks a test's program the way
# VBlank.build checks a game before it makes anything (Testing::BuildChecks), so a slip the build
# refuses in plain words is refused in the same words here, naming the verb and the line, rather
# than reaching a lowering and failing far from the line.
class TestCheckedPlayer < Minitest::Test
  BuildChecks = VBlank::Testing::BuildChecks

  # A sound's loudness is a setting written in the program; a variable there is the author's slip.
  def test_a_game_number_where_a_verb_takes_a_written_one_is_refused_naming_the_verb
    b = Builder.new
    b.instance_eval do
      screen :bitmap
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

  # What a console's build does not make yet, a verb or a part of one, is a skip on a cartridge's
  # run: the game is not wrong, and the build cannot make it. What the console cannot do is not.
  def test_a_part_the_consoles_build_does_not_make_yet_is_a_skip
    skip_raised = assert_raises(Minitest::Skip) { BuildChecks.refuse_unmade!(sprite_in_front(:snes)) }

    assert_includes skip_raised.message, "`sprite` (in_front)"
    assert_nil BuildChecks.refuse_unmade!(turned_sprite(:gbc))
  end

  # A computer's player plays the computer's build, so what only the console's own build does not
  # make yet stops nothing there, and what the console cannot do still does.
  def test_a_computers_player_is_stopped_by_hardware_and_not_by_what_is_not_made
    BuildChecks.refuse_unbuildable!(sprite_in_front(:snes), computer: true)

    assert_raises(VBlank::IR::Guardrails::ValidationError) { BuildChecks.refuse_unbuildable!(sprite_in_front(:snes)) }
    assert_raises(VBlank::IR::Guardrails::ValidationError) { BuildChecks.refuse_unbuildable!(turned_sprite(:gbc), computer: true) }
  end

  # A verb a game writes that is not made yet is left to the computer, and the lines it is made of
  # are then asked in their own right: what the console cannot do of them still stops the game.
  def test_a_computers_player_is_stopped_by_hardware_under_a_verb_that_is_not_made_yet
    error = assert_raises(VBlank::IR::Guardrails::ValidationError) do
      BuildChecks.refuse_unbuildable!(shaped_instrument(:gbc), computer: true)
    end

    assert_includes error.message, "`envelope:`"
  end

  private def shaped_instrument(console)
    VBlank.game("SHAPED", consoles: [console]) do
      screen :bitmap
      piano = instrument :piano, pcm: [40, -40] * 200, rate: 8000, note: :C4, envelope: { release: 0.1 }
      game_loop { piano.play(:C4) if pressed(:a) }
    end.program(console: console)
  end

  private def sprite_in_front(console)
    VBlank.game("IN FRONT", consoles: [console]) do
      screen :tiled
      image :box, "#" => :red do
        "########\n" * 8
      end
      sprite :box, at: [0, 0], in_front: true
      game_loop {}
    end.program(console: console)
  end

  private def turned_sprite(console)
    VBlank.game("TURNED", consoles: [console]) do
      screen :tiled
      image :box, "#" => :red do
        "########\n" * 8
      end
      box = sprite :box, at: [0, 0]
      game_loop { box.face_angle 90 }
    end.program(console: console)
  end
end
