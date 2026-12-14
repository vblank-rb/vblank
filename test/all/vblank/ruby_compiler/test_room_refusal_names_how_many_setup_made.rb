# frozen_string_literal: true

require "test_helper"

# A class whose room is smaller than the objects setup made is refused saying how many setup
# made, and the room it suggests is that many, one that will not be refused again.
class TestRoomRefusalNamesHowManySetupMade < Minitest::Test
  Cell = Struct.new(:x, :y)

  def test_the_refusal_says_seventy_and_suggests_a_room_of_seventy
    error = assert_raises(VBlank::RubyCompiler::Refused) { build_with_room(nil) }

    assert_includes error.message, "70 #{Cell.name} objects"
    assert_includes error.message, "rooms: { #{Cell.name} => 70 }"
  end

  def test_the_suggested_room_is_enough
    assert build_with_room(70)
  end

  private def build_with_room(room)
    settings = room ? { rooms: { Cell => room } } : {}
    VBlank.game("ROOMWORDS", consoles: [game_console], plain_ruby: :compiled, **settings) do
      screen :bitmap
      cells = Array.new(70) { |i| Cell.new(i, i) }
      total = 0
      game_loop do
        total = 0
        cells.each { |cell| total += cell.x }
      end
    end.program(console: game_console)
  end
end
