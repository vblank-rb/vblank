# frozen_string_literal: true

require_relative "picture"

# The picture of the title: the name of the game in big letters, over two stacks of pieces.
module TitleArt
  LETTERS = {
    "C" => %w[.####. ##..## ##.... ##.... ##.... ##..## .####.],
    "H" => %w[##..## ##..## ##..## ###### ##..## ##..## ##..##],
    "E" => %w[###### ##.... ##.... ####.. ##.... ##.... ######],
    "K" => %w[##..## ##.##. ####.. ###... ####.. ##.##. ##..##],
    "R" => %w[#####. ##..## ##..## #####. ####.. ##.##. ##..##],
    "S" => %w[.##### ##.... ##.... .####. ....## ....## #####.]
  }.freeze
  NAME = "CHECKERS"
  LETTER_WIDTH = 7
  LETTER_HEIGHT = 7
  LETTER_SIZE = 4
  NAME_WIDTH = ((NAME.length * LETTER_WIDTH) - 1) * LETTER_SIZE
  DEEP = 5

  RADIUS = 32
  THICK = 9

  def self.name_top(height) = height / 12
  def self.stacks_top(height) = name_top(height) + (LETTER_HEIGHT * LETTER_SIZE) + (height / 16) + 10

  def self.picture(width, height)
    picture = Picture.new(width, height)
    paint_name picture, (width - NAME_WIDTH) / 2, name_top(height)

    top = stacks_top(height)
    apart = width / 4
    paint_stack picture, (width / 2) - apart, top, Palette::RED
    paint_stack picture, (width / 2) + apart, top, Palette::CREAM
    picture
  end

  def self.paint_name(picture, left, top)
    DEEP.downto(0) do |down|
      color = down == 0 ? Palette::GOLD : Palette::GOLD_DARK
      NAME.each_char.with_index do |letter, i|
        picture.stamp LETTERS.fetch(letter), left + (i * LETTER_WIDTH * LETTER_SIZE), top + down, LETTER_SIZE, color
      end
    end
  end
  private_class_method :paint_name

  # A king, big: two pieces, one on the other, with a crown.
  def self.paint_stack(picture, middle, top, paint)
    2.downto(0) do |down|
      picture.disc(middle: middle, top: top + (down * THICK), radius: RADIUS, thick: THICK, paint: paint)
    end
    picture.stamp PieceArt::CROWN, middle - 10, top + (RADIUS / 2) - 4, 4, Palette::GOLD_DARK
    picture.stamp PieceArt::CROWN, middle - 10, top + (RADIUS / 2) - 6, 4, Palette::GOLD
  end
  private_class_method :paint_stack
end
