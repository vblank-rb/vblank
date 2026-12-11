# frozen_string_literal: true

require "test_helper"

# Above the game loop the code runs as Ruby, and Ruby takes any object as true. A test on a value
# the game works out (`over == 1`) is such an object, so the build stops and names the line.
class TestSetupTestOnGameValue < Minitest::Test
  def test_an_if_on_a_game_value_above_the_loop_is_refused_naming_its_line
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("SETUPIF", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        over = var :over, 0
        if over == 1
          clear_screen :red
        else
          clear_screen :blue
        end
        game_loop {}
      end.program(console: game_console)
    end

    assert_match(/test_setup_test_on_game_value\.rb:13/, error.message)
    assert_match(/game_loop|scene/, error.message)
  end

  def test_a_test_on_a_plain_number_above_the_loop_still_works
    game = VBlank.game("SETUPNUMBER", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      lives = 3
      if lives > 2
        clear_screen :red
      else
        clear_screen :blue
      end
      game_loop {}
    end

    assert_equal VBlank::Testing.shown(:red), game_player.run(game.program(console: game_console), frames: 2).screen.pixel(5, 5)
  end
end
