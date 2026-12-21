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

  # A lag past a quarter of a frame is allowed only with the reason beside it, as a pop is.
  def test_a_max_lag_with_no_reason_is_refused_before_anything_is_played
    error = assert_raises(ArgumentError) { HeardComparison.play(300, "no.gba", "none.gba", max_lag_seconds: 0.05) }

    assert_match "max_lag_reason", error.message
  end

  def test_a_max_lag_with_a_blank_reason_is_refused
    error = assert_raises(ArgumentError) { HeardComparison.play(300, "no.gba", "none.gba", max_lag_seconds: 0.05, max_lag_reason: "  ") }

    assert_match "max_lag_reason", error.message
  end

  def test_a_reason_with_no_max_lag_is_refused
    error = assert_raises(ArgumentError) { HeardComparison.play(300, "no.gba", "none.gba", max_lag_reason: "it starts late") }

    assert_match "max_lag_seconds", error.message
  end

  # A voice the game never plays is held under the Color's pop only when the comparison starts at
  # power-on, where the first SoundMatch::SETTLING_SECONDS are the chip settling. From a snapshot,
  # a quiet note in the first 0.1 s is a note.
  def test_an_unplayed_color_voice_is_held_under_the_pop_from_power_on
    settings = HeardComparison.silent_voice_settings(console: :gbc, voice_started: false, starting_after: nil)

    assert_in_delta 20 * Math.log10(12.8 / 32_768), settings.fetch(:silent_below_db), 0.01
  end

  def test_an_unplayed_color_voice_is_not_held_under_the_pop_after_a_start
    assert_empty HeardComparison.silent_voice_settings(console: :gbc, voice_started: false, starting_after: 4)
  end

  def test_a_played_color_voice_is_never_held_under_the_pop
    assert_empty HeardComparison.silent_voice_settings(console: :gbc, voice_started: true, starting_after: nil)
  end

  def test_no_other_console_holds_a_voice_under_a_pop
    assert_empty HeardComparison.silent_voice_settings(console: :gba, voice_started: false, starting_after: nil)
  end
end
