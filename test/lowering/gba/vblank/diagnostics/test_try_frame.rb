# frozen_string_literal: true

require "test_helper"
require "stringio"

# A frame taken back with Verifier#try_frame leaves no trace in what the reader keeps: after it, the
# reader answers as one that never played the frame. The game beeps on any frame A is held, so a
# frame played holding A and taken back would show as sound if it left anything behind.
class TestTryFrame < Minitest::Test
  A = VBlank::Console::Hardware::KEY_A

  private def beeping
    VBlank.build("BEEPING", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      enable_sound
      passes = var :passes, 0
      game_loop do
        wait_vblank
        beep 440 if held(:a)
        passes += 1
      end
    end
  end

  private def reader(rom) = VBlank::Playthroughs::Playthrough.power_on(rom, count_passes: true)

  # +replayed+ plays a frame holding A, takes it back, and plays the frame again holding nothing;
  # +straight+ plays the second frame alone.
  private def played_both_ways(frames_after: 6)
    rom = beeping
    replayed = reader(rom)
    replayed.step(5)
    kept = replayed.try_frame(keys: A) { false }
    replayed.step(frames_after, keys: 0)
    straight = reader(rom)
    straight.step(5)
    straight.step(frames_after, keys: 0)
    [kept, replayed, straight]
  end

  def test_a_frame_taken_back_is_not_in_the_recorded_sound
    kept, replayed, straight = played_both_ways

    refute kept
    assert_equal straight.audio_samples, replayed.audio_samples
    assert_equal straight.loudest_by_frame, replayed.loudest_by_frame
    assert_equal straight.last_frame_samples, replayed.last_frame_samples
  end

  def test_a_frame_taken_back_is_not_counted_as_played_or_as_a_pass
    _, replayed, straight = played_both_ways

    assert_equal straight.frames_played, replayed.frames_played
    assert_equal straight.passes, replayed.passes
    assert_equal straight.var(:passes), replayed.var(:passes)
  end

  def test_a_frame_kept_stays_in_the_recorded_sound
    rom = beeping
    kept = reader(rom)
    kept.step(5)
    assert kept.try_frame(keys: A) { true }
    straight = reader(rom)
    straight.step(5)
    straight.step(1, keys: A)

    assert_equal straight.audio_samples, kept.audio_samples
    assert_equal straight.frames_played, kept.frames_played
  end

  # A run long enough that the sound has been written out to the scratch file.
  def test_a_frame_taken_back_after_the_sound_was_written_out
    rom = beeping
    sound = -> { VBlank::Diagnostics::RecordedSound.new(frames_in_memory: 3) }
    replayed = VBlank::Diagnostics::Verifier.new(rom, frames: 0, vars: rom.var_addresses, sound: sound.call,
                                                    count_passes: true)
    replayed.step(8)
    replayed.try_frame(keys: A) { false }
    replayed.step(4, keys: 0)
    straight = VBlank::Diagnostics::Verifier.new(rom, frames: 0, vars: rom.var_addresses, sound: sound.call,
                                                    count_passes: true)
    straight.step(8)
    straight.step(4, keys: 0)

    assert_equal straight.audio_samples, replayed.audio_samples
  end
end
