# frozen_string_literal: true

require "test_helper"

# Names of pictures by letter code.
module LetterPictures
  def self.name_of(code) = :"letter_#{code}"
end

# A line of letters drawn one at a time at a place the game works out: a routine walks a Hash
# made in setup (code => width) and draws the picture of the code the game holds.
class LetterLine
  game_variables :code, :half_x, :y, saved: false

  def initialize(build:)
    @b = build
    # Code 999 is a key that has no picture.
    @widths = [*65..160, 999].to_h do |code|
      if code < 999
        @b.image LetterPictures.name_of(code), "#" => (code.odd? ? :red : :green) do
          "####\n" * 3
        end
      end
      [code, 4]
    end
    @width_table = @b.table :letter_width, (0..160).map { |code| @widths[code] || 6 }, width: :byte
    @code = 0
    @half_x = 0
    @y = 0
    @b.func(:draw_letter, fast: false) do
      @widths.each_key { |code| @b.blit LetterPictures.name_of(code), @half_x * 2, @y if @code == code }
    end
  end

  def draw(code)
    @code = code
    @b.call :draw_letter
    @half_x += @width_table[@code] / 2
  end

  def start_at(x, y)
    @half_x = x / 2
    @y = y
  end
end

# A blit of a picture picked by walking a Hash's keys, drawn only for the key the game holds.
class TestBlitInEachKeyOfASetupHash < Minitest::Test
  private def pixels(points)
    built = VBlank.game("LETTERS", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      line = LetterLine.new(build: self)
      pass = 0
      game_loop do
        clear_screen :black
        line.start_at 10, 20
        if pass.positive?
          line.draw 64 + pass % 2 + 1
          line.draw 66
        end
        pass += 1
      end
    end
    player = game_player
    player.run(built.program(console: game_console), frames: 3)
    points.map { |x, y| player.screen.pixel(x, y) }
  end

  def test_each_letter_is_drawn_where_the_game_put_it
    got = pixels([[11, 21], [15, 21], [30, 21]])
    red = VBlank::Graphics::Color.resolve(:red)
    green = VBlank::Graphics::Color.resolve(:green)

    # The first letter is red at column 10, the second green at column 14, nothing further on.
    assert_equal [red, green, 0], got
  end

  def test_a_code_with_no_picture_stops_the_game_naming_the_picture
    built = VBlank.game("NOPICTURE", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      line = LetterLine.new(build: self)
      game_loop do
        line.start_at 10, 20
        line.draw 999
      end
    end
    error = assert_raises(VBlank::IR::ProgramError, VBlank::BuildError) do
      game_player.run(built.program(console: game_console), frames: 2)
    end

    assert_match(/:letter_999/, error.message)
  end
end
