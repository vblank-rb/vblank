# frozen_string_literal: true

require "test_helper"
require "this_frame_on_the_timer_game"

# `this_frame: true` on the timer: the request is stamped at the moment of the call, and the first
# wake after it takes it up, at a fast timer and frames into a long pass.
class TestThisFrameOnTheTimerOnTheColor < Minitest::Test
  include ThisFrameOnTheTimerGame

  private def timer_console = :gbc
  private def long_turns = 20_000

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

  # A song sent at a row is heard before one sent plainly ahead of it in the same pass, so the song
  # sent last is not the one playing: naming it again must send it again.
  def test_a_song_named_again_after_one_sent_at_a_row_is_heard
    assert game_player.run(row_song_after_plain_game, frames: 20)
  end

  private def row_song_after_plain_game
    target = timer_console
    console = VBlank::Console.described(target)
    VBlank.game("ROW SONG", consoles: [target]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(console.cycles_a_second, console.cycles_a_frame)
      song(:tune) { voice(:lead) { |v| v.note :C5, :whole } }
      song(:other) { voice(:lead) { |v| v.note :G4, :whole } }
      count = var(:count, 0)
      game_loop do
        if count == 2
          play_song :tune
          play_song :other, sent_after_rows: 3
        end
        play_song :other if count == 6
        count += 1
        wait_vblank
      end
    end.program(console: target)
  end
end
