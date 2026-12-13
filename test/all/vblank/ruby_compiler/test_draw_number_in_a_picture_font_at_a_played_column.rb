# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Lettering that draws a figure in a font of pictures from a column the game works out, with no
# colour, and a clock made of two figures a constant apart.
class FigureLettering
  def initialize(builder, art)
    @b = builder
    @art = art
  end

  def draw_figure(value, x, y, digits:, zeros: false)
    return @b.draw_number(value, x, y, :white, digits: digits) unless @art

    @b.draw_number value, x, y, digits: digits, leading_zeros: zeros, font: :numerals
  end

  def draw_clock(minutes, seconds, x, y)
    draw_figure minutes, x, y, digits: 2, zeros: true
    draw_figure seconds, x + 24, y, digits: 2, zeros: true
  end
end

# `draw_number` of a font made of pictures, at a column the game works out as it plays.
class TestDrawNumberInAPictureFontAtAPlayedColumn < Minitest::Test
  include RubyAnswers

  def test_a_clock_drawn_from_a_drifting_column
    program = built_program(:compiled) do
      screen :bitmap
      pictures = ("0".."9").to_h do |digit|
        image :"num_#{digit}", width: 4, height: 3, data: Array.new(12, :red)
        [digit, :"num_#{digit}"]
      end
      font :numerals, pictures: pictures
      lettering = FigureLettering.new(self, true)
      column = 8
      game_loop do
        column += 2
        lettering.draw_clock 3, 7, column, 20
      end
    end
    assert game_player.run(program, frames: 3)
  end
end
