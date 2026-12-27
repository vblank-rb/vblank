# frozen_string_literal: true

# The 32 squares that a piece can stand on, numbered 0 to 31 along each row from the
# computer's side of the board to yours.
#
# The board is seen from a corner, so a diagonal of the board runs straight up, down, left or
# right on the screen. The four ways that a piece can go are therefore the four directions of
# the pad.
module Squares
  COUNT = 32
  ACROSS = 8

  # Every step off the edge comes to this square. A wall stands on it, so no piece goes there.
  OFF_BOARD = 32

  # Your men go up and right. The computer's men go left and down.
  WAYS = %i[up right left down].freeze
  UP = 0
  RIGHT = 1
  LEFT = 2
  DOWN = 3

  # How far each way goes on the board: rows, then columns.
  STEPS = [[-1, -1], [-1, 1], [1, -1], [1, 1]].freeze

  def self.row(square) = square / 4
  def self.column(square) = ((square % 4) * 2) + ((row(square) + 1) % 2)

  def self.at(row, column)
    return OFF_BOARD unless row.between?(0, ACROSS - 1) && column.between?(0, ACROSS - 1)

    (row * 4) + (column / 2)
  end

  def self.step(square, way)
    return OFF_BOARD if square == OFF_BOARD

    rows, columns = STEPS.fetch(way)
    at(row(square) + rows, column(square) + columns)
  end
  private_class_method :step

  # The next square each way from each square: NEXT[(square * 4) + way].
  NEXT = (0..OFF_BOARD).flat_map { |square| WAYS.each_index.map { |way| step(square, way) } }.freeze
end
