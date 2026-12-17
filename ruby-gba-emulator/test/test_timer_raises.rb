# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# Core#watch_raises and #take_raises: the console's clock at each interrupt the Game Boy's timer
# raises. The cartridge here is a few bytes written by hand, so the timer's registers say exactly
# when each raise is: Pan Docs, "Timer and Divider Registers".
class TestTimerRaises < Minitest::Test
  include RubyGBAEmulatorTestSupport

  # TAC 5: running, counting once a DIV step (16 clocks of the processor). TIMA starts at 0xFE and
  # reloads from TMA, 0xFE, as it passes 255, so it raises on every second count.
  COUNTS_A_RAISE = 2
  # What the clock counts in: the processor's clocks in double. A DIV step is 16 clocks (Pan Docs).
  UNITS_A_CLOCK = 2
  CLOCKS_A_COUNT = 16
  CLOCKS_A_FRAME = 70_224
  UNITS_BETWEEN_RAISES = COUNTS_A_RAISE * CLOCKS_A_COUNT * UNITS_A_CLOCK

  # TMA, TIMA and TAC loaded, then a loop that does nothing: the raise happens with or without
  # interrupts let in.
  PROGRAM = [
    0x3E, 0xFE, 0xE0, 0x06, # ld a,0xFE; ldh (TMA),a
    0xE0, 0x05,             # ldh (TIMA),a
    0x3E, 0x05, 0xE0, 0x07, # ld a,5; ldh (TAC),a
    0x18, 0xFE              # jr -2
  ].freeze

  # A 32 KB cartridge with the program where the processor starts, and the header's checksum.
  private def timer_cartridge
    rom = Array.new(0x8000, 0)
    rom[0x100, 4] = [0x00, 0xC3, 0x50, 0x01] # nop; jp 0x0150
    rom[0x104, 48] = VBlank::Console::GBCHardware::LOGO
    rom[0x143] = 0x80 # runs on the Color too
    rom[0x150, PROGRAM.size] = PROGRAM
    rom[0x14D] = (0x134..0x14C).reduce(0) { |sum, at| (sum - rom[at] - 1) & 0xFF }
    rom.pack("C*")
  end

  private def with_core
    Dir.mktmpdir do |dir|
      path = File.join(dir, "timer.gb")
      File.binwrite(path, timer_cartridge)
      core = RubyGBAEmulator::Core.new(path)
      yield core
    ensure
      core&.destroy
    end
  end

  def test_nothing_is_recorded_until_asked
    with_core do |core|
      3.times { core.run_frame }

      assert_empty core.take_raises
    end
  end

  def test_each_raise_is_a_whole_number_of_counts_after_the_one_before
    with_core do |core|
      core.watch_raises
      core.run_frame
      raises = core.take_raises

      assert_operator raises.size, :<=, CLOCKS_A_FRAME * UNITS_A_CLOCK / UNITS_BETWEEN_RAISES
      assert_operator raises.last, :<=, core.global_time
      assert_equal [UNITS_BETWEEN_RAISES], raises.each_cons(2).map { |before, after| after - before }.uniq
    end
  end

  def test_the_raises_run_on_across_frames_on_the_clock_the_arrivals_use
    with_core do |core|
      core.watch_raises
      core.run_frame
      first = core.take_raises
      core.run_frame
      second = core.take_raises

      assert_equal UNITS_BETWEEN_RAISES, second.first - first.last
      assert_operator second.last, :<=, core.global_time
      assert_operator first.first, :>, 0
    end
  end

  def test_a_raise_taken_is_not_given_again
    with_core do |core|
      core.watch_raises
      core.run_frame
      core.take_raises

      assert_empty core.take_raises
    end
  end

  # The record holds 4096 raises; the rest are counted, not lost without a word. A second core
  # that is emptied each frame says how many there were in all.
  def test_raises_past_what_the_record_holds_are_counted
    total = with_core do |core|
      core.watch_raises
      3.times.sum do
        core.run_frame
        core.take_raises.size
      end
    end
    with_core do |core|
      core.watch_raises
      3.times { core.run_frame }

      assert_equal 4096, core.take_raises.size
      assert_equal total - 4096, core.raises_missed
    end
  end

  def test_a_core_that_watches_no_raises_reports_none_missed
    with_core do |core|
      core.run_frame

      assert_equal 0, core.raises_missed
    end
  end

  def test_a_core_destroyed_while_watching_raises_goes_quietly
    with_core do |core|
      core.watch_raises
      core.run_frame
      core.destroy

      assert_predicate core, :destroyed?
    end
  end

  # The Advance's hardware raises its own interrupts, read the same way (test_advance_raises.rb), each as
  # its kind and the clock.
  def test_an_advance_cartridge_answers_raises_with_each_interrupts_kind
    core = RubyGBAEmulator::Core.new(red_rom)
    core.watch_raises
    3.times { core.run_frame }

    assert_includes core.take_raises.map(&:first), :vblank
  ensure
    core&.destroy
  end
end
