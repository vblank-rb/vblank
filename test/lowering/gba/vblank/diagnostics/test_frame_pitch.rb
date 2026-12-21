# frozen_string_literal: true

require "test_helper"

# The pitch of a stretch of sound (Diagnostics::FramePitch), on waves made here whose pitch is known:
# two frames' worth at 44,100 samples a second, as a console's emulator hands them over.
class TestFramePitch < Minitest::Test
  FramePitch = VBlank::Diagnostics::FramePitch
  RATE = 44_100
  LENGTH = 1470 # two frames of 1/60 s

  private def square(hz, length: LENGTH, offset: 0) = Array.new(length) { |at| ((at * hz / RATE.to_f) % 1) < 0.5 ? 8000 + offset : -8000 + offset }
  private def sine(hz) = Array.new(LENGTH) { |at| (8000 * Math.sin(2 * Math::PI * hz * at / RATE)).round }
  private def cents(heard, hz) = 1200 * Math.log2(heard / hz)

  def test_a_square_wave_is_heard_at_its_pitch_within_a_few_cents
    [65.41, 220, 440, 523.25, 1046.5, 3520].each do |hz|
      assert_in_delta 0, cents(FramePitch.hertz_of(square(hz), rate: RATE), hz), 5, "a square at #{hz} Hz"
    end
  end

  # The emulator's output is not centred on nought: a wave off to one side has the same pitch.
  def test_a_wave_off_nought_is_heard_at_its_pitch
    assert_in_delta 0, cents(FramePitch.hertz_of(square(440, offset: 6000), rate: RATE), 440), 5
  end

  def test_a_sine_wave_is_heard_at_its_pitch
    assert_in_delta 0, cents(FramePitch.hertz_of(sine(330), rate: RATE), 330), 5
  end

  # A square wave is loud in its third and fifth harmonics; the first wave to match is the whole
  # one, not an octave below.
  def test_a_note_is_not_heard_an_octave_low
    assert_in_delta 440, FramePitch.hertz_of(square(440), rate: RATE), 3
  end

  # A frame's pitch is its own: the frame before is only room to look back into for a long wave.
  # So a note's first frame after silence has its pitch, and a new note is read on its first frame.
  def test_a_frame_is_heard_at_its_own_pitch_whatever_the_frame_before_held
    frame = LENGTH / 2

    assert_in_delta 0, cents(FramePitch.hertz_of(square(440, length: frame), rate: RATE, before: Array.new(frame, 0)), 440), 5
    assert_in_delta 0, cents(FramePitch.hertz_of(square(660, length: frame), rate: RATE, before: square(440, length: frame)), 660), 5
    before, held = square(65.41).each_slice(frame).to_a
    assert_in_delta 0, cents(FramePitch.hertz_of(held, rate: RATE, before: before), 65.41), 5,
                    "a wave longer than half a frame reaches back into the frame before"
  end

  # Above the top of a piano a wave is a few samples long, and not a whole number of them: such a
  # note is read at its own pitch, not at a lower one where a few of its waves line up.
  def test_a_very_high_note_is_not_read_lower
    [6000, 8000].each do |hz|
      assert_in_delta 0, cents(FramePitch.hertz_of(square(hz), rate: RATE), hz), 10, "a square at #{hz} Hz"
    end
  end

  def test_silence_and_noise_have_no_pitch
    random = Random.new(3)

    assert_nil FramePitch.hertz_of(Array.new(LENGTH, 0), rate: RATE)
    assert_nil FramePitch.hertz_of(Array.new(LENGTH) { random.rand(-8000..8000) }, rate: RATE)
  end

  def test_too_few_samples_have_no_pitch
    assert_nil FramePitch.hertz_of(square(440, length: 3), rate: RATE)
  end

  # The stretch a slow slide leaves between two steps (a bend of the sound through the emulator's
  # filter a quarter of a wave long): the lag that wins is the last one the stretch can look back,
  # and a wave of that length is read on the line between samples that are not there.
  def test_a_stretch_whose_wave_is_the_last_lag_does_not_run_off_its_end
    stretch = [
      -5024, -5005, -4985, -4966, -4946, -4927, -4908, -4889, -4870, -4851, -4832, -4814, -4795, -4776, -4758, -4739,
      -4721, -4703, -4684, -4666, -4648, -4630, -4612, -4594, -4576, -4559, -4541, -4523, -4506, -4488, -4471, -4453,
      -4436, -4419, -4402, -4384, -4367, -4350, -4334, -4317, -4300, -4283, -4267, -4250, -4233, -4217, -4201, -4184,
      -4168, -4152, -4136, -4120, -4104, -4085, -4068, -4040, -3882, 2382, 5014, 5127, 5134, 5112, 5092, 5072,
      5053, 5033, 5013, 4993, 4974, 4954, 4935, 4915, 4896, 4877, 4858, 4839, 4820, 4801, 4782, 4763,
      4744, 4726, 4707, 4689, 4670, 4652, 4634, 4616, 4598, 4579, 4562, 4544, 4526, 4508, 4490, 4473,
      4455, 4438, 4421, 4403, 4386, 4369, 4352, 4335, 4318, 4301, 4284, 4267, 4250, 4234, 4217, 4201,
      4184, 4168, 4151, 4135, 4119, 4103, 4087, 4071, 4055, 4039, 4023, 4010, 3973, 3825, 433, -5119,
      -5219, -5209, -5186, -5167, -5147, -5127, -5107, -5088, -5068, -5048, -5029, -5009, -4990, -4970, -4951, -4932,
      -4913, -4894, -4875, -4856, -4837, -4818, -4799, -4781, -4762, -4744, -4725, -4707, -4689, -4671, -4652, -4634,
      -4616, -4598, -4581, -4563, -4545, -4527, -4510, -4492, -4475, -4457, -4440, -4423, -4406, -4388, -4371, -4354,
      -4338, -4321, -4304, -4287, -4270, -4254, -4237, -4221, -4204, -4188, -4172, -4156, -4140, -4123, -4107, -4091,
      -4076, -4064, -4028, -3881, -327, 5067, 5166, 5156, 5133, 5114, 5094, 5074, 5055, 5035, 5015, 4995,
      4976, 4956, 4937, 4917, 4898, 4879, 4860, 4841, 4822, 4803, 4784, 4765, 4746, 4728, 4709, 4691,
      4672, 4654, 4636, 4617, 4599, 4581, 4563, 4545, 4528, 4510, 4492, 4475, 4457, 4440, 4422, 4405,
      4388, 4370, 4353, 4336, 4319, 4302, 4286, 4269, 4252, 4235, 4219, 4202, 4186
    ]

    FramePitch.hertz_of(stretch, rate: 22_050)
  end
end
