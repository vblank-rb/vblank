# frozen_string_literal: true

require "test_helper"

require "stringio"

# Automatic frame timing: `game_loop` means "run this once per frame", and the
# framework puts the frame sync there so the developer never writes one.
#
# Waiting for the screen to refresh is hardware machinery, so it belongs to the
# framework, not to the person writing a game. `frame_sync: :manual` hands the
# sync to anyone who wants to place it themselves.
#
# Everything here is asserted by counting how many times a loop body runs per
# frame, which is what the sync actually controls. The reference interpreter
# advances a frame on a sync and on nothing else, so a loop paced once per frame
# runs its body exactly once per frame, and an unpaced loop spins until the step
# budget cuts it off.
class TestFrameSync < Minitest::Test
  FRAMES = 5

  # Build through the real entry point, so the flag is exercised the way a
  # developer meets it, and hand back both the program and anything the build
  # said to the developer.
  private def build(frame_sync: :auto, &block)
    err = StringIO.new
    rom = VBlank.build("SYNC", console: game_console, out: StringIO.new, err: err, frame_sync: frame_sync, &block)
    [rom.source_program, err.string]
  end

  # How many times the loop body ran over FRAMES frames.
  private def passes(program)
    game_player.run(program, frames: FRAMES)[:n]
  end

  # The whole point: no `wait_vblank` anywhere, and the loop still runs at exactly
  # one pass per frame.
  def test_a_game_loop_is_paced_once_per_frame_with_no_sync_written
    program, = build do
      screen :bitmap
      n = 0
      game_loop { n += 1 }
    end

    assert_equal FRAMES, passes(program),
                 "the loop should run once per frame without the developer writing a sync"
  end

  # Writing the sync anyway is harmless: the loop still runs at one pass per frame,
  # not two syncs and half the rate. The build says where the wait went.
  def test_a_hand_written_sync_does_not_double_the_pace
    program, err = build do
      screen :bitmap
      n = 0
      game_loop do
        wait_vblank
        n += 1
      end
    end

    assert_equal FRAMES, passes(program), "the pace must stay one pass per frame, not half"
    assert_match(/frame_sync/, err, "and the build says the hand-written sync was dropped")
  end

  # Frames a test with a wait in it runs: enough that passes of one, two, three, four and
  # five frames each give their own count of passes.
  LONG_RUN = 12

  # The build's warnings, and how many passes started in LONG_RUN frames.
  private def passes_in_long_run(&block)
    program, err = build(&block)
    [game_player.run(program, frames: LONG_RUN)[:n], err]
  end

  # A console that shows a pass as the next one's wait ends moves what the wait places to the end
  # of the loop. A statement of the game's own that waits is not that: what follows it in the pass
  # runs after it, on every console.
  def test_what_follows_a_wait_under_an_if_runs_after_it
    program, = build do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      sprite :dot, at: [8, 8]
      go = 0
      seen = -1
      game_loop do
        if go == 0
          2.times { wait_vblank }
          go = 1
        end
        seen = go if seen < 0
      end
    end

    assert_equal 1, game_player.run(program, frames: LONG_RUN)[:seen]
  end

  # The loop's own wait covers a wait written straight in its body, and no other. One inside a
  # `repeat` is a pause the game asks for: three of them and the loop's own are four frames a pass.
  def test_a_sync_inside_a_repeat_is_honoured
    passes, err = passes_in_long_run do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        repeat(3) { wait_vblank }
      end
    end

    assert_equal LONG_RUN / 4, passes
    refute_match(/frame_sync/, err, "no wait was left out")
  end

  def test_syncs_inside_nested_repeats_are_honoured
    passes, = passes_in_long_run do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        repeat(2) { repeat(1) { wait_vblank } }
      end
    end

    assert_equal LONG_RUN / 3, passes
  end

  def test_a_sync_inside_an_if_is_honoured
    passes, = passes_in_long_run do
      screen :bitmap
      n = 0
      slow = 1
      game_loop do
        n += 1
        slow += 1 if pressed(:a) # a write, so that slow is a number the game keeps
        wait_vblank if slow == 1
      end
    end

    assert_equal LONG_RUN / 2, passes
  end

  def test_a_sync_inside_every_is_honoured
    passes, = passes_in_long_run do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        every(2) { wait_vblank }
      end
    end

    # Every second pass is two frames long, so two passes take three frames.
    assert_equal LONG_RUN * 2 / 3, passes
  end

  def test_a_sync_inside_after_is_honoured
    passes, = passes_in_long_run do
      screen :bitmap
      n = 0
      game_loop do
        n += 1
        after(2) { wait_vblank }
      end
    end

    assert_equal LONG_RUN - 1, passes
  end

  # A func runs where it is called, so its wait is a wait at that place, whether the call is in
  # the loop or in setup before it.
  def test_a_sync_in_a_func_the_loop_calls_is_honoured
    passes, = passes_in_long_run do
      screen :bitmap
      n = 0
      func(:pause) { wait_vblank }
      game_loop do
        n += 1
        repeat(2) { call :pause }
      end
    end

    assert_equal LONG_RUN / 3, passes
  end

  def test_a_sync_in_a_func_called_before_the_loop_is_honoured
    program, = build do
      screen :bitmap
      seen = 0
      func(:pause) { wait_vblank }
      repeat(5) { call :pause }
      seen = frames_since_power_on
      game_loop { seen += 1 if pressed(:a) }
    end

    assert_operator game_player.run(program, frames: LONG_RUN)[:seen], :>=, 5
  end

  # A number the game changes later keeps the count of the line that sets it, not the count at
  # power-on, when nothing had been shown.
  def test_a_frame_count_noted_above_the_loop_is_the_count_of_its_line
    program, = build do
      screen :bitmap
      seen = 0
      repeat(5) { wait_vblank }
      seen = frames_since_power_on
      later = frames_since_power_on + 100
      game_loop do
        seen += 1 if pressed(:a)
        later += 1 if pressed(:a)
      end
    end
    run = game_player.run(program, frames: LONG_RUN)

    assert_operator run[:seen], :>=, 5
    assert_equal run[:seen] + 100, run[:later]
  end

  def test_a_frame_count_noted_in_an_instance_variable_is_the_count_of_its_line
    program, = build do
      screen :bitmap
      repeat(5) { wait_vblank }
      @started = frames_since_power_on
      seen = 0
      game_loop do
        @started += 1 if pressed(:a)
        seen = @started
      end
    end

    assert_operator game_player.run(program, frames: LONG_RUN)[:seen], :>=, 5
  end

  Noted = Struct.new(:at)

  # A name the game never changes is left reading the count, which moves on with no line that
  # writes it: a local, a field, an item, and a number worked out from the count alone. A title that
  # times itself from such a name would otherwise stand on its first frame.
  def test_a_frame_count_held_above_the_loop_and_never_changed_reads_the_count
    program, = build do
      screen :bitmap
      at = frames_since_power_on
      later = frames_since_power_on + 100
      noted = Noted.new(frames_since_power_on)
      listed = [frames_since_power_on]
      local = 0
      worked = 0
      field = 0
      item = 0
      game_loop do
        local = at
        worked = later
        field = noted.at
        item = listed[0]
      end
    end
    run = game_player.run(program, frames: LONG_RUN)

    assert_operator run[:local], :>=, 5
    assert_operator run[:worked], :>=, 105
    assert_operator run[:field], :>=, 5
    assert_operator run[:item], :>=, 5
  end

  def test_a_timer_s_ticks_noted_above_the_loop_are_the_ticks_of_its_line
    program, = build do
      screen :bitmap
      beat = timer :beat, per_second: 60
      ticked = 0
      repeat(10) { wait_vblank }
      ticked = beat.ticks
      game_loop { ticked += 1 if pressed(:a) }
    end

    assert_operator game_player.run(program, frames: LONG_RUN * 2)[:ticked], :>=, 8
  end

  # A scene's body runs once a pass, as the loop's does, so a wait written straight in it is
  # covered too.
  def test_a_sync_straight_in_a_scene_does_not_double_the_pace
    passes, err = passes_in_long_run do
      screen :bitmap
      n = 0
      state = 0
      scene :play do
        wait_vblank
        n += 1
      end
      game_loop do
        state = 1 if pressed(:a) # a write, so that state is a number the game keeps
        case state
        when 0 then call :play
        end
      end
    end

    assert_equal LONG_RUN, passes
    assert_match(/hold_frame/, err, "the warning names the verb that takes a frame more")
  end

  def test_a_sync_inside_a_repeat_in_a_scene_is_honoured
    passes, = passes_in_long_run do
      screen :bitmap
      n = 0
      state = 0
      scene :play do
        n += 1
        repeat(2) { wait_vblank }
      end
      game_loop do
        state = 1 if pressed(:a) # a write, so that state is a number the game keeps
        case state
        when 0 then call :play
        end
      end
    end

    assert_equal LONG_RUN / 3, passes
  end

  # A wait of the game's own is a frame boundary like the loop's, so a job takes a step after it.
  def test_a_sync_inside_a_repeat_moves_a_job_on_a_step
    program, = build do
      screen :bitmap
      n = 0
      steps = 0
      job = each_pass(:counting) { steps += 1 }
      job.start
      game_loop do
        n += 1
        repeat(3) { wait_vblank }
      end
    end
    run = game_player.run(program, frames: LONG_RUN)

    assert_equal LONG_RUN + 1, run[:steps], "one step `start` took, and one after each wait"
  end

  # A game waits for a job to finish by waiting for the screen until it has, so those waits have
  # to step it: in a func the `while` calls as much as in the `while` itself.
  def test_a_while_that_waits_in_a_func_for_a_job_ends
    program, = build do
      screen :bitmap
      n = 0
      steps = 0
      func(:pause) { wait_vblank }
      job = each_pass(:closing) do |closing|
        steps += 1
        closing.stop if steps == 4
      end
      game_loop do
        n += 1
        job.start if n == 1
        while job.running?
          call :pause
        end
      end
    end
    run = game_player.run(program, frames: LONG_RUN)

    assert_equal 4, run[:steps]
    assert_operator run[:n], :>, 1, "the loop went on once the job had stopped"
  end

  def test_a_repeat_that_stops_when_a_job_has_ends
    program, = build do
      screen :bitmap
      n = 0
      steps = 0
      job = each_pass(:closing) do |closing|
        steps += 1
        closing.stop if steps == 4
      end
      game_loop do
        n += 1
        job.start if n == 1
        repeat(1000, stop_when: !job.running?) { wait_vblank }
      end
    end
    run = game_player.run(program, frames: LONG_RUN)

    assert_equal 4, run[:steps]
    assert_operator run[:n], :>, 1, "the loop went on once the job had stopped"
  end

  # A wait in a routine that runs after each wait would run it again from inside itself.
  def test_a_sync_in_once_a_frame_is_refused
    error = assert_raises(VBlank::BuildError) do
      build do
        screen :bitmap
        once_a_frame { wait_vblank }
        game_loop {}
      end
    end

    assert_match(/once_a_frame/, error.message)
  end

  def test_a_sync_in_a_func_once_a_frame_calls_is_refused
    error = assert_raises(VBlank::BuildError) do
      build do
        screen :bitmap
        func(:pause) { wait_vblank }
        once_a_frame { call :pause }
        game_loop {}
      end
    end

    assert_match(/:pause/, error.message)
  end

  def test_a_sync_in_an_each_pass_step_is_refused
    error = assert_raises(VBlank::BuildError) do
      build do
        screen :bitmap
        job = each_pass { wait_vblank }
        job.start
        game_loop {}
      end
    end

    assert_match(/each_pass.*hold_frame/m, error.message)
  end

  # `hold_frame` is the frame more that such a block can ask for: it runs neither of them again.
  # The frame held on the second pass is one the game counts, so `once_a_frame` runs twice after
  # it and the run is one pass short.
  def test_a_held_frame_in_once_a_frame_takes_one_frame
    passes, = passes_in_long_run do
      screen :bitmap
      n = 0
      once_a_frame { hold_frame if n == 1 }
      game_loop { n += 1 }
    end

    assert_equal LONG_RUN - 1, passes
  end

  # A wait written in a handler above the game loop runs in the handler, which comes back from it
  # where the timer ticks less often than the wait takes.
  def test_a_sync_written_in_a_tick_handler_takes_its_frame
    program, err = build do
      screen :bitmap
      n = 0
      ended = 0
      timer(:beat, per_second: 15).on_tick do
        wait_vblank
        ended += 1
      end
      game_loop { n += 1 }
    end
    run = game_player.run(program, frames: 60)

    assert_operator run[:ended], :>=, 13
    assert_operator run[:n], :>=, 40
    refute_match(/frame_sync/, err)
  end

  # A func the handler calls is another matter: a handler that waited as often as the screen is
  # drawn would never come back, so the func's wait is left out.
  def test_a_sync_in_a_func_only_a_tick_handler_calls_is_left_out
    program, err = build do
      screen :bitmap
      n = 0
      func(:pause) { wait_vblank }
      timer(:beat, per_second: 60).on_tick { call :pause }
      game_loop { n += 1 }
    end

    assert_equal LONG_RUN, game_player.run(program, frames: LONG_RUN)[:n]
    assert_match(/on_tick/, err)
  end

  # A func has one body, so one the handler calls does not wait for the loop either.
  def test_a_sync_in_a_func_a_tick_handler_and_the_loop_call_is_left_out
    program, err = build do
      screen :bitmap
      n = 0
      func(:pause) { wait_vblank }
      func(:between) { call :pause }
      timer(:beat, per_second: 60).on_tick { call :between }
      game_loop do
        n += 1
        call :pause
      end
    end

    assert_equal LONG_RUN, game_player.run(program, frames: LONG_RUN)[:n]
    assert_match(/every caller/, err)
    refute_match(/every pass/, err)
  end

  # A func called on every pass that waits each time makes each pass two frames, which the build
  # says, since the game may not mean it.
  def test_a_sync_in_a_func_called_every_pass_is_told_of
    passes, err = passes_in_long_run do
      screen :bitmap
      n = 0
      func(:tick) do
        wait_vblank
        n += 1
      end
      game_loop { call :tick }
    end

    assert_equal LONG_RUN / 2, passes
    assert_match(/`:tick`.*hold_frame/m, err)
  end

  def test_a_func_that_waits_some_of_the_time_is_not_told_of
    _, err = build do
      screen :bitmap
      n = 0
      func(:held) { hold_frame }
      func(:tested) { wait_vblank if n == 9 }
      func(:repeated) { wait_vblank }
      game_loop do
        n += 1
        call :held
        call :tested
        repeat(2) { call :repeated }
      end
    end

    refute_match(/every pass/, err)
  end

  # The escape hatch: with manual timing the framework injects nothing, so the
  # developer's own sync is what paces the loop.
  def test_manual_timing_leaves_the_developers_sync_in_charge
    program, err = build(frame_sync: :manual) do
      screen :bitmap
      n = 0
      game_loop do
        wait_vblank
        n += 1
      end
    end

    assert_equal FRAMES, passes(program)
    refute_match(/frame_sync/, err, "manual timing has nothing to say about a sync it asked for")
  end

  # And manual timing really is manual: leave the sync out and nothing paces the
  # loop, so it runs flat out instead of once per frame.
  def test_manual_timing_without_a_sync_runs_unpaced
    program, = build(frame_sync: :manual) do
      screen :bitmap
      n = 0
      game_loop { n += 1 }
    end

    # The interpreter's step budget is the only thing that stops a loop with no frames, and no
    # lowering counts steps, so this one asks the interpreter whatever the run is for.
    i = Reference.new.run(program, frames: FRAMES)
    assert i.stopped_at_budget?, "an unpaced loop should spin until the step budget"
    assert_operator i[:n], :>, FRAMES, "and run its body far more than once per frame"
  end

  # Only the game loop is frame-paced. A `repeat` inside it is ordinary work that
  # finishes within the frame — if it were paced too, this would take 20 frames.
  def test_a_repeat_inside_the_loop_is_not_frame_paced
    program, = build do
      screen :bitmap
      n = 0
      game_loop { repeat(4) { n += 1 } }
    end

    assert_equal FRAMES * 4, passes(program),
                 "repeat runs to completion inside one frame, it is not paced"
  end

  # A program with no game loop is not being paced by the framework, so a sync the
  # developer wrote is theirs and must survive. Here it presents the drawn page: on
  # the tear-free screen, drop that sync and the picture is never shown.
  def test_a_sync_outside_a_game_loop_is_left_alone
    program, err = build do
      screen :bitmap, tear_free: true
      fill_rect 100, 70, 40, 20, :red
      wait_vblank
      halt
    end

    assert_equal VBlank::Graphics::Color.resolve(:red), game_player.run(program).screen.pixel(110, 75),
                 "the developer's own sync presented the page"
    refute_match(/frame_sync/, err, "nothing was dropped, so there is nothing to report")
  end

  # The missing-sync guardrail has nothing to catch here: the framework paced the
  # loop, so no loop is ever missing its sync. It must stay quiet.
  def test_the_missing_sync_warning_does_not_fire
    _program, err = build do
      screen :bitmap
      n = 0
      game_loop { n += 1 }
    end

    refute_match(/thousands of times a second/, err,
                 "the framework paced the loop, so there is nothing to warn about")
  end
end
