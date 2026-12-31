# frozen_string_literal: true

require "test_helper"
require "vblank/live"

# Which seat each gamepad takes in `vblank run`'s window (Live::Seats): the same rule as the
# desktop window's (test_native_seats.rb) and the web page's (test_js_page_players.rb).
class TestSeats < Minitest::Test
  Seats = VBlank::Live::Seats

  def test_gamepads_take_seats_in_the_order_they_are_plugged_in
    seats = Seats.new

    assert_equal [1, 2, 3], [40, 41, 42].map { |id| seats.join(id) }
    assert_equal 1, seats.seat_of(40)
  end

  def test_a_gamepad_plugged_in_again_takes_the_lowest_free_player
    seats = Seats.new
    [40, 41, 42].each { |id| seats.join(id) }
    seats.leave(41)

    assert_nil seats.seat_of(41)
    assert_equal 3, seats.seat_of(42)
    assert_equal [2, 4], [43, 41].map { |id| seats.join(id) }
  end

  def test_a_gamepad_reported_twice_keeps_its_player
    seats = Seats.new

    assert_equal [1, 1, 2], [40, 40, 41].map { |id| seats.join(id) }
  end

  def test_a_gamepads_buttons_are_its_players
    assert_equal %i[a left], Seats.buttons_as_player(%i[a left], 1)
    assert_equal %i[p3_a p3_left], Seats.buttons_as_player(%i[a left], 3)
  end

  # Only a game that seats two or more is played this way: one naming one player, or none, plays as
  # it always did.
  def test_only_a_game_for_several_players_seats_them_apart
    assert_equal [false, false, false, true], [nil, 0, 1, 2].map { |most| Seats.several_players?(most) }
  end
end
