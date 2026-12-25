# frozen_string_literal: true

require "test_helper"
require "stringio"

# A piece on a board, one of twenty-four put in order by how far down the board it stands.
OrderCostPiece = Struct.new(:x, :y, :nearness) do
  drawn_as :piece
end

# What a draw order costs on DOS: a board game's twenty-four pieces over a background of tiles,
# with marks and a pointer in no order, built with the order and without it.
#
# The card has no sprites, so there is no console's game doing the same job to measure against:
# the bound is a budget, in DOSBox's cycles (one for each instruction, as
# Diagnostics::DOSProfiler counts them) and ours. What the order adds for a piece is its number
# written into the list's, whether it shows, its turn of the sort, and the walk that calls its
# placing by number.
class TestDOSDrawOrderCost < Minitest::Test
  FRAME_CYCLES = 359_200
  PIECES = 24

  # About a fifth above what a piece costs now.
  MOST_CYCLES_A_PIECE = 320

  def test_an_order_of_twenty_four_pieces_costs_under_its_budget_a_piece
    cost = (awake_share(ordered: true) - awake_share(ordered: false)) * FRAME_CYCLES / PIECES

    assert_operator cost, :<, MOST_CYCLES_A_PIECE, "the order costs #{cost.round(1)} cycles a piece"
  end

  private

  def awake_share(ordered:)
    rom = board(ordered).build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 30, frames: 60).idle_share
  end

  def board(ordered)
    order = ordered
    VBlank.game("ORDERCOST #{ordered}", consoles: %i[dos]) do
      screen :tiled
      image(:piece, "#" => :red, "." => :transparent) { "#{"." * 24}\n#{".#{"#" * 22}.\n" * 22}#{"." * 24}\n" }
      image(:mark, "#" => :white) { ("#" * 8 + "\n") * 8 }
      image(:square, "#" => :gray) { ("#" * 8 + "\n") * 8 }
      tiles :squares, "#" => :square
      background :board, tiles: :squares, map: Array.new(20) { "#" * 30 }

      4.times { |i| sprite :mark, at: [30 + (i * 20), 24] }
      pieces = Array.new(capacity: PIECES)
      pointer = sprite :mark, at: [20, 76]
      draw_in_order(pieces, &:nearness) if order

      made = false
      game_loop do
        unless made
          made = true
          PIECES.times do |i|
            x = 12 + ((i % 4) * 32) + ((i / 4) % 2 * 16)
            y = (i / 4) * 16
            pieces << OrderCostPiece.new(x, y, y)
          end
        end
        pointer.x = (pointer.x + 1) & 127
      end
    end
  end
end
