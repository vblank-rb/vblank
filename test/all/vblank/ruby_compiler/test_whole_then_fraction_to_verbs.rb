# frozen_string_literal: true

require "test_helper"

# A number that is whole at first and a fraction later (`x = 1`, then `x += 0.5`) handed to a verb
# that takes a number is taken as the same number started as 1.0 is.
class TestWholeThenFractionToVerbs < Minitest::Test
  Ball = Struct.new(:x, :y)

  def test_drawing_verbs_draw_where_the_number_is
    assert_equal screen_of(moving_game(1.0)), screen_of(moving_game(1))
  end

  def test_a_field_of_a_struct_is_drawn_where_it_is
    assert_equal screen_of(struct_game(1.0)), screen_of(struct_game(1))
  end

  def test_a_block_verb_and_a_question_take_it
    assert_equal answers_of(counting_game(1.0)), answers_of(counting_game(1))
  end

  # The place may have been given true by then, which a verb that takes a number cannot take.
  def test_true_in_the_place_stops_the_game
    game = VBlank.game("FLAG TO A VERB", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      x = 1
      turn = 0
      game_loop do
        turn += 1
        x += 0.5
        x = true if turn == 3
        draw_rect_at x, 2, 4, 4, :red
      end
    end

    error = assert_raises(VBlank::IR::ProgramError) { screen_of(game) }
    assert_match(/`draw_rect_at` is given true or false/, error.message)
  end

  private def screen_of(game)
    player = game_player.run(game.program(console: game_console), frames: 8)
    (0...40).map { |y| (0...60).map { |x| player.screen.pixel(x, y) } }
  end

  private def answers_of(game)
    player = game_player.run(game.program(console: game_console), frames: 8)
    %i[turns hits].map { |name| player[name] }
  end

  private def moving_game(start)
    VBlank.game("WHOLE THEN FRACTION", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      x = start
      game_loop do
        x += 0.5 if x < 12
        pixel x, 30, :white
        fill_rect x, 2, 4, 4, :red
        draw_rect_at x, 10, 4, 4, :green
        draw_rect_at 20, x, 4, 4, :blue
      end
    end
  end

  private def struct_game(start)
    VBlank.game("FRACTION FIELD", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      ball = Ball.new(start, 2)
      game_loop do
        ball.x += 0.5
        draw_rect_at ball.x, ball.y, 4, 4, :red
      end
    end
  end

  private def counting_game(start)
    VBlank.game("FRACTION COUNT", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      x = start
      turns = 0
      hits = 0
      game_loop do
        x += 0.5 if x < 4
        repeat(x) { turns += 1 }
        hits += 1 if box(x, 2, 4, 4).overlaps?(box(6, 2, 4, 4))
      end
    end
  end
end
