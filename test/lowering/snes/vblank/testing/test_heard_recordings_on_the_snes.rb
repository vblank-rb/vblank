# frozen_string_literal: true

require "test_helper"
require "heard_recording_tests"

# Recordings held to the original's on the Super Nintendo, whose emulator plays the voice alone.
class TestHeardRecordingsOnTheSuperNintendo < Minitest::Test
  include HeardRecordingTests

  private def console = :snes

  private def recording_voice = :voice4 # Where this console's player puts a game's one sample

  # The effects' voices are whichever the player gave them as they were struck, so their pitch is
  # not read, and the comparison says so.
  def test_recordings_heard_as_sound_effects_are_listed_as_not_compared
    compared = compared_with(recording_game, recording_game, hearing: [VBlank::Playthroughs::HeardComparison::SOUND_EFFECTS, [:voice4]])

    assert_match(/Not compared: the pitch of the recordings. `hearing:` asks for :sound_effects/,
                 VBlank::Playthroughs::HeardReport.not_compared_lines(compared).join(" "))
  end

  # One shift of pitch is fitted to what is heard, so of two recording voices chosen together the
  # quieter can be wrong: the result says so.
  def test_two_recording_voices_chosen_together_are_listed_as_not_compared
    compared = compared_with(recording_game, recording_game, hearing: [%i[voice4 voice5], %i[voice4 voice5]])

    assert_match(/Not compared: the pitch of a quieter recording/, VBlank::Playthroughs::HeardReport.not_compared_lines(compared).join(" "))
    assert_empty VBlank::Playthroughs::HeardReport.not_compared_lines(compared_with(recording_game, recording_game, hearing: [[:voice4]] * 2))
  end

  private def late_pass = 72 # Its sound chip starts a recording some frames after the pass that asks

  # Two builds that strike the same hiss, after playing it different times before: the chip's noise
  # generator stands elsewhere in its course, so no two of its sounds are alike sample by sample.
  private def noise_game(first_strike)
    VBlank.build("HISS", console: console, out: nil, err: nil) do
      enable_sound
      pass = var :pass, 0
      game_loop do
        pass += 1
        noise pitch: :high, decay: :none, volume: 12 if pass == first_strike
        noise pitch: :high, decay: :none, volume: 0 if pass == 45
        noise pitch: :high, decay: :none, volume: 12 if pass == 72
      end
    end
  end

  def test_the_noise_generators_sound_is_listed_as_not_compared_and_not_failed_for_pitch
    Dir.mktmpdir("cartridges") do |folder|
      path = File.join(folder, "original#{VBlank::Console.for(console).description.extension}")
      noise_game(17).write(path)
      tape = VBlank.playthrough("listen") { wait frames: 100 }.play(noise_game(6)).tape
      compared = VBlank::Playthroughs::HeardComparison.play(tape, noise_game(6), path, hearing: [[:voice3], [:voice3]],
                                                            each_speaker: false, starting_after: 60)

      assert_predicate compared, :alike?, VBlank::Testing::HeardAlike.difference_message(compared)
      assert_match "noise generator", VBlank::Playthroughs::HeardReport.not_compared_lines(compared).join(" ")
    end
  end
end
