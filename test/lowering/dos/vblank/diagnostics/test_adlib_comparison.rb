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
  # One channel's note, struck and let go, with the settings of its two operators' levels (register
  # 0x40, whose top two bits are the key scaling of the level) and the octave it is in.
  private def note_log(operator_levels:, block:)
    modulator, carrier = operator_levels
    [
      [0x01, 0x20, 0], [0x20, 0x21, 0], [0x23, 0x21, 0], [0x40, modulator, 0], [0x43, carrier, 0],
      [0x60, 0xf4, 0], [0x63, 0xf4, 0], [0x80, 0x74, 0], [0x83, 0x74, 0], [0xc0, 0x00, 0], [0xa0, 0x41, 0],
      [0xb0, 0x22 | (block << 2), 840], [0xb0, 0x02 | (block << 2), 100]
    ]
  end

  # The key scaling of the level takes more off the loudness of a high note, a half, a quarter or
  # all of a table, the more the octave. How much louder or quieter each chip makes the note,
  # against the same note with no scaling, is the same to within two decibels, whichever of the
  # three settings.
  def test_key_scaling_of_the_level_takes_off_what_dosbox_takes_off
    plain = gain_of(note_log(operator_levels: [0x10, 0x00], block: 6))
    {
      "3 (the whole table)" => [0xd0, 0xc0],
      "1 (a half)" => [0x50, 0x40],
      "2 (a quarter)" => [0x90, 0x80]
    }.each do |setting, levels|
      scaled = gain_of(note_log(operator_levels: levels, block: 6))

      assert_in_delta plain, scaled, 2.0, "key scaling #{setting}: the gain between the chips moved by #{(scaled - plain).round(1)} decibels from the unscaled note's"
    end
  end

  private def gain_of(writes)
    VBlank::Diagnostics::AdLibComparison.new(writes: writes, seconds: 2, name: "scaling").report.gain_db
  end
end
