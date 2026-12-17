# frozen_string_literal: true

require "test_helper"

# The operator held to the rules the chip keeps (Nuked OPL3's and DOSBox's dbopl), each worked out
# here from the rule and not from the model's own numbers: how an attack falls, the table key
# scaling takes off, and that a key put down starts the wave again. A change to the model that is
# wrong by the chip's rules fails here with no emulator.
class TestOPL2ChipRules < Minitest::Test
  OPL2 = VBlank::Audio::OPL2

  # The operator an attack is played on: full level, the sine, a carrier that holds, the key put
  # down at once. +rate+ is the chip's own rate number (4 * the register's nibble + the key scale
  # rate's offset, 0 to 3), made with the register's nibble and the offset the pitch gives (the key
  # scale rate on: the offset is the key code, the block doubled and the top bit of the pitch).
  private def attacked(rate)
    operator = OPL2::Operator.new(OPL2::NATIVE_CLOCK)
    operator.char = 0x31 # holds, key scale rate on, multiple 1
    operator.scale = 0
    operator.attack = (rate >> 2) << 4 | 0
    operator.sustain = 0x00
    block, fnum = [[0, 0x100], [0, 0x300], [1, 0x100], [1, 0x300]].fetch(rate & 3)
    operator.tune(block, fnum)
    operator.key_on
    operator
  end

  # How many of the chip's samples an attack takes to bring the loss down to +threshold+ steps.
  private def samples_to(rate, threshold)
    operator = attacked(rate)
    samples = 0
    while operator.loss > threshold && samples < 3_000_000
      operator.step(0, 0)
      samples += 1
    end
    samples
  end

  # The chip's steps to bring a loss from 511 to +threshold+: each takes off the loss and 1, over 8,
  # rounded up.
  private def steps_to(threshold)
    loss = 511
    steps = 0
    while loss > threshold
      loss -= (loss + 8) / 8
      steps += 1
    end
    steps
  end

  def test_the_chip_reaches_nought_from_the_top_in_thirty_five_steps
    assert_equal 35, steps_to(0)
  end

  # Rate 16 to 44 (nibbles 4 to 11): a step comes every 2^(13 - the rate's top four bits) samples,
  # 1, 1.25, 1.5 or 1.75 times as often by the low two bits. The model's first step comes within one
  # interval, so that is the room.
  def test_an_attack_falls_in_steps_at_the_chips_interval_below_the_top_rates
    [16, 17, 18, 19, 24, 27, 32, 35, 40, 43].each do |rate|
      often = [1.0, 1.25, 1.5, 1.75].fetch(rate & 3)
      interval = (2**(13 - (rate >> 2))) / often
      [200, 60, 10, 0].each do |threshold|
        expected = steps_to(threshold) * interval

        assert_in_delta expected, samples_to(rate, threshold), (interval * 1.5) + (expected * 0.02),
                        "rate #{rate} to a loss of #{threshold}: the chip takes #{steps_to(threshold)} steps of #{interval.round(1)} samples"
      end
    end
  end

  # Rate 48 and up: a step each sample or every other, of 1/8, 1/4 or 1/2 of the loss, by the rate's
  # top four bits and the low two bits' pattern over four samples (Nuked's eg_incstep).
  def test_the_top_rates_take_a_step_each_sample_at_the_chips_pattern
    pattern = [[0, 0, 0, 0], [1, 0, 0, 0], [1, 0, 1, 0], [1, 1, 1, 0]]
    [48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59].each do |rate|
      loss = 511
      samples = 0
      until loss.zero?
        shift = (rate >> 2 & 3) + pattern[rate & 3][samples & 3]
        shift = 3 if shift > 3
        shift = samples & 1 if shift.zero?
        loss = [loss - ((((loss + 1) << shift) + 15) >> 4), 0].max if shift.positive?
        samples += 1
      end

      assert_in_delta samples, samples_to(rate, 0), 2 + (samples * 0.05), "rate #{rate} to nought: #{samples} samples by the chip's pattern"
    end
  end

  # The loss key scaling takes off, per operator, at 6 decibels an octave from this table, then a
  # half, a quarter or all of it (the setting's two bits 1, 2, 3).
  def test_key_scaling_takes_off_the_chips_table
    table = [0, 32, 40, 45, 48, 51, 53, 55, 56, 58, 59, 60, 61, 62, 63, 64].map { |value| value * 4 }
    [[6, 0x241], [7, 0x3c0], [3, 0x110], [4, 0x001]].each do |block, fnum|
      full = [table.fetch(fnum >> 6) - ((8 - block) * 32), 0].max
      [[1, full >> 1], [2, full >> 2], [3, full]].each do |setting, steps|
        quiet = settled(OPL2::NATIVE_CLOCK, setting << 6, block, fnum)
        plain = settled(OPL2::NATIVE_CLOCK, 0, block, fnum)
        decibels = 20 * Math.log10(plain / quiet.to_f)

        assert_in_delta steps * 0.1875, decibels, 0.5, "key scaling #{setting} at block #{block}, pitch #{fnum}: #{steps} steps of 3/16 of a decibel"
      end
    end
  end

  # The loudest sample of an operator at full attack, once it holds, with the +scale+ register's
  # value.
  private def settled(clock, scale, block, fnum)
    operator = OPL2::Operator.new(clock)
    operator.char = 0x21
    operator.scale = scale
    operator.attack = 0xf0
    operator.sustain = 0x00
    operator.tune(block, fnum)
    operator.key_on
    Array.new(8000) { operator.step(0, 0).abs }.max.to_f.then { |loudest| loudest.zero? ? 1.0 : loudest }
  end

  # A key put down starts the wave from its beginning, however far it had gone, so channels keyed
  # together are in step.
  def test_a_key_put_down_starts_the_wave_from_its_beginning
    operator = OPL2::Operator.new(OPL2::NATIVE_CLOCK)
    operator.char = 0x21
    operator.attack = 0xf0
    operator.sustain = 0x0f
    operator.tune(4, 0x241)
    operator.key_on
    fresh = Array.new(40) { operator.step(0, 0) }
    137.times { operator.step(0, 0) }
    operator.key_off
    3000.times { operator.step(0, 0) }
    operator.key_on

    assert_equal 0, operator.phase, "the wave starts again"
    assert_equal fresh, Array.new(40) { operator.step(0, 0) }, "and is the first note's wave"
  end

  # The chip's waves go round whether or not an operator sounds.
  def test_a_silent_operators_wave_goes_round
    operator = OPL2::Operator.new(OPL2::NATIVE_CLOCK)
    operator.tune(4, 0x241)
    50.times { operator.idle }

    assert_operator operator.phase, :>, 0
  end
end
