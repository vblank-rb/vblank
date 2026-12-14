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

  # Two Arrays of 70, one Array each, need a room of 140; the suggestion is that, not 70 then 71.
  def test_two_arrays_of_setup_objects_are_added_up
    error = assert_raises(VBlank::RubyCompiler::Refused) { build_two_arrays(70) }

    assert_includes error.message, "140 #{Cell.name} objects"
    assert_includes error.message, "rooms: { #{Cell.name} => 140 }"
    assert build_two_arrays(140)
  end

  # An object in both Arrays is one object, counted once: a room of 70 holds them.
  def test_an_object_in_two_arrays_is_counted_once
    assert build_two_arrays(70, shared: true)
  end

  # Two Arrays that hold the same 70 objects in a room of 69 are refused naming 70, not 140.
  def test_the_total_counts_a_shared_object_once
    error = assert_raises(VBlank::RubyCompiler::Refused) { build_two_arrays(69, shared: true) }

    assert_includes error.message, "70 #{Cell.name} objects"
  end

  private def build_two_arrays(room, shared: false)
    VBlank.game("ROOMTWO", consoles: [game_console], plain_ruby: :compiled, rooms: { Cell => room }) do
      screen :bitmap
      first = Array.new(70) { |i| Cell.new(i, i) }
      second = shared ? first : Array.new(70) { |i| Cell.new(i, i) }
      total = 0
      game_loop do
        total = 0
        first.each { |cell| total += cell.x }
        second.each { |cell| total += cell.y }
      end
    end.program(console: game_console)
  end

  # With no `rooms:` at all, the first refusal already counts what both Arrays hold, since a
  # game that goes round twice, 70 and then 140, is told the wrong number first.
  def test_two_arrays_with_no_room_set_suggest_the_total_the_first_time
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("ROOMNONE", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        first = Array.new(70) { |i| Cell.new(i, i) }
        second = Array.new(70) { |i| Cell.new(i, i) }
        total = 0
        game_loop { total = first.map(&:x).length + second.map(&:x).length }
      end.program(console: game_console)
    end

    assert_includes error.message, "140 #{Cell.name} objects"
    assert_includes error.message, "rooms: { #{Cell.name} => 140 }"
  end
end
