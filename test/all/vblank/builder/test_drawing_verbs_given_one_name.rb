# frozen_string_literal: true

require "test_helper"

# A drawing verb takes a name holding a whole number wherever it takes a number, and the same name
# in two places of one call: `fill_rect x, x, x, x`. The far edge of such a rectangle is `x + x`,
# a sum of one value with itself.
class TestDrawingVerbsGivenOneName < Minitest::Test
  def test_a_name_in_every_number_of_a_verb_draws_at_that_number
    player = game_player.run(bitmap_game.program(console: game_console), frames: 8)
    # The camera is at (2, 2), so the picture is seen two pixels up and left of where it is drawn.
    painted = ->(x, y) { player.screen.pixel(x - 2, y - 2) != player.screen.pixel(150, 4) }
    assert painted.call(2, 2), "pixel"
    assert painted.call(9, 9), "fill_rect"
    refute painted.call(10, 10), "fill_rect goes past its far edge"
    assert painted.call(23, 23), "draw_rect_at"
    refute painted.call(24, 24), "draw_rect_at goes past its far edge"
    assert painted.call(33, 33), "blit"
    assert painted.call(43, 43), "blit of one of a list"
    assert painted.call(46, 91), "draw_column_at"
    refute painted.call(46, 92), "draw_column_at goes past its height"
    assert((56..63).any? { |x| (56..63).any? { |y| painted.call(x, y) } }, "draw_text")
    assert((70..85).any? { |x| (70..77).any? { |y| painted.call(x, y) } }, "draw_number")
  end

  def test_a_name_in_every_number_of_a_canvas_verb_draws_at_that_number
    player = game_player.run(canvas_game.program(console: game_console), frames: 8)
    painted = ->(x, y) { player.screen.pixel(x, y) != player.screen.pixel(90, 4) }
    assert painted.call(1, 1), "canvas pixel"
    assert painted.call(5, 5), "canvas fill_rect"
    refute painted.call(6, 6), "canvas fill_rect goes past its far edge"
    assert painted.call(15, 15), "canvas blit"
    assert((18..25).any? { |x| (18..25).any? { |y| painted.call(x, y) } }, "canvas draw_text")
    assert((28..43).any? { |x| (28..35).any? { |y| painted.call(x, y) } }, "canvas draw_number")
    assert((48..55).any? { |x| (1..8).any? { |y| painted.call(x, y) } }, "canvas draw_letter")
    assert painted.call(107, 107), "move_to"
  end

  private def bitmap_game
    VBlank.game("ONE NAME IN A VERB", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      a = 2
      b = 5
      c = 12
      d = 26
      e = 36
      f = 46
      g = 56
      h = 70
      none = 0
      game_loop do
        a += 0
        b += 0
        c += 0
        d += 0
        e += 0
        f += 0
        g += 0
        h += 0
        none += 0
        camera a, a
        pixel a, a, :white
        fill_rect b, b, b, b, :white
        draw_rect_at c, c, c, c, :white
        blit :dot, d, d
        blit [:dot, :dot], e, e, showing: none
        draw_column_at :dot, slice: none, x: f, top: f, height: f
        draw_text "I", g, g, :white
        draw_number h, h, h, :white
      end
    end
  end

  private def canvas_game
    VBlank.game("ONE NAME ON A CANVAS", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :tiled
      board = canvas :board, width: 64, height: 40, colors: %i[transparent white]
      background :words, tiles: :board, map: board.cells
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      marker = sprite :dot, at: [0, 0]
      a = 1
      b = 3
      c = 8
      d = 18
      e = 28
      f = 48
      g = 73
      s = 100
      game_loop do
        a += 0
        b += 0
        c += 0
        d += 0
        e += 0
        f += 0
        g += 0
        s += 0
        board.pixel a, a, :white
        board.fill_rect b, b, b, b, :white
        board.blit :dot, c, c
        board.draw_text "I", d, d, :white
        board.draw_number e, e, e, :white, digits: 2
        board.draw_letter g, f, a, :white
        marker.move_to s, s
      end
    end
  end
end
