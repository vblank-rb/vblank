# frozen_string_literal: true

require "test_helper"
require "sound_comparison"

# A hit on the noise voice starts its row of bits and its timer, changing nothing else: the speaker
# keeps the level the last step left, and the row's first state reaches it one step later (mGBA's
# GBAudioWriteNR44 resets the LFSR and not ch4.sample; Pan Docs, "Audio details": the output is
# the LFSR's lowest bit, set to all ones when the channel is triggered). From silence that is a
# step of silence, 7.8 ms at the hiss of C3, the same as the console's first edge.
class TestNativeNoiseFirstStep < Minitest::Test
  include SoundComparison

  def drum_samples(pitch)
    program = program_of do
      enable_sound
      song :tune do
        tempo 120
        voice(:drums, plays: :noise) { decay :none; note pitch, :whole }
      end
      play_song :tune
      game_loop {}
    end
    native_samples(program, frames: 30, only: :noise)
  end

  def test_a_hit_from_silence_is_heard_one_step_after_it_starts
    rate = VBlank::IR::Backends::Native::HeadlessRun::SOUND_RATE
    slow = drum_samples(:C3)
    quick = drum_samples(:C6)
    slow_first = slow.index { |sample| sample != 0 }
    quick_first = quick.index { |sample| sample != 0 }
    edges = (slow_first + 1...slow.size).select { |at| slow[at] != slow[at - 1] }

    assert_operator slow[slow_first], :>, 0, "the first state of the row is high"
    # A step of C3's hiss is 1/128 of a second and one of C6's 1/1024. The emulator's recording
    # starts C3's hiss 301 samples at 44,100 a second (6.83 ms) after C6's, which is the same gap.
    assert_in_delta rate * ((1 / 128.0) - (1 / 1024.0)), slow_first - quick_first, rate * 0.0005
    # The row of ones holds the speaker high for 14 steps, so the first edge comes 109 ms on.
    assert_in_delta 14 * rate / 128.0, edges.first - slow_first, rate * 0.0005
  end

  # The channel's digital output is 0 to 15 and its DAC maps that to the speaker (Pan Docs, "Audio
  # details"), so a hit's low state is silence and its high state is the volume: never below nought.
  # The desktop build used to swing half the volume either side of nought; the console does not.
  def test_a_hit_swings_from_silence_up_to_its_volume
    program = program_of do
      enable_sound
      song :tune do
        tempo 120
        voice(:drums, plays: :noise) { decay :none; volume 15; note :C3, :whole }
      end
      play_song :tune
      game_loop {}
    end

    samples = native_samples(program, frames: 30, only: :noise)

    assert_equal 0, samples.min, "the low state is silence"
    assert_equal 15 * 1092, samples.max, "the high state is the volume"
  end
  # A volume step is counted in ticks of the frame sequencer, which runs at 64 a second whatever
  # the note is doing (Pan Docs, "Audio details"), so the first step of a note struck part way
  # through a tick is shorter than the rest. Measured in the emulator for a hit of volume 13 and
  # decay :medium (three ticks a step, 46.9 ms), struck on frame 54 and on frame 55: the first step
  # fell 32 ms and 48 ms after the hit began, to the 2 ms the measurement is read in, and every
  # step after it 46.9 ms on.
  def test_a_hits_first_volume_step_comes_sooner_when_it_is_struck_part_way_through_a_sequencer_tick
    { 54 => 32.0, 55 => 48.0 }.each do |frame, console_ms|
      program = program_of do
        enable_sound
        count = var :count, 0
        game_loop do
          count += 1
          noise pitch: :mid, decay: :medium, volume: 13, metallic: true if count == frame
        end
      end
      heard = first_step_ms(native_samples(program, frames: frame + 40, only: :noise))

      assert_in_delta console_ms, heard, 2.1, "the first step of a hit struck on frame #{frame}, in milliseconds after it began"
    end
  end

  private

  # Milliseconds from where the hit begins to where its swing first drops a step (one volume in
  # thirteen), read in blocks of 2 ms.
  def first_step_ms(samples)
    rate = VBlank::IR::Backends::Native::HeadlessRun::SOUND_RATE
    block = rate * 2 / 1000
    swings = samples.each_slice(block).map { |slice| slice.max - slice.min }
    onset = swings.index(&:positive?)
    top = swings[onset, 5].max
    drop = (onset...swings.size).find { |at| (swings[at] * 13.0 / top).round < 13 }
    (drop - onset) * 2.0
  end
end
