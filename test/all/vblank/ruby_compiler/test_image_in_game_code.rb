# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An `image` written in a scene or a func is made once, while the game is built, wherever it is
# written: its block is plain Ruby that gives the picture's letters.
class TestImageInGameCode < Minitest::Test
  include RubyAnswers

  # The pixels of the picture, as the game draws it.
  private def pictures(points, &game)
    player = game_player
    player.run(built_program(:compiled, &game), frames: 3)
    points.map { |x, y| player.screen.pixel(x, y) }
  end

  def test_an_image_in_a_scene_is_drawn
    built = pictures([[11, 21], [40, 21]]) do
      screen :bitmap
      state = 0
      scene :play do
        image :block, "#" => :red do
          "####\n" * 4
        end
        clear_screen :black
        blit :block, 10, 20
        state = 0
      end
      game_loop do
        case state
        when 0 then call :play
        end
      end
    end

    refute_equal 0, built.first
    assert_equal 0, built.last
  end

  def test_an_image_in_a_func_is_drawn
    built = pictures([[11, 20]]) do
      screen :bitmap
      func :show do
        image :block, "#" => :green, "." => :transparent do
          "#" * 4 + "\n" + "#.#.\n" * 3
        end
        clear_screen :black
        blit :block, 10, 20
      end
      game_loop { call :show }
    end

    refute_equal 0, built.first
  end

  def test_an_image_with_a_block_that_plays_is_refused
    refused("image block that changes a number the game keeps", /An `image` whose art the game works out/, on: :compiled) do
      n = 0
      scene :play do
        image :block, "#" => :red do
          n += 1
          "###"
        end
      end
      mode = :play
      game_loop do
        n += 1
        case mode
        when :play then call :play
        end
      end
    end
  end
end
