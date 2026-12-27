# frozen_string_literal: true

# The colours of the game, each from 0 to 31 for red, green and blue. A Sega Genesis shows the
# nearest multiple of 4, so most of these are multiples of 4 already.
module Palette
  def self.shade(red, green, blue) = red | (green << 5) | (blue << 10)
  private_class_method :shade

  TABLE = shade(2, 4, 8)
  SHADOW = shade(0, 0, 4)

  # The board: green squares to play on, buff squares between them, in a wooden frame.
  GREEN = shade(4, 14, 10)
  GREEN_EDGE = shade(0, 8, 8)
  BUFF = shade(28, 24, 16)
  BUFF_EDGE = shade(31, 28, 20)
  FRAME = shade(20, 10, 4)
  FRAME_LEFT = shade(14, 6, 2)
  FRAME_RIGHT = shade(8, 4, 0)

  GOLD = shade(31, 24, 4)
  GOLD_DARK = shade(20, 12, 0)
  WHITE = shade(31, 31, 31)

  # What one side's pieces are painted with.
  Paint = Data.define(:top, :rim, :groove, :side, :side_dark, :outline)
  RED = Paint.new(top: shade(28, 4, 4), rim: shade(31, 14, 12), groove: shade(18, 0, 4),
                  side: shade(20, 0, 4), side_dark: shade(12, 0, 4), outline: shade(4, 0, 4))
  CREAM = Paint.new(top: shade(30, 28, 24), rim: shade(31, 31, 31), groove: shade(20, 18, 14),
                    side: shade(20, 18, 14), side_dark: shade(12, 12, 12), outline: shade(4, 0, 4))
end
