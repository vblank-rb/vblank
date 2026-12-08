# frozen_string_literal: true

require "test_helper"
require "stringio"

# What mixing sound costs on DOS, in DOSBox's cycles (one for each instruction, as Diagnostics::DOSProfiler counts
# them), by what the mix does for each sample it makes: the card is fed 8000 samples a second here, so a frame (a 70th
# of a second) holds 114 of them (Console::SampleClock#samples_a_frame).
#
# The bounds are BUDGETS, not another console's numbers: no retail game did this job on a PC in a way that was
# measured here (the period's games mixed several digitised sounds into a Sound Blaster buffer by processor, as this
# does, but their routines were never traced), and cycles of one console cannot be set against another's. Each bound
# is the instructions the routine needs for one sample, counted from the loop in Runtime::Samples, with the reason
# beside it, and one more for the work done once a frame or a half. The cycles are DOSBox's: one an instruction, so a
# real 486's multiply and its memory waits make the same code several times the cost.
class TestDOSRecordingCost < Minitest::Test
  # DOSBox cycles in a frame of the default screen (Screen#cycles_a_frame).
  FRAME_CYCLES = 359_200

  # Samples the mix makes in a frame at the 8000 samples a second this plays at.
  SAMPLES_A_FRAME = 114

  # A recording's sample in the mix is 11 instructions: its byte loaded and widened, multiplied by the loudness, shifted
  # down, added to the sum, the sum's place moved on, the position moved on by the step (two instructions for the whole
  # and the part of a sample), tested against the end, and the count of the half stepped (a decrement and a jump). A
  # voice that loops has 6 more for each sample, because the frames' own count of where it has got to (which logs each
  # time it reads back, as the interpreter does) steps the same way. 17 in all, and one for the work done each frame.
  VOICE_SAMPLE_BOUND = 18

  # A wave is read as a recording of one wave that goes round and round, so it is the same 11 instructions and no frames'
  # count: the log says nothing as it goes round. One more for the work done once a half.
  WAVE_SAMPLE_BOUND = 12

  # A hit of the noise voice that steps less than once a sample (the low pitch: 2048 steps a second) is 15 instructions
  # a sample: the part of a step added, tested, the amplitude loaded and signed, added to the sum, the place moved on,
  # the fade tested, and the count of the half stepped; a step of the row is 5 more, a fifth of one a sample here. One
  # more for the work done once a half.
  NOISE_SAMPLE_BOUND = 17

  # Each sample of the half is then made a byte: the recordings' sum held to a byte (2 compares and 2 jumps), put at the
  # speaker's height (a shift), the wave and hiss added (an add), shifted down to a byte (a shift), held to a byte
  # again (2 compares and 2 jumps), made unsigned and stored (2), and the places and the count stepped (4): 18. One more
  # for the work done once a half and the zeroing of the sums.
  BYTE_SAMPLE_BOUND = 20

  # A game that sets its main volume has 2 more instructions for each sample, a multiplication and a shift, where a
  # division for each sample would be as many instructions but many more cycles on a real processor.
  MAIN_VOLUME_SAMPLE_BOUND = 2

  # The wave's and the hiss's costs are measured against a game that has the card running and no voice sounding, which
  # makes no byte of its own (the half is filled with silence at once). So what is measured is the sound and the making of
  # its samples a byte together, and the bound is the two bounds added.
  PCM = ([100] * 8 + [-100] * 8) * 500

  private def recordings(voices, main_volume: nil)
    VBlank.game("COST", consoles: %i[dos]) do
      screen :bitmap
      main_volume ? enable_sound(main_volume: main_volume) : enable_sound
      clips = Array.new(voices) { |number| sample :"clip#{number}", pcm: PCM, rate: 8000 }
      # One more, played and stopped at once, so a game with no voice sounding still has the card running.
      idle = sample :idle, pcm: PCM, rate: 8000
      pass = var :pass, 0
      game_loop do
        pass += 1
        clips.each { |clip| clip.play(loop: true) } if pass == 2
        if pass == 2
          idle.play
          idle.stop
        end
      end
    end
  end

  private def waves(playing)
    VBlank.game("COST", consoles: %i[dos]) do
      screen :bitmap
      enable_sound
      pass = var :pass, 0
      game_loop do
        pass += 1
        wave :square, 440 if pass == 2
        stop_wave if pass == 3 && !playing
      end
    end
  end

  private def hits(playing)
    VBlank.game("COST", consoles: %i[dos]) do
      screen :bitmap
      enable_sound
      pass = var :pass, 0
      game_loop do
        pass += 1
        noise(pitch: :low, decay: :none, volume: 12) if pass == 2
        noise(pitch: :low, decay: :none, volume: 0) if pass == 3 && !playing
      end
    end
  end

  # The share of a frame the processor is busy with, over 70 frames, of +game+.
  private def awake(game)
    rom = game.build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 10, frames: 70).idle_share
  end

  private def cycles_a_sample(share) = share * FRAME_CYCLES / SAMPLES_A_FRAME

  def test_each_voice_costs_under_its_bound_for_each_sample
    one = awake(recordings(1))
    four = awake(recordings(4))
    cost = cycles_a_sample((four - one) / 3)

    assert_operator cost, :<, VOICE_SAMPLE_BOUND, "a voice costs #{cost.round(1)} cycles a sample"
    assert_operator cost, :>, 5, "a voice that costs nothing was not mixed"
  end

  def test_making_each_sample_a_byte_costs_under_its_bound
    silent = awake(recordings(0))
    one = awake(recordings(1))
    four = awake(recordings(4))
    byte_cost = cycles_a_sample(one - silent) - cycles_a_sample((four - one) / 3)

    assert_operator byte_cost, :<, BYTE_SAMPLE_BOUND, "making each sample a byte costs #{byte_cost.round(1)} cycles"
  end

  def test_the_main_volume_costs_under_its_bound_for_each_sample
    plain = awake(recordings(2))
    quieter = awake(recordings(2, main_volume: 64))
    cost = cycles_a_sample(quieter - plain)

    assert_operator cost, :<, MAIN_VOLUME_SAMPLE_BOUND + 1, "the main volume costs #{cost.round(1)} cycles a sample"
  end

  def test_a_wave_costs_under_its_bound_for_each_sample
    cost = cycles_a_sample(awake(waves(true)) - awake(waves(false)))

    assert_operator cost, :<, WAVE_SAMPLE_BOUND + BYTE_SAMPLE_BOUND, "a wave costs #{cost.round(1)} cycles a sample"
    assert_operator cost, :>, 15, "a wave that costs nothing was not mixed"
  end

  def test_a_hit_of_the_noise_voice_costs_under_its_bound_for_each_sample
    cost = cycles_a_sample(awake(hits(true)) - awake(hits(false)))

    assert_operator cost, :<, NOISE_SAMPLE_BOUND + BYTE_SAMPLE_BOUND, "a hit costs #{cost.round(1)} cycles a sample"
    assert_operator cost, :>, 15, "a hit that costs nothing was not mixed"
  end

  def test_a_game_with_a_recording_and_no_voice_playing_costs_next_to_nothing
    assert_operator awake(recordings(0)), :<, 0.005
  end
end
