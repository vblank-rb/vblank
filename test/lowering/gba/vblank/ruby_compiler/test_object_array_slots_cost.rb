# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An object a game makes and keeps in an Array, for the cost of that Array's slots.
SlotsCostSpot = Struct.new(:x, :y)

# An Array of a game's objects is a list of slot numbers: each item is read once for the block of a `delete_if` and handed on
# from there, and the list keeps a slot in the fewest bytes the room's slots need.
class TestObjectArraySlotsCost < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "SlotsCostSpot"]

  def test_delete_if_reads_each_slot_once_for_the_block_the_move_and_the_letting_go
    program = built_program(:compiled, rooms: { SlotsCostSpot => 32 }, &delete_game)

    assert_equal 1, program.walk.count { |node| node.kind == :list_get && node.name == :spots }
  end

  def test_the_slots_of_a_room_of_127_or_fewer_are_kept_in_bytes_on_the_color
    assert_equal :byte, spots_width(127, :gbc)
  end

  def test_the_slots_of_a_bigger_room_are_kept_in_halves_on_the_color
    assert_equal :half, spots_width(128, :gbc)
  end

  # The Super Nintendo reads a byte list through more code than a word list, so its slots stay whole numbers.
  def test_the_slots_stay_whole_numbers_where_a_console_reads_narrow_lists_no_faster
    assert_equal :word, spots_width(32, :snes)
  end

  # The walk keeps what Ruby keeps: the spots that stay, in their order, each as it was changed.
  def test_delete_if_keeps_the_items_ruby_keeps
    agrees("delete_if over objects that change as they are asked", reads: %i[kept total], passes: 6, on: COMPILER) do
      spots = Array.new(capacity: 8)
      kept = 0
      total = 0
      game_loop do
        spots << SlotsCostSpot.new(kept, 0) if spots.size < 8
        spots.delete_if do |s|
          s.y += 2
          s.y >= 5
        end
        kept = spots.size
        total = spots.sum { |s| s.y }
      end
    end
  end

# A block that works on the item under another name, and one that never reads it.
  def test_delete_if_through_another_name_for_the_item
    agrees("delete_if where the block changes the item through a copy", reads: %i[kept total], passes: 6, on: COMPILER) do
      spots = Array.new(capacity: 8)
      kept = 0
      total = 0
      game_loop do
        spots << SlotsCostSpot.new(kept, 1) if spots.size < 8
        spots.delete_if do |s|
          t = s
          t.y += 1
          s.y > 3
        end
        kept = spots.size
        total = spots.sum { |s| s.y }
      end
    end
  end

  def test_delete_if_that_never_reads_the_item
    agrees("delete_if whose block asks nothing of the item", reads: %i[kept], passes: 6, on: COMPILER) do
      spots = Array.new(capacity: 8)
      kept = 0
      tick = 0
      game_loop do
        tick += 1
        spots << SlotsCostSpot.new(tick, 1) if spots.size < 8
        spots.delete_if { |_s| tick.odd? }
        kept = spots.size
      end
    end
  end

  private

  def delete_game
    proc do
      spots = Array.new(capacity: 8)
      game_loop do
        spots << SlotsCostSpot.new(1, 0) if spots.size < 8
        spots.delete_if do |s|
          s.y += 1
          s.y >= 5
        end
      end
    end
  end

  def spots_width(room, console)
    block = game_block_for(:compiled, delete_game, rooms: { SlotsCostSpot => room })
    program = VBlank.game("SLOTS WIDTH", consoles: [:gba, console], &block).program(console: console)
    program.walk.find { |node| node.kind == :list_new && node.name == :spots }.width
  end
end
