# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A colour name the game picks with a test (`n.even? ? :green : :blue`, or a local set to one
# name and then another) and hands to a drawing verb. Every name it can hold is a colour, so it is
# built as the colour's number, picked as the game plays.
class TestColourPickedByATest < Minitest::Test
  include RubyAnswers

  def test_a_colour_picked_by_a_conditional_expression
    [40, 480].each do |rounds|
      agrees("draw_rect_at colour n.even? ? :green : :blue, #{rounds} rounds", reads: %i[n], passes: rounds) do
        screen :bitmap
        n = 0
        game_loop do
          n += 1
          clear_screen :black
          draw_rect_at 10, 10, 20, 20, n.even? ? :green : :blue
        end
      end
    end
  end

  def test_a_colour_in_a_local_set_to_one_name_then_another
    [40, 480].each do |rounds|
      agrees("local colour set by an if, #{rounds} rounds", reads: %i[n], passes: rounds) do
        screen :bitmap
        n = 0
        game_loop do
          n += 1
          shade = :red
          shade = :yellow if n % 3 == 0
          clear_screen :black
          draw_rect_at 40, 10, 20, 20, shade
        end
      end
    end
  end

  # The pixels seen as each pass begins, with the colour handed over as a picked name.
  private def pixels_seen(&game)
    seen = []
    player = game_player
    player.each_vblank { seen << [player.screen.pixel(20, 20), player.screen.pixel(5, 5)] }
    program = VBlank.game("PICKED", consoles: [game_console], &game).program(console: game_console)
    player.run(program, frames: 12)
    seen
  end

  # What each pass paints is the colour Ruby picks, as the same game written with a drawing for
  # each colour paints it.
  def test_the_picked_colour_is_the_one_painted
    picked = pixels_seen do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        shade = :red
        shade = :blue if n % 3 == 0
        clear_screen :black
        fill_rect 10, 10, 20, 20, shade
        pixel 5, 5, n.even? ? :green : :white
      end
    end
    written_out = pixels_seen do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        clear_screen :black
        if n % 3 == 0 then fill_rect 10, 10, 20, 20, :blue else fill_rect 10, 10, 20, 20, :red end
        if n.even? then pixel 5, 5, :green else pixel 5, 5, :white end
      end
    end

    assert_operator picked.uniq.size, :>, 3, "the colours change as the game plays"
    assert_equal written_out, picked
  end

  def test_a_pick_that_can_be_a_name_that_is_no_colour_is_refused
    refused("fill_rect colour n.even? ? :green : :left", /not a colour/, on: :compiled) do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        fill_rect 10, 10, 20, 20, n.even? ? :green : :left
      end
    end
  end
end
