# frozen_string_literal: true

require "test_helper"
require "stringio"

# A ball the guardrail's games keep past the pass and move.
class GuessedRoomBall
  def initialize(x) = @x = x
  attr_reader :x

  def move(by) = @x += by
end

# Objects a game on the plain Ruby compiler keeps past the pass live in a room of a fixed size.
# Where the game names no size, the build says which it picked, what it costs in memory, and the
# setting that changes it; a size the game named says nothing.
class TestIRGuardrailObjectRoomGuessed < Minitest::Test
  private def build_warnings(rooms: nil, &game)
    err = StringIO.new
    VBlank.build("ROOMS", console: :gba, rooms: rooms, out: StringIO.new, err: err, &game)
    err.string
  end

  def test_a_room_whose_size_the_game_did_not_set_is_said
    said = build_warnings do
      screen :bitmap
      @ball = GuessedRoomBall.new(0)
      k = 0
      game_loop do
        k += 1
        @ball.move(1)
        @ball = GuessedRoomBall.new(k) if k == 30
        fill_rect 0, 0, 4, 4, :white if @ball.x > 40
      end
    end

    assert_match(/GuessedRoomBall objects .* live in a room of 8/, said)
    assert_match(/uses 96 bytes of memory/, said)
    assert_match(/rooms: \{ GuessedRoomBall => 16 \}/, said)
  end

  # Setup made every ball and the game makes none, so the room is their count and there is no size
  # for the game to choose.
  def test_a_room_of_what_setup_made_says_nothing
    said = build_warnings do
      screen :bitmap
      balls = Array.new(4) { |i| GuessedRoomBall.new(i) }
      at = 0
      game_loop do
        balls[at].move(1)
        at = (at + 1) % 4
        fill_rect 0, 0, 4, 4, :white if balls[at].x > 40
      end
    end

    refute_match(/live in a room/, said)
  end

  def test_a_room_the_game_sized_says_nothing
    said = build_warnings(rooms: { GuessedRoomBall => 4 }) do
      screen :bitmap
      @ball = GuessedRoomBall.new(0)
      k = 0
      game_loop do
        k += 1
        @ball.move(1)
        @ball = GuessedRoomBall.new(k) if k == 30
        fill_rect 0, 0, 4, 4, :white if @ball.x > 40
      end
    end

    refute_match(/live in a room/, said)
  end
end
