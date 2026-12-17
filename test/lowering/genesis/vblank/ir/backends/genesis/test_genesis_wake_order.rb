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

  # Arrivals of the kinds given at the lines of a frame given: [kind, frame, line], where frame 0 is
  # the cartridge's first blank (the interpreter's clock starts there) and a frame begins at its
  # blank.
  private def arrivals(*placed)
    placed.map { |kind, frame, line| Arrival.new(kind, (frame * FRAME) + (line * LINE)) }.sort_by(&:cycle)
  end

  private def difference(placed, moments)
    Genesis::WakeOrder.new(arrivals(*placed)).wake_order_difference(moments, frame: FRAME, cycles_a_line: LINE)
  end

  # The blanks every cartridge arrival list here starts with: one for each frame.
  BLANKS = (0..4).map { |frame| [:blank, frame, 0] }.freeze

  # Wake 1 falls 100 lines into the frame that ends at the third blank, in the picture.
  MOMENT = { 1 => (2 * FRAME) + (100 * LINE) }.freeze
  # Wake 1 falls 240 lines into that frame, in the last lines before the blank.
  LATE_IN_FRAME = { 1 => (2 * FRAME) + (240 * LINE) }.freeze

  def test_a_wake_the_line_interrupt_serves_in_the_picture_is_in_order
    assert_nil difference([*BLANKS, [:wake, 1, 105], [:wake_returns, 1, 106]], MOMENT)
  end

  def test_a_wake_the_blank_interrupt_serves_is_in_order
    assert_nil difference([*BLANKS, [:wait_over, 1, 3], [:wait_begins, 1, 250], [:wake, 2, 1], [:wake_returns, 2, 2]], LATE_IN_FRAME.merge(1 => (2 * FRAME) + (260 * LINE)))
  end

  # The pass was waiting as the blank came, so the interrupt only counted it and the wait plays the
  # wake once the picture is copied; the wake fell in the last lines of the picture.
  def test_a_wake_the_wait_plays_after_a_blank_that_came_while_it_waited_is_in_order
    placed = [*BLANKS, [:wait_over, 1, 3], [:wait_begins, 1, 200], [:wake, 2, 20], [:wake_returns, 2, 21], [:wait_over, 2, 25]]

    assert_nil difference(placed, LATE_IN_FRAME)
  end

  # A lowering that plays its wakes with the pass: the pass reached its wait after the blank, and
  # the wait plays the wake, a frame after its moment.
  def test_a_wake_batched_at_the_wait_after_the_blank_it_fell_before_is_out_of_order
    placed = [*BLANKS, [:wait_over, 1, 3], [:wait_begins, 2, 40], [:wake, 2, 60], [:wake_returns, 2, 61]]

    assert_match(/wake 1.*wait, which the pass only reached after the blank/, difference(placed, MOMENT))
  end

  # The pass was waiting, but the wake fell in the middle of the picture, where the line interrupt
  # serves it: the wait playing it is batching.
  def test_a_wake_from_the_middle_of_the_picture_played_by_the_wait_is_out_of_order
    placed = [*BLANKS, [:wait_over, 1, 3], [:wait_begins, 1, 90], [:wake, 2, 20], [:wake_returns, 2, 21]]

    assert_match(/played by the wait, though the pass had not reached its wait/, difference(placed, MOMENT))
  end

  def test_a_wake_a_blank_late_is_out_of_order
    placed = [*BLANKS, [:wait_over, 1, 3], [:wake, 3, 1], [:wake_returns, 3, 2]]

    assert_match(/after another blank had come/, difference(placed, LATE_IN_FRAME.merge(1 => (2 * FRAME) + (260 * LINE))))
  end

  def test_a_wake_played_after_the_games_next_pass_began_is_out_of_order
    placed = [*BLANKS, [:wait_over, 1, 3], [:wait_begins, 1, 200], [:wait_over, 2, 20], [:wake, 2, 30], [:wake_returns, 2, 31]]

    assert_match(/after the game's next pass had begun/, difference(placed, LATE_IN_FRAME))
  end

  # Each entry of a wake is made between the wake's arrival and its return, which the checked run
  # holds by asking the entry's moment against the wake's end
  # (RunComparison#wake_moments_difference).
  private def entries_difference(placed, made_at)
    order = Genesis::WakeOrder.new(arrivals(*placed))
    wake = Wake.new(1, :timer)
    timed = [Timed.new([:note, :tune, 440], FRAME + (100 * LINE), wake)]
    latest = ->(moment) { order.wake_end_cycle(1) - moment }
    made = [MadeEntry.new(entry: [:note, :tune, 440], moment: made_at)]
    Genesis::CheckedRun.wake_moments_difference(timed, made, latest: latest, ran_to: 4 * FRAME)
  end

  def test_an_entry_made_inside_its_wake_is_in_order
    placed = [*BLANKS, [:wake, 1, 105], [:entry, 1, 106], [:wake_returns, 1, 108]]

    assert_nil entries_difference(placed, FRAME + (106 * LINE))
  end

  def test_an_entry_made_after_its_wake_returned_is_late
    placed = [*BLANKS, [:wake, 1, 105], [:wake_returns, 1, 108], [:entry, 1, 109]]

    assert_match(/first entry/, entries_difference(placed, FRAME + (109 * LINE)))
  end

  def test_an_entry_made_before_its_wake_is_early
    placed = [*BLANKS, [:wake, 1, 105], [:wake_returns, 1, 108]]

    assert_match(/before it/, entries_difference(placed, FRAME + (99 * LINE)))
  end

  # The real cartridge's arrivals, each wake moved to just after the next time the game's pass
  # reaches its wait, as a lowering that plays its wakes with the pass would: the check the checked
  # run makes finds the first of them out of order against the interpreter's own wake moments.
  def test_the_real_cartridges_wakes_batched_at_the_wait_are_out_of_order
    program = SoundMomentsGame.program(console: :genesis, song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
    run = Genesis::CheckedRun.new.run(program, frames: 60)
    interpreted = VBlank::IR::Backends::Reference.new.run(program, frames: 60)
    moments = interpreted.timed_audio.select(&:wake).to_h { |timed| [timed.wake.number, timed.moment] }
    frame = interpreted.sound_timeline.blank(1)
    counted = run.sound_clock.counted_arrivals
    line = VBlank::Console::GENESIS.cycles_a_line

    assert_nil Genesis::WakeOrder.new(counted).wake_order_difference(moments, frame: frame, cycles_a_line: line)
    assert_match(/wake \d+/, Genesis::WakeOrder.new(batched_at_the_wait(counted)).wake_order_difference(moments, frame: frame, cycles_a_line: line))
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
