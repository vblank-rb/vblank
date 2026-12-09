# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A spot a game makes and lets go of as it plays.
CursorSpot = Struct.new(:x, :y)

# A big room of objects (ObjectRoom, from 16 slots) starts each search for a free slot after the last slot it found and goes
# round the end of the room. The objects must answer as Ruby's do whichever slot they get, over enough passes for the search
# to go round the room several times, with slots freed out of the order they were taken in.
class TestRoomCursor < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "CursorSpot"]

  def test_objects_made_and_let_go_of_in_the_order_they_were_made
    agrees("a queue of spots", reads: %i[a total], passes: 70, on: COMPILER, rooms: { CursorSpot => 20 }) do
      spots = Array.new(capacity: 9)
      a = 0
      total = 0
      game_loop do
        a += 1
        spots.shift if spots.size == 9
        spots << CursorSpot.new(a, a * 2)
        total = 0
        spots.each { |s| total += s.x + s.y }
      end
    end
  end

  def test_objects_let_go_of_out_of_the_order_they_were_made
    agrees("spots that fall off at different times", reads: %i[a total], passes: 90, on: COMPILER, rooms: { CursorSpot => 24 }) do
      spots = Array.new(capacity: 16)
      a = 0
      total = 0
      game_loop do
        a += 1
        spots << CursorSpot.new(a, 0) if spots.size < 16 && a % 3 != 0
        spots.delete_if do |s|
          s.y += 1 + (s.x % 4)
          s.y > 20
        end
        total = 0
        spots.each { |s| total += s.x + (s.y * 3) }
      end
    end
  end

  def test_a_room_with_every_slot_held_stops_where_the_last_search_left_off
    stops("more spots kept than the room holds", /room for CursorSpot objects is full/, passes: 40, on: COMPILER, rooms: { CursorSpot => 16 }) do
      spots = Array.new(capacity: 40)
      a = 0
      game_loop do
        a += 1
        spots << CursorSpot.new(a, a)
      end
    end
  end
end
