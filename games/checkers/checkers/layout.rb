# frozen_string_literal: true

require_relative "squares"

# Where the board and its squares are on a screen of this size. Every square is twice as wide
# as it is tall, which is how a square looks from a corner and from above.
class Layout
  # Half the width of a square, the widest that fits first.
  HALF_WIDTHS = [16, 14].freeze
  MARGIN = 8
  # How thick the board is, and how far its frame goes past the squares, in squares.
  THICK = 7
  FRAME = 0.3

  attr_reader :width, :height, :half_width, :half_height, :middle, :top

  def initialize(width, height)
    @width = width
    @height = height
    @half_width = HALF_WIDTHS.find { |half| (half * Squares::ACROSS * 2) + (MARGIN * 2) <= width }
    @half_height = @half_width / 2
    @middle = width / 2
    @top = (height - (@half_height * Squares::ACROSS * 2) - THICK) / 2
  end

  # The middle of each square on the screen, by its number.
  def centers_x = squares.map { |square| @middle + ((Squares.column(square) - Squares.row(square)) * @half_width) }
  def centers_y = squares.map { |square| @top + ((Squares.column(square) + Squares.row(square) + 1) * @half_height) }

  # The squares from the back of the picture to the front.
  def back_to_front = squares.sort_by { |square| [Squares.column(square) + Squares.row(square), square] }

  # Which row and column of the board shows at a pixel, as fractions.
  def board_place(x, y)
    across = (x - @middle) / @half_width
    down = (y - @top) / @half_height
    [(down - across) / 2.0, (down + across) / 2.0]
  end

  private

  def squares = (0...Squares::COUNT)
end
