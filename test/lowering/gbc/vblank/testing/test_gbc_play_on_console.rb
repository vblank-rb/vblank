# frozen_string_literal: true

require "test_helper"
require "play_on_console_cases"

# A test's own `play` run on the Game Boy Color's build, as `rake test:consoles` runs it.
class TestGbcPlayOnConsole < Minitest::Test
  include PlayOnConsoleCases

  CONSOLE = :gbc

  # Made before a Ractor runs a test, which cannot make it.
  VBlank::Testing::CartridgeCheckedPlayer.for(CONSOLE)

  BLUE_START = VBlank.game("BLUESTART", consoles: %i[gba gbc]) do
    screen :bitmap
    clear_screen :blue
    game_loop {}
  end

  BLACK_START = VBlank.game("BLUESTART", consoles: %i[gba gbc]) do
    screen :bitmap
    clear_screen :black
    game_loop {}
  end

  # A play with no steps ends in the first frame since the screen came on, which the console
  # leaves blank, whatever is drawn.
  def test_a_first_screen_in_colour_passes_a_play_with_no_steps
    play(BLUE_START) {}

    assert_equal 1, console_plays_checked
  end

  def test_a_wrong_first_picture_fails_once_it_is_shown
    @player_class = player_building(BLACK_START)
    failure = assert_raises(Minitest::Assertion) { play(BLUE_START) { wait frames: 1 } }

    assert_includes failure.message, "does not play this game as the model does"
  end

  # A screen that came on a frame before the play ends shows its picture, where the model's is
  # still blank. The black picture here must not pass for a blank one.
  def test_a_screen_switched_on_a_frame_early_fails
    @player_class = player_of_console do
      define_method(:end_before_first_picture) do |*moment|
        hold_at_last_pass
        play_frame
        super(*moment)
      end
      private :end_before_first_picture
    end
    failure = assert_raises(Minitest::Assertion) { play(BLACK_START) {} }

    assert_includes failure.message, "does not play this game as the model does"
  end
end
