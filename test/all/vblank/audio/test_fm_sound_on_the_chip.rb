# frozen_string_literal: true

require "test_helper"

# An `instrument ..., fm:` sound as the four operators of an FM chip that plays it: each setting
# as operator numbers, and each time as the nearest of the chip's rates.
class TestFMSoundOnTheChip < Minitest::Test
  Sounds = VBlank::Audio::TwoOperatorSound
  Envelope = VBlank::Audio::YM2612Envelope

  def test_the_first_operator_bends_the_second_and_the_other_two_are_silent
    patch = Sounds.with(overtone: 5, brightness: 4, grit: 3).fm_instrument
    modulator, carrier, *spare = patch.operators

    assert_equal [4, 3, [2, 4]], [patch.algorithm, patch.feedback, patch.carriers]
    assert_equal [5, 32, 1], [modulator.multiple, modulator.total_level, carrier.multiple]
    assert_equal [127, 127], spare.map(&:total_level)
  end

  def test_no_brightness_is_a_silent_bending_wave
    assert_equal 127, Sounds.with(brightness: 0).fm_instrument.operators.first.total_level
    assert_equal 8, Sounds.with(brightness: 10).fm_instrument.operators.first.total_level
  end

  def test_the_rates_follow_the_note_so_an_octave_up_halves_every_time
    assert_equal [3, 3], Sounds::BUILT_IN[:bell].fm_instrument.operators.first(2).map(&:rate_scaling)
    low, high = %i[C4 C5].map { |note| Envelope.decay_seconds(5, Envelope.key_code(note), 47.25) }

    assert_in_delta low / 2, high, 0.001
  end

  # A struck sound falls while its key is down; one that holds stays until the key is let go.
  def test_a_struck_sound_falls_and_a_held_one_does_not
    struck = Sounds::BUILT_IN[:electric_piano].fm_instrument.operators[1]
    held = Sounds::BUILT_IN[:organ].fm_instrument.operators[1]

    assert_equal [struck.decay, 15], [struck.sustain_rate, struck.sustain_level]
    assert_operator struck.decay, :>, 0
    assert_equal [0, 0, 0], [held.decay, held.sustain_rate, held.sustain_level]
    assert_operator held.attack, :<, 31
  end

  # A fade longer than the chip's slowest rate at the sound's rate scaling is made at a smaller one.
  def test_a_long_fade_of_the_brightness_takes_a_smaller_rate_scaling
    short = Sounds.with(brightness: 4, brightness_lasts: 0.9).fm_instrument.operators.first
    long = Sounds.with(brightness: 4, brightness_lasts: 4.0).fm_instrument.operators.first

    assert_equal 3, short.rate_scaling
    assert_operator long.rate_scaling, :<, 3
  end

  # The chip has 31 decay rates and 16 release rates, so a time is only near. These are the worst
  # over every time a game can ask, at the note its settings are made at: a ring, a fade of the
  # brightness (at a middle brightness's distance), and a release. The fade's is the chip's
  # slowest rate: a long fade over a short distance is slower than it has.
  def test_the_nearest_rate_is_never_further_off_than_this
    worst = ->(settings, take) do
      times = (0..200).map { |at| settings.begin * ((settings.end / settings.begin)**(at / 200.0)) }
      times.map { |seconds| take.call(seconds) }.max
    end
    off = ->(made, seconds) { [made / seconds, seconds / made].max }
    code = Envelope.key_code(:C4)

    fall = worst.call(Sounds::SETTINGS[:rings], ->(seconds) { off.call(Envelope.decay_seconds(Envelope.decay_rate(seconds, code, 47.25), code, 47.25), seconds) })
    fade = worst.call(Sounds::SETTINGS[:brightness_lasts], lambda do |seconds|
      rate, scaling = Envelope.decay_rate_and_scaling(seconds, code, 15.75)
      off.call(Envelope.decay_seconds(rate, code, 15.75, scaling), seconds)
    end)
    release = worst.call(Sounds::SETTINGS[:rings], ->(seconds) { off.call(Envelope.release_seconds(Envelope.release_rate(seconds, code, 47.25), code, 47.25), seconds) })

    assert_equal [1.19, 1.19, 1.41], [fall, fade, release].map { |ratio| ratio.round(2) }
  end

  # Effective rates 0 and 1 never move the envelope. Rates 2 and 3 do, very slowly, as Genesis
  # Plus GX runs them (ym2612.c, `eg_rate_select`): 6 and 7 steps in every 8 of the slowest beat.
  def test_the_two_slowest_rates_that_move_take_a_time_that_ends
    assert_equal [0.0, 0.0], [0, 1].map { |rate| Envelope.steps_per_second(rate) }
    assert_equal [6, 7].map { |eighths| eighths / 8.0 * Envelope::STEPS_A_SECOND / 2048 },
                 [2, 3].map { |rate| Envelope.steps_per_second(rate) }
  end

  # By ratio: half as long and twice as long are as far off, which a difference would not say.
  def test_a_release_takes_the_nearest_rate_by_ratio
    code = Envelope.key_code(:C4)
    short, long = [6, 5].map { |rate| Envelope.release_seconds(rate, code, 47.25) }
    between = Math.sqrt(short * long)

    assert_equal 5, Envelope.release_rate(between * 1.02, code, 47.25)
    assert_equal 6, Envelope.release_rate(between * 0.98, code, 47.25)
    assert_operator between * 1.02, :<, (short + long) / 2
  end
end
