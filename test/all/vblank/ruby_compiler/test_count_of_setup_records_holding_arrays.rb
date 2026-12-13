# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What a level's scenery holds: pieces with a position and, for some, a bonus that is an Array
# (its kind and how much), made while the game builds and never changed after.
class Scenery
  Piece = Data.define(:x, :y, :bonus)

  KINDS = { health: 1, treasure: 2, key: 3 }.freeze
  NOTHING = 0
  COUNTS_AS_TREASURE = [KINDS[:treasure]].freeze

  attr_reader :pieces

  def initialize(width)
    @pieces = (0...width).map do |at|
      bonus = at % 3 == 1 ? [%i[health treasure key].fetch(at % 3 + at % 2), 5] : nil
      Piece.new(x: at, y: 0, bonus: bonus)
    end
  end

  def kind_of(piece) = piece.bonus ? KINDS.fetch(piece.bonus.first) : NOTHING

  # Per floor, as a pickup list asks how many of a floor's pieces count as treasure.
  def treasure_total
    pieces.count { |piece| COUNTS_AS_TREASURE.include?(kind_of(piece)) }
  end
end

# A count over records made in setup, whose own field holds an Array, is an answer known as the
# game builds.
class TestCountOfSetupRecordsHoldingArrays < Minitest::Test
  include RubyAnswers

  def test_count_of_pieces_with_a_bonus_array
    agrees("count of pieces", reads: %i[total], passes: 2) do
      scenery = Scenery.new(400)
      total = 0
      game_loop { total = scenery.treasure_total }
    end
  end

  def test_count_of_the_pieces_of_the_floor_a_walk_reaches
    agrees("count by walked floor", reads: %i[total], passes: 3) do
      floors = [Scenery.new(400), Scenery.new(7), Scenery.new(13)]
      floor = 0
      total = 0
      game_loop do
        floors.each_with_index do |scenery, n|
          total = floors[n].treasure_total if floor == n
        end
        floor = (floor + 1) % 3
      end
    end
  end
end
