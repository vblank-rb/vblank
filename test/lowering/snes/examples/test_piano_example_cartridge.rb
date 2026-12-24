# frozen_string_literal: true

require "test_helper"
require "piano_hearing"
ShareableConstants.require_file(VBlank.root.join("examples/piano").to_s)

# The piano example's Super Nintendo cartridge (examples/piano.rb), heard in the emulator.
class TestSNESPianoExampleCartridge < Minitest::Test
  include PianoHearing

  def test_the_chord_and_the_melody_sound_together_at_their_pitches
    assert_piano_sounds_three_notes_and_cuts_none_short(:snes, rate: 48_000)
  end
end
