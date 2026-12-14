# frozen_string_literal: true

require "test_helper"

# A part whose long method draws past the edges of an area. Its statements are many enough for the
# compiler to make a routine of them (RubyCompiler::PerFrameVerbs::HOIST_AT_STATEMENTS), so a call
# to it in game code is a call to a routine.
class AreaPainter
  def initialize(game)
    @game = game
    @n = 0
  end

  # More than forty statements, then a red fill that crosses the area's edges.
  def paint
    @n += 1
    @n += 2
    @n += 3
    @n += 4
    @n += 5
    @n += 6
    @n += 7
    @n += 8
    @n += 9
    @n += 10
    @n += 11
    @n += 12
    @n += 13
    @n += 14
    @n += 15
    @n += 16
    @n += 17
    @n += 18
    @n += 19
    @n += 20
    @n += 21
    @n += 22
    @n += 23
    @n += 24
    @n += 25
    @n += 26
    @n += 27
    @n += 28
    @n += 29
    @n += 30
    @n += 31
    @n += 32
    @n += 33
    @n += 34
    @n += 35
    @n += 36
    @n += 37
    @n += 38
    @n += 39
    @n += 40
    @n += 41
    @n += 42
    @game.fill_rect 0, 0, 120, 100, :red
  end
end

# The method of AreaPainter called inside an area, and outside any, by game code the compiler reads.
class TestMethodCalledInsideAnArea < Minitest::Test
  private def game_calling_paint(inside_an_area:)
    game = VBlank.game("AREAPAINT", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      painter = AreaPainter.new(self)
      game_loop do
        clear_screen :black
        if inside_an_area
          inside(20, 20, 40, 30) { painter.paint }
        else
          painter.paint
        end
      end
    end
    game.program(console: game_console, variant: VBlank::Testing.variant)
  end

  def test_a_method_called_inside_an_area_draws_only_inside_it
    shown = game_player.run(game_calling_paint(inside_an_area: true), frames: 4).screen

    assert_equal VBlank::Testing.shown(:red), shown.pixel(30, 30), "the fill inside the area"
    assert_equal VBlank::Testing.shown(:black), shown.pixel(10, 10), "nothing left of the area"
    assert_equal VBlank::Testing.shown(:black), shown.pixel(70, 30), "nothing past the right edge"
    assert_equal VBlank::Testing.shown(:black), shown.pixel(30, 60), "nothing past the bottom edge"
  end

  def test_the_same_method_called_outside_any_area_draws_in_full
    shown = game_player.run(game_calling_paint(inside_an_area: false), frames: 4).screen

    assert_equal VBlank::Testing.shown(:red), shown.pixel(10, 10)
    assert_equal VBlank::Testing.shown(:red), shown.pixel(70, 30)
    assert_equal VBlank::Testing.shown(:red), shown.pixel(30, 60)
  end
end
