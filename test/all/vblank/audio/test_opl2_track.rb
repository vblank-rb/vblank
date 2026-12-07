# frozen_string_literal: true

require "test_helper"

# A track is a log of writes to the AdLib chip, so these play made-up logs and listen to what comes
# out. The numbers of the registers are the chip's. The logs here wait 700 ticks a second, which is
# this test's choice: the track takes whatever rate it is told.
class TestOPL2Track < Minitest::Test
  TICKS = 700
  RATE = 22_050
  OPL2 = VBlank::Audio::OPL2
  Track = VBlank::Audio::OPL2Track

  # Multiple 1, a held tone, attack at once, no decay. Level 63 is as quiet as an operator goes,
  # which leaves the carrier alone.
  HOLDING = { char: 0x21, scale: 0, attack: 0xf0, sustain: 0x00, wave: 0 }.freeze
  SILENT_MODULATOR = HOLDING.merge(scale: 0x3f).freeze

  # The writes that set channel nought's operators (modulator cell 0x00, carrier cell 0x03), then the
  # note: the key down for +ticks+ ticks, and up for +rest+ more.
  private def tone(modulator: SILENT_MODULATOR, carrier: HOLDING, fnum: 0x241, block: 4, ticks: TICKS, rest: 0)
    setup = { 0x00 => modulator, 0x03 => carrier }.flat_map do |cell, registers|
      [[0x20 + cell, registers[:char], 0], [0x40 + cell, registers[:scale], 0], [0x60 + cell, registers[:attack], 0],
       [0x80 + cell, registers[:sustain], 0], [0xe0 + cell, registers[:wave], 0]]
    end
    key = (block << 2) | (fnum >> 8)
    notes = [[0xa0, fnum & 0xff, 0], [0xb0, 0x20 | key, ticks]]
    notes << [0xb0, key, rest] if rest.positive?
    setup + notes
  end

  private def render(writes, rate: RATE)
    loudest = Track.loudest(writes, ticks_per_second: TICKS)
    Track.render(writes, rate: rate, loudest: loudest, ticks_per_second: TICKS)
  end

  private def rising_crossings(samples) = samples.each_cons(2).count { |before, after| before.negative? && !after.negative? }

  private def loudness(samples) = samples.map(&:abs).max

  def test_a_track_lasts_as_long_as_its_waits_say
    assert_in_delta RATE, render(tone).length, 2
    assert_in_delta 44_100, render(tone, rate: 44_100).length, 2
  end

  def test_a_rate_that_does_not_divide_the_step_rate_is_refused
    assert_raises(ArgumentError) { render(tone, rate: 22_000) }
    assert_raises(ArgumentError) { Track.loudest(tone, ticks_per_second: 700.5) }
  end

  # F = fnum * 49716 * 2^(block - 20): the chip's data sheet, and this one comes to about 440 Hz.
  def test_a_note_sounds_at_the_pitch_its_registers_name
    hertz = 0x241 * 49_716 * (2.0**(4 - 20))

    assert_in_delta hertz, rising_crossings(render(tone)), 3
    assert_in_delta hertz, rising_crossings(render(tone, rate: 44_100)), 3
  end

  def test_a_block_higher_is_an_octave_higher
    low = rising_crossings(render(tone(block: 4)).first(3000))
    high = rising_crossings(render(tone(block: 5)).first(3000))

    assert_in_delta low * 2, high, 2
  end

  def test_the_multiple_scales_the_pitch
    plain = rising_crossings(render(tone).first(3000))
    twice = rising_crossings(render(tone(carrier: HOLDING.merge(char: 0x22))).first(3000))

    assert_in_delta plain * 2, twice, 2
  end

  # A byte has little room, so the loudest moment of a track is put at the top of it.
  def test_a_track_is_as_loud_as_a_byte_holds
    assert_operator loudness(render(tone)), :>=, 120
  end

  # Noise is added below the last step of a byte, which turns the static of rounding into a hiss. It
  # comes from a fixed seed, so the same track is the same bytes on every build.
  def test_the_same_track_renders_the_same_bytes
    assert_equal render(tone), render(tone)
  end

  def test_a_key_let_go_falls_silent
    samples = render(tone(carrier: HOLDING.merge(sustain: 0x0f), rest: TICKS))
    last_tenth = samples.last(samples.length / 10)

    assert_operator loudness(samples.first(samples.length / 2)), :>, 20
    assert_operator loudness(last_tenth), :<, 3
  end

  def test_the_level_is_three_quarters_of_a_decibel_a_step
    # A render is scaled to its own loudest step, so the unscaled loudest steps are what differ.
    loud = Track.loudest(tone, ticks_per_second: TICKS)
    quiet = Track.loudest(tone(carrier: HOLDING.merge(scale: 8)), ticks_per_second: TICKS)

    assert_in_delta loud * (10**(-6.0 / 20)), quiet, loud * 0.03
  end

  # A decaying carrier falls from its peak to its sustain level and stays there, and a higher sustain
  # setting (a deeper level) is quieter.
  def test_a_decay_falls_to_the_sustain_level_and_stays
    level = lambda do |sustain|
      samples = render(tone(carrier: HOLDING.merge(attack: 0xfc, sustain: sustain), ticks: TICKS * 6))
      [loudness(samples.first(300)), loudness(samples[RATE, 300]), loudness(samples.last(300))]
    end
    peak, early, late = level.call(0x40)
    _, _, deeper = level.call(0x80)

    assert_operator early, :<, peak * 0.6
    assert_in_delta early, late, 2, "a sustain holds"
    assert_operator deeper, :<, late * 0.6
  end

  def test_a_slow_attack_climbs
    samples = render(tone(carrier: HOLDING.merge(attack: 0x30), ticks: TICKS * 6))

    assert_operator loudness(samples.first(300)), :<, loudness(samples.last(3000)) / 2
    assert_operator loudness(samples.first(300)), :>, 0, "and is heard from the start"
  end

  def test_a_modulator_changes_the_shape_but_not_the_pitch_of_the_note
    plain = render(tone)
    bent = render(tone(modulator: HOLDING.merge(scale: 0x10)))

    refute_equal plain, bent
    assert_operator rising_crossings(bent.first(3000)), :>=, rising_crossings(plain.first(3000))
  end

  def test_half_sine_is_silent_for_half_of_each_cycle
    half = render(tone(carrier: HOLDING.merge(wave: 1)))

    assert_operator half.count { |sample| sample < -3 }, :<, half.length / 20
  end

  # The second channel plays the octave above: one block higher. Together the two cross nought as
  # often as the higher note does alone, where the lower one by itself crosses half as often.
  def test_two_channels_sound_together
    first = tone.map { |register, value, _| [register, value, 0] }
    second = tone.map { |register, value, wait| [channel_one(register), register == 0xb0 ? value + 4 : value, wait] }

    assert_operator rising_crossings(render(first + second)), :>, rising_crossings(render(tone)) * 3 / 2
  end

  # Channel one's cells sit one past channel nought's, and so do its pitch registers.
  private def channel_one(register) = register + 1

  def test_an_additive_channel_lets_the_modulator_be_heard
    audible_modulator = [[0xc0, 0x01, 0], [0x40, 0x00, 0], [0x20, 0x21, 0], [0x60, 0xf0, 0], [0x80, 0x0f, 0]]
    quiet_carrier = [[0x43, 0x3f, 0], [0x63, 0xf0, 0], [0x83, 0x0f, 0]]
    key = [[0xa0, 0x41, 0], [0xb0, 0x32, TICKS]]

    assert_operator loudness(render(audible_modulator + quiet_carrier + key)), :>, 20
  end
end
