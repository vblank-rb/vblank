# frozen_string_literal: true

require "test_helper"

# How PS1::SoundClock counts where the processor got to. The emulator records an address each time
# the processor is about to run it. An interrupt that comes right then stops the instruction before
# it runs, and the processor comes back to it after the handler, so it is recorded a second time.
# It is one arrival: a count of the passes' ends or of the sound's wakes with it twice is wrong.
class TestPS1SoundClock < Minitest::Test
  SoundClock = VBlank::IR::Backends::PS1::SoundClock

  # Where a wake of a blank begins, and where the game's wait ends, in a made-up program.
  WAKE = 0x8001_1000
  OVER = 0x8001_2000
  CODE = { "rt_sound_wake" => WAKE, "rt_wait_return" => OVER }.freeze

  # The instruction after one, which the processor gets to only when that one ran.
  NEXT = 4

  # Arrivals of +addresses+ as the emulator records them, a cycle apart, as one read of the run.
  private def records(*addresses, from: 100)
    addresses.each_with_index.map { |address, at| [address, from + at, 0, 0] }
  end

  private def clock_after(*reads)
    clock = SoundClock.new(CODE, ->(_name) { 0 }, watched: SoundClock::FRAMES_WATCHED)
    reads.each { |read| clock.read(0, read) }
    clock
  end

  private def arrivals(clock) = clock.arrivals.map { |arrival| [arrival.kind, arrival.cycle] }

  def test_the_instruction_after_each_one_watched_is_watched_too
    watches = SoundClock.new(CODE, ->(_name) { 0 }, watched: SoundClock::FRAMES_WATCHED).watches

    [WAKE, OVER].each { |address| assert_includes watches.keys, (address & 0x1FFF_FFFF) + NEXT }
  end

  def test_an_instruction_an_interrupt_stopped_is_one_arrival
    clock = clock_after(records(OVER, OVER, OVER + NEXT))

    assert_equal [[:wait_over, 101]], arrivals(clock)
    assert_equal 1, clock.count(:wait_over)
  end

  def test_one_stopped_at_the_end_of_a_read_is_one_arrival
    clock = clock_after(records(OVER), records(OVER, OVER + NEXT, from: 200))

    assert_equal [[:wait_over, 200]], arrivals(clock)
    assert_equal 1, clock.count(:wait_over)
  end

  # A sound moved on twice is still twice: each wake ran its first instruction.
  def test_two_wakes_one_after_the_other_are_two_arrivals
    clock = clock_after(records(WAKE, WAKE + NEXT, WAKE, WAKE + NEXT))

    assert_equal [[:blank_wake, 100], [:blank_wake, 102]], arrivals(clock)
    assert_equal 2, clock.count(:blank_wake)
  end

  # The handler that stopped the wake can reach the same routine itself, and that one ran.
  def test_an_arrival_the_handler_made_at_the_same_instruction_is_kept
    clock = clock_after(records(WAKE, WAKE, WAKE + NEXT, WAKE, WAKE + NEXT))

    assert_equal [[:blank_wake, 101], [:blank_wake, 103]], arrivals(clock)
    assert_equal 2, clock.count(:blank_wake)
  end
end
