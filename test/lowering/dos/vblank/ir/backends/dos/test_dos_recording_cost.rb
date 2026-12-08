# frozen_string_literal: true

require "test_helper"
require "stringio"

# What mixing recordings costs on DOS, in DOSBox's cycles (one for each instruction, as Diagnostics::DOSProfiler
# counts them), by what the mix does for each sample it makes: the card is fed 8000 samples a second here, so a
# frame (a 70th of a second) holds 114 of them (Console::SampleClock#samples_a_frame).
#
# The bounds are BUDGETS, not another console's numbers: no retail game did this job on a PC the same way (the
# period's games mixed several digitised sounds into a Sound Blaster buffer by processor, as this does, but their
# routines were never measured here), and cycles of one console cannot be set against another's. The reason for
# each number is written beside it. The cycles are DOSBox's: one an instruction, so a real 486's multiply and its
# memory waits make the same code several times the cost.
class TestDOSRecordingCost < Minitest::Test
  # DOSBox cycles in a frame of the default screen (Screen#cycles_a_frame).
  FRAME_CYCLES = 359_200

  # Samples the mix makes in a frame at the 8000 samples a second this plays at.
  SAMPLES_A_FRAME = 114

  # Each sample of each voice is a load, a multiply, a shift, an add into the sum and the step to the next sample,
  # and a step again in the frames' own count of where it has got to, which a recording that loops needs to say each
  # time it reads back. A budget of a fifth above what that costs now.
  VOICE_SAMPLE_BOUND = 18

  # Each sample of the half is then held to a byte whatever the voices were: a compare and a branch for each end of
  # the range, and the store. A budget of a fifth above.
  BYTE_SAMPLE_BOUND = 12

  private def game(voices)
    pcm = ([100] * 8 + [-100] * 8) * 500
    VBlank.game("COST", consoles: %i[dos]) do
      screen :bitmap
      enable_sound
      clips = Array.new(voices) { |number| sample :"clip#{number}", pcm: pcm, rate: 8000 }
      # One more, played and stopped at once, so a game with no voice sounding still has the card running.
      idle = sample :idle, pcm: pcm, rate: 8000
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

  # The share of a frame the processor is busy with, over 70 frames, of a game that plays +voices+ loops.
  private def awake(voices)
    rom = game(voices).build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 10, frames: 70).idle_share
  end

  private def cycles_a_sample(share) = share * FRAME_CYCLES / SAMPLES_A_FRAME

  def test_each_voice_costs_under_its_bound_for_each_sample
    one = awake(1)
    four = awake(4)
    cost = cycles_a_sample((four - one) / 3)

    assert_operator cost, :<, VOICE_SAMPLE_BOUND, "a voice costs #{cost.round(1)} cycles a sample"
    assert_operator cost, :>, 5, "a voice that costs nothing was not mixed"
  end

  def test_making_each_sample_a_byte_costs_under_its_bound
    silent = awake(0)
    one = awake(1)
    four = awake(4)
    byte_cost = cycles_a_sample(one - silent) - cycles_a_sample((four - one) / 3)

    assert_operator byte_cost, :<, BYTE_SAMPLE_BOUND, "making each sample a byte costs #{byte_cost.round(1)} cycles"
  end

  def test_a_game_with_a_recording_and_no_voice_playing_costs_next_to_nothing
    assert_operator awake(0), :<, 0.005
  end
end
