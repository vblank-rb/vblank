# frozen_string_literal: true

require "test_helper"

# The most sound requests a pass can ask a Genesis whose Z80 plays the sound. The 68000 puts a
# pass's requests in the Z80's ring when the pass ends, and the ring is one page of the Z80's
# memory: a batch that does not fit used to be dropped whole, with nothing but a counter to say so.
# A game that provably asks more in one pass than the ring can hold (beside the batches of the
# passes before it that the Z80 has not yet taken) is refused when it is built, in plain words; a
# game that asks within it is heard as the interpreter hears it. What a build cannot count (a
# loop that runs as many times as a variable says) is stopped loudly by the run that finds the
# ring too full, never lost without a word.
class TestGenesisZ80SoundRequestsPerPass < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  FRAMES = 40

  private def chime = Score.new(tempo: 60, ticks_per_beat: 24, length: 4, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :E5, length: 2)])])

  # A game that, on each of the passes numbered in +on+, asks the effect +asks+ times (and, with
  # +wave_too+, plays a wave and a beep), its sound driver waking +wakes+ times a second.
  private def program_of(asks:, wakes: 50, on: [3], two_passes_in_a_row: false, branches: false, waves: 0, beeps: 0, stops: 0, loop_count: nil)
    sound = chime
    game = VBlank.game("Z80 REQUESTS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      effects = sound_effects :sfx, { chime: sound }
      count = 0
      times = loop_count || 0
      game_loop do
        times = (loop_count || 0) if pressed(:a) # a write, so that times is a number the game keeps
        if on.include?(count)
          if branches
            if count == 3
              asks.times { effects.play :chime }
            else
              asks.times { effects.play :chime }
            end
          elsif loop_count
            repeat(times) { |_turn| effects.play :chime }
          else
            asks.times { effects.play :chime }
            if two_passes_in_a_row
              wait_vblank
              asks.times { effects.play :chime }
            end
          end
          waves.times { wave :square, :C4 }
          beeps.times { beep 880 }
          stops.times { stop_wave }
        end
        count = count + 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def z80_log(program) = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log.entries

  private def refusal_of(program)
    z80_log(program)
    nil
  rescue Genesis::LoweringError => e
    e
  end

  private def assert_heard_as_the_interpreter_hears_it(program)
    z80 = z80_log(program)
    interpreter = Reference.new.run(program, frames: FRAMES).audio

    assert_operator interpreter.size, :>=, 3
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
  end

  def test_a_pass_that_asks_more_than_the_ring_can_hold_beside_the_pass_before_it_is_refused_in_plain_words
    error = refusal_of(program_of(asks: 14))

    assert_kind_of Genesis::LoweringError, error
    assert_includes error.message, "sound"
    assert_includes error.message, "one pass"
  end

  def test_a_pass_that_asks_the_most_the_ring_holds_is_heard_as_the_interpreter_hears_it
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 13))
  end

  # The batch of a pass waits in the ring for the first wake after the pass ends, which the next
  # pass's batch can arrive before at 50 wakes a second: both are in the ring together.
  def test_the_most_a_pass_can_ask_in_every_pass_in_a_row_is_heard_as_the_interpreter_hears_it
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 13, on: (3..12).to_a))
  end

  # A driver that wakes at least once a frame has taken a pass's batch before the next arrives.
  def test_a_driver_that_wakes_every_frame_takes_more_in_a_pass
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 28, wakes: 100))
    assert_kind_of Genesis::LoweringError, refusal_of(program_of(asks: 29, wakes: 100))
  end

  def test_asks_in_different_passes_are_not_added_up
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 9, on: [3, 6, 9]))
  end

  def test_asks_either_side_of_a_wait_in_one_run_of_the_code_are_not_added_up
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 9, on: [3, 8], two_passes_in_a_row: true))
  end

  def test_the_arms_of_a_test_are_not_added_up_but_what_follows_them_is
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 13, on: [3, 4], branches: true))
  end

  def test_one_wave_in_a_pass_is_heard_as_the_interpreter_hears_it
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 0, waves: 1, on: [3, 4]))
  end

  # A wave is one request, its number and its log entry together, beside the rest a pass asks.
  def test_a_wave_counts_one_request_in_what_a_pass_asks
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 0, waves: 2, on: [3, 4]))
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 0, beeps: 11, waves: 2, on: [3, 4]))
    assert_kind_of Genesis::LoweringError, refusal_of(program_of(asks: 0, beeps: 12, waves: 2, on: [3, 4]))
  end

  # A beep is one request too, its row's number and its log entry together.
  def test_a_beep_counts_one_request_in_what_a_pass_asks
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 11, beeps: 2, on: [3, 4]))
    assert_kind_of Genesis::LoweringError, refusal_of(program_of(asks: 12, beeps: 2, on: [3, 4]))
  end

  # `stop_wave` is one request, its log entry in it.
  def test_a_stop_of_the_wave_counts_one_request_in_what_a_pass_asks
    assert_heard_as_the_interpreter_hears_it(program_of(asks: 0, beeps: 11, stops: 2, on: [3, 4]))
    assert_kind_of Genesis::LoweringError, refusal_of(program_of(asks: 0, beeps: 12, stops: 2, on: [3, 4]))
  end

  # A wake takes eight waves beside a song's tick, and two batches can wait for one wake at 50 wakes
  # a second: five waves in a pass are refused when built, in plain words, where four are heard.
  def test_more_waves_in_a_pass_than_a_wake_takes_are_refused_when_built
    error = refusal_of(program_of(asks: 0, waves: 5))

    assert_kind_of Genesis::LoweringError, error
    assert_includes error.message, "waves"
    assert_includes error.message, "one pass"
  end

  # What a build cannot count is stopped by the run that finds the ring too full.
  def test_a_loop_of_a_variable_count_that_overflows_the_ring_stops_the_run_in_plain_words
    error = assert_raises(Genesis::LoweringError) { z80_log(program_of(asks: 0, loop_count: 40)) }

    assert_includes error.message, "lost"
  end
end
