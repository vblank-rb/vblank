# frozen_string_literal: true

require "test_helper"

# A loop whose rounds the build knows is written out round by round, and a wait for a frame in one
# is kept as in a loop the game runs. Each case is played beside a game whose counter is made above
# the scene, so that the console counts it, and the two are compared after every frame.
class TestWaitsInLoopsInAScene < Minitest::Test
  FRAMES = 14

  # Methods of the game's that wait, and that run a block.
  module Pause
    def self.one(game) = game.wait_vblank

    def self.thrice = 3.times { yield }

    def self.three_yields
      yield 1
      yield 2
      yield 3
    end
  end

  # The game of the block, whose `game_loop` calls its scene :play.
  private def program(&game)
    VBlank.game("SCENEWAIT", consoles: [game_console]) do
      screen :bitmap
      instance_eval(&game)
    end.program(console: game_console)
  end

  # How many passes the scene ended, and the last round it began, after each of FRAMES frames.
  private def frame_by_frame(program)
    (1..FRAMES).map do |frames|
      player = game_player.run(program, frames: frames)
      [player[:passes], player[:round]]
    end
  end

  # The game of the block plays as three waits in a loop the console counts, frame by frame.
  private def assert_waits_three_times(&game)
    counted_by_console = program do
      passes = 0
      round = 0
      q = 0
      mode = :play
      scene :play do
        q = 0
        while q < 3
          q += 1
          round = q
          wait_vblank
        end
        passes += 1
      end
      game_loop { call mode }
    end
    expected = frame_by_frame(counted_by_console)

    assert_equal 3, expected.last.first, "a pass is the three waits and the game loop's own"
    assert_equal expected, frame_by_frame(program(&game))
  end

  private def assert_wait_refused(words, &game)
    error = assert_raises(VBlank::RubyCompiler::Refused) { program(&game) }

    assert_match(/A wait for the next frame in the block of `#{words}`.*write an `each`/m, error.message)
  end

  def test_a_while
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        q = 0
        while q < 3
          q += 1
          round = q
          wait_vblank
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_an_until
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        q = 0
        until q == 3
          q += 1
          round = q
          wait_vblank
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  # The first round of this form is written apart from the others.
  def test_a_while_that_asks_after_its_first_round
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        q = 0
        begin
          q += 1
          round = q
          wait_vblank
        end while q < 3 # rubocop:disable Lint/Loop -- the case
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_a_loop_left_by_a_break
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        q = 0
        loop do
          q += 1
          round = q
          wait_vblank
          break if q == 3
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_times
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        3.times do |i|
          round = i + 1
          wait_vblank
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_each_of_an_array
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        [1, 2, 3].each do |i|
          round = i
          wait_vblank
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_each_with_index_of_a_hash
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        { a: 1, b: 2, c: 3 }.each_with_index do |(_name, i), _at|
          round = i
          wait_vblank
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_a_for
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        for i in 1..3 # rubocop:disable Style/For -- the case
          round = i
          wait_vblank
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_a_loop_in_a_loop
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        q = 0
        while q < 3
          q += 1
          round = q
          1.times { wait_vblank }
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  # The Array is used, so the block's answers are kept as well as its waits.
  def test_a_map_whose_array_is_used
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        made = [1, 2, 3].map do |i|
          round = i
          wait_vblank
          i * 2
        end
        passes += made[1] - 3
      end
      game_loop { call mode }
    end
  end

  def test_an_array_made_by_a_block
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        made = Array.new(3) do |i|
          round = i + 1
          wait_vblank
          i
        end
        passes += made[1]
      end
      game_loop { call mode }
    end
  end

  def test_a_wait_in_a_method_the_loop_calls
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        q = 0
        while q < 3
          q += 1
          round = q
          Pause.one(self)
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_a_wait_in_a_func_the_loop_calls
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      func(:pause) { wait_vblank }
      scene :play do
        q = 0
        while q < 3
          q += 1
          round = q
          call :pause
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_a_wait_in_a_block_a_method_runs_in_a_loop
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        q = 0
        Pause.thrice do
          q += 1
          round = q
          wait_vblank
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_a_wait_in_a_block_a_method_yields_to_three_times
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        Pause.three_yields do |i|
          round = i
          wait_vblank
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_hold_frame
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        q = 0
        while q < 3
          q += 1
          round = q
          hold_frame
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  def test_a_wait_under_a_test_of_the_counter
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        q = 0
        while q < 6
          round = (q / 2) + 1
          wait_vblank if q.even?
          q += 1
        end
        passes += 1
      end
      game_loop { call mode }
    end
  end

  # A loop the build first goes round, then finds that the game must run.
  def test_a_break_the_game_decides
    assert_waits_three_times do
      passes = round = 0
      last = 3
      mode = :play
      scene :play do
        q = 0
        while q < 9
          break if q == last

          q += 1
          round = q
          wait_vblank
        end
        passes += 1
      end
      game_loop do
        last = 3 if pressed(:a)
        call mode
      end
    end
  end

  def test_a_loop_straight_in_the_game_loop
    assert_waits_three_times do
      passes = round = 0
      game_loop do
        q = 0
        while q < 3
          q += 1
          round = q
          wait_vblank
        end
        passes += 1
      end
    end
  end

  # More rounds than are written out: the console runs the loop.
  def test_a_long_walk_of_waits
    long = program do
      passes = 0
      mode = :play
      scene :play do
        70.times { wait_vblank }
        passes += 1
      end
      game_loop { call mode }
    end

    assert_equal 1, game_player.run(long, frames: 100)[:passes]
    assert_equal 2, game_player.run(long, frames: 144)[:passes]
  end

  # The game loop's own wait is the frame of a wait straight in a scene, a round of no loop. Three
  # held frames written one after another are three frames, with no loop too.
  def test_waits_in_no_loop_play_as_before
    straight = program do
      passes = 0
      mode = :play
      scene :play do
        wait_vblank
        passes += 1
      end
      game_loop { call mode }
    end
    held = program do
      passes = 0
      mode = :play
      scene :play do
        hold_frame
        hold_frame
        hold_frame
        passes += 1
      end
      game_loop { call mode }
    end

    assert_equal FRAMES, game_player.run(straight, frames: FRAMES)[:passes]
    assert_equal 3, game_player.run(held, frames: FRAMES)[:passes]
  end

  # A wait straight in the scene after a loop is no round of it.
  def test_a_wait_after_a_loop_is_not_one_of_its_rounds
    assert_waits_three_times do
      passes = round = 0
      mode = :play
      scene :play do
        3.times do |i|
          round = i + 1
          wait_vblank
        end
        wait_vblank
        passes += 1
      end
      game_loop { call mode }
    end
  end

  # A timer's handler keeps a wait in a `while`, whichever counter the loop has.
  def test_a_while_in_a_timers_handler
    made_inside = program do
      ended = 0
      beat = timer(:beat, per_second: 10)
      game_loop do
        beat.on_tick do
          q = 0
          while q < 3
            q += 1
            wait_vblank
          end
          ended += 1
        end
      end
    end
    made_above = program do
      ended = 0
      q = 0
      beat = timer(:beat, per_second: 10)
      game_loop do
        beat.on_tick do
          q = 0
          while q < 3
            q += 1
            wait_vblank
          end
          ended += 1
        end
      end
    end
    ended = [made_above, made_inside].map { |each| (1..30).map { |frames| game_player.run(each, frames: frames)[:ended] } }

    assert_operator ended.first.last, :>, 1
    assert_equal ended.first, ended.last
  end

  # A loop with no wait is worked out while the game is built: the console has no loop to run.
  def test_a_loop_with_no_wait_is_still_worked_out
    worked_out = program do
      passes = 0
      mode = :play
      scene :play do
        q = 0
        while q < 10
          q += 1
        end
        passes += q
      end
      game_loop { call mode }
    end

    assert_equal 0, worked_out.walk.count { |node| node.kind == :repeat }
    assert_equal FRAMES * 10, game_player.run(worked_out, frames: FRAMES)[:passes]
  end

  def test_a_wait_in_a_block_answered_while_building_is_refused
    assert_wait_refused("select") do
      passes = 0
      mode = :play
      scene :play do
        made = [1, 2, 3].select do |i|
          wait_vblank
          i > 1
        end
        passes += made.size
      end
      game_loop { call mode }
    end
  end

  def test_a_wait_in_a_block_that_groups_is_refused
    assert_wait_refused("group_by") do
      passes = 0
      mode = :play
      scene :play do
        made = [1, 2, 3].group_by do |i|
          Pause.one(self)
          i
        end
        passes += made[1].size
      end
      game_loop { call mode }
    end
  end

  def test_a_wait_in_a_map_that_gives_by_next_is_refused
    assert_wait_refused("map") do
      passes = 0
      mode = :play
      scene :play do
        made = [1, 2, 3].map do |i|
          wait_vblank
          next 4 if i == 1

          i
        end
        passes += made[1]
      end
      game_loop { call mode }
    end
  end
end
