# frozen_string_literal: true

require "test_helper"

# `starting_with` on a game the compiler builds: a local that holds names starts at a name, and a
# start for a number is checked once the build knows every place the game keeps (the compiler
# builds a game again where a first build did not know one).
class TestChosenStarts < Minitest::Test
  private def started(**starts)
    VBlank.game("STARTS", consoles: [VBlank::Testing.console], plain_ruby: :compiled) do
      screen :bitmap
      mode = :title
      steps = 0
      score = 0
      game_loop do
        steps += 1
        mode = :playing if steps == 3
        score += 1 if mode == :playing
      end
    end.starting_with(**starts)
  end

  def test_a_local_of_names_starts_at_a_name
    played = game_player.run(started(mode: :playing).program(console: game_console), frames: 2)

    assert_equal 2, played[:score]
  end

  def test_a_name_the_game_never_gives_is_refused
    error = assert_raises(ArgumentError) { started(mode: :playin).program(console: game_console) }

    assert_match(/:playin/, error.message)
    assert_match(/:title, :playing/, error.message)
  end

  def test_a_start_for_a_number_the_game_changes_is_taken
    played = game_player.run(started(steps: 10).program(console: game_console), frames: 1)

    assert_equal 11, played[:steps]
  end

  def test_a_start_for_a_name_no_local_has_is_refused
    error = assert_raises(ArgumentError) { started(lives: 3).program(console: game_console) }

    assert_match(/no variable or list :lives/, error.message)
  end
end
