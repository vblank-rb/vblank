# frozen_string_literal: true

require "test_helper"
require "stringio"

# What playing a log of AdLib writes costs on DOS, in DOSBox's cycles (one for each instruction, as Diagnostics::DOSProfiler
# counts them): the work for each write.
#
# The bounds are BUDGETS, not another console's numbers: no retail game did this job in a way measured here (the period's
# players sent a log's writes from a timer interrupt, and their routines were not traced). Each bound is the instructions the
# routine needs, counted from Runtime::ChipLogs and Runtime::Sound.emit_opl_write, with the reason beside it. A real card
# makes the program wait on its own clock for each write, which DOSBox's one cycle an instruction does not show.
class TestDOSAdlibLogCost < Minitest::Test
  # DOSBox cycles in a frame of the default screen (Screen#cycles_a_frame).
  FRAME_CYCLES = 359_200

  # A write is two port writes and the card's waits (the AdLib programming guide's 3.3 microseconds after the register and 23
  # after the value, read as 6 and 35 reads of the status port, Runtime::Sound::ADDRESS_DELAY_READS and DATA_DELAY_READS).
  # DOSBox charges a port read many cycles (measured here at 1675 a write, the whole of it the card's wait, which is the same
  # as every beep's and note's write): 26.3 microseconds is about 1740 cycles of a 66 MHz processor, which is the least the chip
  # lets a write take. The player adds under 40 instructions to find the write (the due test, the three loads, the wait and
  # cursor stored, the call, and the channel 0 test and the shadow store or the owner test), so the bound is the wait and
  # a tenth.
  WRITE_BOUND = 1850

  # Writes in a frame of the log below: 700 ticks a second on a screen of 70 frames is 10 ticks a frame, a write in each.
  WRITES_A_FRAME = 10

  private def logs(playing)
    log = Array.new(600) { |step| [0xa0, 0x40 + (step % 3), 1] } + [[0xb0, 0x12, 1]]
    VBlank.game("COST", consoles: %i[dos]) do
      screen :bitmap
      enable_sound
      tune = adlib_song :tune, writes: log, ticks_per_second: 700
      pass = var :pass, 0
      game_loop do
        pass += 1
        tune.play(loop: true) if pass == (playing ? 2 : 999_999)
      end
    end
  end

  # The share of a frame the processor is busy with, over 60 frames, of +game+.
  private def awake(game)
    rom = game.build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 10, frames: 60).idle_share
  end

  def test_each_write_costs_under_its_bound
    cost = (awake(logs(true)) - awake(logs(false))) * FRAME_CYCLES / WRITES_A_FRAME

    assert_operator cost, :<, WRITE_BOUND, "a write costs #{cost.round(1)} cycles"
    assert_operator cost, :>, 1500, "a write that costs nothing was not made"
  end
end
