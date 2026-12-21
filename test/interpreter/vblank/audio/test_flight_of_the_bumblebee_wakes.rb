# frozen_string_literal: true

require "test_helper"
require "flight_of_the_bumblebee"

# The interpreter walks the Bumblebee's notes on the driver's wakes as the driver's tempo count
# says: each wake adds a step (IR::Tunes.count_step, the song's ticks a second over the wakes a
# second, in 65536ths, rounded down), and a note is heard on the wake where the count reaches its
# tick. This holds the wake each of the 64 notes is heard on to that count exactly, on every
# console, at its default timer (the Super Nintendo at 250 a second, since its own default does
# not build yet). A note a wake early or late is not where the count puts it, so it fails here.
# The wake the count starts on is the driver's, and is held to the cartridges by the checked runs.
class TestFlightOfTheBumblebeeWakes < Minitest::Test
  MODULUS = VBlank::IR::Tunes::CLOCK_MODULUS

  CONSOLES = %i[gba gbc snes genesis ps1 dos].freeze

  private def driver(console) = console == :snes ? { interrupts_per_second: 250 } : {}

  # The number of the wake that heard each note, in order.
  private def wakes_of_notes(console)
    program = FlightOfTheBumblebee.game(consoles: CONSOLES, driver: driver(console)).program(console: console)
    run = VBlank::IR::Backends::Reference.new.run(program, frames: 420)
    run.timed_audio.select { |timed| timed.entry[0] == :note && timed.entry[2].positive? }.map { |timed| timed.wake.number }
  end

  private def step_of(console)
    wakes = driver(console)[:interrupts_per_second] || VBlank::Console.described(console).sound_timer_rate
    VBlank::IR::Tunes.count_step(Rational(FlightOfTheBumblebee::NOTES_A_SECOND), wakes.to_r)
  end

  # The wake each note is heard on if the song's count starts at nothing on one wake and adds the
  # step on each wake after: note n is where the count first reaches n + 1 ticks. The start is read
  # off the first note's wake, so a first note that is early or late moves every note and fails
  # the rest.
  private def wakes_the_count_gives(first_wake, step, notes)
    start = first_wake - ceil_div(MODULUS, step)
    Array.new(notes) { |number| start + ceil_div(MODULUS * (number + 1), step) }
  end

  private def ceil_div(number, by) = -(-number).div(by)

  CONSOLES.each do |console|
    define_method(:"test_every_note_is_heard_on_the_wake_the_count_reaches_its_tick_on_the_#{console}") do
      wakes = wakes_of_notes(console)

      assert_equal wakes_the_count_gives(wakes.first, step_of(console), FlightOfTheBumblebee.keys.size), wakes
    end
  end
end
