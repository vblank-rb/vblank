# frozen_string_literal: true

require "test_helper"

# The one comparison of two recordings (Diagnostics::SoundMatch): each of its tolerances has a test
# that fails a step past it and one that passes a step inside it, on sound made here from square
# waves and a hiss, so no emulator is needed and every run plays it.
class TestSoundMatch < Minitest::Test
  SoundMatch = VBlank::Diagnostics::SoundMatch

  Heard = Struct.new(:samples, :rate)

  FRAME = 280_896 / 16_777_216.0 # one of the Advance's frames, in seconds

  # A square note: when it starts and how long it lasts in seconds, its pitch, its volume (1 to 15)
  # and how many eighths of its wave are high. +to_hertz+ is the pitch it slides to by its end, and
  # +fade_every+ the seconds between steps of volume it loses, down to +floor+.
  Note = Data.define(:start, :length, :hertz, :volume, :eighths, :to_hertz, :fade_every, :floor) do
    def initialize(start:, length: 0.3, hertz: 440.0, volume: 12, eighths: 4, to_hertz: nil, fade_every: nil, floor: 0) = super
  end

  THREE = [Note.new(start: 0.10, hertz: 440.0), Note.new(start: 0.55, hertz: 660.0), Note.new(start: 1.00, hertz: 330.0)].freeze

  TAIL_STEP = 0.0183
  TAIL_SECONDS = 0.0116
  # [seconds after the first note falls silent that the second is struck, [their volumes]].
  TAIL_GAPS = [[15, 6], [12, 12], [6, 15]].flat_map { |volumes| (20..60).map { |ms| [ms / 1000.0, volumes] } }.freeze

  def test_a_recording_matches_itself
    assert_match_of(heard(THREE), heard(THREE))
  end

  def test_the_same_notes_at_another_sample_rate_match
    # A wave made a sample at a time folds its high harmonics back down differently at each rate, so
    # the harmonics are read to 3.5 kHz, as a caller that knows the two are made on different clocks
    # says.
    assert_match_of(heard(THREE, rate: 44_100), heard(THREE, rate: 48_000), harmonics_to_hz: 3500.0)
  end

  def test_a_recording_shifted_within_the_allowed_lag_matches_and_the_lag_is_found
    result = SoundMatch.compare(heard(THREE), heard(THREE, shift: 2 * FRAME))

    assert_predicate result, :match?, result.report
    assert_in_delta 2 * FRAME, result.lag_seconds, 0.002
  end

  def test_a_recording_shifted_past_the_allowed_lag_does_not
    result = SoundMatch.compare(heard(THREE), heard(THREE, shift: 0.2))

    refute_predicate result, :match?
    assert_includes result.differences.map(&:kind), :lag
  end

  def test_a_note_a_frame_late_while_the_others_are_on_time_does_not_match
    late = THREE.dup
    late[2] = Note.new(start: 1.00 + FRAME, hertz: 330.0)

    assert_difference :onset, heard(THREE), heard(late)
  end

  def test_a_note_a_window_late_does_not_match
    late = THREE.dup
    late[1] = Note.new(start: 0.55 + SoundMatch::WINDOW_SECONDS, hertz: 660.0)

    refute_predicate SoundMatch.compare(heard(THREE), heard(late)), :match?
  end

  def test_a_note_a_tenth_of_a_frame_late_matches
    late = THREE.dup
    late[2] = Note.new(start: 1.00 + (FRAME / 10), hertz: 330.0)

    assert_match_of(heard(THREE), heard(late))
  end

  def test_a_pitch_a_semitone_off_does_not_match
    off = THREE.dup
    off[1] = Note.new(start: 0.55, hertz: 660.0 * (2**(1 / 12.0)))

    assert_difference :pitch, heard(THREE), heard(off)
  end

  # 5 cents, a twentieth of a semitone, is under what reading a pitch can tell apart at 660 Hz.
  def test_a_pitch_a_twentieth_of_a_semitone_off_matches
    off = THREE.dup
    off[1] = Note.new(start: 0.55, hertz: 660.0 * (2**(5 / 1200.0)))

    assert_match_of(heard(THREE), heard(off))
  end

  def test_a_loudness_3_decibels_off_does_not_match
    loud = THREE.dup
    loud[0] = Note.new(start: 0.10, hertz: 440.0, volume: 12 * (10**(3 / 20.0)))

    assert_difference :loudness, heard(THREE), heard(loud)
  end

  # A step of volume is 1.6 dB where the voice is quiet (6 against 5 of 15) and 1.9 dB for 12
  # against 15: both over the 1.5 dB, half of the 3 dB that is the smallest change of level heard.
  def test_a_loudness_a_step_off_at_the_quiet_end_does_not_match
    quiet = Note.new(start: 0.10, hertz: 440.0, volume: 6)
    step = Note.new(start: 0.10, hertz: 440.0, volume: 5)

    assert_difference :loudness, heard([quiet, *THREE.drop(1)]), heard([step, *THREE.drop(1)])
  end

  def test_a_loudness_of_12_against_15_does_not_match
    loud = Note.new(start: 0.10, hertz: 440.0, volume: 15)

    assert_difference :loudness, heard(THREE), heard([loud, *THREE.drop(1)])
  end

  def test_a_note_cut_three_frames_short_does_not_match
    short = THREE.dup
    short[1] = Note.new(start: 0.55, hertz: 660.0, length: 0.3 - (3 * FRAME))

    assert_difference :offset, heard(THREE), heard(short)
  end

  def test_a_note_that_ends_a_tenth_of_a_frame_early_matches
    short = THREE.dup
    short[1] = Note.new(start: 0.55, hertz: 660.0, length: 0.3 - (FRAME / 10))

    assert_match_of(heard(THREE), heard(short))
  end

  def test_a_decay_faster_than_the_consoles_does_not_match
    # Eight steps of volume, a frame each against three in four frames, to a quiet that holds: the
    # last steps are over 6 dB apiece, where no window is steady.
    decays = ->(every) { THREE.map { |note| Note.new(start: note.start, hertz: note.hertz, length: 0.4, volume: 8, fade_every: every, floor: 1) } }

    assert_difference :loudness, heard(decays.call(FRAME)), heard(decays.call(0.75 * FRAME))
  end

  def test_the_same_decay_matches
    decays = THREE.map { |note| Note.new(start: note.start, hertz: note.hertz, length: 0.4, volume: 8, fade_every: FRAME, floor: 1) }

    assert_match_of(heard(decays), heard(decays))
  end

  def test_a_slide_at_twice_the_rate_does_not_match
    slide = ->(to) { [Note.new(start: 0.10, length: 0.4, hertz: 440.0, to_hertz: to)] }

    assert_difference :pitch, heard(slide.call(660.0)), heard(slide.call(880.0))
  end

  def test_the_same_slide_matches
    slide = [Note.new(start: 0.10, length: 0.4, hertz: 440.0, to_hertz: 660.0)]

    assert_match_of(heard(slide), heard(slide, shift: FRAME / 10))
  end

  # A slide in steps, as the Advance's sweep moves a pitch, seven ticks of its 128 Hz clock to a
  # step. +late+ moves each change of pitch that much later. The slide starts and stops at the
  # same moments however late its changes are.
  def a_slide_by_steps(late: 0.0)
    pitches = [250.0, 230.0, 214.0, 198.0, 186.0, 176.0, 167.0]
    changes = (0..pitches.size).map { |at| 0.10 + (at * 7 / 128.0) + (at.between?(1, pitches.size - 1) ? late : 0.0) }
    pitches.each_with_index.map { |hertz, at| Note.new(start: changes[at], length: changes[at + 1] - changes[at], hertz: hertz) }
  end

  def test_a_slide_whose_steps_come_a_frame_late_does_not_match
    assert_difference :pitch, heard(a_slide_by_steps), heard(a_slide_by_steps(late: FRAME))
  end

  # Two notes joined, with no gap to show where one ends: only the pitch says the change is a
  # frame late.
  def test_a_legato_note_change_a_frame_late_does_not_match
    joined = ->(change) { [Note.new(start: 0.10, length: change - 0.10, hertz: 440.0), Note.new(start: change, length: 0.4, hertz: 660.0)] }

    assert_difference :pitch, heard(joined.call(0.30)), heard(joined.call(0.30 + FRAME))
  end

  def test_a_note_half_a_frame_late_does_not_match
    late = THREE.dup
    late[1] = Note.new(start: 0.55 + (FRAME / 2), hertz: 660.0)

    assert_difference :onset, heard(THREE), heard(late)
  end

  # How far apart two readings of one pitch may be depends on the pitch: the reading's error is a
  # few cents from the window not holding a whole number of waves, and more as the wave gets shorter
  # (a lag read to a fraction of a sample is more cents of a shorter wave). So a note at 440 Hz held
  # to the limit of one at 98 Hz would pass a note 35 cents sharp.
  #
  # The limit is twice the reading's error: 2.2 cents and 0.35 cents a hundred hertz over, as found
  # by
  # reading squares of every offset and detune (98 Hz: 5 cents, 440 Hz: 7.5, 1760 Hz: 17.7). Each
  # pitch has a note two and a half limits sharp, which no reading error can bring under it.
  PITCHES_OVER = { 98.0 => 13, 440.0 => 19, 1760.0 => 45 }.freeze

  def a_note_at(hertz, cents_sharp, start: 0.10)
    [Note.new(start: start, length: 0.5, hertz: hertz * (2**(cents_sharp / 1200.0)))]
  end

  PITCHES_OVER.each do |hertz, over|
    define_method(:"test_a_note_over_the_pitch_limit_at_#{hertz.to_i}_hz_does_not_match") do
      assert_difference :pitch, heard(a_note_at(hertz, 0)), heard(a_note_at(hertz, over))
      assert_difference :pitch, heard(a_note_at(hertz, over)), heard(a_note_at(hertz, 0))
    end

    # The same pitch read from another place in its wave (a tenth of a frame later) reads a little
    # differently, and that is not a difference.
    define_method(:"test_the_same_note_read_from_another_place_in_its_wave_matches_at_#{hertz.to_i}_hz") do
      assert_match_of(heard(a_note_at(hertz, 0)), heard(a_note_at(hertz, 0, start: 0.10 + (FRAME / 10))))
    end
  end

  # A note's tone is read up to a pitch the caller names. Below the note's second harmonic that is
  # one harmonic compared with itself, which says nothing, so it is refused and not passed.
  def test_a_tone_read_below_the_second_harmonic_of_a_note_is_refused
    error = assert_raises(ArgumentError) { SoundMatch.compare(heard(THREE), heard(THREE), harmonics_to_hz: 600.0) }

    assert_match "harmonics_to_hz", error.message
  end

  # A note that wobbles a step at a time (a vibrato): its pitch alternates between two pitches, each
  # held for +frames+ frames, for 1.5 s from 0.1 s. Heard beside another recording of it, a step
  # that
  # falls in a window or at its edge reads differently by where it falls, so the pitch is followed.
  def a_wobble(cents:, frames: 8, late: 0.0)
    notes = (0...(1.5 / (frames * FRAME)).floor).map do |step|
      Note.new(start: 0.10 + late + (step * frames * FRAME), length: frames * FRAME,
               hertz: 330.0 * (2**((step.even? ? cents : 0) / 1200.0)))
    end
    heard(notes)
  end

  def test_the_same_wobble_a_tenth_of_a_frame_late_matches
    assert_match_of(a_wobble(cents: 130), a_wobble(cents: 130, late: FRAME / 10))
  end

  def test_a_wobble_of_the_wrong_depth_does_not_match
    assert_difference :pitch, a_wobble(cents: 130), a_wobble(cents: 100)
  end

  def test_a_wobble_of_the_wrong_rate_does_not_match
    assert_difference :pitch, a_wobble(cents: 130), a_wobble(cents: 130, frames: 7)
  end

  # A voice the game never plays still has the chip's pop when its sound is switched on (Pan Docs,
  # "Audio details": a DAC that is disabled fades, and the change of DC offset "still creates a
  # pop"). Two recordings of such a voice are alike where each is under the level a caller names
  # (+silent_below_db+, the pop's), though the loudest of one is a pop and a pop is a note to the
  # comparison otherwise.
  def pops_only(*pop_seconds)
    samples = Array.new(44_100 * 2, 0)
    ([0.0] + pop_seconds).each do |at|
      amplitude = at.zero? ? 400 : 20
      (0...600).each { |n| samples[(at * 44_100).round + n] += (amplitude * (0.9965**n)).round }
    end
    Heard.new(samples, 44_100)
  end

  def test_two_recordings_of_a_voice_nothing_plays_match_though_one_has_a_pop_the_other_lacks
    assert_difference :extra_note, pops_only, pops_only(0.9)
    assert_match_of(pops_only, pops_only(0.9), silent_below_db: -60.0)
  end

  # Nearest wrong: a quiet note, 60 decibels under full scale, on a used voice and missing from the
  # other, is under no silence a caller names for a pop.
  def test_a_quiet_note_missing_from_one_recording_does_not_match_though_pops_are_named_silent
    quiet = Note.new(start: 0.9, length: 0.4, hertz: 440.0, volume: 0.06) # 65 swing, 33 deviation of 32,768: -60 dB
    with_note = heard([quiet])
    without = Heard.new(Array.new(44_100 * 2, 0), 44_100)

    assert_difference :missing_note, with_note, without, silent_below_db: -66.0
    assert_match_of(with_note, with_note, silent_below_db: -66.0)
  end

  # The Color's pop measures -68.1737 dB (see HeardComparison::COLOR_UNUSED_VOICE_DB).
  # Nearest wrong: a note a decibel over that is a note, missing from the recording without it, and
  # the level the comparison holds a voice under must not hide it.
  def test_a_note_just_over_the_colors_pop_is_missing_from_the_recording_without_it
    pop_db = -68.1737
    just_over = Note.new(start: 0.9, length: 0.4, hertz: 440.0, volume: 2 * 32_768 * (10**((pop_db + 1) / 20.0)) / 1092)
    with_note = heard([just_over])
    without = Heard.new(Array.new(44_100 * 2, 0), 44_100)

    assert_difference :missing_note, with_note, without, silent_below_db: VBlank::Playthroughs::HeardComparison::COLOR_UNUSED_VOICE_DB
  end

  # The pop of a voice switched off is a click at a moment the caller names (pops:). A short note
  # anywhere else is a note, and the build that drops it is a difference.
  def test_a_short_note_dropped_does_not_match_though_a_pop_is_named_elsewhere
    with_short = [*THREE, Note.new(start: 0.93, length: 0.025, hertz: 880.0)]

    assert_difference :missing_note, heard(with_short), heard(THREE), pops: [1.34]
  end

  def test_a_missing_note_does_not_match
    assert_difference :missing_note, heard(THREE), heard(THREE.first(2))
  end

  def test_an_extra_note_does_not_match
    assert_difference :extra_note, heard(THREE.first(2)), heard(THREE)
  end

  def test_a_half_wave_against_a_quarter_wave_does_not_match
    thin = THREE.dup
    thin[1] = Note.new(start: 0.55, hertz: 660.0, eighths: 2)

    assert_difference :tone, heard(THREE), heard(thin)
  end

  def test_a_hiss_matches_itself_and_not_a_hiss_a_rung_out
    hiss = ->(step_hz) { Heard.new(hiss_samples(step_hz, 44_100), 44_100) }

    assert_match_of(hiss.call(8_000), hiss.call(8_000), hiss: true)
    assert_difference :tone, hiss.call(8_000), hiss.call(8_000 * (1 + (1 / 7.0))), hiss: true
  end

  def test_a_click_is_a_note_unless_it_is_named_as_a_pop
    clicked = heard(THREE)
    click_at = (1.34 * 44_100).round
    clicked.samples[click_at, 600] = (0...600).map { |at| (9000 * (0.9965**at)).round }

    assert_difference :extra_note, heard(THREE), clicked
    assert_match_of(heard(THREE), clicked, pops: [1.34])
  end

  def test_a_second_recording_louder_by_its_make_matches_only_when_told_so
    louder = heard(THREE.map { |note| Note.new(start: note.start, hertz: note.hertz, volume: note.volume * 2) })

    assert_difference :loudness, heard(THREE), louder
    assert_match_of(heard(THREE), louder, gain_db: 6.02)
  end

  def test_a_note_3_decibels_off_the_known_gain_does_not_match
    louder = THREE.map { |note| Note.new(start: note.start, hertz: note.hertz, volume: note.volume * 2 * (10**(3 / 20.0))) }

    assert_difference :loudness, heard(THREE), heard(louder), gain_db: 6.02
  end

  # A note that steps down and falls to silence leaves a tail that dies away. A second note struck
  # while the tail is still over silence starts where it is struck, as it does with no tail: not
  # where the stretches of loudness before it first see it coming.
  def test_a_note_struck_over_the_tail_of_another_is_read_where_it_is_struck
    early = TAIL_GAPS.flat_map do |gap, volumes|
      result = SoundMatch.compare(struck_over_tail(gap, volumes, tail: nil), struck_over_tail(gap, volumes))
      # A note read where it was struck, that the recording with no tail does not read, is no fault.
      strikes = [0.3, 0.3 + (2 * TAIL_STEP) + gap]
      wrong = result.differences.select do |difference|
        difference.kind == :onset || (difference.kind == :extra_note && strikes.none? { |at| (difference.at - at).abs < SoundMatch::ONSET_APART_SECONDS })
      end
      wrong.empty? ? [] : ["#{(gap * 1000).round} ms, volumes #{volumes}: #{result.report}"]
    end

    assert_empty early
  end

  def test_a_note_struck_half_a_frame_late_over_a_tail_does_not_match
    matched = TAIL_GAPS.select do |gap, volumes|
      SoundMatch.compare(struck_over_tail(gap, volumes), struck_over_tail(gap + (FRAME / 2), volumes)).match?
    end

    assert_empty matched
  end

  # --- Notes whose waves are too long for half a window ---
  #
  # Half of the 46 ms window holds two waves of a note only from about 87 Hz up, so below that a
  # note's pitch is read over the whole window and cannot be followed through it. C2 is 65 Hz, the
  # lowest note a square voice of the Advance is often given.

  C2 = 65.406
  C_SHARP_2 = 69.296
  F2 = 87.307
  F_SHARP_2 = 92.499
  C3 = 130.813

  def held(hertz, start: 0.10, length: 0.6, **shape) = [Note.new(start: start, length: length, hertz: hertz, **shape)]

  { "a_semitone" => [C2, C_SHARP_2], "a_semitone_at_the_edge" => [F2, F_SHARP_2],
    "an_octave_up" => [C2, C3], "an_octave_down" => [C3, C2] }.each do |name, (wanted, got)|
    define_method(:"test_a_low_note_#{name}_off_does_not_match") do
      assert_difference :pitch, heard(held(wanted)), heard(held(got))
      assert_difference :pitch, heard(held(got)), heard(held(wanted))
    end
  end

  # The limit is the one a whole window's reading has at any pitch: 4.9 cents at C2. Nine is past it
  # by more than two readings' errors.
  def test_a_low_note_over_the_pitch_limit_does_not_match
    assert_difference :pitch, heard(held(C2)), heard(held(C2 * (2**(9 / 1200.0))))
  end

  # A fade steps the loudness in every window, where the pitch is otherwise followed and not read
  # whole.
  def test_a_low_fading_note_a_semitone_off_does_not_match
    fading = ->(hertz) { held(hertz, volume: 15, fade_every: 2.5 * FRAME, floor: 2) }

    assert_difference :pitch, heard(fading.call(C2)), heard(fading.call(C_SHARP_2))
    assert_match_of(heard(fading.call(C2)), heard(fading.call(C2), shift: FRAME / 10))
  end

  # A pitch on one side only: a low note against a slide, whose pitch is followed through the window
  # on its own side and has nothing to be followed against on the other.
  def test_a_low_note_against_a_slide_does_not_match
    slide = [Note.new(start: 0.10, length: 0.6, hertz: 200.0, to_hertz: 260.0)]

    assert_difference :pitch, heard(held(C2)), heard(slide)
    assert_difference :pitch, heard(slide), heard(held(C2))
  end

  # The other side of a pitch on one side only: a noise where the note is, which has none.
  def test_a_low_note_against_a_noise_does_not_match
    silence = Array.new(4_410, 0)
    noise = Heard.new(silence + hiss_samples(8_000, 44_100) + silence, 44_100)

    assert_difference :pitch, heard(held(C2, length: 0.5)), noise
  end

  def test_the_same_low_notes_match_wherever_their_waves_fall
    [C2, C_SHARP_2, 82.407, F2].each do |hertz|
      [0.0, 0.001, 0.0053, 0.0117, 0.023].each do |shift|
        assert_match_of(heard(held(hertz)), heard(held(hertz), shift: shift))
      end
      assert_match_of(heard(held(hertz), rate: 44_100), heard(held(hertz), rate: 48_000), harmonics_to_hz: 3500.0)
    end
  end

  # Two low notes joined, the change at the same moment in both: a window the change falls in has no
  # one pitch, and reads alike in both.
  def test_the_same_low_legato_change_matches
    joined = [Note.new(start: 0.10, length: 0.2, hertz: C2), Note.new(start: 0.30, length: 0.4, hertz: F2)]

    assert_match_of(heard(joined), heard(joined, shift: FRAME / 10))
  end

  # A window a note changes in can be read to a pitch under both notes. Half of it still reads the
  # first, so it is no low note, and is not held to that reading.
  def test_a_window_a_note_changes_in_is_no_low_note
    [[1_400.0, 0.27, 0.003], [522.0, 0.266, 0.0015], [522.0, 0.266, 0.003]].each do |second_hertz, change, late|
      assert_match_of(changing(196.0, second_hertz, change), changing(196.0, second_hertz, change + late))
    end
  end

  # --- Two voices added into one recording ---
  #
  # A quiet voice under a loud one hardly moves the loudness, and the pitch read is the loud one's.
  # A caller with no way to hear one voice alone asks for +spectrum:+.

  # A loud note twice with a rest between, and a second voice 12 dB under it held all through.
  def under_a_loud_note(hertz: 247.0, volume: 3)
    [Note.new(start: 0.10, length: 0.35, hertz: 440.0), Note.new(start: 0.60, length: 0.35, hertz: 440.0),
     Note.new(start: 0.10, length: 0.85, hertz: hertz, volume: volume)].compact
  end

  def test_a_quiet_voice_missing_under_a_loud_one_does_not_match_with_the_spectrum_read
    assert_match_of(heard(under_a_loud_note), heard(under_a_loud_note.first(2)))
    assert_difference :tone, heard(under_a_loud_note), heard(under_a_loud_note.first(2)), spectrum: true
    assert_difference :tone, heard(under_a_loud_note.first(2)), heard(under_a_loud_note), spectrum: true
  end

  def test_a_quiet_voice_a_semitone_off_under_a_loud_one_does_not_match_with_the_spectrum_read
    off = under_a_loud_note(hertz: 247.0 * (2**(1 / 12.0)))

    assert_difference :tone, heard(under_a_loud_note), heard(off), spectrum: true
  end

  def test_a_quiet_voice_6_decibels_too_quiet_under_a_loud_one_does_not_match_with_the_spectrum_read
    quieter = under_a_loud_note(volume: 1.5)

    assert_difference :tone, heard(under_a_loud_note), heard(quieter), spectrum: true
  end

  def test_two_voices_at_another_sample_rate_match_with_the_spectrum_read
    assert_match_of(heard(under_a_loud_note), heard(under_a_loud_note, rate: 48_000), spectrum: true, harmonics_to_hz: 3500.0)
  end

  def test_the_spectrum_is_read_where_the_second_starts_before_the_first
    assert_match_of(heard(under_a_loud_note, shift: FRAME), heard(under_a_loud_note), spectrum: true)
  end

  # A hum some 40 dB under the notes, from the first of them on: sound by the measure of silence, so
  # no note ends in the recording that has it, and the rest is a window only one of the two sounds
  # in, which the loudness of two windows is never compared over.
  def test_a_quiet_sound_in_the_other_recordings_rest_does_not_match_with_the_spectrum_read
    notes = [Note.new(start: 0.10, length: 0.3, hertz: 440.0), Note.new(start: 0.80, length: 0.3, hertz: 440.0)]
    hummed = heard(notes)
    random = Random.new(3)
    (4_410...hummed.samples.size).each { |at| hummed.samples[at] += random.rand(-80..80) }

    assert_difference :loudness, heard(notes), hummed, spectrum: true
    assert_difference :loudness, hummed, heard(notes), spectrum: true
  end

  # A hiss 48 dB under the notes is just over silence (SILENCE_DB), so it fills the rests of the
  # one recording that has it.
  def test_a_hiss_just_over_silence_does_not_match_with_the_spectrum_read
    notes = [Note.new(start: 0.10), Note.new(start: 0.80)]
    hissed = heard(notes)
    random = Random.new(2)
    hissed.samples.map! { |sample| sample + random.rand(-45..45) }

    assert_difference :loudness, heard(notes), hissed, spectrum: true
    assert_difference :loudness, hissed, heard(notes), spectrum: true
  end

  def test_the_spectrum_is_read_after_the_known_gain
    louder = under_a_loud_note.map { |note| note.with(volume: note.volume * 2) }

    assert_match_of(heard(under_a_loud_note), heard(louder), spectrum: true, gain_db: 6.02)
  end

  # The bands are read so far under the loudest of the first, the second's level brought back by the
  # known gain: a second recording louder by its make must not raise what counts as quiet.
  def test_a_quiet_voice_is_still_read_after_a_known_gain
    [[6.02, 2.0, 1.5], [12.04, 4.0, 1.5]].each do |gain_db, louder_by, volume|
      held = [Note.new(start: 0.10, length: 1.0, volume: 12 / louder_by)]
      voice = Note.new(start: 0.10, length: 1.0, hertz: 247.0, volume: volume)

      assert_difference :tone, heard(held), heard([held.first.with(volume: 12), voice]), spectrum: true, gain_db: gain_db
    end
  end

  # A noise has no pitch, and its bands are otherwise read only where a caller says the recordings
  # are of a noise alone (+hiss:+).
  def test_a_noise_at_another_rate_does_not_match_with_the_spectrum_read
    silence = Array.new(4_410, 0)
    noise = ->(step_hz) { Heard.new(silence + hiss_samples(step_hz, 44_100) + silence, 44_100) }

    [3_000, 8_000].each { |other| assert_difference :tone, noise.call(4_000), noise.call(other), spectrum: true }
    assert_match_of(noise.call(4_000), noise.call(4_000), spectrum: true)
  end

  # Under notes of 50 ms with 50 ms rests, every window of a fixed grid holds a note's start or
  # end, so the bands are read over windows laid from each note's start.
  def test_a_noise_under_short_notes_is_held_to_its_rate_with_the_spectrum_read
    right = noise_under_short_notes(4_000)

    assert_match_of(right, noise_under_short_notes(4_000, rate: 22_050), spectrum: true)
    assert_difference :tone, right, noise_under_short_notes(8_000), spectrum: true
    assert_difference :tone, right, noise_under_short_notes(1_500), spectrum: true
  end

  # Fourteen notes of 50 ms, one every 100 ms, with a noise of +step_hz+ steps a second held
  # through them some 24 dB under.
  def noise_under_short_notes(step_hz, rate: 44_100)
    notes = Array.new(14) { |at| Note.new(start: 0.1 + (at * 0.1), length: 0.05, hertz: [440.0, 554.37, 659.26][at % 3]) }
    made = heard(notes, rate: rate)
    random = Random.new(5)
    steps = Array.new(16_000) { random.rand < 0.5 ? -400 : 400 }
    ((0.1 * rate).round...(1.45 * rate).round).each { |at| made.samples[at] += steps[((at.fdiv(rate) - 0.1) * step_hz).floor] }
    made
  end

  def test_a_noise_far_under_the_loudest_sound_is_held_to_its_rate_with_the_spectrum_read
    right = note_then_quiet_noise(4_000)

    assert_match_of(right, note_then_quiet_noise(4_000, rate: 22_050), spectrum: true)
    assert_difference :tone, right, note_then_quiet_noise(8_000), spectrum: true
    assert_difference :tone, right, note_then_quiet_noise(1_500), spectrum: true
  end

  # A note, then from 0.6 s to 1.6 s a noise of +step_hz+ steps a second some 33 dB under it.
  def note_then_quiet_noise(step_hz, rate: 44_100)
    made = heard([Note.new(start: 0.1, length: 0.4)], rate: rate)
    made.samples.fill(0, made.samples.size...(1.8 * rate).round)
    random = Random.new(5)
    steps = Array.new(16_000) { random.rand < 0.5 ? -150 : 150 }
    ((0.6 * rate).round...(1.6 * rate).round).each { |at| made.samples[at] += steps[((at.fdiv(rate) - 0.6) * step_hz).floor] }
    made
  end

  # Twenty samples of a click in a held note: less than a thousandth of its window, and heard.
  def test_a_click_in_a_held_note_is_a_difference_with_the_spectrum_read
    held = [Note.new(start: 0.1, length: 1.0)]
    clicked = heard(held)
    20.times { |at| clicked.samples[26_460 + at] += 6_000 }

    assert_difference :tone, heard(held), clicked, spectrum: true
  end

  # A struck note dies away and has no edge: the moment it falls silent moves by milliseconds with
  # a part of a decibel, so it is held by how it falls.
  def test_notes_that_die_away_match_at_another_rate
    [0.03, 0.05, 0.07].product([98.0, 440.0]).each do |tau, hertz|
      assert_match_of(struck_notes(tau, hertz), struck_notes(tau, hertz, rate: 22_050), spectrum: true)
    end
  end

  def test_a_note_that_dies_away_at_another_rate_of_fall_does_not_match
    assert_difference :loudness, struck_notes(0.05, 440.0), struck_notes(0.06, 440.0)
    assert_difference :loudness, struck_notes(0.05, 440.0), struck_notes(0.042, 440.0)
  end

  # Cut while it still sounds, a dying note has an edge, held to its moment as ever.
  def test_a_note_cut_short_as_it_dies_away_does_not_match
    assert_difference :offset, struck_notes(0.05, 440.0), struck_notes(0.05, 440.0, seconds: 0.12)
  end

  # Three notes, each a square wave of its harmonics under 8 kHz alone, so both rates carry the
  # same sound, falling by a factor of e every +tau+ seconds until it is cut after +seconds+.
  def struck_notes(tau, hertz, rate: 44_100, seconds: 0.45)
    samples = Array.new((1.75 * rate).round, 0)
    [[0.1, 1.0], [0.6, 1.5], [1.1, 1.25]].each { |start, ratio| strike(samples, start, hertz * ratio, tau, rate, seconds) }
    Heard.new(samples, rate)
  end

  def strike(samples, start, hertz, tau, rate, seconds)
    harmonics = (1..).step(2).take_while { |harmonic| harmonic * hertz < 8_000 }
    first = (start * rate).round
    (seconds * rate).round.times do |at|
      wave = harmonics.sum { |harmonic| Math.sin(2 * Math::PI * harmonic * hertz * at / rate) / harmonic }
      samples[first + at] += (wave * 6_000 * Math.exp(-at.fdiv(rate) / tau)).round
    end
  end

  # Without +spectrum:+ a voice held 24 dB under short notes is heard by the starts it moves: the
  # loudness of a note rising over it places each note's start, and a voice that is missing, added
  # or late changes which of those are heard.
  def test_a_quiet_voice_held_under_short_notes_is_missed_added_or_late
    tune = Array.new(8) { |at| Note.new(start: 0.1 + (at * 0.15), length: 0.075, hertz: [440.0, 554.37, 659.26, 880.0][at % 4]) }
    voice = ->(start) { Note.new(start: start, length: 1.3 - start, hertz: 247.0, volume: 0.75) }

    assert_difference :extra_note, heard(tune), heard(tune + [voice.call(0.1)])
    assert_difference :missing_note, heard(tune + [voice.call(0.1)]), heard(tune)
    assert_difference :missing_note, heard(tune + [voice.call(0.1333)]), heard(tune + [voice.call(0.1)])
  end

  # A note that fades and is then held, where the answer stops, has not died away: it sounds on.
  def test_a_note_that_fades_and_is_then_held_does_not_match
    faded = faded_note(under_db: 31, held: 0.0)
    held = faded_note(under_db: 31, held: 0.3)

    assert_difference :offset, faded, held
    assert_difference :loudness, faded, held, spectrum: true
  end

  # A square wave falling +under_db+ over a quarter of a second, then held there for +held+
  # seconds, after a loud note that sets what silence is.
  def faded_note(under_db:, held:)
    loud = heard([Note.new(start: 0.0, length: 0.3)]).samples
    samples = loud + Array.new((1.0 * 44_100).round, 0)
    (0...((0.25 + held) * 44_100).round).each do |at|
      level = 10**(-[at / (0.25 * 44_100), 1.0].min * under_db / 20.0)
      samples[(0.6 * 44_100).round + at] += (6_000 * level * (((330.0 * at / 44_100) % 1.0) < 0.5 ? 1 : -1)).round
    end
    Heard.new(samples, 44_100)
  end

  # How far a note has fallen under its loudest when it is near its end decides whether it has an
  # edge to hold to: at 17 dB it has, and the other recording ending 10 ms later is a note that ends
  # late.
  def test_a_note_ending_before_it_has_died_away_is_held_to_its_end_with_the_spectrum_read
    faded = faded_note(under_db: 17, held: 0.0)

    assert_difference :offset, faded, faded_note(under_db: 17, held: 0.01), spectrum: true
  end

  # One band of a third of an octave 8 dB over, where no note of the sound is, is a small part of
  # the average over every band: it is heard by itself (BAND_APART_DB), so long as it is near the
  # loudest band (BAND_APART_RANGE_DB).
  def test_one_band_apart_is_a_difference_with_the_spectrum_read
    assert_difference :tone, note_with_a_sine(under_db: 20), note_with_a_sine(under_db: 12), spectrum: true
    assert_match_of(note_with_a_sine(under_db: 20), note_with_a_sine(under_db: 16), spectrum: true)
  end

  # A band is read by itself down to 25 dB under the loudest and no further: a difference of 8 dB
  # from 19 dB under it is heard, and one of 12 dB from 23 dB under, which leaves only the step from
  # there to the floor, is not.
  def test_a_band_is_held_by_itself_so_far_under_the_loudest_with_the_spectrum_read
    assert_difference :tone, note_with_a_sine(under_db: 17), note_with_a_sine(under_db: 25), spectrum: true
    assert_match_of(note_with_a_sine(under_db: 20), note_with_a_sine(under_db: 32), spectrum: true)
  end

  # A square note and a sine at 1800 Hz, a band no harmonic of the note is in, +under_db+ under the
  # note's own level.
  def note_with_a_sine(under_db:)
    made = heard([Note.new(start: 0.1, length: 1.0)])
    amplitude = 6_000 * (10**(-under_db / 20.0))
    (4_410...48_510).each { |at| made.samples[at] += (amplitude * Math.sin(2 * Math::PI * 1800.0 * at / 44_100)).round }
    made
  end

  # A note struck over a held voice 4 dB under it rises too little to start a note in one recording,
  # and well over the limit where the voice is 10 dB under: that is no doubt, and no rise in the one
  # answers the other's start.
  def test_a_start_the_other_recording_does_not_nearly_have_is_a_difference_with_the_spectrum_read
    struck = lambda do |under_db|
      heard([Note.new(start: 0.1, length: 1.0, hertz: 247.0, volume: 12 * (10**(-under_db / 20.0))),
             Note.new(start: 0.5, length: 0.3, volume: 12)])
    end

    assert_difference :extra_note, struck.call(4), struck.call(10), spectrum: true
  end

  # A square wave from 0.1 s to 0.6 s that changes pitch at +change+, its phase unbroken.
  def changing(first_hertz, second_hertz, change)
    samples = Array.new(35_280, 0)
    turns = 0.0
    4_410.upto(26_459) do |at|
      turns += (at < change * 44_100 ? first_hertz : second_hertz) / 44_100.0
      samples[at] = (turns % 1.0) < 0.5 ? 6_000 : -6_000
    end
    Heard.new(samples, 44_100)
  end

  # A noise window can be read to a low pitch by chance, which is no note's.
  def test_a_noise_read_low_by_chance_is_no_low_note
    silence = Array.new(4_410, 0)
    [700, 1_000].each do |step_hz|
      noise = hiss_samples(step_hz, 44_100)
      first, second = [noise, noise.rotate(137)].map { |cut| Heard.new(silence + cut + silence, 44_100) }

      assert_match_of(first, second, hiss: true)
    end
  end

  # The same noise where no caller says it is one: a mix with a drum in it. A slow noise matches
  # itself loosely by chance, at a pitch no note has, in one recording and not the other.
  def test_a_noise_not_said_to_be_one_is_not_held_to_a_pitch_read_by_chance
    silence = Array.new(4_410, 0)
    [[700, 22_050], [1_000, 22_050], [1_000, 1_764], [2_000, 1_764], [700, 3_528]].each do |step_hz, length|
      noise = hiss_samples(step_hz, 44_100)
      first, second = [noise, noise.rotate(137)].map { |cut| Heard.new(silence + cut.first(length) + silence, 44_100) }
      result = SoundMatch.compare(first, second)

      refute_includes result.differences.map(&:kind), :pitch, "#{step_hz} steps a second, #{length} samples: #{result.report}"
    end
  end

  # Notes sounding together have no one pitch. A window of them can read the pitch they would all
  # be harmonics of, far under each, in one recording and one of the notes in the other.
  def test_a_chord_whose_voices_start_a_little_apart_matches
    [[130.813, 164.814], [261.626, 329.628], [329.628, 391.995, 164.814]].each do |keys|
      [0.0002, 0.0005, 0.001, 0.002].product([0.6, 0.1]).each do |late, length|
        result = SoundMatch.compare(chord(keys, length: length), chord(keys, late: late, length: length))

        # A square wave's end is read by its last edge, which a voice moved in time puts elsewhere.
        assert_empty result.differences.map(&:kind) - [:offset], "#{keys} #{late}: #{result.report}"
      end
    end
  end

  def chord(keys, late: 0.0, length: 0.6)
    heard(keys.each_with_index.map { |hertz, at| Note.new(start: 0.10 + (at.zero? ? 0.0 : late / at), length: length, hertz: hertz) })
  end

  # A fifth can be read at the pitch an octave under its low note, where nothing sounds. There is no
  # note there to read a tone of.
  def test_a_chord_read_where_neither_note_sounds_has_no_tone_read_there
    fifth = ->(late) { heard([130.813, 196.0].each_with_index.map { |hertz, at| Note.new(start: 0.10 + (at * late), length: 0.6, hertz: hertz, eighths: 2) }) }

    [0.0002, 0.0005, 0.001, 0.002].each do |late|
      assert_empty SoundMatch.compare(fifth.call(0.0), fifth.call(late)).differences.map(&:kind) - [:offset], "#{late} s"
    end
  end

  # A held low note under a quiet high one repeats nearly as well as alone, so it is still read.
  def test_a_low_note_under_a_quiet_one_an_octave_or_a_semitone_off_does_not_match
    under = ->(hertz) { heard(held(hertz, volume: 15) + held(391.995, volume: 1)) }

    assert_difference :pitch, under.call(C2), under.call(C_SHARP_2)
    assert_difference :pitch, under.call(C2), under.call(C3)
    assert_difference :pitch, under.call(C3), under.call(C2)
  end

  # --- A low note that moves ---
  #
  # A window it changes, wobbles or slides in has no one pitch to be read whole.

  def test_a_low_walking_bass_matches
    keys = [65.406, 82.407, 97.999, 110.0, 130.813, 110.0, 97.999, 82.407]
    line = lambda do |length, late|
      keys.each_with_index.map { |hertz, at| Note.new(start: 0.10 + (at * length) + (at.zero? ? 0.0 : late), length: length, hertz: hertz) }
    end

    [0.25, 0.1].product([0.0005, 0.001, 0.002]).each { |length, late| assert_match_of(heard(line.call(length, 0.0)), heard(line.call(length, late))) }
  end

  def test_a_low_wobble_matches
    wobble = lambda do |hertz, semitones, frames, late|
      heard(Array.new(36 / frames) do |step|
        Note.new(start: 0.10 + (step * frames * FRAME) + (step.zero? ? 0.0 : late), length: frames * FRAME, eighths: 2,
                 hertz: hertz * (2**((step.odd? ? 0.0 : semitones) / 12.0)))
      end)
    end

    [[49.0, 0.5, 3], [73.4, 0.5, 4], [43.65, 1.0, 3], [65.4, 1.0, 2]].each do |hertz, semitones, frames|
      [0.001, 0.002].each { |late| assert_match_of(wobble.call(hertz, semitones, frames, 0.0), wobble.call(hertz, semitones, frames, late)) }
    end
  end

  def test_a_low_slide_matches
    [[82.4, 58.27], [43.65, 29.0], [87.3, 43.65], [61.7, 30.9]].each do |from, to|
      slide = ->(late) { heard([Note.new(start: 0.10 + late, length: 0.5, hertz: from, to_hertz: to, eighths: 1)]) }

      [0.001, 0.002].each { |late| assert_match_of(slide.call(0.0), slide.call(late)) }
    end
  end

  # --- A note standing alone, too short for a window ---
  #
  # The windows are counted from the start of the recording, and one is compared only where the
  # note sounds all through it. A note under about 90 ms can fall so that none does, so each is
  # tried at eight places against them.

  SHORT_NOTE_SECONDS = [0.02, 0.04, 0.06, 0.08].freeze

  def placements = (0...8).map { |eighth| 0.10 + (eighth * SoundMatch::WINDOW_SECONDS / 8) }

  def short_note(start, length, hertz: 440.0, **shape) = heard([Note.new(start: start, length: length, hertz: hertz, **shape)])

  # The places +length+ long at which a note given +shape+ is not found a difference of +kind+.
  def missed_placements(kind, length, **shape)
    placements.reject do |start|
      result = SoundMatch.compare(short_note(start, length), short_note(start, length, **shape))
      result.differences.any? { |difference| difference.kind == kind }
    end
  end

  SHORT_NOTE_SECONDS.each do |length|
    milliseconds = (length * 1000).round

    define_method(:"test_a_note_of_#{milliseconds}_ms_a_semitone_off_does_not_match") do
      assert_empty missed_placements(:pitch, length, hertz: 440.0 * (2**(1 / 12.0)))
    end

    define_method(:"test_a_note_of_#{milliseconds}_ms_3_decibels_off_does_not_match") do
      assert_empty missed_placements(:loudness, length, volume: 12 * (10**(3 / 20.0)))
    end

    define_method(:"test_the_same_note_of_#{milliseconds}_ms_matches_wherever_it_falls") do
      placements.each do |start|
        assert_match_of(short_note(start, length), short_note(start, length))
        assert_match_of(short_note(start, length), heard([Note.new(start: start, length: length)], shift: FRAME / 10))
        assert_match_of(short_note(start, length), heard([Note.new(start: start, length: length)], rate: 48_000),
                        harmonics_to_hz: 3500.0)
      end
    end
  end

  # A short note's pitch is read less exactly, so it may be further off: at 440 Hz, 15 cents in a
  # stretch of 20 ms and 11 in one of 40 ms (NoteStretch#reading_error_cents, once for each side).
  # A little past that is still a difference.
  { 20 => 22, 40 => 17 }.each do |milliseconds, cents|
    define_method(:"test_a_note_of_#{milliseconds}_ms_over_its_pitch_limit_does_not_match") do
      assert_empty missed_placements(:pitch, milliseconds / 1000.0, hertz: 440.0 * (2**(cents / 1200.0)))
    end
  end

  # A quarter of each wave high where half is asked is 1.25 dB quieter, under the limit: only the
  # tone tells.
  def test_a_short_note_of_another_tone_does_not_match
    assert_empty missed_placements(:tone, 0.02, eighths: 2)
  end

  # What a short note is too short for is listed, and not passed over: its pitch, where the stretch
  # holds under two waves, and its tone, where it holds under four.
  def test_what_a_short_note_is_too_short_to_read_is_listed_as_not_compared
    { 65.4 => :no_pitch, 131.0 => :short_tone }.each do |hertz, why|
      note = short_note(0.10, 0.02, hertz: hertz)
      result = SoundMatch.compare(note, note)

      assert_equal [why], result.not_compared.map(&:why), "#{hertz} Hz"
      assert_match(/Not compared: /, result.report)
    end
  end

  # --- A low note too short to be read beside ---
  #
  # A window lies wholly inside it, and no room is left to read the windows either side.

  [4, 5, 6].each do |frames|
    define_method(:"test_a_low_note_of_#{frames}_frames_an_octave_or_a_semitone_off_does_not_match") do
      length = frames * FRAME
      missed = placements.flat_map do |start|
        right = tailed(start, length, hertz: C2)
        [C_SHARP_2, C3].filter_map do |wrong|
          result = SoundMatch.compare(right, tailed(start, length, hertz: wrong))
          [start.round(4), wrong] unless result.differences.any? { |difference| difference.kind == :pitch }
        end
      end

      assert_empty missed
    end

    define_method(:"test_a_low_note_of_#{frames}_frames_matches_itself_a_little_late") do
      placements.each { |start| assert_match_of(tailed(start, frames * FRAME, hertz: C2), tailed(start + 0.001, frames * FRAME, hertz: C2)) }
    end
  end

  # --- A short note with a tail ---
  #
  # An emulator's sound goes through a filter that takes off a level that does not change, so a
  # note of a chip, which swings from nothing up, leaves a tail that dies over some 40 ms. A window
  # holding the end of a short note and its tail is sounding all through, and is not a reading of
  # the note.

  def tailed(start, length, hertz: 440.0, volume: 12, rate: 44_100)
    keep = Math.exp(-1.0 / (rate * TAIL_SECONDS))
    held = last = turns = 0.0
    Heard.new(Array.new((rate * 0.5).to_i) do |at|
      seconds = at.fdiv(rate)
      value = 0.0
      if seconds >= start && seconds < start + length
        turns += hertz / rate
        value = (turns % 1.0) < 0.5 ? volume * 800.0 : 0.0
      end
      held = keep * (held + value - last)
      last = value
      held.round
    end, rate)
  end

  [2, 3, 4].each do |frames|
    define_method(:"test_a_note_of_#{frames}_frames_with_a_tail_an_octave_or_3_decibels_off_does_not_match") do
      length = frames * FRAME
      missed = placements.flat_map do |start|
        right = tailed(start, length)
        { pitch: tailed(start, length, hertz: 880.0), loudness: tailed(start, length, volume: 12 * (10**(-3 / 20.0))) }.filter_map do |kind, wrong|
          [start.round(4), kind] unless SoundMatch.compare(right, wrong).differences.any? { |difference| difference.kind == kind }
        end
      end

      assert_empty missed
    end
  end

  # Its tail has no pitch, which is nothing of the note's that was not read.
  def test_a_short_note_with_a_tail_lists_nothing
    [0.051, 0.06, 0.07, 0.1].each do |length|
      placements.each do |start|
        result = SoundMatch.compare(tailed(start, length), tailed(start, length))

        assert_empty result.not_compared.map(&:why), "#{length} s from #{start.round(4)}: #{result.report}"
      end
    end
  end

  # --- A short note that dies away ---
  #
  # A fading wave is read further off than a steady one, by where its wave falls in the stretch.

  def dying(hertz, seconds, phase, shape: ->(turn) { Math.sin(2 * Math::PI * turn) })
    silence = Array.new(4_800, 0)
    length = (seconds * 48_000).round
    wave = Array.new(length) { |at| (9_000 * (1 - (0.8 * at / length)) * shape.call((phase + (at * hertz / 48_000.0)) % 1.0)).round }
    Heard.new(silence + wave + silence + silence, 48_000)
  end

  def test_a_short_fading_note_matches_wherever_its_wave_starts
    triangle = ->(turn) { turn < 0.5 ? (4 * turn) - 1 : 3 - (4 * turn) }
    sine = ->(turn) { Math.sin(2 * Math::PI * turn) }
    wrong = [[110.0, 0.02], [110.0, 0.034], [262.0, 0.01], [262.0, 0.02], [440.0, 0.034]].product([triangle, sine]).flat_map do |(hertz, seconds), shape|
      (0...16).filter_map do |step|
        result = SoundMatch.compare(dying(hertz, seconds, 0.0, shape: shape), dying(hertz, seconds, step / 16.0, shape: shape))
        [hertz, seconds, step] if result.differences.any? { |difference| difference.kind == :pitch }
      end
    end

    assert_empty wrong
  end

  # Where the wave is not long against the stretch, the fade moves a reading by little.
  def test_a_short_fading_note_a_semitone_off_does_not_match
    [[440.0, 0.02], [262.0, 0.034]].each do |hertz, seconds|
      assert_difference :pitch, dying(hertz, seconds, 0.0), dying(hertz * (2**(1 / 12.0)), seconds, 0.0)
    end
  end

  # --- Two silences ---
  #
  # Nothing was compared, so two silent recordings are not alike, unless a caller says that silence
  # is what both are to be (+silent_below_db:+).

  # A second of one level, which is silence whatever the level is.
  def silence(level = 0) = Heard.new(Array.new(44_100, level), 44_100)

  def test_two_silent_recordings_are_a_difference
    [[silence, silence], [silence(400), silence(-900)]].each do |first, second|
      result = SoundMatch.compare(first, second)

      assert_equal [:never_heard], result.differences.map(&:kind)
      assert_equal 0, result.windows, "a silent window was counted as compared"
      assert_match(/neither has a note/, result.report)
    end
  end

  def test_two_silent_recordings_match_where_silence_is_asked_for
    assert_match_of(silence, silence, silent_below_db: -60.0)
  end

  def test_a_note_against_silence_counts_no_window
    result = SoundMatch.compare(heard(held(440.0)), silence)

    assert_includes result.differences.map(&:kind), :missing_note
    assert_equal 0, result.windows
  end

  # --- What no pitch can be read from ---
  #
  # A wave of under four and a half samples is read too roughly to tell a semitone, and a noise has
  # no pitch at all. Neither is passed over without a word.

  def sine(hertz, seconds)
    silence = Array.new(4_800, 0)
    wave = Array.new((seconds * 48_000).round) { |at| (6_000 * Math.sin(2 * Math::PI * at * hertz / 48_000.0)).round }
    Heard.new(silence + wave + silence + silence, 48_000)
  end

  # The pitch of a window that moves is followed by readings of half a window, which read nothing
  # of a note this low: such a window is compared by no pitch at all, and says so.
  def test_a_followed_window_that_compares_no_pitch_is_listed_as_not_compared
    wobble = lambda do |hertz|
      heard(Array.new(18) do |step|
        Note.new(start: 0.10 + (step * 2 * FRAME), length: 2 * FRAME, eighths: 2, hertz: hertz * (2**((step.odd? ? 0.0 : 1.0) / 12.0)))
      end)
    end

    assert_includes SoundMatch.compare(wobble.call(C2), wobble.call(C3)).not_compared.map(&:why), :no_pitch
    assert_empty SoundMatch.compare(wobble.call(440.0), wobble.call(440.0)).not_compared
  end

  def test_a_note_too_high_to_read_is_listed_as_not_compared
    [0.3, 0.04].each do |seconds|
      result = SoundMatch.compare(sine(12_000, seconds), sine(12_000 * (2**(1 / 12.0)), seconds))

      assert_equal [:no_pitch], result.not_compared.map(&:why), "#{seconds} s"
      assert_match(/Not compared: the pitch at .*a note too high .*listen to both sounds/, result.report)
    end
  end

  # One line for the whole of it, not one for each window.
  def test_a_noise_not_said_to_be_one_is_listed_once_as_not_compared
    silence = Array.new(4_410, 0)
    noise = Heard.new(silence + hiss_samples(8_000, 44_100) + silence, 44_100)
    result = SoundMatch.compare(noise, noise)

    assert_equal [:no_pitch], result.not_compared.map(&:why)
    assert_operator result.not_compared.first.seconds, :>, SoundMatch::WINDOW_SECONDS * 2
  end

  def test_a_note_whose_pitch_is_read_lists_nothing
    note = heard(held(440.0))

    assert_empty SoundMatch.compare(note, note).not_compared
  end

  # --- A voice that plays recordings (+recorded:+) ---

  def test_a_recording_played_a_quarter_tone_low_fails_naming_the_cents
    assert_transposed 50, recorded(three_of_a_recording), recorded(three_of_a_recording(cents: -50))
  end

  # Played slower, as a recording given to the sound chip at the wrong rate is: lower, and longer.
  def test_a_recording_played_at_a_rate_a_quarter_tone_slow_fails_naming_the_cents
    assert_transposed 50, recorded(three_of_a_recording), recorded(three_of_a_recording(slow_cents: 50))
  end

  def test_a_recording_three_semitones_low_fails_naming_the_cents
    assert_transposed 300, recorded(three_of_a_recording), recorded(three_of_a_recording(cents: -300))
  end

  def test_a_recording_an_octave_low_fails_naming_the_cents
    assert_transposed 1200, recorded(three_of_a_recording), recorded(three_of_a_recording(cents: -1200))
  end

  def test_a_recording_of_noise_played_a_quarter_tone_low_fails_naming_the_cents
    assert_transposed 50, recorded(three_of_a_recording(pulse: false)), recorded(three_of_a_recording(pulse: false, cents: -50))
  end

  def test_the_same_recording_at_another_output_rate_is_at_the_same_pitch
    assert_match_of recorded(three_of_a_recording), recorded(three_of_a_recording, rate: 22_050), recorded: true
  end

  def test_the_same_recording_at_another_volume_is_at_the_same_pitch
    assert_match_of recorded(three_of_a_recording), recorded(three_of_a_recording, volume: 0.5), recorded: true, gain_db: -6.02
  end

  def test_the_same_recording_cut_off_early_is_at_the_same_pitch
    whole = recorded(three_of_a_recording)
    cut = recorded(three_of_a_recording(length: 0.2))

    assert_match_of cut, cut, recorded: true
    refute_includes SoundMatch.compare(whole, cut, recorded: true).differences.map(&:kind), :transposed
  end

  def test_the_same_looped_recording_is_at_the_same_pitch
    looped = recorded(three_of_a_recording(length: 1.2, start_apart: 1.5))
    again = recorded(three_of_a_recording(length: 1.2, start_apart: 1.5), rate: 22_050)

    assert_match_of looped, again, recorded: true
  end

  # A recording too short to read a pitch from is listed with where it is, and passes as nothing.
  def test_a_recording_too_short_to_read_is_listed_as_not_compared
    short = recorded(three_of_a_recording(length: 0.05))
    result = SoundMatch.compare(short, short, recorded: true)

    assert_predicate result, :match?, result.report
    assert_equal 0, result.judged
    assert_equal 3, result.not_compared.size
    assert_in_delta 0.1, result.not_compared.first.at, 0.02
    assert_match(/Not compared: the sound at 0\.\d+ s is too short/, result.report)
    refute_match(/same pitch/, result.report)
  end

  def test_the_report_of_recordings_that_pass_says_the_pitch_is_the_same
    result = SoundMatch.compare(recorded(three_of_a_recording), recorded(three_of_a_recording), recorded: true)

    assert_equal 3, result.judged
    assert_match "at the same pitch", result.report
    refute_match(/same recording/, result.report)
  end

  # A recording that sounds as the comparison starts has no start to be matched at, and is judged
  # from the start of what both hold.
  def test_a_recording_sounding_at_the_start_is_judged
    ours = recorded(cut_in_then_whole(a_recording))
    low = recorded(cut_in_then_whole(a_recording(cents: -300)))
    low_at_start_only = recorded(cut_in_then_whole(a_recording(cents: -300), then_whole: a_recording))

    assert_equal 2, SoundMatch.compare(ours, ours, recorded: true).judged
    assert_includes SoundMatch.compare(ours, low, recorded: true).differences.map(&:kind), :transposed
    found = SoundMatch.compare(ours, low_at_start_only, recorded: true).differences.select { _1.kind == :transposed }

    assert_equal [true], found.map { _1.at < 0.067 }
  end

  # The second starts late in full, so its note ends late too: both ends of it are brought back.
  def test_a_short_recording_low_and_late_is_still_judged
    ours = recorded(once(a_recording(length: 0.16), at: 0.1))
    low = recorded(once(a_recording(length: 0.16, cents: -300), at: 0.164))
    result = SoundMatch.compare(ours, low, recorded: true)

    assert_equal 1, result.judged, result.report
    assert_includes result.differences.map(&:kind), :transposed, result.report
  end

  # The click a console makes as its sound switches on is in both recordings, and passed over,
  # saying so; a click in one of the two alone is a note the other does not have.
  def test_a_power_on_click_in_one_recording_alone_is_a_difference
    one = a_recording(length: 0.3)
    quiet = recorded(once(one, at: 0.4))
    clicked = recorded(struck_at_start(once(one, at: 0.4), peak: 200))
    both = SoundMatch.compare(clicked, clicked, recorded: true, power_on_click: true)

    assert_predicate both, :match?, both.report
    assert_includes both.not_compared.map(&:why), :power_on_click
    # A click a fiftieth of a second in, in one alone.
    click = a_recording(length: 0.008)
    alone = recorded(once(one, at: 0.4).tap { |samples| click.each_with_index { |value, i| samples[i + 882] = value } })

    refute_predicate SoundMatch.compare(quiet, alone, recorded: true, power_on_click: true), :match?
    refute_predicate SoundMatch.compare(alone, quiet, recorded: true, power_on_click: true), :match?
  end

  # A drum struck as the run begins dies away as the click does, and is far louder than it: it is a
  # note, and the two are lined up by it.
  def test_a_sound_far_louder_than_the_click_at_power_on_is_a_note
    one = a_recording(length: 0.3)
    ours = recorded(struck_at_start(once(one, at: 0.5), peak: 12_000))
    late = recorded(struck_at_start(once(one, at: 0.52), peak: 12_000))
    result = SoundMatch.compare(ours, late, recorded: true, power_on_click: true, max_lag_seconds: 0.03)

    assert_includes result.differences.map(&:kind), :onset, result.report
    refute_includes result.not_compared.map(&:why), :power_on_click
  end

  # A note the chip's noise generator plays is no recording, so its pitch is not read: it is listed.
  def test_a_note_the_noise_generator_plays_is_listed_and_not_judged
    ours = recorded(three_of_a_recording)
    flat = recorded(three_of_a_recording(cents: -300))
    result = SoundMatch.compare(ours, flat, recorded: true, generated: [[[0.7, 0.8]], []])

    assert_equal [:noise_generator], result.not_compared.map(&:why)
    assert_equal 2, result.judged
    assert_equal 2, result.differences.count { _1.kind == :transposed }, result.report
    assert_match(/noise generator/, result.report)
  end

  private

  # A square struck, stepped down 8 dB after TAIL_STEP seconds and silenced as long after, and then
  # the same again +gap+ seconds after the first falls silent; +volumes+ are each one's, of 15. The
  # wave runs from nought up, as a sound chip's square does, and the recording passes no steady
  # level (a one-pole high-pass), so each note leaves a tail that dies away.
  def struck_over_tail(gap, volumes, tail: TAIL_SECONDS, rate: 44_100)
    first = 0.3
    second = first + (2 * TAIL_STEP) + gap
    notes = [first, second].zip(volumes)
    keep = tail ? Math.exp(-1.0 / (rate * tail)) : 0.0
    held = last = 0.0
    samples = Array.new(((second + 0.3) * rate).to_i) do |i|
      seconds = i.fdiv(rate)
      start, volume = notes.reverse_each.find { |at, _| at <= seconds }
      value = 0.0
      if start && seconds - start < 2 * TAIL_STEP && ((seconds - start) * 990) % 1 < 0.5
        value = volume * 800 * (seconds - start < TAIL_STEP ? 1.0 : 0.4)
      end
      held = tail ? keep * (held + value - last) : value
      last = value
      held.round
    end
    Heard.new(samples, rate)
  end

  # A recording of +notes+ at +rate+, +shift+ seconds late.
  def heard(notes, rate: 44_100, shift: 0.0)
    total = ((notes.map { |note| note.start + note.length }.max + 0.2 + shift) * rate).round
    samples = Array.new(total, 0)
    notes.each { |note| render(samples, note, rate, shift) }
    Heard.new(samples, rate)
  end

  def render(samples, note, rate, shift)
    first = ((note.start + shift) * rate).round
    length = (note.length * rate).round
    turns = 0.0
    length.times do |at|
      seconds = at.fdiv(rate)
      hertz = note.to_hertz ? note.hertz + ((note.to_hertz - note.hertz) * seconds / note.length) : note.hertz
      turns += hertz / rate
      volume = note.fade_every ? [note.volume - (seconds / note.fade_every).floor, note.floor].max : note.volume
      amplitude = volume * 1092
      high = ((turns % 1.0) * 8) < note.eighths
      samples[first + at] += high ? amplitude * (8 - note.eighths) / 8 : -amplitude * note.eighths / 8
    end
  end

  # A stretch of a made voice: a pulse and breath through three resonators, or the breath alone
  # (+pulse:+ false), which has no one pitch for a window to read, as many recordings have none.
  # +cents+ moves every frequency and keeps the length; +slow_cents+ plays the same thing slower,
  # lower and longer; +length+ cuts it, or holds it longer. Made at 44,100 samples a second, its
  # loudest at 12,000.
  def a_recording(cents: 0, slow_cents: 0, length: 0.35, pulse: true)
    rate = 44_100
    times = 2.0**(cents / 1200.0)
    slow = 2.0**(-slow_cents / 1200.0)
    seconds = length / slow
    noise = Random.new(7)
    breath = Array.new(16_384) { (noise.rand * 2) - 1 }
    formants = [730.0, 1190.0, 2640.0]
    states = formants.map { [0.0, 0.0] }
    phase = 0.0
    made = Array.new((seconds * rate).round) do |i|
      at = i.fdiv(rate)
      phase += 150.0 * times * slow / rate
      source = 0.35 * breath[(at * slow * times * 26_758).floor % breath.size]
      source += (phase % 1.0) < 0.12 ? 1.0 : -0.12 if pulse
      sum = 0.0
      formants.each_with_index do |hz, n|
        r = Math.exp(-Math::PI * 120.0 * times * slow / rate)
        a = 2 * r * Math.cos(2 * Math::PI * hz * times * slow / rate)
        first, second = states[n]
        value = (source * (1 - r)) + (a * first) - (r * r * second)
        states[n] = [value, first]
        sum += value / (n + 1)
      end
      sum * [at / 0.02, 1.0, (seconds - at) / 0.03].min
    end
    loudest = made.map(&:abs).max
    made.map { _1 * 12_000 / loudest }
  end

  # Three of them, struck +start_apart+ seconds apart from 0.1 s.
  def three_of_a_recording(start_apart: 0.6, **shape)
    one = a_recording(**shape)
    starts = [0, 1, 2].map { ((0.1 + (_1 * start_apart)) * 44_100).round }
    samples = Array.new(starts.last + one.size + 8_820, 0.0)
    starts.each { |from| one.each_with_index { |value, i| samples[from + i] = value } }
    samples
  end

  # +one+ cut in at its 2,000th sample from the very start, and then a whole one.
  def cut_in_then_whole(one, then_whole: one)
    samples = once(then_whole, at: 0.5)
    one.drop(2000).each_with_index { |value, i| samples[i] = value }
    samples
  end

  # +one+ struck +at+ seconds into half a second and more of silence.
  def once(one, at:)
    from = (at * 44_100).round
    samples = Array.new(from + one.size + 8_820, 0.0)
    one.each_with_index { |value, i| samples[from + i] = value }
    samples
  end

  # +samples+ with a sound of 8 ms at its very start, its loudest sample +peak+.
  def struck_at_start(samples, peak:)
    click = a_recording(length: 0.008)
    loudest = click.map(&:abs).max
    click.each_with_index { |value, i| samples[i] = value * peak / loudest }
    samples
  end

  # +samples+ (made at 44,100 a second) as an output at +rate+ and +volume+ hands them over.
  def recorded(samples, rate: 44_100, volume: 1.0)
    out = Array.new((samples.size * rate / 44_100.0).floor) do |i|
      at = i * 44_100.0 / rate
      low = at.floor
      high = samples[low + 1] || samples[low]
      ((samples[low] + ((high - samples[low]) * (at - low))) * volume).round
    end
    Heard.new(out, rate)
  end

  def assert_transposed(cents, first, second)
    result = SoundMatch.compare(first, second, recorded: true)
    found = result.differences.select { _1.kind == :transposed }

    assert_equal 3, found.size, "every one of the three: #{result.report}"
    found.each { assert_in_delta cents, _1.got, cents * 0.06 + 12 }
    assert_match(/cents under the first/, SoundMatch.describe(found.first))
  end

  # Half a second of a shift register's hiss stepping +step_hz+ times a second, held between steps.
  def hiss_samples(step_hz, rate)
    row = 0x7FFF
    held = 0
    carry = 0.0
    Array.new(rate / 2) do
      carry += step_hz.fdiv(rate)
      while carry >= 1.0
        carry -= 1.0
        fell = row & 1
        row >>= 1
        row ^= 0x6000 if fell == 1
        held = fell
      end
      held == 1 ? 6000 : -6000
    end
  end

  def assert_match_of(first, second, **allowances)
    result = SoundMatch.compare(first, second, **allowances)

    assert_predicate result, :match?, result.report
  end

  def assert_difference(kind, first, second, **allowances)
    result = SoundMatch.compare(first, second, **allowances)

    refute_predicate result, :match?, "the two matched"
    assert_includes result.differences.map(&:kind), kind, result.report
  end
end
