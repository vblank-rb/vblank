# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A spot a game makes and lets go of, for the cost of finding a free slot of its room.
RoomCursorSpot = Struct.new(:x, :y)

# A room of 16 slots or more keeps where its last search ended, so the next one starts there; a smaller room keeps nothing
# and builds the same code as before (ObjectRoom::SEARCH_FROM_CURSOR_AT).
class TestRoomCursorCost < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "RoomCursorSpot"]

  def test_a_big_room_keeps_where_its_search_ended
    assert_equal 1, cursor_names(built_program(:compiled, rooms: { RoomCursorSpot => 32 }, &game)).size
  end

  def test_a_small_room_keeps_nothing
    assert_empty cursor_names(built_program(:compiled, rooms: { RoomCursorSpot => 8 }, &game))
  end

  private

  def cursor_names(program) = program.walk.select { |node| node.kind == :var_ref && node.name.to_s.include?("cursor") }.map(&:name).uniq

  def game
    proc do
      spots = Array.new(capacity: 8)
      a = 0
      game_loop do
        a += 1
        spots.shift if spots.size == 8
        spots << RoomCursorSpot.new(a, 0)
      end
    end
  end
end
