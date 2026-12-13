# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Lettering that writes its words from a left edge the game gives it, as a game's own helper does.
class EdgeLettering
  LETTER = 8

  def initialize(builder) = @b = builder

  def write(words, x, y)
    words.each_char do |char|
      @b.draw_text char, x, y, :white unless char == " "
      x += LETTER
    end
  end

  def centred(words)
    x = (240 - width_of(words)) / 2
    x - (x % 2)
  end

  def width_of(words) = words.each_char.sum { |char| char == " " ? LETTER : 6 }

  def figure(value, x, y, digits:) = @b.draw_number(value, x, y, :white, digits: digits)

  def clock(minutes, seconds, x, y)
    figure minutes, x, y, digits: 2
    write ":", x + (2 * LETTER), y
    figure seconds, x + (3 * LETTER), y, digits: 2
  end
end

# `draw_text` and `draw_number` where the left edge is a number the game works out.
class TestDrawTextAtALeftEdgeTheGameWorksOut < Minitest::Test
  include RubyAnswers

  private def played(&game)
    program = built_program(:compiled, &game)
    game_player.run(program, frames: 3)
  end

  def test_words_written_from_a_left_edge_that_a_known_walk_moves_along
    run = played do
      screen :bitmap
      lettering = EdgeLettering.new(self)
      game_loop { lettering.write("AB C", 8, 20) }
    end

    assert run
  end

  def test_a_clock_from_a_left_edge_written_in_the_game
    run = played do
      screen :bitmap
      lettering = EdgeLettering.new(self)
      game_loop { lettering.clock(3, 7, 8, 20) }
    end

    assert run
  end

  def test_words_and_a_figure_from_a_column_the_build_works_out_by_arithmetic
    run = played do
      screen :bitmap
      lettering = EdgeLettering.new(self)
      game_loop do
        left = lettering.centred("FLOOR 00")
        lettering.write "FLOOR", left, 20
        lettering.figure 7, left + lettering.width_of("FLOOR"), 20, digits: 2
      end
    end

    assert run
  end
end
