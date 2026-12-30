# frozen_string_literal: true

require "test_helper"

# A recording held to a recording of the original (Testing::HeardAlike#assert_sounds_like), on
# recordings made here whose differences are known: a reference of sixteen bits at 44,100 a second,
# and ours made from the same notes at 22,050 a second and eight bits, as a port's cartridge plays a
# rendered song, then changed one way at a time.
#
# The notes are band-limited square waves (their odd harmonics up to HARMONICS_BELOW_HZ, each a
# third, a fifth ... as loud), so a recording at either rate holds the same sound and none folds
# back.
class TestAssertSoundsLike < Minitest::Test
  include VBlank::Testing::HeardAlike

  SoundRecording = VBlank::Diagnostics::SoundRecording

  # One square note: when it starts and how long it lasts in seconds, its pitch and how loud it is
  # beside the loudest.
  Note = Data.define(:start, :length, :hertz, :level) do
    def initialize(start:, length:, hertz:, level: 1.0) = super
  end

  HARMONICS_BELOW_HZ = 8000
  SWING = 9000
  FRAME = 1 / 60.0

  # Two notes and the rests after them, twice.
  TUNE = [Note.new(start: 0.0, length: 0.3, hertz: 440.0), Note.new(start: 0.5, length: 0.3, hertz: 660.0),
          Note.new(start: 1.0, length: 0.3, hertz: 440.0), Note.new(start: 1.5, length: 0.3, hertz: 660.0)].freeze

  # --- what passes ---

  def test_the_same_notes_at_a_lower_rate_and_eight_bits_are_heard_alike
    assert_sounds_like ours(TUNE), reference
  end

  def test_a_silent_start_is_passed_over
    assert_sounds_like ours(TUNE, lead: 0.5), reference
  end

  # A console whose mixer is a known amount under the reference names that one gain.
  def test_a_game_names_the_one_gain_its_console_is_known_to_differ_by
    assert_sounds_like ours(TUNE, gain: 0.5), reference, gain_db: 6.02
  end

  # --- the volume ---

  def test_a_whole_sound_at_half_the_volume_is_a_difference_of_loudness
    assert_heard_apart "the loudness is", ours(TUNE, gain: 0.5)
  end

  def test_a_whole_sound_2_decibels_quieter_is_a_difference_unless_it_is_named
    quieter = ours(TUNE, gain: 0.8)

    assert_heard_apart "the loudness is", quieter
    assert_sounds_like quieter, reference, gain_db: 1.94
  end

  def test_the_gain_named_is_the_only_one_that_passes
    [1.0, 0.35, 0.7].each { |gain| assert_heard_apart "the loudness is", ours(TUNE, gain: gain), gain_db: 6.02 }
  end

  def test_a_second_half_quieter_is_a_difference_from_where_it_begins
    message = assert_heard_apart "the loudness is", ours(changed(TUNE, 2 => { level: 0.4 }, 3 => { level: 0.4 }))

    assert_match(/At 1\.0\d\d s from the first sound, the loudness/, message)
  end

  def test_one_note_6_decibels_quiet_is_a_difference
    assert_heard_apart "the loudness is", ours(changed(TUNE, 1 => { level: 0.5 }))
  end

  # --- the notes ---

  def test_a_wrong_note_is_a_difference_of_pitch_from_where_it_begins
    message = assert_heard_apart "the pitch is", ours(changed(TUNE, 1 => { hertz: 990.0 }, 3 => { hertz: 990.0 }))

    assert_match(/At 0\.5\d\d s from the first sound, the pitch/, message)
  end

  def test_a_note_a_semitone_off_is_a_difference
    assert_heard_apart "the pitch is", ours(changed(TUNE, 1 => { hertz: 660.0 * (2**(1 / 12.0)) }))
  end

  def test_a_note_35_cents_off_is_a_difference
    assert_heard_apart "the pitch is", ours(changed(TUNE, 1 => { hertz: 660.0 * (2**(35 / 1200.0)) }))
  end

  def test_a_note_cut_50_ms_short_is_a_difference
    assert_heard_apart "a note ends", ours(changed(TUNE, 1 => { length: 0.25 }))
    assert_heard_apart "a note ends", ours(changed(TUNE, 0 => { length: 0.25 }))
  end

  def test_a_note_a_frame_late_is_a_difference_timed_from_the_first_sound
    message = assert_heard_apart "a note starts", ours(changed(TUNE, 1 => { start: 0.5 + FRAME }))

    assert_match(/a note starts 516\.\d ms in the first and 500\.\d ms in the second/, message)
  end

  # --- what is mixed over the notes ---

  def test_hiss_is_a_difference_down_to_the_measure_of_silence
    [2000, 150].each { |noise| assert_heard_apart "the loudness is", ours(TUNE, rate: 22_050, bits: 16, noise: noise) }
  end

  # Each sample the average of the ten around it: the highest harmonics are gone.
  def test_a_muffled_sound_is_a_difference_of_tone
    smoothed = ours(TUNE, bits: 16).samples.each_cons(10).map { |run| run.sum / 10 }

    assert_heard_apart "the tone differs", SoundRecording.new(samples: smoothed, rate: 22_050, frame_seconds: 1r / 60)
  end

  # --- a quiet voice under a loud one, which moves neither the loudness nor the pitch read ---

  def test_two_voices_at_a_lower_rate_and_eight_bits_are_heard_alike
    assert_sounds_like ours(with_a_quiet_voice(under_db: 12)), reference(with_a_quiet_voice(under_db: 12))
  end

  def test_a_quiet_voice_missing_under_a_loud_one_is_a_difference_of_tone
    [12, 18].each do |under_db|
      assert_heard_apart "the tone differs", ours(TUNE), from: reference(with_a_quiet_voice(under_db: under_db))
    end
  end

  def test_a_quiet_voice_a_semitone_off_is_a_difference_of_tone
    off = with_a_quiet_voice(under_db: 12, hertz: 247.0 * (2**(1 / 12.0)))

    assert_heard_apart "the tone differs", ours(off), from: reference(with_a_quiet_voice(under_db: 12))
  end

  def test_a_quiet_voice_6_decibels_too_quiet_is_a_difference_of_tone
    assert_heard_apart "the tone differs", ours(with_a_quiet_voice(under_db: 18)),
                       from: reference(with_a_quiet_voice(under_db: 12))
  end

  # A voice held under the tune, through the starts of the tune's notes: the two right recordings
  # pass at each loudness under it and at either depth, and the nearest wrong voices beside them
  # fail.
  def test_a_voice_12_decibels_under_the_tune_is_held_to_its_notes = assert_quiet_voice_held(12)
  def test_a_voice_18_decibels_under_the_tune_is_held_to_its_notes = assert_quiet_voice_held(18)
  def test_a_voice_24_decibels_under_the_tune_is_held_to_its_notes = assert_quiet_voice_held(24)

  # Loud notes struck over a held voice raise the loudness by about as much as the voice is under
  # them, which is where a note's start is taken to be. Two right recordings read that rise a part
  # of a decibel apart, on either side of the limit for a start at one loudness or another.
  def test_loud_notes_over_a_held_voice_are_heard_alike_whatever_its_loudness
    (16..22).each do |half_db|
      notes = loud_notes_over_a_held_voice(under_db: half_db / 2.0)
      [8, 16].each { |bits| assert_sounds_like ours(notes, bits: bits), reference(notes), nil, "#{half_db / 2.0} dB, #{bits} bits" }
    end
  end

  # ...and one of the loud notes missing, or a frame late, is still a difference there.
  def test_a_loud_note_missing_or_late_over_a_held_voice_is_a_difference
    (16..22).step(2).each do |half_db|
      notes = loud_notes_over_a_held_voice(under_db: half_db / 2.0)
      assert_heard_apart "the loudness is", ours(notes.reject { |note| note.start == 0.8 }), from: reference(notes)
      late = notes.map { |note| note.start == 0.8 ? note.with(start: note.start + FRAME) : note }
      assert_heard_apart(/a note starts|the loudness is/, ours(late), from: reference(notes))
    end
  end

  # --- a noise ---

  def test_a_noise_at_a_lower_rate_and_eight_bits_is_heard_alike
    assert_sounds_like noise(4000, rate: 22_050, bits: 8), noise(4000)
  end

  def test_a_noise_stepped_at_the_wrong_rate_is_a_difference_of_tone
    [3000, 3500, 5000, 8000].each do |step_hz|
      assert_heard_apart "the tone differs", noise(step_hz, rate: 22_050, bits: 8), from: noise(4000)
    end
  end

  # --- what has nothing to compare, and what is refused ---

  def test_a_recording_never_heard_is_a_difference
    silent = SoundRecording.new(samples: Array.new(22_050, 0), rate: 22_050, frame_seconds: 1r / 60)

    assert_heard_apart "the second has a note the first does not", silent
  end

  # Every kind of difference is named at once.
  def test_every_kind_of_difference_is_named_at_once
    message = assert_heard_apart "the pitch is", ours(changed(TUNE, 1 => { hertz: 990.0 }, 2 => { level: 0.4 }))

    assert_match "the loudness is", message
    assert_match "Ours is the first and the reference the second", message
  end

  def test_a_tolerance_the_comparison_once_took_is_refused_naming_it
    error = assert_raises(ArgumentError) do
      assert_sounds_like reference, reference, quiet_below_db: 40, mel_db_apart: 6, gain_db_expected: 6
    end

    assert_match "mel_db_apart", error.message
    assert_match "gain_db:", error.message
  end

  private def assert_heard_apart(words, mine, from: reference, **settings)
    message = assert_raises(Minitest::Assertion) { assert_sounds_like mine, from, **settings }.message

    assert_match words, message
    message
  end

  private def assert_quiet_voice_held(under_db)
    from = reference(with_a_quiet_voice(under_db: under_db))
    wrong = { "missing" => TUNE,
              "35 cents off" => with_a_quiet_voice(under_db: under_db, hertz: 247.0 * (2**(35 / 1200.0))),
              "a frame late" => with_a_quiet_voice(under_db: under_db, late: FRAME),
              "3 decibels down" => with_a_quiet_voice(under_db: under_db + 3) }
    [8, 16].each do |bits|
      assert_sounds_like ours(with_a_quiet_voice(under_db: under_db), bits: bits), from, nil, "#{bits} bits"
      wrong.each do |what, notes|
        assert_raises(Minitest::Assertion, "#{what}, #{bits} bits") { assert_sounds_like ours(notes, bits: bits), from }
      end
    end
  end

  private def changed(notes, changes) = notes.each_with_index.map { |note, at| note.with(**changes.fetch(at, {})) }

  # The tune with a second voice held under it, +under_db+ quieter than the tune's.
  private def with_a_quiet_voice(under_db:, hertz: 247.0, late: 0.0)
    level = 10**(-under_db / 20.0)

    TUNE + [Note.new(start: late, length: 0.8, hertz: hertz, level: level),
            Note.new(start: 1.0 + late, length: 0.8, hertz: hertz * 1.335, level: level)]
  end

  # A voice held for 1.8 s, +under_db+ quieter than three short notes struck over it.
  private def loud_notes_over_a_held_voice(under_db:)
    [Note.new(start: 0.0, length: 1.8, hertz: 247.0, level: 10**(-under_db / 20.0)),
     *[0.3, 0.8, 1.3].map { |start| Note.new(start: start, length: 0.25, hertz: 440.0) }]
  end

  private def reference(notes = TUNE) = recording(notes, rate: 44_100)

  private def ours(notes, rate: 22_050, bits: 8, **how) = recording(notes, rate: rate, bits: bits, **how)

  private def recording(notes, rate:, bits: 16, gain: 1.0, lead: 0.0, noise: 0)
    random = Random.new(1)
    total = notes.map { |note| note.start + note.length }.max + 0.2 + lead
    samples = Array.new((total * rate).round, 0.0)
    notes.each { |note| add_note(samples, note, rate, lead) }
    stored(samples.map { |sample| (sample * gain) + (noise * ((random.rand * 2) - 1)) }, rate, bits)
  end

  private def add_note(samples, note, rate, lead)
    harmonics = (1..).step(2).take_while { |k| k * note.hertz < HARMONICS_BELOW_HZ }
    first = ((note.start + lead) * rate).round
    (note.length * rate).round.times do |at|
      wave = harmonics.sum { |k| Math.sin(2 * Math::PI * k * note.hertz * at / rate) / k }
      samples[first + at] += wave * SWING * note.level
    end
  end

  # Three hits of a shift register's noise stepping +step_hz+ times a second, each fading away.
  private def noise(step_hz, rate: 44_100, bits: 16)
    random = Random.new(5)
    steps = Array.new(4_000) { random.rand < 0.5 ? -SWING : SWING }
    samples = Array.new((1.6 * rate).round, 0.0)
    [0.0, 0.5, 1.0].each do |start|
      (0.3 * rate).round.times do |at|
        seconds = at.fdiv(rate)
        samples[(start * rate).round + at] = steps[(seconds * step_hz).floor] * (1.0 - (seconds / 0.4))
      end
    end
    stored(samples, rate, bits)
  end

  private def stored(samples, rate, bits)
    step = 1 << (16 - bits)
    SoundRecording.new(samples: samples.map { |sample| (sample / step).round.clamp(-32_768 / step, 32_767 / step) * step },
                       rate: rate, frame_seconds: 1r / 60)
  end
end
