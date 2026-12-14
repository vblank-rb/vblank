# frozen_string_literal: true

require "test_helper"

# `map` over setup's own Structs, more than a loop written out holds. Their room is the
# class's, and a game that makes more of them than its room holds is told to give it a bigger.
class TestMapOverMoreThanSixtyFourStructs < Minitest::Test
  Spot = Struct.new(:x, :y)

  def test_a_map_over_seventy_structs_builds_when_their_room_holds_them
    program = VBlank.game("MAPSPOTS", consoles: [game_console], plain_ruby: :compiled,
                                      rooms: { Spot => 70 }) do
      screen :bitmap
      spots = Array.new(70) { |i| Spot.new(i, i * 2) }
      total = 0
      game_loop do
        spots[69].x += 1
        sums = spots.map { |spot| spot.x + spot.y }
        total = sums[69] + sums[3] + sums.length
      end
    end.program(console: game_console)

    # After three passes spot 69 is at x 72 and y 138; spot 3 is at x 3 and y 6; 70 sums.
    assert_equal 210 + 9 + 70, game_player.run(program, frames: 3).var(:total)
  end

  def test_seventy_structs_past_their_room_are_refused_naming_the_room
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("MAPSPOTSFULL", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        spots = Array.new(70) { |i| Spot.new(i, i * 2) }
        total = 0
        game_loop { total = spots.map { |spot| spot.x }.length }
      end.program(console: game_console)
    end

    assert_includes error.message, "rooms:"
  end
end
