# frozen_string_literal: true

require "test_helper"

# A PlayStation game on its sound driver's timer that asks for effects and a song
# `this_frame: true`, for the tests of which wake takes each up.
module ThisFrameOnTheTimerGame
  Score = VBlank::Audio::Score

  # More than four wakes a frame.
  FASTER = Rational(30, 7)
  # Turns of an empty loop that take more than two frames.
  LONG = 80_000

  # A game that, every eighth pass, does what +asks+ names, in order, at +wakes+ wakes a frame.
  # :now and :now_song are asked `this_frame: true`; :bell, :plain_song and :stop plainly;
  # :quieter turns the music down; :louder turns it up; :bell_at_row sends the other effect at
  # +row+, and :other_at_row the other song. +setup+ names what to ask the same way before the game
  # loop, and +turns+ is the work before each eighth pass's asks.
  private def mixed_game(asks, wakes:, setup: [], row: 0, turns: 0, **driver)
    console = VBlank::Console.described(:ps1)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame) * wakes
    chime, bell = %i[A5 C5].map do |key|
      Score.new(tempo: 125, ticks_per_beat: 24, length: 2, plays_once: true,
                parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: key, length: 1)])])
    end
    VBlank.game("MIXED", consoles: %i[ps1]) do
      enable_sound
      sound_driver interrupts_per_second: rate, **driver
      song(:tune) do
        tempo 150
        voice(:lead) { |v| 8.times { v.note :C5, :eighth } }
      end
      song(:other) { |s| s.voice(:lead) { |v| v.note :G4, :whole } }
      sfx = sound_effects :sfx, { chime: chime, bell: bell }
      count = var(:count, 0)
      busy = var(:busy, 0)
      setup.each do |ask|
        play_song :tune, this_frame: true if ask == :now_song
        music_volume 40 if ask == :quieter
        music_volume 100 if ask == :louder
        sfx.play :chime, this_frame: true if ask == :now
        play_song :other, sent_after_rows: row if ask == :other_at_row
        sfx.play :bell, sent_after_rows: row if ask == :bell_at_row
      end
      game_loop do
        repeat(turns) { busy += 1 } if turns.positive? && count & 7 == 5
        play_song :other if count == 1
        music_volume 100 if count == 5 && asks.include?(:quieter)
        asks.each do |ask|
          play_song :tune, this_frame: true if ask == :now_song && count & 7 == 5
          play_song :tune if ask == :plain_song && count & 7 == 5
          stop_music if ask == :stop && count & 7 == 5
          music_volume 40 if ask == :quieter && count & 7 == 5
          sfx.play :chime, this_frame: true if ask == :now && count & 7 == 5
          sfx.play :bell if ask == :bell && count & 7 == 5
          sfx.play :bell, sent_after_rows: row if ask == :bell_at_row && count & 7 == 5
        end
        count += 1
        wait_vblank
      end
    end.program(console: :ps1)
  end

  # A game whose pass, every eighth, asks for an effect plainly, takes +turns+ turns of work, asks
  # for it again `this_frame: true`, and on one pass, with +song+, starts a song the same way.
  private def this_frame_game(wakes:, turns: 0, song: true)
    console = VBlank::Console.described(:ps1)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame) * wakes
    chime = Score.new(tempo: 125, ticks_per_beat: 24, length: 2, plays_once: true,
                      parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])
    VBlank.game("THIS FRAME", consoles: %i[ps1]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      song(:tune) do
        tempo 150
        voice(:lead) { |v| 8.times { v.note :C5, :eighth } }
      end
      sfx = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        asking = count & 7 == 5
        sfx.play :chime if asking
        repeat(turns) { busy += 1 } if turns.positive? && asking
        sfx.play :chime, this_frame: true if asking
        play_song :tune, this_frame: true if song && count == 5
        count += 1
        wait_vblank
      end
    end.program(console: :ps1)
  end
end

# `this_frame: true` on the timer: the request is stamped at the moment of the call, and the first
# wake after it takes it up, at a fast timer and frames into a long pass.
class TestThisFrameOnTheTimerOnThePlaystation < Minitest::Test
  include ThisFrameOnTheTimerGame

  def test_calls_are_heard_as_the_interpreter_hears_them
    [1, FASTER].each do |wakes|
      [0, LONG].each { |turns| assert game_player.run(this_frame_game(wakes: wakes, turns: turns), frames: 30) }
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

  # A call before the game loop is made before the driver's clock runs, and what was sent with it
  # is heard from there too: a request at row nought first, then the call.
  def test_calls_before_the_game_loop_are_heard_as_the_interpreter_hears_them
    [%i[quieter now_song louder], %i[quieter now_song], %i[now_song other_at_row], %i[other_at_row now_song],
     %i[now bell_at_row], %i[bell_at_row now]].each do |setup|
      [1, FASTER].each { |wakes| assert game_player.run(mixed_game([], wakes: wakes, setup: setup), frames: 20), setup.inspect }
    end
  end
end
