# frozen_string_literal: true

# What can stand on a square. The numbers are in this order so that one comparison tells
# whose a piece is.
module Piece
  EMPTY = 0
  YOUR_MAN = 1
  YOUR_KING = 2
  THEIR_MAN = 3
  THEIR_KING = 4
  WALL = 5

  # The letter of each piece on a board drawn as text.
  LETTERS = { EMPTY => ".", YOUR_MAN => "r", YOUR_KING => "R", THEIR_MAN => "w", THEIR_KING => "W" }.freeze
end
