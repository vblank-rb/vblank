# frozen_string_literal: true

require "test_helper"
require "stringio"
require "dos_frame_cycles"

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
  FRAME_CYCLES = DOSFrameCycles::PLAIN_SCREEN
  PIECES = 24

  # About a fifth above what a piece costs now.
  MOST_CYCLES_A_PIECE = 320

  # A place of the Array with nothing in it is still the sort's: whether it shows is asked, and it
  # is looked at to stay at the front. The sort's check of its number and the walk that places the
  # sprites start past it. About a fifth above what one costs now.
  MOST_CYCLES_AN_EMPTY_PLACE = 105
  ROOM = 256

  def test_an_order_of_twenty_four_pieces_costs_under_its_budget_a_piece
    cost = (awake_share(ordered: true) - awake_share(ordered: false)) * FRAME_CYCLES / PIECES

    assert_operator cost, :<, MOST_CYCLES_A_PIECE, "the order costs #{cost.round(1)} cycles a piece"
  end

  def test_an_order_of_an_array_with_room_to_spare_costs_under_its_budget_an_empty_place
    added = lambda do |room|
      awake_share(ordered: true, room: room) - awake_share(ordered: false, room: room)
    end
    cost = (added.call(ROOM) - added.call(PIECES)) * FRAME_CYCLES / (ROOM - PIECES)

    assert_operator cost, :<, MOST_CYCLES_AN_EMPTY_PLACE,
                    "the order costs #{cost.round(1)} cycles an empty place"
  end

  private

  def awake_share(ordered:, room: PIECES)
    rom = board(ordered, room)
          .build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 30, frames: 60).idle_share
  end

  def board(ordered, room)
    order = ordered
    VBlank.game("ORDERCOST #{ordered} #{room}", consoles: %i[dos]) do
      screen :tiled
      image(:piece, "#" => :red, "." => :transparent) { "#{"." * 24}\n#{".#{"#" * 22}.\n" * 22}#{"." * 24}\n" }
      image(:mark, "#" => :white) { ("#" * 8 + "\n") * 8 }
      image(:square, "#" => :gray) { ("#" * 8 + "\n") * 8 }
      tiles :squares, "#" => :square
      background :board, tiles: :squares, map: Array.new(20) { "#" * 30 }

      4.times { |i| sprite :mark, at: [30 + (i * 20), 24] }
      pieces = Array.new(capacity: room)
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
