# frozen_string_literal: true

require "test_helper"

# Games keep their Arrays in a part: two Arrays of 70 objects in the fields of one part, held by
# a local of the game, are 140 objects, and the first refusal of a room given too small says so.
class TestRoomRefusalCountsTheArraysOfAPart < Minitest::Test
  Dot = Struct.new(:x, :y)

  class Level
    def initialize
      @a = Array.new(70) { |i| Dot.new(i, i) }
      @b = Array.new(70) { |i| Dot.new(i, i) }
      @heights = Array.new(500) { |i| i }
    end

    def total = @a.map(&:x).length + @b.map(&:x).length
  end

  def test_two_arrays_in_the_fields_of_a_part_suggest_the_total_the_first_time
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("ROOMPART", consoles: [game_console], rooms: { Dot => 8 }) do
        screen :bitmap
        level = Level.new
        total = 0
        game_loop { total = level.total }
      end.program(console: game_console)
    end

    assert_includes error.message, "140 #{Dot.name} objects"
    assert_includes error.message, "rooms: { #{Dot.name} => 140 }"
  end
end
