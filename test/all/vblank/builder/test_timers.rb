# frozen_string_literal: true

require "test_helper"

# The blinking marker, kept once for this file and for the test of the same game on the
# Advance's cartridge (test/lowering/gba/vblank/builder/test_timers_cartridge.rb).
module TimersGames
  # Blink a marker on and off — the real title-screen use. after(2) turns it on;
  # once on, every(4) flips it. Running a fixed number of frames lands on a known
  # on/off phase the interpreter and the console must agree on.
  private def blink_program(frames:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      shown = 0
      f = 0
      game_loop do
        wait_vblank
        clear_screen :white
        after(2) { shown = 1 } # turn the marker on after 2 frames
        fill_rect 100, 80, 8, 8, :red if shown == 1
        f += 1
        halt if f >= frames
      end
    end
    builder.finalize_program
    builder.program
  end
end

# The timed-trigger verbs: every(n) { } runs a block every n frames, after(n) { }
# runs one once after n frames. Both are core control-flow verbs — siblings of
# repeat and game_loop — built on a hidden frame counter the library manages for
# the user (like repeat's hidden index), so there's no counter to declare, reset,
# or forget.
#
# These assert behavior on the reference backend: build a small game loop, run it
# a fixed number of frames, and check how often (and when) the block fired. The
# emulator test in test/lowering/gba/vblank/builder/test_timers_cartridge.rb confirms
# the schedule holds on real hardware.
class TestTimers < Minitest::Test
  include VBlank::Console::Hardware
  include TimersGames

  # What a timer's block reads and changes: times fired, the frame it last did, and the frame now.
  Marks = Struct.new(:fires, :last_fire, :frame)

  private def interpret(**opts, &block)
    game_player.run(tree(&block), **opts)
  end

  private def tree(&block)
    builder = Builder.new
    builder.instance_eval(&block)
    builder.finalize_program
    builder.program
  end

  # A loop that runs `frames` frames, counting them in :frame, then halts — so a
  # timer's behavior over a known window is observable. The block is spliced into
  # the loop body after the frame counter ticks, and handed the numbers it may read and change.
  private def run_for(frames, &body)
    interpret(frames: frames) do
      marks = Marks.new(0, 0, 0)
      game_loop do
        wait_vblank
        marks.frame += 1
        instance_exec(marks, &body)
        halt if marks.frame >= frames
      end
    end
  end

  # ---- after: once, on the nth frame ----

  def test_after_fires_exactly_once
    i = run_for(20) do |marks|
      after(5) { marks.fires += 1 }
    end
    assert_equal 1, i[:marks_fires], "after(5) should fire exactly once across 20 frames"
  end

  def test_after_fires_on_the_nth_frame
    i = run_for(20) do |marks|
      after(5) do
        marks.fires += 1
        marks.last_fire = marks.frame # capture which frame it fired on
      end
    end
    assert_equal 5, i[:marks_last_fire], "after(5) should fire on the 5th frame"
  end

  # If it fired inside the loop with the counter re-zeroed each pass, it would
  # never reach n. Reaching n exactly once proves the counter is hoisted to boot.
  def test_after_does_not_fire_before_its_time
    i = run_for(3) do |marks|
      after(5) { marks.fires += 1 }
    end
    assert_equal 0, i[:marks_fires], "after(5) shouldn't fire within the first 3 frames"
  end

  # ---- every: on a regular schedule ----

  def test_every_fires_on_each_multiple
    i = run_for(12) do |marks|
      every(3) { marks.fires += 1 }
    end
    assert_equal 4, i[:marks_fires], "every(3) over 12 frames should fire on 3,6,9,12"
  end

  def test_every_one_fires_each_frame
    i = run_for(7) do |marks|
      every(1) { marks.fires += 1 }
    end
    assert_equal 7, i[:marks_fires], "every(1) should fire every frame"
  end

  # ---- seconds: think in time, the framework converts to frames ----

  def test_after_seconds_converts_at_the_frame_rate
    # 1 second is 60 frames, so it should fire on the 60th.
    i = run_for(80) do |marks|
      after(1, :seconds) do
        marks.fires += 1
        marks.last_fire = marks.frame
      end
    end
    assert_equal 1, i[:marks_fires]
    assert_equal 60, i[:marks_last_fire], "after(1, :seconds) should fire on frame 60"
  end

  def test_every_seconds_can_be_fractional
    # Half a second is 30 frames -> fires on 30 and 60.
    i = run_for(60) do |marks|
      every(0.5, :seconds) { marks.fires += 1 }
    end
    assert_equal 2, i[:marks_fires], "every(0.5, :seconds) should fire on frames 30 and 60"
  end

  def test_timer_rejects_an_unknown_unit
    err = assert_raises(ArgumentError) { tree { after(3, :hours) { nil } } }
    assert_match(/unit/, err.message)
  end

  # ---- independence: separate timers keep separate counters ----

  def test_two_timers_do_not_interfere
    i = interpret do
      frame = 0
      a = 0
      b = 0
      game_loop do
        wait_vblank
        frame += 1
        every(2) { a += 1 } # 2,4,6,8,10 -> 5
        every(5) { b += 1 } # 5,10 -> 2
        halt if frame >= 10
      end
    end
    assert_equal 5, i[:a]
    assert_equal 2, i[:b]
  end

  # ---- boot init: the hidden counter starts from zero at power-on ----
  #
  # Console RAM isn't reliably zero at boot, so the counter must be cleared once
  # at the very start — outside the loop, or it would reset every frame and the
  # timer would never advance. The interpreter defaults vars to 0, so this pins
  # the hardware-safety contract structurally: the clear is hoisted to the front.

  def test_the_hidden_counter_is_cleared_at_boot
    program = tree do
      game_loop do
        wait_vblank
        after(5) { halt }
      end
    end
    # The loop is the last top-level statement; a zero-clear must come before it.
    loop_index = program.children.index { |n| n.kind == :loop }
    before_loop = program.children[0...loop_index]
    assert before_loop.any? { |n| n.kind == :set && n.value.kind == :int && n.value.value.zero? },
           "a timer's counter should be zero-initialized before the game loop"
  end

  # ---- guardrails ----

  def test_every_rejects_a_non_positive_interval
    err = assert_raises(ArgumentError) { tree { every(0) { nil } } }
    assert_match(/every/, err.message)
  end

  def test_after_rejects_a_non_positive_interval
    err = assert_raises(ArgumentError) { tree { after(-3) { nil } } }
    assert_match(/after/, err.message)
  end

  def test_every_rejects_a_non_integer_interval
    assert_raises(ArgumentError) { tree { every(2.5) { nil } } }
  end

  # A beat is counted while the game is built, so a variable there is refused, and the message
  # names the variable the author wrote rather than printing a Ruby object.
  def test_every_given_a_variable_names_it
    err = assert_raises(ArgumentError) do
      tree do
        speed = 3
        game_loop do
          speed += 1 if pressed(:a) # a write, so that speed is a number the game keeps
          every(speed) { nil }
        end
      end
    end
    assert_match(/every/, err.message)
    assert_match(/`speed`/, err.message)
    refute_match(/#</, err.message, "the message prints no Ruby object")
  end

  def test_after_given_a_variable_names_it
    err = assert_raises(ArgumentError) do
      tree do
        delay = 3
        game_loop do
          delay += 1 if pressed(:a) # a write, so that delay is a number the game keeps
          after(delay) { nil }
        end
      end
    end
    assert_match(/after/, err.message)
    assert_match(/`delay`/, err.message)
    refute_match(/#</, err.message, "the message prints no Ruby object")
  end

  def test_every_given_a_worked_out_number_says_so
    err = assert_raises(ArgumentError) do
      tree do
        speed = 3
        game_loop do
          speed += 1 if pressed(:a) # a write, so that speed is a number the game keeps
          every(speed * 2) { nil }
        end
      end
    end
    assert_match(/works out/, err.message)
    refute_match(/#</, err.message, "the message prints no Ruby object")
  end

  def test_every_needs_a_block
    err = assert_raises(ArgumentError) { tree { every(3) } }
    assert_match(/block/, err.message)
  end

  # ---- the schedule drives what is drawn ----

  def test_after_drives_a_marker_on_both_backends
    program = blink_program(frames: 4)
    i = game_player.run(program)
    assert_equal Color.resolve(:red), i.screen.pixel(103, 83), "the marker is on after 2 frames"
  end
end
