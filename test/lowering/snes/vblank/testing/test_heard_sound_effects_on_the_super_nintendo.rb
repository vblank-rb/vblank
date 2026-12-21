# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A Super Nintendo build's sound effects heard alone while its tune plays on under them.
#
# The build's sound player puts each recorded note in whichever place is free or ranks lowest
# (Runtime::Recordings), and each place sounds on a voice of its own, so an effect struck again
# lands on another voice, and the tune's next notes take the voices between. No list of voices hears
# the effect without some of the tune. `hearing: :sound_effects` follows the voices the effects hold,
# frame by frame, read off the sound player as the cartridge runs.
#
# The game is a tune whose eight recorded parts take every voice in turn, under an effect of one
# recorded note, ranked above it and struck four times. Its answer key is the same game with the
# tune never started, where the effect is the only sound.
class TestHeardSoundEffectsOnTheSuperNintendo < Minitest::Test
  include VBlank::Testing::HeardAlike

  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  STRIKES = [40, 77, 113, 151].freeze
  TAPE_FRAMES = 230
# The effect's last strike sounds ten frames, and its voice ends on the wake of the frame after: the
# last whole frame it is heard on is the frame before that, on the tape's count from nought.
  LAST_WHOLE_FRAME = 199

  # +tune+ starts the tune on the second pass; +volume+ is the effect's note's, and +note_length+ how many
  # frames it sounds.
  private def game(tune: true, volume: 12, note_length: 10)
    VBlank.build("EFFECTS", console: :snes, out: nil, err: nil) do
      enable_sound
      instrument :piano, pcm: [60, -60] * 16_000, rate: 8000, note: :C4
      parts = Array.new(8) do |k|
        Part.new(plays: :piano, notes: Array.new(12) { |n| Note.new(at: (n * 24) + (k * 3), key: :C3, length: 16) })
      end
      music = songs :music, [Score.new(tempo: 150, parts: parts)]
      strike = Score.new(tempo: 150, priority: 1, length: 14,
                         parts: [Part.new(plays: :piano, notes: [Note.new(at: 0, key: :G5, length: note_length, volume: volume)])])
      sfx = sound_effects :sfx, [strike]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if tune && pass == 2
        STRIKES.each { |at| sfx.play 0 if pass == at }
      end
    end
  end

  private def listen = VBlank.playthrough("listen") { wait frames: TAPE_FRAMES }

  # The same, stopping on the last whole frame the effect is heard on (LAST_WHOLE_FRAME): the frame
  # after it is only part of one, and #assert_effect_ends_on_the_same_wake holds that one.
  private def listen_to_the_last_whole_frame = VBlank.playthrough("listen") { wait frames: LAST_WHOLE_FRAME + 1 }

  KEY_ON = 0x4C
  KEY_OFF = 0x5C

  # The frames, counted from one as the reader steps, on which the voice the effects' last strike
  # took stops sounding it, from the sound chip's own register writes: the first key-off of that
  # voice, and the first key-on of it (by the tune's next note); and the frame the sound player
  # gives the voice back on, the first the effects no longer hold it. The voice is the one the
  # sound player says the effects hold when the strike starts.
  EffectEnds = Data.define(:key_off, :key_on, :handed_back)

  private def frames_the_last_strike_ends_on(cartridge)
    reader = VBlank::Playthroughs::Playthrough.power_on(cartridge)
    reader.step(1).watch_sound
    frames = Array.new(TAPE_FRAMES) do |at|
      step = reader.step(1)
      [at + 1, step.sound_writes, step.sound_effect_voices]
    end
    strike, _, voices = frames.each_cons(2).select { |before, after| before.last.empty? && !after.last.empty? }.map(&:last).last
    voice = voices.first
    later = frames.select { |at, _, _| at > strike }
    first_write = lambda do |register|
      bit = 1 << VBlank::Diagnostics::SNESProbe::VOICE_NAMES.index(voice)
      later.find { |_, writes, _| writes.any? { |w| w.chip == :dsp && w.address == register && w.value.anybits?(bit) } }&.first
    end
    EffectEnds.new(key_off: first_write.call(KEY_OFF), key_on: first_write.call(KEY_ON),
                   handed_back: later.find { |_, _, held| !held.include?(voice) }&.first)
  ensure
    reader&.close
  end

  # With sound on the console's own wakes, a wake lands part-way into a frame, a few samples to a
  # few tens of them. The frame an effect ends on is therefore only partly the effect's, and the
  # loudest sample of that frame measures where in the wave those samples fall and not the effect
  # (one cartridge ends it with a key-off, the other with the tune's key-on a few samples later).
  # So the whole frames are held alike by what is heard (above) and that frame by the register
  # writes: both effects end on the same wake.
  private def assert_effect_ends_on_the_same_wake(ours, original)
    wanted = frames_the_last_strike_ends_on(original).key_off
    ended = frames_the_last_strike_ends_on(ours)

    refute_nil wanted, "the effect's voice is never keyed off with no tune"
    assert_equal [wanted, wanted], [ended.handed_back, ended.key_on], "the effect's voice ends on a different wake"
  end

  private def every_voice = VBlank::Diagnostics::SNESProbe::VOICE_NAMES.to_a

  # The voices the effects hold on each frame where they hold any.
  private def effect_voices_by_frame(cartridge)
    reader = VBlank::Playthroughs::Playthrough.power_on(cartridge)
    Array.new(TAPE_FRAMES) { reader.step(1).sound_effect_voices }.reject(&:empty?)
  ensure
    reader&.close
  end

  def test_the_effect_lands_on_voices_the_tune_plays_on
    held = effect_voices_by_frame(game)

    assert_operator held.uniq.size, :>=, 3, "the four strikes take at least three voices"
    assert_equal [[:voice4]], effect_voices_by_frame(game(tune: false)).uniq, "with no tune, the first place every time"
  end

  # Every voice heard, the tune is under the effect, and the two builds differ.
  def test_every_voice_hears_the_tune_too
    compared = VBlank::Playthroughs::HeardComparison.play(listen, game, game(tune: false), hearing: [every_voice, every_voice])

    refute compared.alike?
  end

  # The effects alone are heard on the voices they hold at the end of each frame, so the chosen
  # voices change at a frame's boundary. An effect's voice is handed to the tune at a wake part way
  # through the frame after the effect's last sound, so the effect heard alone stops at that
  # boundary and the original's, which has no tune to take the voice, rings on to the wake: measured
  # 386 samples of the console's 48,000 a second (8.042 ms, a little under half a frame) at each of
  # the four strikes, the same at all four; from a snapshot, where bsnes's sound after a load is a
  # few samples off the console's, 382 at each. Every other thing the comparison reads (every note's
  # start, loudness, pitch and tone, and that no note is missing or extra) is held as for any two
  # cartridges; the end to the wake is held by #assert_effect_ends_on_the_same_wake, from the chip's
  # own writes. An end any other distance apart is a difference, early or late: an end is placed to
  # a sample, so one sample either side of the measure is read alike and two are not.
  MEASURED_END_LATE_SAMPLES = 386
  MEASURED_END_LATE_SAMPLES_FROM_A_SNAPSHOT = 382
  SNES_RATE = VBlank::Diagnostics::SoundRecording::CARTRIDGE_RATES.fetch(:snes)
  MEASURED_END_LATE_SECONDS = MEASURED_END_LATE_SAMPLES.fdiv(SNES_RATE)
  ONE_SAMPLE_SECONDS = 1.0 / SNES_RATE

  # The differences that are not an end the measured distance after the first's.
  private def differences_but_the_measured_end(differences, samples: MEASURED_END_LATE_SAMPLES)
    differences.reject do |difference|
      found = difference.found
      found.kind == :offset && ((found.got - found.expected) - samples.fdiv(SNES_RATE)).abs <= ONE_SAMPLE_SECONDS
    end
  end

  private def assert_alike_but_for_the_ends_within_a_wake(compared, strikes: STRIKES.size, samples: MEASURED_END_LATE_SAMPLES)
    others = differences_but_the_measured_end(compared.differences, samples: samples)

    assert_empty others.map { |difference| [difference.found.kind, difference.found.at.round(3)] }, VBlank::Testing::HeardAlike.difference_message(compared)
    assert_operator compared.mixed.notes, :>=, strikes, "every strike is heard"
  end

  # Nearest wrong either way: an end 8.5 ms after the first's, or 7.5 ms, is a difference, as is
  # one two samples off the measure.
  [[0.0085, "after"], [0.0075, "before"], [MEASURED_END_LATE_SECONDS + (2 * ONE_SAMPLE_SECONDS), "two samples after"],
   [MEASURED_END_LATE_SECONDS - (2 * ONE_SAMPLE_SECONDS), "two samples before"], [-MEASURED_END_LATE_SECONDS, "early by the measure"]].each do |apart, name|
    define_method(:"test_an_effect_end_#{name.tr(' ', '_')}_the_measured_distance_is_a_difference") do
      end_apart = VBlank::Playthroughs::HeardDifference.new(found: VBlank::Diagnostics::SoundMatch::Difference.new(at: 1.0, kind: :offset, expected: 1.0, got: 1.0 + apart))

      assert_equal [end_apart], differences_but_the_measured_end([end_apart])
    end
  end

  # Each way of playing has its own measured end, and the other's is a difference.
  def test_an_end_from_a_snapshot_is_not_the_measured_end_from_power_on_and_the_other_way_round
    from_a_snapshot = VBlank::Playthroughs::HeardDifference.new(found: VBlank::Diagnostics::SoundMatch::Difference.new(at: 1.0, kind: :offset, expected: 1.0, got: 1.0 + (MEASURED_END_LATE_SAMPLES_FROM_A_SNAPSHOT.fdiv(SNES_RATE))))

    assert_equal [from_a_snapshot], differences_but_the_measured_end([from_a_snapshot])
    assert_empty differences_but_the_measured_end([from_a_snapshot], samples: MEASURED_END_LATE_SAMPLES_FROM_A_SNAPSHOT)
  end

  def test_an_effect_end_the_measured_distance_after_is_not_a_difference
    measured = VBlank::Playthroughs::HeardDifference.new(found: VBlank::Diagnostics::SoundMatch::Difference.new(at: 1.0, kind: :offset, expected: 1.0, got: 1.0 + MEASURED_END_LATE_SECONDS))

    assert_empty differences_but_the_measured_end([measured])
  end

  private def effects_alone_beside(original, ours: game, presses: listen, **settings)
    VBlank::Playthroughs::HeardComparison.play(presses, ours, original, hearing: [:sound_effects, every_voice], **settings)
  end

  def test_the_effects_alone_sound_as_the_effect_with_no_tune
    assert_alike_but_for_the_ends_within_a_wake effects_alone_beside(game(tune: false))
  end

  # Nearest wrong: an effect a frame short ends 16.6 ms apart, past the wake.
  def test_an_effect_a_frame_short_ends_further_apart_than_a_wake
    short = effects_alone_beside(game(tune: false), ours: game(note_length: 9))

    assert_raises(Minitest::Assertion) { assert_alike_but_for_the_ends_within_a_wake short }
  end

  # Nearest wrong the other way: the first cartridge's effect rings on to the wake and the
  # second's is handed back half a frame early. The measured state is one-sided (ours alone stops
  # early), so an end half a frame LATE in ours is a difference, though it is the same distance.
  def test_an_effect_ending_half_a_frame_late_is_a_difference
    late = effects_alone_beside(game, ours: game(tune: false))

    assert_raises(Minitest::Assertion) { assert_alike_but_for_the_ends_within_a_wake late }
  end

  # Each frame is heard on the voices held at its end, read a frame ahead, so the effect alone is
  # first and last heard on the frames the effect with no tune is. Its level is a little under,
  # where the chip plays the first samples of a strike's last frame before the change reaches it.
  #
  # Held at its strictest where it can be: the same frames and the level within 5 percent on every
  # whole frame, and the register writes for the frame the effect ends on. That frame is cut off
  # at a wake part-way through it, so what its loudest sample says is sample phase (see
  # #assert_effect_ends_on_the_same_wake).
  def test_the_effects_alone_start_and_end_on_the_effects_own_frames
    assert_alike_but_for_the_ends_within_a_wake effects_alone_beside(game(tune: false), presses: listen_to_the_last_whole_frame)
    assert_effect_ends_on_the_same_wake game, game(tune: false)
  end

  # Nearest wrong: the tune takes the voice back a wake early, as an effect a frame short does.
  def test_an_effect_handed_back_a_wake_early_ends_on_another_wake
    assert_raises(Minitest::Assertion) { assert_effect_ends_on_the_same_wake game(note_length: 9), game(tune: false) }
  end

  def test_a_wrong_effect_is_named
    failure = assert_raises(Minitest::Assertion) do
      assert_heard_alike game, game(tune: false, volume: 6), listen, hearing: [:sound_effects, every_voice]
    end

    assert_match(/Heard alone: the sound effects, on the voices they held on the first cartridge/, failure.message)
    assert_match(/the loudness is -?[\d.]+ dB in the first/, failure.message)
  end

  # From a snapshot of a frame between two strikes, the effects alone are heard as from power-on: the
  # console a frame ahead opens from the same snapshot and plays each frame first, as it does there.
  def test_the_effects_alone_are_heard_from_a_snapshot_as_from_power_on
    ours = game
    original = game(tune: false)
    tape = listen.play(ours).tape
    Dir.mktmpdir("vblank-snapshots") do |folder|
      snapshots = VBlank::Playthroughs::SnapshotCache.new(folder)
      heard = lambda do |**kept|
        VBlank::Playthroughs::HeardComparison.play(tape, ours, original, hearing: [:sound_effects, every_voice], starting_after: 95, **kept)
      end
      cold = heard.call
      heard.call(snapshots: snapshots)
      warm = heard.call(snapshots: snapshots)

      struck_after_the_start = STRIKES.count { |at| at > 95 }
      assert_alike_but_for_the_ends_within_a_wake cold, strikes: struck_after_the_start
      assert_alike_but_for_the_ends_within_a_wake warm, strikes: struck_after_the_start, samples: MEASURED_END_LATE_SAMPLES_FROM_A_SNAPSHOT
      # bsnes's sound after a load is within a few thousandths of the console's
      # (SNESKit#frames_sound_settles_after_load), and the comparison holds each to the same
      # standard, so the two both pass and are the same length.
      assert_equal cold.first.samples.size, warm.first.samples.size
      assert_operator warm.mixed.notes, :>=, 1, "the effects are heard from the snapshot"
      settle = VBlank::Console.for(:snes).frames_sound_settles_after_load
      assert_equal [TAPE_FRAMES - 95 + settle] * 2, warm.frames_stepped
    end
  end

  # A cartridge file is only its bytes: nothing says where its sound player keeps who holds a voice.
  def test_a_cartridge_file_cannot_be_asked_for_its_sound_effects
    Dir.mktmpdir("cartridges") do |folder|
      path = File.join(folder, "original.sfc")
      game(tune: false).write(path)

      error = assert_raises(ArgumentError) do
        VBlank::Playthroughs::HeardComparison.play(listen, game, path, hearing: [:sound_effects, :sound_effects])
      end
      assert_match(/not built here/, error.message)
    end
  end
end
