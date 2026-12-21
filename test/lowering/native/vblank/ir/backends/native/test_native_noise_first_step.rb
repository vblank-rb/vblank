# frozen_string_literal: true

require "test_helper"
require "sound_comparison"

# A hit on the noise voice sounds the state its row of bits starts in at once, as the console's does
# (Pan Docs, "Audio details": the noise channel's LFSR is set to all ones when it is triggered, and
# the channel's output is the LFSR's lowest bit), and moves to the next state a step later. The
# desktop build used to idle low for one step and show the first state a step late, so every edge
# of the hiss after it came a step (7.8 ms at the hiss of C3) behind the console's.
class TestNativeNoiseFirstStep < Minitest::Test
  include SoundComparison

  def test_a_hit_starts_on_its_first_state_not_a_step_later
    program = program_of do
      enable_sound
      song :tune do
        tempo 120
        voice(:drums, plays: :noise) { decay :none; note :C3, :whole }
      end
      play_song :tune
      game_loop {}
    end

    samples = native_samples(program, frames: 30, only: :noise)
    rate = VBlank::IR::Backends::Native::HeadlessRun::SOUND_RATE
    first = samples.index { |sample| sample != 0 }
    edges = (first + 1...samples.size).select { |at| samples[at] != samples[at - 1] }

    assert_operator samples[first], :>, 0, "the first state of the row is high"
    # The row of ones holds the speaker high for 14 steps, and a step of C3's hiss is 1/128 of a
    # second, so the first edge comes 109 ms on.
    assert_in_delta 14 * rate / 128.0, edges.first - first, rate * 0.0005
  end
end
