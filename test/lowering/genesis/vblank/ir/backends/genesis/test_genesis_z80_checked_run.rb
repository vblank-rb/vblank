# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# The Genesis's checked run reads the sound processor's own log (where the Z80 entered each wake,
# and each overflow of the chip's second timer) and holds it to the interpreter's wake moments
# (Genesis::Z80WakeOrder), beside the 68000's routines. (Test build of the Z80 clock driver only.)
class TestGenesisZ80CheckedRun < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime

  FRAMES = 60

  private def program
    SoundMomentsGame.program(console: :genesis, song_on: { 2 => nil }, chime_on: { 5 => nil })
  end

  private def played
    Runtime::ClockDriver.with_clock_driver_built { Genesis::CheckedRun.new.run(program, frames: FRAMES) }
  end

  def test_the_checked_run_reads_the_z80s_wakes_and_overflows_and_holds_them_to_the_interpreter
    log = played.z80_log

    assert_operator log.wakes, :>=, 40, "the Z80 entered a wake for each overflow"
    assert_equal log.wakes, log.overflows.size, "an overflow for each wake entered"
    assert_equal 0, log.records_missed
  end

  def test_a_game_built_without_the_clock_driver_has_no_z80_log
    assert_nil Genesis::CheckedRun.new.run(program, frames: 10).z80_log
  end
end
