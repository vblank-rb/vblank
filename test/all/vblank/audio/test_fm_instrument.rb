# frozen_string_literal: true

require "test_helper"

# An FM instrument as a game writes it: four operators, an algorithm and a feedback, in the numbers the
# Sega Genesis's FM chip takes them in. Every value out of its range is a friendly error that names
# the setting and the range.
class TestFMInstrument < Minitest::Test
  FMInstrument = VBlank::Audio::FMInstrument
  FMOperator = VBlank::Audio::FMOperator

  private def operators(**said) = Array.new(4) { FMOperator.new(**said) }

  def test_an_instrument_with_nothing_said_but_its_operators_plays_the_plain_algorithm
    instrument = FMInstrument.new(algorithm: 4, operators: operators)

    assert_equal 4, instrument.algorithm
    assert_equal 0, instrument.feedback
    assert_equal 4, instrument.operators.size
  end

  def test_an_operator_that_says_nothing_is_a_sine_that_sounds_at_once_and_stops_at_once
    operator = FMOperator.new

    assert_equal 1, operator.multiple
    assert_equal 0, operator.total_level
    assert_equal 31, operator.attack
    assert_equal 0, operator.sustain_rate
    assert_equal 15, operator.release
  end

  def test_operators_may_be_given_as_plain_hashes
    instrument = FMInstrument.new(algorithm: 0, feedback: 5, operators: [{ multiple: 2 }, { multiple: 3 }, { total_level: 20 }, {}])

    assert_equal 2, instrument.operators.first.multiple
    assert_equal 20, instrument.operators[2].total_level
  end

  def test_the_carriers_are_the_operators_the_algorithm_sends_to_the_speaker
    assert_equal [4], FMInstrument.new(algorithm: 0, operators: operators).carriers
    assert_equal [2, 4], FMInstrument.new(algorithm: 4, operators: operators).carriers
    assert_equal [2, 3, 4], FMInstrument.new(algorithm: 5, operators: operators).carriers
    assert_equal [1, 2, 3, 4], FMInstrument.new(algorithm: 7, operators: operators).carriers
  end

  def test_an_instrument_is_the_same_instrument_as_one_written_the_same
    assert_equal FMInstrument.new(algorithm: 2, operators: operators), FMInstrument.new(algorithm: 2, operators: operators)
  end

  def test_an_instrument_can_cross_ractors
    assert Ractor.shareable?(FMInstrument.new(algorithm: 2, operators: operators))
  end

  def test_an_algorithm_past_seven_is_refused_with_the_range
    error = assert_raises(ArgumentError) { FMInstrument.new(algorithm: 8, operators: operators) }

    assert_includes error.message, "algorithm"
    assert_includes error.message, "0 to 7"
  end

  def test_a_feedback_past_seven_is_refused_with_the_range
    error = assert_raises(ArgumentError) { FMInstrument.new(algorithm: 0, feedback: 9, operators: operators) }

    assert_includes error.message, "feedback"
    assert_includes error.message, "0 to 7"
  end

  def test_three_operators_are_refused_with_the_count
    error = assert_raises(ArgumentError) { FMInstrument.new(algorithm: 0, operators: operators.first(3)) }

    assert_includes error.message, "four operators"
  end

  def test_each_operator_setting_past_its_range_is_refused_naming_the_setting_and_the_operator
    {
      multiple: [16, "0 to 15"], detune: [8, "0 to 7"], total_level: [128, "0 to 127"], attack: [32, "0 to 31"],
      rate_scaling: [4, "0 to 3"], decay: [32, "0 to 31"], sustain_rate: [32, "0 to 31"], sustain_level: [16, "0 to 15"],
      release: [16, "0 to 15"], ssg_eg: [16, "0 to 15"]
    }.each do |setting, (value, range)|
      error = assert_raises(ArgumentError, "#{setting} of #{value}") { FMInstrument.new(algorithm: 0, operators: [{}, {}, { setting => value }, {}]) }

      assert_includes error.message, setting.to_s.tr("_", " ")
      assert_includes error.message, range
      assert_includes error.message, "operator 3"
    end
  end

  def test_a_negative_setting_is_refused
    assert_raises(ArgumentError) { FMOperator.new(total_level: -1) }
  end

  def test_a_setting_that_is_not_a_whole_number_is_refused
    error = assert_raises(ArgumentError) { FMOperator.new(attack: 3.5) }

    assert_includes error.message, "whole number"
  end

  def test_amplitude_modulation_is_true_or_false
    assert_raises(ArgumentError) { FMOperator.new(amplitude_modulation: 1) }
    assert FMOperator.new(amplitude_modulation: true).amplitude_modulation
  end

  def test_an_operator_that_listens_to_the_wave_needs_the_wave_and_a_depth
    listening = [{ amplitude_modulation: true }, {}, {}, {}]

    [{}, { lfo_speed: 3 }, { amplitude_depth: 2 }].each do |settings|
      error = assert_raises(ArgumentError, settings.inspect) { FMInstrument.new(algorithm: 0, operators: listening, **settings) }

      assert_includes error.message, "lfo_speed"
    end
    assert_equal 2, FMInstrument.new(algorithm: 0, operators: listening, lfo_speed: 3, amplitude_depth: 2).amplitude_depth
  end

  def test_a_depth_without_a_speed_is_refused_and_the_ranges_are_checked
    assert_raises(ArgumentError) { FMInstrument.new(algorithm: 0, operators: [{}] * 4, pitch_depth: 1) }
    assert_raises(ArgumentError) { FMInstrument.new(algorithm: 0, operators: [{}] * 4, lfo_speed: 8) }
    assert_raises(ArgumentError) { FMInstrument.new(algorithm: 0, operators: [{}] * 4, lfo_speed: 0, amplitude_depth: 4) }
    assert_raises(ArgumentError) { FMInstrument.new(algorithm: 0, operators: [{}] * 4, lfo_speed: 0, pitch_depth: 8) }
  end
end
