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

  # Two channels that sound the same note at once. A key put down starts the operators' wave from
  # its beginning, so channels keyed together are in step and their sounds add up (the chip's waves
  # go round all the time, silent or not, but the key restarts them). The second channel is tuned to
  # 225 Hz, the first to 350 Hz, and they are both silent until, after the number of ticks that puts
  # the waves going round all the while half a cycle apart, both are set to 350 Hz and keyed
  # together. Were the waves not restarted by the key they would be half a cycle apart and take each
  # other away. The gain between the chips for the two together is the single note's, within 2
  # decibels.
  def test_channels_keyed_together_are_in_step_in_both_chips
    pitch = lambda do |fnum|
      native = VBlank::Audio::OPL2::NATIVE_RATE
      fnum * native * (2.0**(4 - 20))
    end
    low = 296
    high = 461
    wait = (60..160).min_by do |ticks|
      cycles = (pitch.call(high) - pitch.call(low)) * ticks / 700.0
      ((cycles % 1) - 0.5).abs
    end
    instrument = lambda do |channel|
      modulator = [0, 1, 2][channel]
      [[0x20 + modulator, 0x21, 0], [0x23 + modulator, 0x21, 0], [0x40 + modulator, 0x3f, 0], [0x43 + modulator, 0x00, 0],
       [0x60 + modulator, 0xf0, 0], [0x63 + modulator, 0xf0, 0], [0x80 + modulator, 0x0f, 0], [0x83 + modulator, 0x0f, 0]]
    end
    key_on = 0x20 | (4 << 2) | (high >> 8)
    key_off = 4 << 2
    alone = [[0x01, 0x20, 0], *instrument.call(0), [0xa0, high & 0xff, 0], [0xb0, key_on, 300], [0xb0, key_off, 50]]
    together = [[0x01, 0x20, 0], *instrument.call(0), *instrument.call(1), [0xa0, high & 0xff, 0], [0xa1, low & 0xff, wait],
                [0xa1, high & 0xff, 0], [0xb0, key_on, 0], [0xb1, key_on, 300], [0xb0, key_off, 0], [0xb1, key_off, 50]]

    assert_in_delta gain_of(alone), gain_of(together), 2.0, "the gain between the chips for two channels in step, against one"
  end

  # A bass note is not looked for in a window of the sound (a few bins of it are all there are), and
  # says so.
  def test_a_note_under_a_windows_bins_is_counted_as_not_found
    writes = [[0x01, 0x20, 0], [0x20, 0x21, 0], [0x23, 0x21, 0], [0x40, 0x3f, 0], [0x43, 0x00, 0], [0x60, 0xf0, 0], [0x63, 0xf0, 0],
              [0x80, 0x0f, 0], [0x83, 0x0f, 0], [0xa0, 0x8b, 0], [0xb0, 0x22, 500], [0xb0, 0x02, 50]]
    report = VBlank::Diagnostics::AdLibComparison.new(writes: writes, seconds: 2, name: "bass").report

    assert_equal 1, report.pitch_unfound, "a note of 31 Hz is counted"
    assert_equal 0, report.pitch.count
  end

  # Two signals made here in place of the chips', so a window one side only hardly sounds in is
  # tested where it is: a second of a 440 Hz tone on both, then half a second of tail, +ours+ times
  # as loud as the tone on one side and +theirs+ on the other.
  class Signals < VBlank::Diagnostics::AdLibComparison
    def initialize(ours:, theirs:)
      super(writes: [[0xb0, 0x20, 100]], seconds: 2, name: "signals")
      @tail = { ours: ours, theirs: theirs }
    end

    private

    def tone(tail)
      Array.new(44_100) { |at| 8000 * Math.sin(2 * Math::PI * 440 * at / 44_100) } +
        Array.new(22_050) { |at| 8000 * tail * Math.sin(2 * Math::PI * 440 * at / 44_100) }
    end

    def ours_samples = tone(@tail.fetch(:ours))

    def dosbox_samples = [tone(@tail.fetch(:theirs)), 44_100.0]
  end

  # A window that one chip makes a sound in at 30 decibels down and the other makes none in is
  # sounding in one chip only, and is counted; one at 30 and 42 decibels down is a gap of 12, which
  # the loudness measure shows. Windows near the audible level, where one side is under it, were
  # left out of every measure.
  def test_a_window_one_chip_hardly_sounds_in_is_measured
    alone = Signals.new(ours: 0.03, theirs: 0.0).report
    near = Signals.new(ours: 0.03, theirs: 0.0075).report

    assert_operator alone.unmatched, :>=, 5, "windows of the tail sound in one chip only"
    assert_operator near.loudness.worst, :>=, 10, "a gap of 12 decibels between 30 and 42 down"
    assert_equal 0, near.unmatched, "and is not one chip only"
  end

  private def gain_of(writes)
    VBlank::Diagnostics::AdLibComparison.new(writes: writes, seconds: 2, name: "scaling").report.gain_db
  end
end
