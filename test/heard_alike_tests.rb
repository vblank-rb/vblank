# frozen_string_literal: true

require "tmpdir"

# A port holds what its cartridge puts out of the speakers to its original's with one assertion,
# assert_heard_alike, and a probe says what any cartridge put out on a frame. Played by each console
# whose emulator hands its sound over. Each including test says +console+.
#
# The cartridges are builds of one small game: a tune of two notes on a square voice, started on
# pass START, then a rest as long as the rest of the tape. The "original" is another build of it,
# written to a file as an original is, with one thing changed: started a pass late, played quieter,
# or its last note held longer.
module HeardAlikeTests
  include VBlank::Testing::HeardAlike

  # The pass the tune starts on, and the frames the tape lasts: past the end of the longest tune.
  START = 20
  TAPE_FRAMES = 200

  # What each test gives the comparison. Two builds of one game differ in nothing, so a game gives
  # nothing (SoundMatch holds them to its own tolerances); a console whose speaker is heard settling
  # as it is switched on gives a lead-in as well, which plays those frames before the counted ones.
  private def alike_settings = {}

  # How far apart in time two starts may be before they are told apart: SoundMatch lines the two up
  # first, so a tune that starts a few frames late is one sound, and a game holding its first sound
  # to the frame says how little it allows (`max_lag_seconds:`). A frame on these consoles is 1/60
  # s.
  FRAME_SECONDS = 1 / 60.0
  EXACT_START_SECONDS = FRAME_SECONDS / 4
  LATE_START_REASON = "the second build reaches its first tune a frame later"

  # The pass a beep is sounded on, after the tune has ended (a tune of two quarter notes is a second
  # long).
  BEEP_AFTER_TUNE = 90

  # The loudest sample a frame may have in a probe's silence: the emulator's speaker hum, under a
  # note's.
  PROBE_HEARD_ABOVE = 400

  # A lead-in for a console whose emulator puts out a click on the first frames after power-on,
  # the speaker settling: the game is silent then, and both cartridges click alike.
  private def past_the_power_on_click = VBlank.playthrough("past the power-on click") { wait frames: 10 }

  # Whether this console's emulator can play one voice alone, so a failure names the voice.
  private def voices_heard_alone? = true

  # Whether this console's build moves a sound effect's notes between voices, so `hearing:` can
  # follow them (:sound_effects).
  private def sound_effects_followed? = false

  # +beep_at+ is a pass a short beep is sounded on, a note of its own after the tune's first.
  # +plays+ :wave puts the tune on the wave voice, which every console here can place on one speaker
  # (a Genesis's square voices sound from both).
  private def tune_game(starts: START, loudness: 15, last: :quarter, second_note: :C5, speaker: nil, plays: nil, beep_at: nil)
    VBlank.build("HEARD", console: console, out: nil, err: nil) do
      song(:tune) do
        voice(:lead, **{ plays: plays }.compact) do
          pan speaker if speaker
          volume loudness
          note :A4, :quarter
          note second_note, last
          8.times { rest :whole }
        end
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == starts
        beep 880, duty: :half, decay: :medium, volume: 12 if pass == beep_at
      end
    end
  end

  private def listen = VBlank.playthrough("listen") { wait frames: TAPE_FRAMES }

  # +cartridge+ written to a file, as an original is: nothing of its build beside it.
  private def as_a_file(cartridge)
    Dir.mktmpdir("cartridges") do |folder|
      extension = VBlank::Console.for(console).description.extension
      yield File.join(folder, "original#{extension}").tap { |path| cartridge.write(path) }
    end
  end

  private def failure_against(original, **settings)
    as_a_file(original) do |path|
      return assert_raises(Minitest::Assertion) { assert_heard_alike tune_game, path, listen, **alike_settings, **settings }.message
    end
  end

  def test_a_probe_says_the_samples_of_the_last_frame_and_the_loudest_of_them
    as_a_file(tune_game) do |path|
      VBlank::Playthroughs::Probe.open(path) do |probe|
        probe.step(START + 30)
        sound = probe.last_frame_sound

        assert_operator sound.samples.size, :>, 500, "a frame of samples for each speaker"
        assert(sound.samples.all? { |sample| sample.between?(-32_768, 32_767) })
        assert_equal sound.samples.map(&:abs).max, sound.loudest
        assert_operator sound.loudest, :>, PROBE_HEARD_ABOVE, "the tune is sounding"
        assert_equal sound.samples.size, sound.left.size + sound.right.size
        probe.step(TAPE_FRAMES)

        assert_operator probe.last_frame_sound.loudest, :<=, PROBE_HEARD_ABOVE, "and has ended"
      end
    end
  end

  def test_two_builds_of_one_game_are_heard_alike
    as_a_file(tune_game) { |path| assert_heard_alike tune_game, path, listen, **alike_settings }
  end

  # A setting a comparison once took is refused before anything is played, naming what holds it now.
  def test_a_setting_that_the_one_standard_comparison_replaced_is_refused
    error = assert_raises(ArgumentError) do
      assert_heard_alike "no.gba", "none.gba", listen, heard_above: 0, level_share_apart: 0.1, pitch_cents_apart: 25
    end

    assert_match "heard_above", error.message
    assert_match "pitch_cents_apart", error.message
    assert_match "gain_db", error.message
    other = assert_raises(ArgumentError) { assert_heard_alike "no.gba", "none.gba", listen, volume: 3 }
    assert_match "volume", other.message
  end

  def test_a_tape_is_played_on_both_as_it_stands
    built = tune_game
    tape = listen.play(built).tape

    as_a_file(tune_game(loudness: 7)) do |path|
      compared = VBlank::Playthroughs::HeardComparison.play(tape, built, path, **alike_settings)

      assert_equal :loudness, compared.difference.found.kind
      assert_in_delta TAPE_FRAMES * VBlank::Console.described(console).frame_seconds,
                      compared.second.samples.size.fdiv(compared.second.rate), 0.05
    end
  end

  private def start_difference_of(original, **settings)
    as_a_file(original) do |path|
      return VBlank::Playthroughs::HeardComparison.play(listen, tune_game, path, **alike_settings, **settings)
    end
  end

  # Two cartridges played in one emulator from power-on have no start-up between them, so with no
  # settings a tune a frame late is a difference of its own, and the failure says how late it came.
  def test_a_tune_a_frame_late_fails_with_no_settings
    late = tune_game(starts: START + 1)
    compared = start_difference_of(late)

    refute_predicate compared, :alike?
    assert_equal :lag, compared.difference.found.kind
    assert_in_delta FRAME_SECONDS, compared.difference.found.got.abs, 0.004
    assert_match "the second starts", failure_against(late)
  end

  # A game whose two cartridges start apart by their make says by how much, and it is held to that.
  def test_a_game_that_names_a_larger_lag_lines_up_a_tune_a_frame_late
    assert_predicate start_difference_of(tune_game(starts: START + 1), max_lag_seconds: 2 * FRAME_SECONDS, max_lag_reason: LATE_START_REASON), :alike?
  end

  # Both cartridges are played by one emulator, so there is no gain between them to allow for: a
  # tune 6 dB quieter is a difference whatever a game says, and a game that says so is refused.
  def test_a_gain_between_two_cartridges_of_one_console_is_refused
    quieter = tune_game(loudness: 7)
    as_a_file(quieter) do |path|
      error = assert_raises(ArgumentError) { assert_heard_alike tune_game, path, listen, **alike_settings, gain_db: -6.0 }

      assert_match "gain_db", error.message
    end
  end

  # 12 against 15 is 1.9 dB, over the 1.5 dB two windows may be apart.
  def test_a_tune_two_decibels_quieter_fails_naming_the_loudness
    assert_match(/the loudness is -?[\d.]+ dB in the first/, failure_against(tune_game(loudness: 12)))
  end

  # A click expected is a moment a game names, each with what makes it, and a few: a list of
  # moments hides every short note near them.
  def test_pops_must_each_be_named_and_be_few
    as_a_file(tune_game) do |path|
      unnamed = assert_raises(ArgumentError) { assert_heard_alike tune_game, path, listen, **alike_settings, pops: [1.0] }
      assert_match "pops", unnamed.message
      many = (1..40).to_h { |at| [at * 0.1, "a voice switched off"] }
      crowded = assert_raises(ArgumentError) { assert_heard_alike tune_game, path, listen, **alike_settings, pops: many }
      assert_match "pops", crowded.message
    end
  end

  # The tone is read up to a pitch the game names; below the note's second harmonic that compares
  # one harmonic with itself. The tune's A is 440 Hz.
  def test_a_tone_read_below_the_second_harmonic_is_refused
    as_a_file(tune_game) do |path|
      error = assert_raises(ArgumentError) { assert_heard_alike tune_game, path, listen, **alike_settings, harmonics_to_hz: 600 }

      assert_match "harmonics_to_hz", error.message
    end
  end

  # Lined up, the second note's start is held: a beep a frame later after the tune starts is a note
  # starting 17 ms later than the first's, which is more than the quarter of a frame a note may be
  # apart.
  def test_a_note_a_frame_late_after_the_tune_fails_naming_when_it_starts
    original = tune_game(beep_at: START + BEEP_AFTER_TUNE + 1)
    ours = tune_game(beep_at: START + BEEP_AFTER_TUNE)
    as_a_file(original) do |path|
      compared = VBlank::Playthroughs::HeardComparison.play(listen, ours, path, **alike_settings)
      onset = compared.differences.map(&:found).find { |found| found.kind == :onset }

      refute_nil onset, "a note that starts a frame late is a difference of its own"
      assert_in_delta FRAME_SECONDS, (onset.got - onset.expected).abs, 0.004
      assert_match(/a note starts [\d.]+ ms in the first and [\d.]+ ms in the second/, VBlank::Testing::HeardAlike.difference_message(compared))
    end
  end

  # Further apart than the game allows is a lag of its own, whatever the sound.
  def test_a_tune_later_than_the_game_allows_fails_naming_the_lag
    late = tune_game(starts: START + 3)
    message = failure_against(late, max_lag_seconds: 2 * FRAME_SECONDS, max_lag_reason: LATE_START_REASON)

    assert_match(/the second starts [\d.]+ s after the first, more than the 0.033 s they may/, message)
  end

  def test_a_quieter_tune_fails_naming_the_loudness
    message = failure_against(tune_game(loudness: 7))

    assert_match(/the loudness is -?[\d.]+ dB in the first and -?[\d.]+ dB in the second/, message)
  end

  # A level three decibels under (a sound twice the power is the smallest step the ear hears as
  # one).
  def test_a_tune_three_decibels_quieter_fails_naming_the_loudness
    quieter = tune_game(loudness: 11) # 20 * log10(11 / 15) is -2.7 dB

    assert_match(/the loudness is -?[\d.]+ dB in the first and -?[\d.]+ dB in the second/, failure_against(quieter))
  end

  # A note a semitone off.
  def test_a_note_a_semitone_off_fails_naming_the_pitch
    as_a_file(tune_game(second_note: :Cs5)) do |path|
      compared = VBlank::Playthroughs::HeardComparison.play(listen, tune_game, path, **alike_settings)

      assert_includes compared.differences.map { |found| found.found.kind }, :pitch
    end
  end

  # A last note held a half-note's worth longer ends thirty frames after ours does.
  def test_a_last_note_that_rings_longer_fails_naming_when_it_ends
    original = tune_game(last: :half)
    as_a_file(original) do |path|
      compared = VBlank::Playthroughs::HeardComparison.play(listen, tune_game, path, **alike_settings)
      end_apart = compared.differences.map(&:found).find { |found| found.kind == :offset }

      refute_nil end_apart, "a note ending on another frame is a difference of its own"
      assert_operator (end_apart.got - end_apart.expected).abs, :>, 10 * FRAME_SECONDS
      assert_match(/a note ends [\d.]+ ms in the first and [\d.]+ ms in the second/, failure_against(original))
    end
  end

  # A second note another pitch, as loud: the loudest sample a frame could not tell it, and pitch
  # does.
  def test_a_wrong_note_fails_naming_the_pitch
    as_a_file(tune_game(second_note: :E5)) do |path|
      compared = VBlank::Playthroughs::HeardComparison.play(listen, tune_game, path, **alike_settings)
      wrong = compared.differences.map(&:found).find { |found| found.kind == :pitch }

      refute_nil wrong
      assert_in_delta 523.25, wrong.expected, 5, "ours is a C"
      assert_in_delta 659.26, wrong.got, 7, "the original's an E"
    end
  end

  def test_a_missing_note_and_an_extra_note_are_each_a_difference
    ours = tune_game(beep_at: START + BEEP_AFTER_TUNE)
    as_a_file(tune_game) do |path|
      missing = VBlank::Playthroughs::HeardComparison.play(listen, ours, path, **alike_settings)

      assert_includes missing.differences.map { |found| found.found.kind }, :missing_note
    end
    as_a_file(ours) do |path|
      extra = VBlank::Playthroughs::HeardComparison.play(listen, tune_game, path, **alike_settings)

      assert_includes extra.differences.map { |found| found.found.kind }, :extra_note
    end
  end

  # What a cartridge held to a .wav made from the same cartridge is allowed: the two are one sound, so
  # nothing but a hair of rounding.
  RECORDING_STRICT = { quiet_below_db: 40, loudness_db_apart: 0.5, mel_db_apart: 0.5, noise_floor_db_apart: 0.5,
                       rolloff_hz_apart: 50 }.freeze

  # The tune's sound as an original's recording would come: a .wav file on disk, written from the
  # cartridge's own sound at its emulator's rate, after a lead of silence of its own.
  private def tune_wav(folder, cartridge)
    played = listen.play(cartridge)
    heard = VBlank::Diagnostics::SoundRecording.heard_in(played.game, frames: played.frames)
    lead = Array.new(heard.rate / 4, 0)
    path = File.join(folder, "reference.wav")
    VBlank::Diagnostics::SoundRecording.new(samples: lead + heard.samples, rate: heard.rate,
                                            frame_seconds: heard.frame_seconds).write_wav(path)
  end

  def test_a_cartridge_sounds_like_a_wav_made_from_it
    Dir.mktmpdir("reference") do |folder|
      assert_sounds_like tune_game, tune_wav(folder, tune_game), listen, **RECORDING_STRICT
    end
  end

  def test_a_wrong_note_against_a_wav_fails_naming_the_tone_and_where
    Dir.mktmpdir("reference") do |folder|
      reference = tune_wav(folder, tune_game)
      failure = assert_raises(Minitest::Assertion) do
        assert_sounds_like tune_game(second_note: :E5), reference, listen, **RECORDING_STRICT
      end

      assert_match "The tone differs", failure.message
      assert_match(/first out \d+\.\d+ s from the first sound, on frame \d+/, failure.message)
    end
  end

  # Both cartridges' sound, one after the other, written for a person to hear beside the result.
  def test_both_sounds_are_written_to_one_wav_one_after_the_other
    Dir.mktmpdir("heard") do |folder|
      path = File.join(folder, "both.wav")
      as_a_file(tune_game) { |original| assert_heard_alike tune_game, original, listen, **alike_settings, wav: path }
      written = VBlank::Diagnostics::SoundRecording.read_wav(path, frame_seconds: VBlank::Console.described(console).frame_seconds)
      seconds = written.samples.size.fdiv(written.rate)
      one = TAPE_FRAMES * VBlank::Console.described(console).frame_seconds

      assert_in_delta (2 * one) + VBlank::Diagnostics::SoundRecording::PAIR_GAP_SECONDS, seconds, 0.05
    end
  end

  # The same tune on the other speaker: the two mixed are alike, each speaker alone is not.
  def test_a_tune_on_the_other_speaker_fails_naming_the_speaker
    as_a_file(tune_game(speaker: :right, plays: :wave)) do |path|
      ours = tune_game(speaker: :left, plays: :wave)
      compared = VBlank::Playthroughs::HeardComparison.play(listen, ours, path, **alike_settings)

      assert_equal %i[left right], compared.differences.map(&:speaker).uniq.sort
      message = VBlank::Testing::HeardAlike.difference_message(compared)
      assert_match "On the left speaker alone: ", message
      assert_match "On the right speaker alone: ", message
      assert_heard_alike ours, path, listen, **alike_settings, each_speaker: false
    end
  end

  # A tune on one speaker leaves the other silent on both cartridges, which is alike: two silences
  # are a difference only where nothing at all was heard.
  def test_a_tune_on_one_speaker_is_alike_with_the_other_silent
    as_a_file(tune_game(speaker: :left, plays: :wave)) do |path|
      assert_heard_alike tune_game(speaker: :left, plays: :wave), path, listen, **alike_settings
    end
  end

  # A quieter tune fails, and played a voice at a time the failure names the voice the tune is on
  # and says the others are alike; where no voice plays alone, it says so.
  def test_a_failure_names_the_voice_that_differs
    message = failure_against(tune_game(loudness: 7))

    if voices_heard_alone?
      assert_match(/Played alone, the \w+ voice differs:\n  At [\d.]+ s the loudness is/, message)
      assert_match "Played alone, these voices are alike", message
    else
      assert_match "No voice can be played alone", message
    end
  end

  def test_two_alike_play_every_voice_alone_and_each_is_alike
    compared = as_a_file(tune_game) { |path| VBlank::Playthroughs::HeardComparison.play(listen, tune_game, path, **alike_settings) }

    assert_predicate compared, :alike?
    assert_equal voices_heard_alone?, !compared.voices.nil?, "every voice is played alone, and each is alike"
    # A voice neither cartridge sounds is alike, though a comparison of nothing finds nothing heard.
    compared.voices&.each_value { |voice| assert_empty voice.differences.map { |found| found.found.kind } - [:never_heard] }
  end

  # Where a comparison starts after a frame of the tape (`starting_after:`): after the tune has
  # started, so it is sounding as the frames compared begin.
  START_AFTER = START + 10

  # A start leaves out every frame before it, so a console that settles at power-on needs no lead-in
  # past that, and a start cannot be given one.
  private def started_settings = alike_settings.except(:lead_ins)

  private def with_snapshots
    Dir.mktmpdir("vblank-snapshots") { |folder| yield VBlank::Playthroughs::SnapshotCache.new(folder), folder }
  end

  # The frames a start from a snapshot steps: those after the start, and the few before it an
  # emulator plays unheard for its sound to come back after a load.
  private def warm_frames = TAPE_FRAMES - START_AFTER + VBlank::Console.for(console).frames_sound_settles_after_load

  # What a comparison found, with the moments it found each at to a hundredth of a second (a console
  # that settles after a load drifts a little in where) and each voice's own.
  private def heard_measures(compared)
    { seconds: [compared.first, compared.second].map { |recording| recording.samples.size.fdiv(recording.rate).round(2) },
      differences: compared.differences.map { |found| [found.found.kind, found.found.at.round(2), found.speaker] },
      voices: compared.voices&.transform_values { |voice| heard_measures(voice) } }
  end

  private def assert_heard_the_same(expected, actual)
    assert_equal heard_measures(expected), heard_measures(actual)
  end

  # Each side opened from a snapshot of the frame the comparison starts after, made once and loaded
  # every time after, hears what each side played there from power-on hears, a voice at a time too,
  # each voice from a snapshot of its own.
  def test_a_start_from_a_snapshot_hears_what_a_start_from_power_on_hears
    ours = tune_game
    tape = listen.play(ours).tape
    as_a_file(tune_game(loudness: 7)) do |path|
      with_snapshots do |snapshots, folder|
        heard = ->(**kept) { VBlank::Playthroughs::HeardComparison.play(tape, ours, path, **started_settings, starting_after: START_AFTER, **kept) }
        cold = heard.call
        made = heard.call(snapshots: snapshots)
        warm = heard.call(snapshots: snapshots)

        assert_equal :loudness, cold.difference.found.kind
        assert_operator cold.difference.found.at, :>, 0, "the moment is counted from the start"
        assert_equal voices_heard_alone?, !cold.voices.empty?
        assert_heard_the_same cold, made
        assert_heard_the_same cold, warm
        assert_equal [TAPE_FRAMES, TAPE_FRAMES], cold.frames_stepped
        assert_equal [warm_frames] * 2, warm.frames_stepped
        warm.voices.each_value { |voice| assert_equal [warm_frames] * 2, voice.frames_stepped }
        assert_equal 2 * (1 + cold.voices.size), Dir.glob(File.join(folder, "*.state")).size,
                     "a snapshot of each cartridge for the voices mixed, and one for each voice alone"
      end
    end
  end

  # What is compared is of the frames after the start: a tune started before it is heard from
  # the start.
  def test_a_sound_started_before_the_start_is_heard_from_the_start
    ours = tune_game
    with_snapshots do |snapshots|
      compared = VBlank::Playthroughs::HeardComparison.play(listen.play(ours).tape, ours, ours, **started_settings,
                                                            starting_after: START_AFTER, snapshots: snapshots)

      assert_predicate compared, :alike?
      assert_in_delta (TAPE_FRAMES - START_AFTER) * VBlank::Console.described(console).frame_seconds,
                      compared.first.samples.size.fdiv(compared.first.rate), 0.05
      assert_operator compared.mixed.notes, :>, 0, "the tune is sounding as the frames compared begin"
    end
  end

  # A start no later than the frames an emulator's sound takes to settle after a load has no
  # earlier frame to take its snapshot on, so it plays from power-on and hears what power-on hears.
  def test_a_start_within_the_settling_frames_hears_what_power_on_hears
    ours = tune_game
    tape = listen.play(ours).tape
    early = [VBlank::Console.for(console).frames_sound_settles_after_load, 1].max
    with_snapshots do |snapshots|
      heard = ->(**kept) { VBlank::Playthroughs::HeardComparison.play(tape, ours, ours, **started_settings, starting_after: early, **kept) }
      cold = heard.call
      heard.call(snapshots: snapshots)
      warm = heard.call(snapshots: snapshots)

      assert_heard_the_same cold, warm
      settles = VBlank::Console.for(console).frames_sound_settles_after_load
      assert_equal [settles.zero? ? TAPE_FRAMES - early : TAPE_FRAMES] * 2, warm.frames_stepped
    end
  end

  def test_a_start_that_cannot_be_kept_is_refused
    tape = listen.play(tune_game).tape
    with_snapshots do |snapshots|
      play = ->(**given) { VBlank::Playthroughs::HeardComparison.play(tape, tune_game, tune_game, **alike_settings.except(:lead_ins), **given) }
      lead_in = VBlank.playthrough("wait") { wait frames: 2 }

      assert_match "lead_ins", assert_raises(ArgumentError) { play.call(starting_after: START_AFTER, lead_ins: [lead_in, nil]) }.message
      assert_match "starting_after", assert_raises(ArgumentError) { play.call(snapshots: snapshots) }.message
      assert_match "starting_after", assert_raises(ArgumentError) { play.call(starting_after: TAPE_FRAMES) }.message
      script = assert_raises(ArgumentError) do
        VBlank::Playthroughs::HeardComparison.play(listen, tune_game, tune_game, **alike_settings.except(:lead_ins), starting_after: START_AFTER,
                                                                                            snapshots: snapshots)
      end
      assert_match "tape", script.message
    end
  end

  def test_a_silent_cartridge_fails_saying_the_first_has_a_note_the_second_does_not
    message = failure_against(tune_game(starts: TAPE_FRAMES * 2))

    assert_match "the first has a note the second does not", message
  end

  def test_two_silent_cartridges_are_not_alike_since_nothing_was_compared
    compared = VBlank::Playthroughs::HeardComparison.play(listen, tune_game(starts: TAPE_FRAMES * 2), tune_game(starts: TAPE_FRAMES * 2),
                                                          **alike_settings)

    assert_equal [:never_heard], compared.differences.map { |found| found.found.kind }
    assert_match "nothing to compare", VBlank::Testing::HeardAlike.difference_message(compared)
  end
end

# The same, and what only a console whose emulator plays one voice alone can do: hear chosen voices
# on each side, and hold each voice's pitch. Played by the Advance, the Color, the Super Nintendo and
# the Genesis. Beetle PSX mixes its voices, so the PlayStation's tests include HeardAlikeTests alone.
module HeardVoiceTests
  include HeardAlikeTests

  # The voices a song's first part and its second play on, in that order: the two square voices on
  # the Advance, the Color and the Genesis.
  private def part_voices = %i[square1 square2]

  # What a test gives where one sound is heard on one voice of each and the voices are not the same
  # one: the same, on a console whose voices of one kind sound alike.
  private def moved_voice_settings = alike_settings

  # A tune of two parts starting together, a short lead over a long bass, the lead the song's first
  # part or its second (so on the first voice or the second), each part as loud as given.
  private def two_part_game(lead_first: true, lead_loudness: 15, bass_loudness: 15, lead_length: :quarter, bass_note: :C4)
    VBlank.build("PARTS", console: console, out: nil, err: nil) do
      song(:tune) do
        lead = -> { voice(:lead) { volume lead_loudness; note :A4, lead_length; 8.times { rest :whole } } }
        bass = -> { voice(:bass) { volume bass_loudness; note bass_note, :whole; 8.times { rest :whole } } }
        (lead_first ? [lead, bass] : [bass, lead]).each(&:call)
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if pass == START
      end
    end
  end

  # The lead on another voice in the original, and the bass under it quieter: the mix is not alike,
  # and the lead heard alone on each side's own voice is.
  def test_one_voice_on_each_side_is_held_alike_where_the_rest_differs
    ours = two_part_game
    original = two_part_game(lead_first: false, bass_loudness: 7)
    as_a_file(original) do |path|
      assert_raises(Minitest::Assertion) { assert_heard_alike ours, path, listen, **alike_settings }
      assert_heard_alike ours, path, listen, **moved_voice_settings, hearing: [[part_voices.first], [part_voices.last]]
    end
  end

  # A wrong note on a quiet voice under a right one three times as loud: the pitch of the mix is
  # the loud one's, and the quiet voice is heard alone only to name the one that differs, so the
  # mix passing is not the answer. Each voice is held.
  def test_a_wrong_note_on_a_quiet_voice_under_a_louder_right_one_fails
    ours = two_part_game(lead_length: :whole, bass_loudness: 5)
    as_a_file(two_part_game(lead_length: :whole, bass_loudness: 5, bass_note: :E4)) do |path|
      compared = VBlank::Playthroughs::HeardComparison.play(listen, ours, path, **alike_settings)

      refute_predicate compared, :alike?
    end
  end

  # The lead itself quieter in the original: held alone, it fails, and the failure says which voice
  # was heard on each side.
  def test_a_voice_held_alone_that_differs_names_the_voices_heard
    original = two_part_game(lead_first: false, lead_loudness: 7)
    as_a_file(original) do |path|
      failure = assert_raises(Minitest::Assertion) do
        assert_heard_alike two_part_game, path, listen, **alike_settings, hearing: [[part_voices.first], [part_voices.last]]
      end

      assert_match "Heard alone: the #{part_voices.first} voice on the first cartridge and the #{part_voices.last} voice " \
                   "on the second", failure.message
      assert_match(/the loudness is -?[\d.]+ dB in the first/, failure.message)
    end
  end

  # A side heard as :sound_effects follows the voices a build's effects hold, which only a console
  # whose build moves an effect's notes between voices needs. Elsewhere each part of an effect keeps
  # one voice, which a list names, and it is refused saying so. Where it is followed, a tune with no
  # sound effects is silent.
  def test_sound_effects_alone_are_followed_only_where_they_move
    hearing = [:sound_effects, [part_voices.first]]
    if sound_effects_followed?
      compared = VBlank::Playthroughs::HeardComparison.play(listen, tune_game, tune_game, **alike_settings, hearing: hearing)
      assert_includes compared.differences.map { |found| found.found.kind }, :extra_note, "a tune has no sound effects, and the voice it plays on has a note"
    else
      error = assert_raises(ArgumentError) do
        VBlank::Playthroughs::HeardComparison.play(listen, tune_game, tune_game, **alike_settings, hearing: hearing)
      end
      assert_match "each part of a sound effect plays on one voice", error.message
    end
  end

  def test_a_voice_the_console_does_not_have_is_refused_naming_its_voices
    as_a_file(tune_game) do |path|
      error = assert_raises(ArgumentError) do
        VBlank::Playthroughs::HeardComparison.play(listen, tune_game, path, **alike_settings, hearing: [[:kazoo], [part_voices.first]])
      end

      assert_match "no voice kazoo", error.message
      assert_match part_voices.first.to_s, error.message
      shape = assert_raises(ArgumentError) do
        VBlank::Playthroughs::HeardComparison.play(listen, tune_game, path, **alike_settings, hearing: [part_voices.first])
      end
      assert_match "a list of two", shape.message
    end
  end

  # Held to the same tune, a wrong second note is named on the voice it is on: the mix has the
  # one voice, and played alone it is the first part's.
  def test_a_wrong_note_names_the_voice_it_is_heard_on
    as_a_file(tune_game(second_note: :E5)) do |path|
      message = VBlank::Testing::HeardAlike.difference_message(
        VBlank::Playthroughs::HeardComparison.play(listen, tune_game, path, **alike_settings)
      )

      assert_match "Played alone, the #{part_voices.first} voice differs", message
      assert_match(/the pitch is 5\d\d\.\d Hz in the first and 6\d\d\.\d Hz in the second/, message)
    end
  end

  # Voices the game chose on each side are chosen on the console put back from the snapshot.
  def test_voices_chosen_on_each_side_are_heard_from_a_snapshot_as_from_power_on
    ours = two_part_game
    tape = listen.play(ours).tape
    hearing = [[part_voices.first], [part_voices.last]]
    as_a_file(two_part_game(lead_first: false, lead_loudness: 7)) do |path|
      with_snapshots do |snapshots|
        heard = lambda do |**kept|
          VBlank::Playthroughs::HeardComparison.play(tape, ours, path, **started_settings, hearing: hearing, starting_after: START_AFTER,
                                                                                         **kept)
        end
        cold = heard.call
        heard.call(snapshots: snapshots)
        warm = heard.call(snapshots: snapshots)

        refute_predicate cold, :alike?
        assert_heard_the_same cold, warm
        assert_equal [warm_frames] * 2, warm.frames_stepped
      end
    end
  end
end
