# frozen_string_literal: true

require "test_helper"

# The words read off a picture (Playthroughs::ScreenText), on pictures made by hand: art that must
# not be read, and the near misses a game screen cannot easily be made to show.
class TestScreenText < Minitest::Test
  WIDTH = 240
  HEIGHT = 160
  INK = 0x7fff

  ASKS = ["START", "PAUSED", "GAME OVER", "SCORE 100", "I", "1", "O", "10", "HI"].freeze

  def test_art_is_not_read_as_words
    art = {
      "noise" => picture { |x, y| ((x * 7919) ^ (y * 104_729) ^ (x * y * 31)) % 5 < 2 },
      "thin noise" => picture { |x, y| ((x * 7919) ^ (y * 104_729) ^ (x * y * 31)) % 9 < 1 },
      "checks" => picture { |x, y| (x + y).odd? },
      "stripes" => picture { |x, _| x % 2 == 0 },
      "bars" => picture { |_, y| y % 3 == 0 },
      "bricks" => picture { |x, y| y % 8 == 0 || (x + (y / 8 * 8)) % 16 == 0 },
      "grid" => picture { |x, y| x % 6 == 0 || y % 8 == 0 },
    }
    art.each do |name, pixels|
      screen = read(pixels)
      assert_empty screen.read, name
      ASKS.each do |ask|
        words = ask.split
        assert_nil screen.line(words), "#{ask} in #{name}"
        assert_nil screen.line(words, partly: true), "#{ask} partly in #{name}"
      end
    end
  end

  def test_a_word_in_art_is_read_and_the_art_is_not
    pixels = picture { |x, y| y > 100 && (x + y).odd? }
    stamp(pixels, "START", 100, 40)

    assert_equal [["START", 100, 40]], read(pixels).read
  end

  def test_two_fonts_that_draw_the_same_letters_list_a_word_once
    pixels = picture { false }
    stamp(pixels, "START", 100, 40)
    screen = read(pixels, copies: 2)

    assert_equal [["START", 100, 40]], screen.read
    refute_nil screen.line(["START"])
  end

  def test_one_changed_pixel_is_partly_there_and_another_letter_is_another_word
    pixels = picture { false }
    stamp(pixels, "PAUSED", 40, 40)
    pixels[(43 * WIDTH) + 44] = INK

    screen = read(pixels)
    assert_nil screen.line(["PAUSED"])
    assert_equal 1, screen.line(["PAUSED"], partly: true).first.damage.wrong

    ["PAUSER", "PAUSE", "PAUSE!"].each do |shown|
      pixels = picture { false }
      stamp(pixels, shown, 40, 40)
      assert_nil read(pixels).line(["PAUSED"], partly: true), shown
    end
    pixels = picture { false }
    stamp(pixels, "YOU WON", 40, 40)
    assert_nil read(pixels).line(%w[YOU WIN], partly: true)
  end

  # Words a player still reads, with something over every letter or nearly every one.
  def test_words_under_something_are_partly_there_with_no_letter_whole
    other = 0x001f
    covered = {
      "a line through the middle, in its color" => ["PAUSED", ->(pixels) { box(pixels, 36, 43, 44, 1, INK) }],
      "a line through the middle, in another" => ["PAUSED", ->(pixels) { box(pixels, 36, 43, 44, 1, other) }],
      "a line along the top, in its color" => ["PAUSED", ->(pixels) { box(pixels, 36, 40, 44, 1, INK) }],
      "a line along the top, in another" => ["PAUSED", ->(pixels) { box(pixels, 36, 40, 44, 1, other) }],
      "a line under, touching" => ["PAUSED", ->(pixels) { box(pixels, 36, 46, 44, 1, INK) }],
      "a bar over its first letters" => ["GAME OVER", ->(pixels) { box(pixels, 40, 40, 17, 3, other) }],
      "white dots" => ["YOU WIN", ->(pixels) { dots(pixels, 3) }],
      "white dots close together" => ["YOU WIN", ->(pixels) { dots(pixels, 2) }],
    }
    covered.each do |name, (word, cover)|
      pixels = picture { false }
      stamp(pixels, word, 40, 40)
      cover.call(pixels)
      screen = read(pixels)
      found = screen.line(word.split, partly: true)
      refute_nil found, name
      assert_equal [40, 40], [found.first.x, found.first.y], name
    end
  end

  # Words that differ by a letter are not partly there, under a line too.
  def test_another_word_under_a_line_is_not_read_as_the_one_asked
    { "PAUSE" => "PAUSED", "PAUSER" => "PAUSED", "YOU WON" => "YOU WIN", "COED" => "COLD",
      "BOLD" => "COLD" }.each do |shown, asked|
      pixels = picture { false }
      stamp(pixels, shown, 40, 40)
      box(pixels, 36, 46, 60, 1, INK)

      assert_nil read(pixels).line(asked.split, partly: true), shown
    end
  end

  def test_busy_art_is_not_read_as_words_in_part
    art = {}
    [10, 30, 50, 70, 90].each do |share|
      random = Random.new(share)
      art["noise at #{share}"] = picture { random.rand(100) < share }
    end
    random = Random.new(1)
    pixels = picture { false }
    150.times { box(pixels, random.rand(220), random.rand(150), 1 + random.rand(20), 1 + random.rand(10), [INK, 0, 0x001f].sample(random: random)) }
    art["boxes"] = pixels
    pixels = picture { false }
    %w[SCORE LIVES START OVER PRESS LEVEL WORLD].each_with_index { |word, row| stamp(pixels, "#{word} #{word.reverse}", 30, 10 + (row * 9)) }
    art["other words"] = pixels

    art.each do |name, drawn|
      screen = read(drawn)
      ["PAUSED", "GAME OVER", "YOU WIN", "READY", "THE END"].each do |ask|
        assert_nil screen.line(ask.split, partly: true), "#{ask} in #{name}"
      end
    end
  end

  # Every word the built-in letters can spell, a letter at a time: what is stamped is read back.
  # A game of the built-in font alone is read with every font here, as a game that also draws
  # small letters is.
  def test_no_number_is_read_in_words
    pixels = picture { false }
    font = VBlank::Graphics::Fonts.get(:default)
    ["PRESS START", "GAME OVER", "HELLO WORLD", "NEW GAME"].each_with_index do |line, row|
      stamp(pixels, line, (WIDTH - font.text_width(line)) / 2, 20 + (row * 12))
    end
    screen = read(pixels)

    found = (100..999).select { |number| screen.line([number.to_s], partly: true) }

    assert_empty found
  end

  def test_no_other_score_is_read_in_a_score
    [0, 120, 888].each do |shown|
      pixels = picture { false }
      stamp(pixels, "SCORE #{shown}", 8, 8)
      screen = read(pixels)

      others = (0..999).reject { |score| score == shown }
      found = others.select { |score| screen.line(["SCORE", score.to_s], partly: true) }

      assert_empty found, "where the score is #{shown}"
    end
  end

  def test_every_letter_is_read_back
    pixels = picture { false }
    words = %w[ABCDEFGHIJKLM NOPQRSTUVWXYZ 0123456789 HI: YES! NO?]
    words.each_with_index { |word, row| stamp(pixels, word, 8, 8 + (row * 10)) }

    assert_equal words, read(pixels).read.map(&:first)
  end

  private def picture = Array.new(WIDTH * HEIGHT) { |at| yield(at % WIDTH, at / WIDTH) ? INK : 0 }

  private def stamp(pixels, text, x, y)
    font = VBlank::Graphics::Fonts.get(:default)
    (-1..font.height).each do |row|
      (-1..font.text_width(text)).each { |column| pixels[((y + row) * WIDTH) + x + column] = 0 }
    end
    font.each_pixel(text) { |dx, dy| pixels[((y + dy) * WIDTH) + x + dx] = INK }
  end

  private def box(pixels, x, y, width, height, color)
    height.times { |row| width.times { |column| pixels[((y + row) * WIDTH) + x + column] = color if x + column < WIDTH && y + row < HEIGHT } }
  end

  private def dots(pixels, every)
    pixels.each_index { |at| pixels[at] = INK if (at % WIDTH % every).zero? && (at / WIDTH % every).zero? }
  end

  private def read(pixels, copies: 1)
    fonts = (VBlank::Graphics::Fonts.names * copies).map do |name|
      VBlank::Playthroughs::ScreenAlphabet.of_font(name, VBlank::Graphics::Fonts.get(name))
    end
    VBlank::Playthroughs::ScreenText.new(pixels, WIDTH, HEIGHT, fonts)
  end
end
