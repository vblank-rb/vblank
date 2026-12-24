# frozen_string_literal: true

require "test_helper"

# A verb that draws, or counts, takes a fraction the game works out as the whole number at or below
# it: a fraction is drawn in the pixel it is in.
class TestFractionToDrawingVerbs < Minitest::Test
  def test_drawing_verbs_draw_a_fraction_in_its_pixel
    drawn = screen_of(still_game(5))
    assert_operator drawn.flatten.uniq.size, :>, 3, "the game draws nothing to compare"
    assert_equal drawn, screen_of(still_game(5.75))
  end

  def test_a_canvas_draws_a_fraction_in_its_pixel
    drawn = screen_of(canvas_game(5))
    assert_operator drawn.flatten.uniq.size, :>, 1, "the game draws nothing to compare"
    assert_equal drawn, screen_of(canvas_game(5.75))
  end

  # A place left of the screen's edge or above it is in the pixel below, -0.5 in pixel -1, as
  # `floor` answers: half of what it draws is off the screen.
  def test_a_negative_fraction_is_drawn_in_the_pixel_below_it
    { -0.5 => -1, -1.25 => -2 }.each do |fraction, pixel|
      drawn = screen_of(edge_game(pixel))
      assert_operator drawn.flatten.uniq.size, :>, 2, "the game draws nothing to compare"
      assert_equal drawn, screen_of(edge_game(fraction)), "#{fraction} is not drawn as #{pixel}"
    end
  end

  # A canvas and a list of letters are written as game code, where `to_i` rounds toward zero.
  def test_a_canvas_and_a_list_of_letters_take_a_negative_fraction_as_the_pixel_below
    { -0.5 => -1, -1.25 => -2 }.each do |fraction, pixel|
      drawn = screen_of(edge_canvas_game(pixel))
      assert_operator drawn.flatten.uniq.size, :>, 1, "the game draws nothing to compare"
      assert_equal drawn, screen_of(edge_canvas_game(fraction)), "#{fraction} is not drawn as #{pixel}"
    end
  end

  # The verbs that pick by number: a pose, a cell, a routine, a seed and a colour's amounts. A map
  # is picked with `.to_i`, since the game can read its number back.
  def test_verbs_that_pick_by_number_take_a_fraction_as_the_number_below_it
    whole = picked_by(1)
    assert_operator screen_of(picking_game(1)).flatten.uniq.size, :>, 2, "the game draws nothing to compare"
    assert_equal whole, picked_by(1.75)
    assert_equal screen_of(picking_game(1)), screen_of(picking_game(1.75))
  end

  private def picked_by(number)
    player = game_player.run(picking_game(number).program(console: game_console), frames: 8)
    %i[called rolled mixed].map { |name| player[name] }
  end

  private def picking_game(number)
    VBlank.game("PICKED BY NUMBER", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :tiled
      colors :main, [:transparent, :red, :green]
      image(:left, "#" => :red, "." => :green, colors: :main) { (["####...."] * 8).join("\n") }
      image(:right, "#" => :red, "." => :green, colors: :main) { (["##......"] * 8).join("\n") }
      tiles :set, "a" => :left, "b" => :right
      room = background :room, tiles: :set, map: { one: ["ab" * 4] * 4, two: ["ba" * 4] * 4 }
      hero = sprite :hero, at: [40, 40], facing: { right: :left, left: :right }
      at = number
      called = 0
      rolled = 0
      mixed = 0
      func(:first) { called = 11 }
      func(:second) { called = 22 }
      game_loop do
        at += 0
        room.show_map at.to_i
        room.set_tile at, at, "a"
        room.scroll_to at, at
        hero.face [:right, :left], showing: at
        call [:first, :second], number: at
        seed at
        rolled = rand(1..1000)
        mixed = rgb(at, at, at)
      end
    end
  end

  private def edge_game(place)
    VBlank.game("FRACTION AT AN EDGE", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      x = place
      codes = [72, 73]
      game_loop do
        x += 0
        codes[0] = 72
        fill_rect x, 2, 4, 4, :red
        draw_rect_at 8, x, 4, 4, :green
        blit :dot, x, 10
        draw_text "HI", x, 22, :white
        draw_text codes, x, 32, :white
        camera x, 0
      end
    end
  end

  private def edge_canvas_game(place)
    VBlank.game("CANVAS AT AN EDGE", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :tiled
      board = canvas :board, width: 64, height: 40, colors: %i[transparent white]
      background :words, tiles: :board, map: board.cells
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      x = place
      game_loop do
        x += 0
        board.fill_rect x, 2, 4, 4, :white
        board.blit :dot, x, 10
        board.draw_text "A", x, 22, :white
        board.draw_letter 66, 40, x, :white
      end
    end
  end

  private def canvas_game(place)
    VBlank.game("CANVAS AT A FRACTION", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :tiled
      board = canvas :board, width: 64, height: 40, colors: %i[transparent white]
      background :words, tiles: :board, map: board.cells
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      x = place
      score = 7
      game_loop do
        x += 0
        board.pixel x, x, :white
        board.fill_rect x, 8, x, x, :white
        board.blit :dot, x, 16
        board.draw_text "A", x, 24, :white
        board.draw_number score, x, 32, :white, digits: 2
        board.draw_letter 66, 40, x, :white
      end
    end
  end

  private def screen_of(game)
    player = game_player.run(game.program(console: game_console), frames: 8)
    (0...40).map { |y| (0...60).map { |x| player.screen.pixel(x, y) } }
  end

  private def still_game(place)
    VBlank.game("AT A FRACTION", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      x = place
      score = 7
      game_loop do
        x += 0
        pixel x, 30, :white
        pixel 30, x, :white
        fill_rect x, 10, x, 4, :red
        draw_rect_at 20, x, 4, x, :green
        blit :dot, 40, x
        blit [:dot, :dot], 50, x, showing: 0
        draw_column_at :dot, slice: 0, x: x, top: x, height: x
        camera x, 0
        draw_text "A", x, 22, :white
        draw_number score, x, 32, :white
        repeat(x) { |i| pixel i * 2, 38, :blue }
        pixel 1, 1, :white if box(x, 2, 4, 4).overlaps?(box(9, 2, 4, 4))
      end
    end
  end
end
