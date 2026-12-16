# frozen_string_literal: true

require "test_helper"

# SNES::SoundStamps#mark_seen: where the sound unit read the counter a blank wrote. The reader of
# a pass's places goes by it to say which wake did that blank's work
# (HeadlessRun#wake_keeping_blank_work).
class TestSNESSoundStamps < Minitest::Test
  SNES = VBlank::IR::Backends::SNES

  Write = Struct.new(:to, :address, :value, :dsp_clocks)
  Read = Struct.new(:port, :value, :dsp_clocks)
  Tick = Struct.new(:dsp_clocks)
  Probe = Struct.new(:writes, :reads, :ticks) do
    def take_sound_writes = [0, writes]
    def take_port_reads = [0, reads]
    def take_timer_ticks = [0, ticks || []]
  end

  private def console = VBlank::Console.described(:snes)

  # The sound unit's clocks in one master clock cycle's worth, as SoundStamps scales them.
  private def clocks_a_frame = Rational(console.cycles_a_frame) * 32 * console.sound_unit_hz / console.cycles_a_second

  # Each blank's counter written +late+ clocks after its frame, and read +read_after+ clocks after.
  private def stamps_of_blanks(counters, ticks: [])
    writes = counters.map { |number, late, _| Write.new(:port, 0, number, ((number * clocks_a_frame) + late).round) }
    reads = counters.map { |number, late, read_after| Read.new(0, number, ((number * clocks_a_frame) + late + read_after).round) }
    SNES::SoundStamps.new(console).take(Probe.new(writes, reads, ticks))
  end

  def test_a_blank_is_seen_where_the_sound_unit_read_its_counter
    stamps = stamps_of_blanks([[1, 0, 400], [2, 90, 300]])
    clock = Rational(console.cycles_a_second) / (32 * console.sound_unit_hz)

    assert_in_delta 400 * clock, stamps.mark_seen(1) - console.cycles_a_frame, clock, "the first, written at its frame"
    assert_in_delta (90 + 300) * clock, stamps.mark_seen(2) - (2 * console.cycles_a_frame), clock, "the second, written 90 clocks late"
  end

  # Where wake 1 starts, 200 clocks after blank 1's counter was written and 400 before it was read.
  def test_a_wake_that_started_before_a_counter_was_read_is_told_from_one_after
    stamps = stamps_of_blanks([[1, 0, 400]], ticks: [Tick.new((1 * clocks_a_frame).round + 200)])

    assert stamps.tick_before_counter_read?(1, 1), "the tick fell between the write and the read"
  end

  def test_a_wake_that_started_after_a_counter_was_read_is_not_before_it
    stamps = stamps_of_blanks([[1, 0, 400]], ticks: [Tick.new((1 * clocks_a_frame).round + 401)])

    refute stamps.tick_before_counter_read?(1, 1), "the tick fell after the read"
  end

  def test_a_wake_or_a_read_not_stamped_is_not_before_a_counter_read
    stamps = stamps_of_blanks([[1, 0, 400]], ticks: [])

    refute stamps.tick_before_counter_read?(1, 1), "no tick"
    unread = SNES::SoundStamps.new(console).take(Probe.new([Write.new(:port, 0, 1, 1000)], [], [Tick.new(1100)]))
    refute unread.tick_before_counter_read?(1, 1), "counter not read"
  end

  def test_a_counter_not_read_or_not_written_has_no_moment
    unread = SNES::SoundStamps.new(console).take(Probe.new([Write.new(:port, 0, 1, 1000)], []))

    assert_nil unread.mark_seen(1), "written and not read"
    assert_nil unread.mark_seen(2), "not written"
  end
end
