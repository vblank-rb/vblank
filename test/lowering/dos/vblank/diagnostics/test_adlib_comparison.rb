# frozen_string_literal: true

require "test_helper"

# VBlank's model of the AdLib chip against DOSBox's, on a log both play
# (Diagnostics::AdLibComparison). The log is a held tone on one channel: a sine at about 440 Hz,
# struck, held for 300 ticks, let go. What a real track does is measured by tools/adlib_compare.rb.
class TestAdLibComparison < Minitest::Test
  TONE = [
    [0x20, 0x21, 0], [0x23, 0x21, 0], [0x40, 0x3f, 0], [0x43, 0x00, 0], [0x60, 0xf0, 0], [0x63, 0xf0, 0],
    [0x80, 0x0f, 0], [0x83, 0x0f, 0], [0xa0, 0x41, 0], [0xb0, 0x32, 300], [0xb0, 0x12, 50]
  ].freeze

  # What a held tone measured: the pitch within a cent and a quarter, the loudness within a decibel,
  # the spectrum within 5 decibels. The bounds leave room over those; a wrong pitch table is tens of
  # cents out, a wrong envelope several decibels.
  def test_a_held_tone_sounds_the_same_in_both_chips_within_the_measured_bounds
    report = VBlank::Diagnostics::AdLibComparison.new(writes: TONE, seconds: 5, name: "tone").report

    assert_operator report.windows, :>=, 15
    assert_equal 0, report.unmatched
    assert_operator report.pitch.worst, :<=, 5, "cents"
    assert_operator report.loudness.worst, :<=, 2, "decibels"
    assert_operator report.spectrum.p95, :<=, 8, "decibels"
    assert_equal 1, report.onsets.count
    assert_operator report.onsets.worst, :<=, 3, "milliseconds: an interrupt of the program that plays the log is 1.8"
  end
end
