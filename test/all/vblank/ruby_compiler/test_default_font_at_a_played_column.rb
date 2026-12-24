# frozen_string_literal: true

require "test_helper"

# The built-in letters drawn from a column the game works out, each letter a picture blitted
# there, as a font of the game's own pictures is.
class TestDefaultFontAtAPlayedColumn < Minitest::Test
  private def built(&game)
    VBlank.game("PLAYEDCOL", consoles: [game_console], &game)
  end

  private def lit_in_row?(run, x_range, y_range)
    y_range.any? { |y| x_range.any? { |x| run.screen.pixel(x, y) != 0 } }
  end

  def test_words_drawn_where_the_game_says_each_pass
    game = built do
      screen :bitmap
      left = 10
      game_loop do
        left += 20
        draw_text "HI", left, 40, :white
      end
    end
    run = game_player.run(game.program(console: game_console), frames: 3)

    assert_equal 70, run[:left]
  end

  def test_a_number_drawn_where_the_game_says
    game = built do
      screen :bitmap
      left = 10
      game_loop do
        left += 20
        draw_number 42, left, 40, :white, digits: 3
      end
    end
    run = game_player.run(game.program(console: game_console), frames: 2)

    assert_equal 50, run[:left]
  end

  def test_the_pictures_land_where_a_written_column_would_put_the_words
    played = built do
      screen :bitmap
      left = 0
      game_loop do
        left = 40
        draw_text "HI", left, 40, :white
      end
    end
    written = built do
      screen :bitmap
      game_loop { draw_text "HI", 40, 40, :white }
    end
    a = game_player.run(played.program(console: game_console), frames: 2)
    b = game_player.run(written.program(console: game_console), frames: 2)
    cells = (36..70).to_a.product((38..52).to_a)

    assert_equal cells.map { |x, y| b.screen.pixel(x, y) }, cells.map { |x, y| a.screen.pixel(x, y) }
  end

  def test_a_number_lands_where_a_written_column_would_put_it
    played = built do
      screen :bitmap
      left = 0
      score = 307
      game_loop do
        left = 40
        draw_number score, left, 40, :white, digits: 5
      end
    end
    written = built do
      screen :bitmap
      score = 307
      game_loop { draw_number score, 40, 40, :white, digits: 5 }
    end
    a = game_player.run(played.program(console: game_console), frames: 2)
    b = game_player.run(written.program(console: game_console), frames: 2)
    cells = (36..90).to_a.product((38..52).to_a)

    assert_equal cells.map { |x, y| b.screen.pixel(x, y) }, cells.map { |x, y| a.screen.pixel(x, y) }
    assert lit_in_row?(a, 36..90, 38..52)
  end

  def test_two_words_and_a_repeated_word_land_where_written_columns_would_put_them
    played = built do
      screen :bitmap
      left = 0
      game_loop do
        left = 24
        draw_text "HELLO", left, 20, :white
        draw_text "WORLD 7", left + 8, 40, :white
        draw_text "HELLO", left + 16, 60, :white
      end
    end
    written = built do
      screen :bitmap
      game_loop do
        draw_text "HELLO", 24, 20, :white
        draw_text "WORLD 7", 32, 40, :white
        draw_text "HELLO", 40, 60, :white
      end
    end
    a = game_player.run(played.program(console: game_console), frames: 2)
    b = game_player.run(written.program(console: game_console), frames: 2)
    cells = (20..110).to_a.product((18..70).to_a)

    assert_equal cells.map { |x, y| b.screen.pixel(x, y) }, cells.map { |x, y| a.screen.pixel(x, y) }
  end

  def test_a_number_wider_than_its_field_draws_every_digit_as_a_written_column_does
    played = built do
      screen :bitmap
      left = 0
      score = 123_456
      game_loop do
        left = 20
        draw_number score, left, 10, :white, digits: 3
      end
    end
    written = built do
      screen :bitmap
      score = 123_456
      game_loop { draw_number score, 20, 10, :white, digits: 3 }
    end
    a = game_player.run(played.program(console: game_console), frames: 2)
    b = game_player.run(written.program(console: game_console), frames: 2)
    cells = (18..70).to_a.product((8..18).to_a)

    assert_equal cells.map { |x, y| b.screen.pixel(x, y) }, cells.map { |x, y| a.screen.pixel(x, y) }
  end

  def test_a_tiled_screen_refuses_a_column_the_game_works_out_and_says_why
    error = assert_raises(ArgumentError) do
      builder = VBlank::Builder.new
      builder.instance_eval do
        screen :tiled
        left = var(:left, 40) # var: no compiler runs this Builder, so a plain number is a constant
        draw_text "HI", left, 40, :white
      end
    end

    assert_includes error.message, "tiled screen"
    assert_includes error.message, "sprite"
  end
end
