# frozen_string_literal: true

require "test_helper"
require "this_frame_on_the_timer_game"

# `this_frame: true` on the timer: the request is stamped at the moment of the call, and the first
# wake after it takes it up, at a fast timer and frames into a long pass.
class TestThisFrameOnTheTimerOnThePlaystation < Minitest::Test
  include ThisFrameOnTheTimerGame

  def test_calls_are_heard_as_the_interpreter_hears_them
    [1, FASTER].each do |wakes|
      [0, long_turns].each { |turns| assert game_player.run(this_frame_game(wakes: wakes, turns: turns), frames: 30) }
    end
  end

  # What the pass sent before the call goes with it, and what it sends after waits for its end.
  def test_requests_around_a_call_are_heard_as_the_interpreter_hears_them
    [%i[stop now_song], %i[plain_song stop now], %i[now_song stop], %i[bell now], %i[now bell],
     %i[quieter now_song]].each do |asks|
      [1, FASTER].each { |wakes| assert game_player.run(mixed_game(asks, wakes: wakes), frames: 30), asks.inspect }
    end
  end

  def test_a_call_and_a_request_at_row_nought_are_heard_as_the_interpreter_hears_them
    [%i[now bell_at_row], %i[bell_at_row now]].each do |asks|
      [1, FASTER].each do |wakes|
        assert game_player.run(mixed_game(asks, wakes: wakes, keeps_last_request: true), frames: 30), asks.inspect
      end
    end
  end

  # A call before the game loop is at the start of the first frame, so a song sent there at a row
  # further down is heard after it.
  def test_a_call_before_the_game_loop_is_ahead_of_a_row_of_that_frame
    [%i[other_at_row now_song], %i[now_song other_at_row]].each do |setup|
      [1, 5, 10].each { |row| assert game_player.run(mixed_game([], wakes: 1, setup: setup, row: row), frames: 12), "#{setup} #{row}" }
    end
  end

  # The song playing, sent again at a row further down than the call that changes it, is the one
  # playing once the row comes.
  def test_the_playing_song_sent_at_a_row_after_a_call_takes_over_again
    [%i[other_at_row now_song], %i[other_at_row plain_song]].each do |asks|
      assert game_player.run(mixed_game(asks, wakes: 1, row: 100), frames: 30), asks.inspect
    end
  end

  # A call before the game loop is made before the driver's clock runs, and what was sent with it
  # is heard from there too: a request at row nought first, then the call.
  def test_calls_before_the_game_loop_are_heard_as_the_interpreter_hears_them
    [%i[quieter now_song louder], %i[quieter now_song], %i[now_song other_at_row], %i[other_at_row now_song],
     %i[now bell_at_row], %i[bell_at_row now]].each do |setup|
      [1, FASTER].each { |wakes| assert game_player.run(mixed_game([], wakes: wakes, setup: setup), frames: 20), setup.inspect }
    end
  end
end
