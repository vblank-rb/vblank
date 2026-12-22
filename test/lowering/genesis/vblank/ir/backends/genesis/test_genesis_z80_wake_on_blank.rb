# frozen_string_literal: true

require "test_helper"

# A wake exactly on the blank that ends a pass is in that pass, as the interpreter has it
# (IR::SoundTimeline#wakes_through): the entries the Z80 makes in it count for the pass that ends
# there, even though the Z80 makes them after the blank. A wake a line after the blank is the next
# pass's. The checked run holds the cartridge's log to the interpreter's pass by pass, so a wake
# counted for the wrong pass is named there.
class TestGenesisZ80WakeOnBlank < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  FRAME_CYCLES = 896_040
  LINE_CYCLES = FRAME_CYCLES / 262
  CLOCK = 53_693_175
  ONCE_A_FRAME = Rational(CLOCK, FRAME_CYCLES)

  # A one-note song played on pass 0, on a driver waking +wakes_a_second+ times a second, the first
  # wake +first_cycles+ master cycles from the start.
  private def program_waking(wakes_a_second, first_cycles)
    note = Score::Note.new(at: 0, key: :C4, length: 1)
    score = Score.new(tempo: 90, parts: [Score::Part.new(notes: [note])], length: 2, plays_once: true)
    first = Rational(first_cycles, CLOCK)
    game = VBlank.game("Z80 WAKE ON BLANK", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes_a_second, first_wake_at: first
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count.zero?
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def checked(wakes_a_second, first_cycles)
    program = program_waking(wakes_a_second, first_cycles)
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program, frames: 12) }
  end

  def test_a_wake_on_a_blank_is_in_the_pass_that_ends_there_once_a_frame
    checked(ONCE_A_FRAME, 3 * FRAME_CYCLES)
  end

  def test_a_wake_on_a_blank_is_in_the_pass_that_ends_there_twice_a_frame
    checked(ONCE_A_FRAME * 2, 3 * FRAME_CYCLES)
  end

  def test_a_wake_a_line_after_a_blank_is_in_the_next_pass_once_a_frame
    checked(ONCE_A_FRAME, (3 * FRAME_CYCLES) + LINE_CYCLES)
  end

  def test_a_wake_a_line_after_a_blank_is_in_the_next_pass_twice_a_frame
    checked(ONCE_A_FRAME * 2, (3 * FRAME_CYCLES) + LINE_CYCLES)
  end
end
