# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# The Genesis's checked run holds each wake of a sound driver's timer to the order the 68000 reached
# its routines in (Genesis::WakeOrder), and each entry to the wake that made it. The real
# cartridge's arrivals are read by the emulator (Genesis::SoundClock); the nearest-wrong cartridges
# here are the same arrivals moved the way a lowering that played its wakes wrongly would move them.
class TestGenesisWakeOrder < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Arrival = Genesis::SoundClock::Arrival
  MadeEntry = VBlank::IR::Backends::RunComparison::MadeEntry

  LINE = 3420
  FRAME = 262 * LINE

  Wake = Data.define(:number, :clock)
  Timed = Data.define(:entry, :moment, :wake)

  # Arrivals of the kinds given at the lines of a frame given: [kind, frame, line], where a frame
  # begins at its blank (frame 0 is the cartridge's first, where the interpreter's clock starts).
  private def arrivals(*placed)
    placed.map { |kind, frame, line| Arrival.new(kind, (frame * FRAME) + (line * LINE).round) }.sort_by(&:cycle)
  end

  private def difference(placed, moments)
    order = Genesis::WakeOrder.new(arrivals(*placed), frame: FRAME, cycles_a_line: LINE)
    order.wake_order_difference(moments)
  end

  # Where the line interrupt ticks: every eight lines of the picture, from the picture's eighth
  # line (the blank's 38 lines come first). A tick whose beam line is at or past +defers_from+, in
  # a frame the pass is waiting in, leaves what is due to the wait.
  BLANK_LINES = Genesis::Runtime::Wakes::BLANK_LINES
  private def ticks(frame, waiting: false, defers_from: 186)
    (7..223).step(8).flat_map do |counter|
      at = [:tick, frame, BLANK_LINES + counter + 0.2]
      waiting && counter >= defers_from ? [at, [:tick_defers, frame, BLANK_LINES + counter + 0.3]] : [at]
    end
  end

  # The blank of each frame of the run and the picture's ticks after it: a pass that is busy, or
  # waiting in the frames given (the blank that ends the wait leaves its wakes to the wait).
  private def run_of_frames(waiting_in: [])
    (0..4).flat_map do |frame|
      blank = [[:blank, frame, 0]]
      blank << [:blank_defers, frame, 0.2] if waiting_in.include?(frame - 1)
      [*blank, *ticks(frame, waiting: waiting_in.include?(frame))]
    end
  end

  # A moment +lines+ lines past the blank of frame +frame+.
  private def moment_at(frame, lines) = (frame * FRAME) + (lines * LINE).round

  # The picture's line (counted from the blank) of the first tick at or after +counter+.
  private def line_of_tick_after(counter) = BLANK_LINES + (7..223).step(8).find { |tick| tick >= counter }

  def test_a_wake_the_first_tick_after_it_serves_is_in_order
    line = line_of_tick_after(100)
    placed = [*run_of_frames, [:wake, 1, line + 0.4], [:wake_returns, 1, line + 0.5]]

    assert_nil difference(placed, 1 => moment_at(1, BLANK_LINES + 100))
  end

  def test_a_wake_in_the_last_lines_before_a_blank_is_served_by_the_blank
    placed = [*run_of_frames, [:wake, 2, 0.4], [:wake_returns, 2, 0.5]]

    assert_nil difference(placed, 1 => moment_at(1, 261.5))
  end

  def test_two_wakes_one_tick_serves_are_in_order
    line = line_of_tick_after(100)
    placed = [*run_of_frames, [:wake, 1, line + 0.4], [:wake_returns, 1, line + 0.5], [:tick_again, 1, line + 0.55],
              [:wake, 1, line + 0.6], [:wake_returns, 1, line + 0.7]]

    assert_nil difference(placed, 1 => moment_at(1, BLANK_LINES + 100), 2 => moment_at(1, BLANK_LINES + 101))
  end

  # The pass was waiting as the tick came at or past the line the interrupt stops serving on: it
  # leaves the wake to the wait, which plays it once the picture is copied.
  def test_a_wake_a_tick_leaves_to_the_wait_is_in_order
    placed = [*run_of_frames(waiting_in: [1]), [:wait_begins, 1, 2], [:wait_serves, 2, 3], [:wake, 2, 3.2],
              [:wake_returns, 2, 3.5], [:wait_over, 2, 4]]

    assert_nil difference(placed, 1 => moment_at(1, BLANK_LINES + 190))
  end

  def test_a_wake_a_blank_leaves_to_the_wait_is_in_order
    placed = [*run_of_frames(waiting_in: [1]), [:wait_serves, 2, 3], [:wake, 2, 3.2], [:wake_returns, 2, 3.5], [:wait_over, 2, 4]]

    assert_nil difference(placed, 1 => moment_at(1, 261.5))
  end

  # A lowering that plays its wakes with the pass: the pass reaches its wait after the blank, and
  # the wait plays the wake a frame after its moment.
  def test_a_wake_batched_at_the_wait_a_frame_late_is_out_of_order
    placed = [*run_of_frames, [:wait_serves, 2, 40], [:wake, 2, 60], [:wake_returns, 2, 61]]

    assert_match(/wake 1.*after the next .* had come/, difference(placed, 1 => moment_at(1, BLANK_LINES + 100)))
  end

  # Item 1: the blank interrupt plays a wake from mid-picture, entered after the next blank.
  def test_a_wake_from_mid_picture_entered_by_the_next_blank_is_out_of_order
    placed = [*run_of_frames, [:wake, 2, 1], [:wake_returns, 2, 2]]

    assert_match(/wake 1.*after the next tick had come/, difference(placed, 1 => moment_at(1, BLANK_LINES + 62)))
  end

  # Item 2: a wake due at a line, entered at a line far later in the same frame.
  def test_a_wake_a_line_interrupt_enters_a_hundred_lines_late_is_out_of_order
    placed = [*run_of_frames, [:wake, 1, 250], [:wake_returns, 1, 251]]

    assert_match(/wake 1.*after the next tick had come/, difference(placed, 1 => moment_at(1, 100)))
  end

  def test_a_wake_entered_one_tick_late_is_out_of_order
    line = line_of_tick_after(100) + 8
    placed = [*run_of_frames, [:wake, 1, line + 0.4], [:wake_returns, 1, line + 0.5]]

    assert_match(/wake 1.*after the next tick had come/, difference(placed, 1 => moment_at(1, BLANK_LINES + 100)))
  end

  # Item 3: the wait may play only what falls where the interrupt itself leaves it, with no number
  # of lines to say where that is. A wake due at the last tick before it serves, played by the wait.
  def test_a_wake_due_before_the_last_tick_that_serves_is_out_of_order_when_the_wait_plays_it
    placed = [*run_of_frames(waiting_in: [1]), [:wait_serves, 2, 3], [:wake, 2, 3.2], [:wake_returns, 2, 3.5], [:wait_over, 2, 4]]

    assert_match(/wake 1.*before the tick/, difference(placed, 1 => moment_at(1, BLANK_LINES + 180)))
  end

  # Item 4: a wake the wait plays comes before the game's next pass, not after more blanks.
  def test_a_wake_the_wait_plays_after_another_blank_is_out_of_order
    placed = [*run_of_frames(waiting_in: [1]), [:wait_serves, 2, 3], [:wait_over, 2, 4], [:wake, 3, 1], [:wake_returns, 3, 2]]

    assert_match(/wake 1.*next pass had begun/, difference(placed, 1 => moment_at(1, 261.5)))
  end

  def test_a_wake_the_wait_plays_a_frame_late_is_out_of_order
    placed = [*run_of_frames(waiting_in: [1, 2]), [:wait_serves, 3, 3], [:wake, 3, 3.2], [:wake_returns, 3, 3.5], [:wait_over, 3, 4]]

    assert_match(/wake 1.*wait/, difference(placed, 1 => moment_at(1, 261.5)))
  end

  def test_a_wake_entered_before_its_moment_is_out_of_order
    placed = [*run_of_frames, [:wake, 0, 120], [:wake_returns, 0, 121]]

    assert_match(/wake 1.*before its moment/, difference(placed, 1 => moment_at(1, BLANK_LINES + 100)))
  end

  # Item 5: a wake that logs nothing is held the same: every wake of the interpreter is in the
  # moments, and one the cartridge never entered is told.
  def test_a_wake_the_cartridge_never_entered_is_out_of_order
    line = line_of_tick_after(100)
    placed = [*run_of_frames, [:wake, 1, line + 0.4], [:wake_returns, 1, line + 0.5]]

    assert_match(/wake 2.*never entered/, difference(placed, 1 => moment_at(1, BLANK_LINES + 100), 2 => moment_at(2, BLANK_LINES + 20)))
  end

  # An order read from arrivals with some lost proves nothing: the run stops, saying how many.
  def test_arrivals_the_emulator_dropped_stop_the_run
    clock = Genesis::SoundClock.new("rt_wakes_line_read" => 0x200)

    error = assert_raises(VBlank::IR::Backends::RunComparison::CannotAnswer) { clock.read(3, [[0x200, 7]]) }
    assert_match(/dropped 3/, error.message)
    assert_equal [Arrival.new(:tick, 7)], clock.read(0, [[0x200, 7]]).arrivals
  end

  # Each entry of a wake is made between the wake's arrival and its return, which the checked run
  # holds by asking the entry's moment against the wake's end
  # (RunComparison#wake_moments_difference).
  private def entries_difference(placed, made_at)
    order = Genesis::WakeOrder.new(arrivals(*placed), frame: FRAME, cycles_a_line: LINE)
    wake = Wake.new(1, :timer)
    timed = [Timed.new([:note, :tune, 440], FRAME + (100 * LINE), wake)]
    latest = ->(moment) { order.wake_end_cycle(1) - moment }
    made = [MadeEntry.new(entry: [:note, :tune, 440], moment: made_at)]
    Genesis::CheckedRun.wake_moments_difference(timed, made, latest: latest, ran_to: 4 * FRAME)
  end

  def test_an_entry_made_inside_its_wake_is_in_order
    placed = [*run_of_frames, [:wake, 1, 105], [:entry, 1, 106], [:wake_returns, 1, 108]]

    assert_nil entries_difference(placed, FRAME + (106 * LINE))
  end

  def test_an_entry_made_after_its_wake_returned_is_late
    placed = [*run_of_frames, [:wake, 1, 105], [:wake_returns, 1, 108], [:entry, 1, 109]]

    assert_match(/first entry/, entries_difference(placed, FRAME + (109 * LINE)))
  end

  def test_an_entry_made_before_its_wake_is_early
    placed = [*run_of_frames, [:wake, 1, 105], [:wake_returns, 1, 108]]

    assert_match(/before it/, entries_difference(placed, FRAME + (99 * LINE)))
  end

  # The real cartridge's arrivals, each wake moved to just after the next time the game's pass
  # reaches its wait, as a lowering that plays its wakes with the pass would: the check the checked
  # run makes finds the first of them out of order against the interpreter's own wake moments.
  def test_the_real_cartridges_wakes_batched_at_the_wait_are_out_of_order
    program = SoundMomentsGame.program(console: :genesis, song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
    run = Genesis::CheckedRun.new.run(program, frames: 60)
    timeline = VBlank::IR::Backends::Reference.new.run(program, frames: 60).sound_timeline
    frame = timeline.blank(1)
    counted = run.sound_clock.counted_arrivals
    line = VBlank::Console::GENESIS.cycles_a_line
    real = Genesis::WakeOrder.new(counted, frame: frame, cycles_a_line: line)
    batched = Genesis::WakeOrder.new(batched_at_the_wait(counted), frame: frame, cycles_a_line: line)

    # Every wake of the interpreter's run, as the checked run asks.
    blanks = run.sound_clock.blank_cycles
    moments = (1..timeline.wakes_before(blanks.last - blanks.first)).to_h do |number|
      [number, real.on_console_clock(timeline.timer_wake(number), interpreter_frame: frame)]
    end

    assert_operator moments.size, :>, 10
    assert_nil real.wake_order_difference(moments)
    assert_match(/wake \d+/, batched.wake_order_difference(moments))
  end

  # Each wake (its arrival to its return, and what lies between) put after the next arrival of the
  # game's wait, where one follows.
  private def batched_at_the_wait(arrivals)
    batched = []
    waiting = []
    wake = nil
    arrivals.each do |arrival|
      wake = [] if arrival.kind == :wake
      if wake
        wake << arrival
        (waiting.concat(wake) and wake = nil) if arrival.kind == :wake_returns
      else
        batched << arrival
        batched.concat(waiting.shift(waiting.size)) if arrival.kind == :wait_begins
      end
    end
    batched
  end

  # The real cartridge: the checked run plays a song and a chime on the timer against the
  # interpreter, and the emulator's arrivals show the wakes entered and returned, the entries made
  # inside them and the pass's wait begun and over.
  def test_the_cartridge_plays_wake_by_wake_as_the_interpreter_does
    program = SoundMomentsGame.program(console: :genesis, song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
    run = Genesis::CheckedRun.new.run(program, frames: 60)
    kinds = run.sound_clock.arrivals.map(&:kind)

    assert_operator run.sound_entries_made.size, :>, 20
    %i[blank wake wake_returns wait_begins wait_over entry].each { |kind| assert_includes kinds, kind }
  end
end
