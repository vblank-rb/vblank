# frozen_string_literal: true

require "test_helper"
require "flight_of_the_bumblebee"

# The opening of "The Flight of the Bumblebee" (test/flight_of_the_bumblebee.rb), 64 sixteenth
# notes at 12 a second on one square voice, played on the console's own sound timer by every run.
# It is a dense, known passage: a wake that is late or early, or a note walked twice or not at all,
# shows as a note off its moment or out of its place. Each run's build is held to the interpreter's
# sound log after every pass by game_player, and the log is held to the score here. Which wake hears
# each note is held to the driver's count in
# test/interpreter/vblank/audio/test_flight_of_the_bumblebee_wakes.rb.
class TestFlightOfTheBumblebee < Minitest::Test
  FRAMES = 420 # At least six seconds on every console: the song's notes last 5.3, from the first wake on

  # The Super Nintendo's sound program does not build for its own default wake rate yet, so its game
  # names the rate it does: 250 a second.
  private def driver
    VBlank::Testing.console == :snes ? { interrupts_per_second: 250 } : {}
  end

  private def program
    FlightOfTheBumblebee.game(consoles: %i[gba gbc snes genesis ps1 dos], driver: driver)
                        .program(console: VBlank::Testing.console)
  end

  private def hertz_of(key) = 440.0 * 2**((key - 69) / 12.0)

  # What the build logged, a note after a note, each as its pitch in hertz.
  def test_every_note_of_the_score_is_logged_once_in_its_place
    notes = game_player.run(program, frames: FRAMES).audio.select { |entry| entry[0] == :note && entry[2].positive? }

    assert_equal FlightOfTheBumblebee.keys.size, notes.size
    notes.zip(FlightOfTheBumblebee.keys).each_with_index do |(entry, key), number|
      assert_in_delta hertz_of(key), entry[2], 0.001, "note #{number + 1}"
    end
  end
end
