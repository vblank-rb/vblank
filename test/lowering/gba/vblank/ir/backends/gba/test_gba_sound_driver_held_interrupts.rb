# frozen_string_literal: true

require "test_helper"

# An interrupt holds the others off until it returns. A game whose own timer handler takes longer
# than a wake of its sound driver's timer therefore has wakes come due while none can be answered,
# and every one of them must still be played: a wake lost would put each wake after it a period
# late for the rest of the game.
class TestGBASoundDriverHeldInterrupts < Minitest::Test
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
  FRAMES = 730

  private def game(timers:, turns:)
    hit = Score.new(tempo: 75, ticks_per_beat: 48, length: 4, plays_once: true,
                    parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 2)])])
    asked_on = ASKED_ON
    wakes = WAKES
    holds = HOLDS
    VBlank.build("GBAHELD", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: wakes
      sfx = sound_effects :sfx, { hit: hit }
      held = var(:held, 0)
      spun = var(:spun, 0)
      timer(:hold, per_second: 7).on_tick do
        if held < holds
          held.store! held + 1
          repeat(turns) { spun.store! spun + 1 }
        end
      end
      (timers - 1).times { |at| timer :"clock#{at}", per_second: 10 + at }
      count = var(:count, 0)
      game_loop do
        asked_on.each { |pass| sfx.play :hit if count == pass }
        count.store! count + 1
      end
    end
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

  # The longest the processor spent with interrupts masked (bit 7 of its status register) over
  # the frames the first holds come in.
  private def longest_hold(built)
    with_cartridge(built) do |path|
      core = RubyGBAEmulator::Core.new(path)
      20.times { core.run_frame }
      longest = 0
      since = nil
      stop = core.global_time + (30 * FRAME)
      while core.global_time < stop
        core.step
        masked = core.registers[:cpsr].anybits?(0x80) && !core.cpu_halted?
        now = core.global_time
        since ||= now if masked
        next if masked || since.nil?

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
    hold = longest_hold(held)
    assert_operator hold, :>, 2 * PERIOD, "the handler holds interrupts off for over two wake periods"
    assert_operator hold, :<, FRAME, "and for less than a frame, so no blank goes uncounted"

    free = game(timers: timers, turns: 1)
    due = wakes_due(free)
    unheld = voice_set_at(free)
    heard = voice_set_at(held)

    assert_equal ASKED_ON.size, due.size
    assert_equal ASKED_ON.size, heard.size, "each ask starts the effect once"
    offset = ((unheld.first - due.first) / FRAME).floor * FRAME
    late = heard.zip(due).map { |at, moment| (at - offset - moment).to_f }

    assert_operator late.min, :>=, 0, "no note before its wake: #{late.map(&:round)}"
    assert_operator late.max, :<=, 6 * LINE, "none past its wake, its line and its work: #{late.map(&:round)}"
  end

  def test_no_wake_is_lost_on_the_line_match
    assert_no_wake_lost(timers: 4)
  end

  # Two overflows of a hardware timer while its interrupt is held off leave one interrupt to
  # answer, so a clock that played a wake for each interrupt would drop one.
  def test_no_wake_is_lost_on_a_hardware_timer
    assert_no_wake_lost(timers: 1)
  end
end
