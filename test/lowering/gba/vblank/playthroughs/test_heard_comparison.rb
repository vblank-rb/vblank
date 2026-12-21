# frozen_string_literal: true

require "test_helper"

# What a comparison of two cartridges' heard sound refuses before anything is played, and the frame
# a cartridge hands over: the cartridges in the emulator are test/heard_alike_tests.rb's.
class TestHeardComparison < Minitest::Test
  HeardComparison = VBlank::Playthroughs::HeardComparison
  FrameSound = VBlank::Diagnostics::FrameSound

  def test_a_frames_loudest_is_the_furthest_a_sample_is_from_nought_on_either_speaker
    sound = FrameSound.from_bytes([100, -300, 250, 20].pack("s<*"))

    assert_equal [100, -300, 250, 20], sound.samples
    assert_equal 300, sound.loudest
    assert_equal [[100, 250], [-300, 20]], [sound.left, sound.right]
    assert_equal 32_768, FrameSound.from_bytes([-32_768, 5].pack("s<*")).loudest
    assert_predicate FrameSound.from_bytes("".b), :silent?
  end

  def test_a_tape_of_passes_is_refused_before_anything_is_played
    tape = VBlank::Playthroughs::Tape.parse("vblank tape 1\nrecorded on: X 0x00000000\nstarts from: power-on\n" \
                                            "counts: passes\n\n10 -\n")

    error = assert_raises(ArgumentError) { HeardComparison.play(tape, "no.gba", "none.gba") }

    assert_match "counts passes", error.message
  end

  def test_presses_that_are_neither_a_tape_nor_a_playthrough_are_refused
    error = assert_raises(ArgumentError) { HeardComparison.play(300, "no.gba", "none.gba") }

    assert_match "tape", error.message
  end

  def test_a_setting_the_one_comparison_took_over_is_refused_naming_what_it_reads_now
    error = assert_raises(ArgumentError) { HeardComparison.play(300, "no.gba", "none.gba", line_up_within_frames: 4, heard_above: 0) }

    assert_match "line_up_within_frames", error.message
    assert_match "max_lag_seconds", error.message
  end
end
