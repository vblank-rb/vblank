# frozen_string_literal: true

require "sprite_count_cost_games"

# What a number that does not change costs a frame, for each console's own cost test: two numbers
# on a tiled screen that follow variables, against the same words and digits written in the
# program, sprite for sprite. A retail game writes its digits when the number changes, so a pass
# where none did owes a compare for each number, and nothing to work out.
module NumberDigitCostGames
  # Two numbers of four digits each on +console+, followed from variables the game could change and
  # does not while it is measured, or with +fixed+ the same digits as words.
  def self.game(console, fixed: false)
    VBlank.game("DIGITS", consoles: [console]) do
      screen :tiled
      score = 1234
      lives = 3
      passes = 0
      draw_text "SCORE", 16, 8, :white
      if fixed
        # A line a digit: the Genesis draws one line of words in wider sprites, and a number's
        # digits are a sprite each.
        [["1234", 24], ["0003", 56]].each do |digits, y|
          digits.each_char.with_index { |digit, i| draw_text digit, 16 + (i * 6), y, :white }
        end
      else
        draw_number score, 16, 24, :white, leading_zeros: true
        draw_number lives, 16, 56, :white, leading_zeros: true
      end
      game_loop do
        passes += 1
        score += 1 if passes == 5000
        lives += 1 if passes == 5000
      end
    end
  end

  # Ten pictures of a numeral, 8x8, each with as many lit rows as its digit and one over.
  NUMERALS = VBlank::Testing::InRactors.shareable(
    Array.new(10) { |digit| Array.new(8) { |row| row <= digit % 8 ? "#" * 7 + "." : "." * 8 }.join("\n") }
  )

  # Four numbers of four digits each on +console+, each another number on every pass: +base+ and
  # up to seven more. With +pictures+, in a font of pictures that has no space, where a column the
  # number does not reach has no sprite up.
  def self.changing_game(console, base:, pictures:, step: 1)
    numerals = NUMERALS
    VBlank.game("CHANGING", consoles: [console]) do
      screen :tiled
      if pictures
        glyphs = (0..9).to_h do |digit|
          image(:"numeral_#{digit}", "#" => :white, "." => :transparent) { numerals[digit] }
          [digit.to_s, :"numeral_#{digit}"]
        end
        font :numerals, pictures: glyphs
      end
      face = pictures ? :numerals : :default
      color = (:white unless pictures)
      t = 0
      a = base
      b = base
      c = base
      d = base
      draw_number a, 16, 8, color, font: face, digits: 4
      draw_number b, 16, 24, color, font: face, digits: 4
      draw_number c, 16, 40, color, font: face, digits: 4
      draw_number d, 16, 56, color, font: face, digits: 4
      game_loop do
        t += 1
        a = base + ((t & 7) * step)
        b = base + (((t + 1) & 7) * step)
        c = base + (((t + 2) & 7) * step)
        d = base + (((t + 3) & 7) * step)
      end
    end
  end

  # The share of a frame +console+ is busy playing the changing numbers.
  def self.busy_share_of_changing_numbers(console, base:, pictures:, step: 1)
    1.0 - SpriteCountCostGames.profile(console, changing_game(console, base: base, pictures: pictures, step: step)).idle_share
  end

  # The share of a frame the followed numbers cost beyond the same digits as words.
  def self.share_beyond_fixed_words(console)
    SpriteCountCostGames.share_beyond(console, game(console), game(console, fixed: true))
  end
end
