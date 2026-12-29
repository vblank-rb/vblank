# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A Super Nintendo build's sound effects heard alone while its tune plays on under them.
#
# The build's sound player puts each recorded note in whichever place is free or ranks lowest
# (Runtime::Recordings), and each place sounds on a voice of its own, so an effect struck again
# lands on another voice, and the tune's next notes take the voices between. No list of voices hears
# the effect without some of the tune. `hearing: :sound_effects` follows the voices the effects
# hold, frame by frame, read off the sound player as the cartridge runs.
#
# The game is a tune whose eight recorded parts take every voice in turn, under an effect of one
# recorded note, ranked above it and struck four times. Its answer key is the same game with the
# tune never started, where the effect is the only sound.
#
# The recording is a square wave of sixteen samples, 500 Hz at C4, so its G5 is one whose pitch the
# comparison reads in a window. A wave of two samples is past the highest it reads at G5.
#
# ### Where each strike ends
#
# What is heard says where a strike starts, how loud it is and its pitch, and not where it ends. The
# comparison leaves a voice out from the first sample of the frame the sound player gives it back on
# (HeardComparison, its effects side), and the cartridge sounds the effect on into that frame, until
# the wake. So an end heard beside the tune is the comparison's own, and the ends are not compared
# as heard. The writes to the sound chip hold them. A voice keyed off dies away at one fixed rate (a
# release is 8 a sample with no setting: fullsnes, the DSP's envelope), and a voice keyed on again
# stops at once, so the write that does either decides the whole end.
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

  # +tune+ starts the tune on the second pass; +volume+ is the effect's note's, +key+ its note and
  # +note_length+ how many frames it sounds. +strikes+ are the passes the effect is struck on, and
  # +pan+ the speaker it sounds on where not both.
  # +spare_numbers+ are numbers the game keeps and nothing reads, which only make it longer to
  # start.
  private def game(tune: true, volume: 12, key: :G5, note_length: 10, strikes: STRIKES, spare_numbers: 0, pan: nil)
    VBlank.build("EFFECTS", console: :snes, out: nil, err: nil) do
      instrument :piano, pcm: ([60] * 8 + [-60] * 8) * 2000, rate: 8000, note: :C4
      parts = Array.new(8) do |k|
        Part.new(plays: :piano, notes: Array.new(12) { |n| Note.new(at: (n * 24) + (k * 3), key: :C3, length: 16) })
      end
      music = songs :music, [Score.new(tempo: 150, parts: parts)]
      strike = Score.new(tempo: 150, priority: 1, length: 14,
                         parts: [Part.new(plays: :piano, notes: [Note.new(at: 0, key: key, length: note_length, volume: volume, pan: pan)])])
      sfx = sound_effects :sfx, [strike]
      pass = 0
      spare = [0] * spare_numbers if spare_numbers.positive?
      game_loop do
        spare[pass % spare.size] += 3 if spare_numbers.positive?
        pass += 1
        music.play 0 if tune && pass == 2
        strikes.each { |at| sfx.play 0 if pass == at }
      end
    end
  end

  private def listen = VBlank.playthrough("listen") { wait frames: TAPE_FRAMES }

  # The same, stopping on the last whole frame the effect is heard on (LAST_WHOLE_FRAME): the frame
  # after it is only part of one.
  private def listen_to_the_last_whole_frame = VBlank.playthrough("listen") { wait frames: LAST_WHOLE_FRAME + 1 }

  KEY_ON = 0x4C
  KEY_OFF = 0x5C
  # The sound unit's first mailbox, as the game's processor writes it. Each turn the game sends the
  # sound unit is a new number there: one for each byte uploaded as the game starts, then one for
  # each wake of the sound program. So two builds that upload the same count one wake as the same
  # turn.
  TURN_PORT = VBlank::Console::SNESHardware::APUIO0

  # One strike of the effect, by the turn of the wake: the one that +ended+ its voice, with a
  # key-off or with the next key-on there (the tune's), and the one the sound player +handed_back+
  # the voice on, the first after which the effects no longer hold it. Either is nil where it never
  # was.
  Strike = Data.define(:ended, :handed_back)

  # A key-on or key-off the chip was written, and the frame as the cartridge stood at its end.
  VoiceKey = Data.define(:turn, :register, :voices)
  HeardFrame = Data.define(:turns, :held, :keys_written)

  # Each strike of +cartridge+'s effect, in the order struck. A strike's voice is the one the sound
  # player says the effects hold on its first frame, and its key-on is the last written to that
  # voice by then.
  private def strikes_of(cartridge)
    frames, keys = frames_and_keys_of(cartridge)
    starts = (1...frames.size).select { |at| frames[at - 1].held.empty? && !frames[at].held.empty? }
    starts.map do |start|
      voice = frames[start].held.first
      bit = 1 << VBlank::Diagnostics::SNESProbe::VOICE_NAMES.index(voice)
      keyed_on = (0...frames[start].keys_written).reverse_each.find do |at|
        keys[at].register == KEY_ON && keys[at].voices.anybits?(bit)
      end
      refute_nil keyed_on, "a strike's voice is not keyed on by the end of its first frame"
      ended = keys.drop(keyed_on + 1).find { |key| key.voices.anybits?(bit) }
      handed_back = frames.drop(start + 1).find { |frame| !frame.held.include?(voice) }
      Strike.new(ended: ended&.turn, handed_back: handed_back&.turns)
    end
  end

  # The frames of +cartridge+ over the tape, and every key-on and key-off written over them.
  private def frames_and_keys_of(cartridge)
    reader = VBlank::Playthroughs::Playthrough.power_on(cartridge)
    reader.step(1).watch_sound
    turns = 0
    keys = []
    frames = Array.new(TAPE_FRAMES) do
      step = reader.step(1)
      step.sound_writes.sort_by(&:sample).each do |write|
        turns += 1 if write.chip == :port && write.address == TURN_PORT
        next unless write.chip == :dsp && [KEY_ON, KEY_OFF].include?(write.address)
        next if write.value.zero?

        keys << VoiceKey.new(turn: turns, register: write.address, voices: write.value)
      end
      HeardFrame.new(turns: turns, held: step.sound_effect_voices, keys_written: keys.size)
    end
    [frames, keys]
  ensure
    reader&.close
  end

  private def assert_effects_end_on_the_same_wakes(ours, original)
    assert_strikes_end_alike strikes_of(original), strikes_of(ours)
  end

  # Every strike ends on one wake in both: with no tune it is keyed off on the wake the player gives
  # its voice back, and beside the tune it is ended on that wake and given back on it.
  private def assert_strikes_end_alike(wanted, got)
    assert_equal STRIKES.size, wanted.size, "every strike is followed"
    wanted.each do |strike|
      refute_nil strike.ended, "a strike with no tune is never ended"
      assert_equal strike.ended, strike.handed_back,
                   "a strike with no tune is not ended as its voice is given back"
    end
    assert_equal wanted, got, "a strike is ended, or its voice handed back, on another wake"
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

  private def effects_alone_beside(original, ours: game, presses: listen, **settings)
    VBlank::Playthroughs::HeardComparison.play(presses, ours, original,
                                               hearing: [:sound_effects, every_voice], **settings)
  end

  # Every difference but where a note ends (see "Where each strike ends" above): every note's start,
  # loudness, pitch and tone, and that none is missing or extra.
  private def assert_alike_but_for_the_ends(compared, strikes: STRIKES.size)
    others = compared.differences.reject { |difference| difference.found.kind == :offset }

    assert_empty others.map { |difference| [difference.found.kind, difference.found.at.round(3)] },
                 VBlank::Testing::HeardAlike.difference_message(compared)
    assert_operator compared.mixed.notes, :>=, strikes, "every strike is heard"
  end

  def test_the_effects_alone_sound_as_the_effect_with_no_tune
    assert_alike_but_for_the_ends effects_alone_beside(game(tune: false))
  end

  # Each speaker's effects alone, of +ours+ and of +original+. The comparison reads the speakers one
  # by one only where the two mixed have no difference, and against every voice they differ where
  # each note ends. So here the answer key is heard by its effects too, which ends each note where
  # the build's ends, and no difference is left out.
  private def effects_on_each_speaker(original, ours)
    VBlank::Playthroughs::HeardComparison.play(listen, ours, original, hearing: [:sound_effects, :sound_effects])
  end

  def test_the_effects_alone_sound_the_same_on_each_speaker
    compared = effects_on_each_speaker(game(tune: false), game)

    assert_predicate compared, :alike?, VBlank::Testing::HeardAlike.difference_message(compared)
    assert_equal %i[left right], compared.speakers&.keys, "the speakers are compared one by one"
    compared.speakers.each_value { |speaker| assert_operator speaker.notes, :>=, STRIKES.size, "every strike is heard on each speaker" }
  end

  # Nearest wrong: the effect on the left speaker where the right is wanted. Mixed, the two are
  # alike, so every difference is one speaker's.
  def test_an_effect_on_the_wrong_speaker_does_not_sound_alike
    compared = effects_on_each_speaker(game(tune: false, pan: :right), game(pan: :left))

    assert_equal %i[left right], compared.differences.map(&:speaker).uniq,
                 VBlank::Testing::HeardAlike.difference_message(compared)
  end

  # The effect struck as +ours+ says, held to the effect with no tune, is a difference of +kind+.
  private def assert_wrong_effect(kind, **ours)
    compared = effects_alone_beside(game(tune: false), ours: game(tune: false, **ours))
    failure = assert_raises(Minitest::Assertion) { assert_alike_but_for_the_ends compared }

    assert_includes compared.differences.map { |difference| difference.found.kind }, kind, failure.message
  end

  # Nearest wrong: one strike a frame late.
  def test_an_effect_struck_a_frame_late_does_not_sound_alike
    assert_wrong_effect :onset, strikes: [40, 77, 114, 151]
  end

  # Nearest wrong: the same effect a semitone up.
  def test_an_effect_a_semitone_off_does_not_sound_alike
    assert_wrong_effect :pitch, key: :Gs5
  end

  # Nearest wrong: the same effect two and a half decibels quieter, 9 of the chip's 15 against 12.
  def test_a_quieter_effect_does_not_sound_alike_with_the_ends_left_out
    assert_wrong_effect :loudness, volume: 9
  end

  # Nearest wrong: one strike of the four missing.
  def test_a_missing_effect_does_not_sound_alike
    assert_wrong_effect :extra_note, strikes: [40, 77, 151]
  end

  def test_each_strike_ends_on_the_same_wake_as_with_no_tune
    assert_effects_end_on_the_same_wakes game, game(tune: false)
  end

  # A build that takes a little longer to start, or a frame longer, sounds and ends its effects the
  # same: how long a game takes to start decides neither.
  [33, 65].each do |numbers|
    define_method(:"test_a_build_keeping_#{numbers}_more_numbers_ends_its_effects_the_same") do
      longer = game(spare_numbers: numbers)
      original = game(tune: false, spare_numbers: numbers)

      assert_alike_but_for_the_ends effects_alone_beside(original, ours: longer)
      assert_effects_end_on_the_same_wakes longer, original
    end
  end

  # Nearest wrong: an effect a frame short is ended a wake early.
  def test_an_effect_a_frame_short_ends_on_an_earlier_wake
    assert_raises(Minitest::Assertion) do
      assert_effects_end_on_the_same_wakes game(note_length: 9), game(tune: false)
    end
  end

  # Nearest wrong the other way: an effect a frame long is ended a wake late.
  def test_an_effect_a_frame_long_ends_on_a_later_wake
    assert_raises(Minitest::Assertion) do
      assert_effects_end_on_the_same_wakes game(note_length: 11), game(tune: false)
    end
  end

  # Nearest wrong, one strike at a time and one thing at a time, against what the effect with no
  # tune was written.
  def test_any_one_strike_ended_apart_from_its_wake_is_a_difference
    wanted = strikes_of(game(tune: false))
    wrongs = [
      ->(strike) { strike.with(ended: strike.ended - 1) },          # ended a wake early
      ->(strike) { strike.with(ended: strike.ended + 1) },          # ended a wake late
      ->(strike) { strike.with(ended: nil, handed_back: nil) },     # never ended
      ->(strike) { strike.with(ended: nil) }                        # given back, never ended
    ]

    wrongs.product((0...STRIKES.size).to_a).each do |wrong, at|
      got = wanted.each_with_index.map { |strike, index| index == at ? wrong.call(strike) : strike }

      assert_raises(Minitest::Assertion) { assert_strikes_end_alike wanted, got }
    end
  end

  # Each frame is heard on the voices held at its end, read a frame ahead, so the effect alone is
  # first and last heard on the frames the effect with no tune is. Its level is a little under,
  # where the chip plays the first samples of a strike's last frame before the change reaches it.
  # Stopped on the last whole frame, the part of a frame after it is not judged.
  def test_the_effects_alone_sound_alike_on_every_whole_frame
    whole = effects_alone_beside(game(tune: false), presses: listen_to_the_last_whole_frame)

    assert_alike_but_for_the_ends whole
  end

  def test_a_wrong_effect_is_named
    failure = assert_raises(Minitest::Assertion) do
      assert_heard_alike game, game(tune: false, volume: 6), listen, hearing: [:sound_effects, every_voice]
    end

    assert_match(/Heard alone: the sound effects, on the voices they held on the first cartridge/, failure.message)
    assert_match(/the loudness is -?[\d.]+ dB in the first/, failure.message)
  end

  # From a snapshot of a frame between two strikes, the effects alone are heard as from power-on:
  # the console a frame ahead opens from the same snapshot and plays each frame first, as it does
  # there.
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
      assert_alike_but_for_the_ends cold, strikes: struck_after_the_start
      assert_alike_but_for_the_ends warm, strikes: struck_after_the_start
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
