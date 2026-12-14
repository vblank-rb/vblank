# frozen_string_literal: true

require "test_helper"

# A game's lettering class, as a port writes one: words drawn a letter at a time, each at the column
# its caller gives plus how far along the word it is, in the built-in font and in a colour the game
# made in setup, or in a font of its own pictures for a number.
class DriftingLettering
  LETTER = 8
  FONT = :default

  def initialize(build:, art:, ink:)
    @b = build
    @art = art
    @ink = ink
  end

  def write(words, x, y)
    along = 0
    words.each_char do |char|
      at = along.zero? ? x : x + along
      @b.draw_text char, at, y, @ink, font: FONT unless char == " "
      along += LETTER
    end
  end

  def figure(value, x, y, digits:)
    return @b.draw_number(value, x, y, @ink, digits: digits, font: FONT) unless @art

    @b.draw_number value, x, y, digits: digits, font: :numerals
  end
end

# Lettering at a column that drifts across a tear-free bitmap screen, drawn as the same words at a
# written column are.
class TestLetteringAtADriftingColumn < Minitest::Test
  INK = 0x7fff

  private def built(drift, &draw)
    VBlank.game("DRIFTTEXT", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap, tear_free: true
      font :numerals, pictures: ("0".."9").to_h { |d|
        image :"num_#{d}", width: 4, height: 6, data: Array.new(24, :red)
        [d, :"num_#{d}"]
      }
      plain = DriftingLettering.new(build: self, art: nil, ink: INK)
      art = DriftingLettering.new(build: self, art: :present, ink: INK)
      left = 0
      top = 0
      score = 47
      game_loop do
        left = drift
        top = 40
        instance_exec(plain, art, left, score, top, &draw)
      end
    end
  end

  private def cells(game)
    run = game_player.run(game.program(console: game_console), frames: 2)
    (0..119).to_a.product((30..80).to_a).map { |x, y| run.screen.pixel(x, y) }
  end

  def test_words_drawn_a_letter_at_a_time_land_where_a_written_column_puts_them
    drifted = built(40) { |plain, _art, left, _score| plain.write("HI YOU", left, 40) }
    written = built(40) { |plain, _art, _left, _score| plain.write("HI YOU", 40, 40) }

    assert_equal cells(written), cells(drifted)
    assert_operator cells(drifted).uniq.size, :>, 1, "nothing was drawn"
  end

  def test_a_figure_in_the_built_in_font_lands_where_a_written_column_puts_it
    drifted = built(40) { |plain, _art, left, score| plain.figure(score, left, 40, digits: 3) }
    written = built(40) { |plain, _art, _left, score| plain.figure(score, 40, 40, digits: 3) }

    assert_equal cells(written), cells(drifted)
    assert_operator cells(drifted).uniq.size, :>, 1, "nothing was drawn"
  end

  def test_a_figure_in_a_picture_font_lands_where_a_written_column_puts_it
    drifted = built(40) { |_plain, art, left, score| art.figure(score, left, 40, digits: 3) }
    written = built(40) { |_plain, art, _left, score| art.figure(score, 40, 40, digits: 3) }

    assert_equal cells(written), cells(drifted)
    assert_operator cells(drifted).uniq.size, :>, 1, "nothing was drawn"
  end
  def test_words_drawn_where_the_row_is_worked_out_too_land_where_written_ones_put_them
    drifted = built(40) { |plain, _art, left, _score, top| plain.write("HI YOU", left, top) }
    written = built(40) { |plain, _art, _left, _score, _top| plain.write("HI YOU", 40, 40) }

    assert_equal cells(written), cells(drifted)
    assert_operator cells(drifted).uniq.size, :>, 1, "nothing was drawn"
  end

  def test_words_drawn_at_a_written_column_and_a_worked_out_row_land_where_written_ones_put_them
    drifted = built(40) { |plain, _art, _left, _score, top| plain.write("HI YOU", 40, top) }
    written = built(40) { |plain, _art, _left, _score, _top| plain.write("HI YOU", 40, 40) }

    assert_equal cells(written), cells(drifted)
  end

  def test_figures_with_a_worked_out_row_land_where_written_ones_put_them
    drifted = built(40) do |plain, art, left, score, top|
      plain.figure(score, left, top, digits: 3)
      art.figure(score, left + 30, top, digits: 3)
    end
    written = built(40) do |plain, art, _left, score, _top|
      plain.figure(score, 40, 40, digits: 3)
      art.figure(score, 70, 40, digits: 3)
    end

    assert_equal cells(written), cells(drifted)
    assert_operator cells(drifted).uniq.size, :>, 1, "nothing was drawn"
  end

  # One lettering class called with written places and worked-out ones in one game.
  def test_written_and_worked_out_places_in_one_build
    mixed = built(40) do |plain, _art, left, score, top|
      plain.write("HI", left, top)
      plain.write("YOU", 40, 60)
      plain.write("NOW", 80, top + 10)
      plain.figure(score, 16, top, digits: 3)
      plain.figure(score, left + 20, 70, digits: 3)
    end
    written = built(40) do |plain, _art, _left, score, _top|
      plain.write("HI", 40, 40)
      plain.write("YOU", 40, 60)
      plain.write("NOW", 80, 50)
      plain.figure(score, 16, 40, digits: 3)
      plain.figure(score, 60, 70, digits: 3)
    end

    assert_equal cells(written), cells(mixed)
  end
end
