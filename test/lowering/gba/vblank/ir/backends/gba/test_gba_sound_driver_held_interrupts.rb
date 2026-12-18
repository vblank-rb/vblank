# frozen_string_literal: true

require "test_helper"

# An interrupt holds the others off until it returns, unless it lets them in
# (GBA#emit_nested_timer_handler).
# A game whose own timer handler takes longer than a wake of its sound driver's timer has wakes
# come due while it runs, and every one of them must still be played: a wake lost would put each
# wake after it a period late for the rest of the game.
class TestGBASoundDriverHeldInterrupts < Minitest::Test
  runs_on_the_main_ractor! # the nearest-wrong build stands in for a method of the lowering while it builds

  # A timer's handler that does not let the sound driver's own timer interrupt in while it runs.
  module DriverHeldOff
    private def interrupts_let_in_by_timer_handler
      allowed = super
      return allowed unless Thread.current[:gba_wrong] == :driver_held_off

      allowed & ~@audio.driver.interrupt_bit
    end
  end
  VBlank::IR::Backends::GBA.prepend(DriverHeldOff)

  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note
  Console = VBlank::Console::ADVANCE
  FRAME = Console.cycles_a_frame
  LINE = Console.cycles_a_line

  WAKES = 420
  PERIOD = Console.cycles_a_second / WAKES
  HOLDS = 30
  HOLD_TURNS = 5000
  # Every effect is asked for well after the last hold.
  ASKED_ON = Array.new(30) { |at| 330 + (at * 13) }.freeze
  # ...and, for a handler running when a wake comes due, effects asked for while the holds run.
  ASKED_DURING_HOLDS = Array.new(30) { |at| 12 + (at * 4) }.freeze
  FRAMES = 730

  private def game(timers:, turns:, driver: { interrupts_per_second: WAKES }, wrong: nil, asked_on: ASKED_ON)
    Thread.current[:gba_wrong] = wrong
    hit = Score.new(tempo: 75, ticks_per_beat: 48, length: 4, plays_once: true,
                    parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 2)])])
    holds = HOLDS
    VBlank.build("GBAHELD", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver(**driver)
      sfx = sound_effects :sfx, { hit: hit }
      held = var(:held, 0)
      spun = var(:spun, 0)
      timer(:hold, per_second: 7).on_tick do
        if held < holds
          held = held + 1
          repeat(turns) { spun = spun + 1 }
        end
      end
      (timers - 1).times { |at| timer :"clock#{at}", per_second: 10 + at }
      count = var(:count, 0)
      game_loop do
        asked_on.each { |pass| sfx.play :hit if count == pass }
        count = count + 1
      end
    end
  ensure
    Thread.current[:gba_wrong] = nil
  end

  private def wakes_due(built)
    player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: FRAMES)
    player.timed_audio.select { |timed| timed.entry[0] == :sound_effect }.map(&:moment)
  end

  private def with_cartridge(built)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "held.gba")
      built.write(path)
      yield path
    end
  end

  private def voice_set?(core) = (core.bus_read16(VBlank::Console::Hardware::REG_SOUND1CNT_H) >> 12).positive?

  private def frames_voice_is_set_in(path)
    core = RubyGBAEmulator::Core.new(path)
    was = false
    (1..FRAMES).select do
      core.run_frame
      now = voice_set?(core)
      started = now && !was
      was = now
      started
    end
  ensure
    core&.destroy
  end

  # The cycle each effect first sets its voice on the cartridge, counted from a blank.
  private def voice_set_at(built)
    with_cartridge(built) do |path|
      frames = frames_voice_is_set_in(path)
      core = RubyGBAEmulator::Core.new(path)
      core.run_frame
      blank = core.global_time % FRAME
      done = 1
      frames.map do |frame|
        (frame - 1 - done).times { core.run_frame }
        core.step until voice_set?(core)
        at = core.global_time - blank
        core.run_frame
        done = frame
        at
      end
    ensure
      core&.destroy
    end
  end

  # The longest the game's timer handler ran over the frames the first runs come in. While it
  # runs it has switched its own interrupt off in REG_IE and the screen's and the driver's stay
  # on (GBA#emit_nested_timer_handler), so it is the time REG_IE differs from what it was.
  private def longest_handler_run(built)
    with_cartridge(built) do |path|
      core = RubyGBAEmulator::Core.new(path)
      20.times { core.run_frame }
      switched_on = core.bus_read16(VBlank::Console::Hardware::REG_IE)
      longest = 0
      since = nil
      stop = core.global_time + (30 * FRAME)
      while core.global_time < stop
        core.step
        running = core.bus_read16(VBlank::Console::Hardware::REG_IE) != switched_on
        now = core.global_time
        since ||= now if running
        next if running || since.nil?

        longest = [longest, now - since].max
        since = nil
      end
      longest
    ensure
      core&.destroy
    end
  end

  # Each effect reaches the chip as long after its wake as in the same game with a handler that
  # holds nothing off. The whole frames between the cartridge and the interpreter are taken from
  # that game, so a clock left whole frames behind cannot pass.
  private def assert_no_wake_lost(timers:)
    held = game(timers: timers, turns: HOLD_TURNS)
    run = longest_handler_run(held)
    assert_operator run, :>, 2 * PERIOD, "the handler runs for over two wake periods"

    assert_on_its_wakes(held, offset: frames_apart(game(timers: timers, turns: 1)))
  end

  # The whole frames between the cycles the cartridge is timed in and the interpreter's.
  private def frames_apart(built)
    ((voice_set_at(built).first - wakes_due(built).first) / FRAME).floor * FRAME
  end

  private def assert_on_its_wakes(built, offset:, asked: ASKED_ON)
    due = wakes_due(built)
    heard = voice_set_at(built)

    assert_equal asked.size, due.size
    assert_equal asked.size, heard.size, "each ask starts the effect once"
    late = heard.zip(due).map { |at, moment| (at - offset - moment).to_f }

    assert_operator late.min, :>=, 0, "no note before its wake: #{late.map(&:round)}"
    assert_operator late.max, :<=, 6 * LINE, "none past its wake, its line and its work: #{late.map(&:round)}"
  end

  # Effects asked for while the handler runs have their wakes due inside it: each is played on its
  # own moment, as the driver's interrupt comes in to the handler.
  private def assert_wakes_inside_the_handler_on_their_moments(wrong:)
    held = game(timers: 1, turns: HOLD_TURNS, wrong: wrong, asked_on: ASKED_DURING_HOLDS)
    offset = frames_apart(game(timers: 1, turns: 1, asked_on: ASKED_DURING_HOLDS))
    assert_on_its_wakes(held, offset: offset, asked: ASKED_DURING_HOLDS)
  end

  def test_a_wake_due_inside_the_handler_is_played_on_its_moment
    assert_wakes_inside_the_handler_on_their_moments(wrong: nil)
  end

  # The nearest wrong cartridge: the same handler, which keeps the driver's timer interrupt off
  # while it runs. A wake due inside it waits for the handler to return, which is far past its
  # moment, and no catching up by the driver can play it earlier.
  def test_a_handler_that_holds_the_drivers_timer_interrupt_off_plays_a_wake_late
    refused = assert_raises(Minitest::Assertion) do
      assert_wakes_inside_the_handler_on_their_moments(wrong: :driver_held_off)
    end
    assert_match(/none past its wake/, refused.message)
  end

  def test_no_wake_is_lost_on_the_line_match
    assert_no_wake_lost(timers: 4)
  end

  # Two overflows of a hardware timer while its interrupt is held off leave one interrupt to
  # answer, so a clock that played a wake for each interrupt would drop one.
  def test_no_wake_is_lost_on_a_hardware_timer
    assert_no_wake_lost(timers: 1)
  end

  # Two wakes a frame, one of them just before a blank. That wake's overflow comes after the blank,
  # so the blank finds it due and has it played, and the timer is started again. Starting it takes
  # a few lines, which puts the next overflow before a blank late too. The wakes drift earlier by a
  # few cycles a frame, so for many frames that overflow is raised while its own wake is being
  # played. It is not the next wake's, which is half a frame off and is the one that hears what
  # the pass asked for.
  def test_no_wake_comes_early_when_an_overflow_is_raised_while_its_wake_plays
    driver = { interrupts_per_second: Rational(2 * Console.cycles_a_second, FRAME - 10),
               first_wake_at: Rational((2 * FRAME) - 100, Console.cycles_a_second) }

    assert_on_its_wakes(game(timers: 1, turns: 1, driver: driver), offset: frames_apart(game(timers: 1, turns: 1)))
  end
end
