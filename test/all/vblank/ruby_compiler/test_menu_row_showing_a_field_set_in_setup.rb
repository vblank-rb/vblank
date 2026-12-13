# frozen_string_literal: true

require "test_helper"

# A pause menu's state, kept in a class: whether a game is behind the menu, which changes what
# two rows say.
class PauseMenu
  game_variables :in_game, saved: false

  def initialize
    @in_game = 0
  end

  def start_game = @in_game = 1

  def end_game = @in_game = 0

  # A row whose words follow +@in_game+, which setup has changed since it was made.
  def rows(menu)
    menu.item(["NEW GAME", "END GAME"], showing: @in_game) { end_game }
    menu.item(["BACK", "RESUME"], showing: @in_game) { start_game }
  end
end

# `showing:` names the variable that picks a row's words, not the number it held when the line
# was walked.
class TestMenuRowShowingAFieldSetInSetup < Minitest::Test
  def test_a_row_follows_a_field_that_setup_set
    built = VBlank.game("PAUSE", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      pause = PauseMenu.new
      pause.start_game
      game_loop do
        menu(:pause, at: [8, 8]) { |m| pause.rows(m) }
      end
    end

    run = game_player.run(built.program(console: game_console), frames: 2)

    assert_equal 1, run[:pause_in_game]
  end
end
