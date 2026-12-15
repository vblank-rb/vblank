# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A room as a game's data names it: which area it is in and which tile set it draws with.
UniqRoom = Data.define(:area, :set, :number)

# `uniq` given a block, on an Array setup made that the game does not change, whose items are not
# plain numbers or words: the block's answers are known while building, so the build knows the
# Array it gives. Held to Ruby's own answers (RubyAnswers).
class TestUniqByABlock < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "UniqRoom", "TestUniqByABlock"]

  ROOMS = [UniqRoom.new(area: :town, set: 1, number: 3), UniqRoom.new(area: :town, set: 2, number: 5),
           UniqRoom.new(area: :woods, set: 1, number: 7), UniqRoom.new(area: :woods, set: 2, number: 11)].freeze

  def test_a_symbol_handed_on_keeps_the_first_of_each
    agrees("ROOMS.uniq(&:set)", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        ROOMS.uniq(&:set).each { |room| n = (n * 2) + room.number }
      end
    end
  end

  def test_a_block_written_out
    agrees("ROOMS.uniq { |room| room.area }", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        ROOMS.uniq { |room| room.area }.each { |room| n = (n * 2) + room.number } # rubocop:disable Style/SymbolProc
      end
    end
  end

  def test_keys_that_are_arrays_of_words
    agrees("uniq by a pair", reads: %i[n k], passes: 3) do
      n = 0
      k = 0
      game_loop do
        firsts = ROOMS.uniq { |room| [room.area, room.set > 5] }
        k = firsts.size
        firsts.each { |room| n = (n * 2) + room.number }
      end
    end
  end

  def test_an_array_of_setup_local
    agrees("rooms.uniq(&:area)", reads: %i[n], passes: 3) do
      rooms = [UniqRoom.new(area: :a, set: 1, number: 1), UniqRoom.new(area: :a, set: 2, number: 2)]
      n = 0
      game_loop do
        rooms.uniq(&:area).each { |room| n += room.number }
      end
    end
  end

  # A `next` gives the block's answer from part way through it.
  def test_a_next_in_the_block_is_refused
    refused("uniq with a next", /`next` out of the block of `uniq`/) do
      n = 0
      game_loop do
        ROOMS.uniq do |room|
          next :late if room.number > 4

          room.area
        end.each { |room| n = (n * 2) + room.number }
      end
    end
  end

  def test_a_block_the_game_works_out_is_refused
    refused("uniq by a played key", /`uniq`/) do
      n = 0
      game_loop do
        n += 1
        ROOMS.uniq { |room| room.number + n }.each { |room| n += room.set }
      end
    end
  end
end
