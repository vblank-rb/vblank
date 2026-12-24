# frozen_string_literal: true

require "test_helper"
require "piano_hearing"
ShareableConstants.require_file(VBlank.root.join("examples/piano").to_s)

# The piano example's PlayStation program (examples/piano.rb), heard in the emulator.
class TestPS1PianoExampleCartridge < Minitest::Test
  include PianoHearing

  def test_the_chord_and_the_melody_sound_together_at_their_pitches
    assert_piano_sounds_three_notes_and_cuts_none_short(:ps1, rate: 44_100)
  end
end
