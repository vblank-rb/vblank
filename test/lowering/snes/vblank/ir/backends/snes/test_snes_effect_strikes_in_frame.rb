# frozen_string_literal: true

require "test_helper"
require "effect_strikes_heard"
require "slow_pass_games"

# A sound effect on the sound driver's timer, struck inside the frame on the Super Nintendo
# (Runtime::SoundProgram). Its notes are as far apart in time as their ticks, not rounded to the
# frames they fall in: a tick of 50 a second is a frame and a fifth, so notes three ticks apart are
# 60 milliseconds apart, where frames would put them three or four frames apart, 50 or 67. A
# console's own sound driver runs its effects on the sound unit's timer 0 and keys each note on as
# its tick comes (fullsnes, "SNES APU SPC700 I/O Ports").
#
# Measured in the emulator's sound: where each note is first heard, rising out of the silence the
# one before it left, counted in sample pairs from power-on, and the pairs a second the emulator
# gives out, from how many its frames held.
class TestSNESEffectStrikesInFrame < Minitest::Test
  # A game that asks for sound effects on a sound driver's timer is played by the sound unit's own program
  # (Runtime::SoundProgram), which wakes on timer 0 and keys each note on at the wake its tick falls on, and takes
  # a request in at the first wake past the blank that sent it (IR::SoundTimeline). So a note is as far from the
  # one before as the wakes between their ticks, a whole number of wakes, not a number of frames. The answers
  # below are those wakes', read in the emulator's sound.

  include EffectStrikesHeard

  # The most wakes a second the sound program's dearest wake fits in one tick of its timer (EffectWakeCost#fits?),
  # found by building this file's effect on dividers of the sound unit's timer from 17 up: 8000 counts a second over 30.
  MOST_WAKES_A_SECOND = Rational(8000, 30)

  # The sound driver's wakes a second for an effect ticking +rate+ times a second: twice as often, or the most the
  # program fits where that is more, on a divider of the sound unit's timer (8000 counts a second;
  # SoundProgram.timer_clock), the most whole counts that keep the wakes at that or fewer.
  private def driver_wakes(console, rate)
    return super unless console == :snes

    Rational(8000, (Rational(8000) / [2 * rate, MOST_WAKES_A_SECOND].min).ceil)
  end

  # The sound program does not play a note at a volume of nought yet, so the silent part has no
  # notes.
  private def silent_square_part(_notes) = Part.new(notes: [])

  DSP = VBlank::IR::Backends::SNES::DSPWrites
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  HEARD_ABOVE = 400
  SOUND_UNIT = Rational(32_040, 32_000) # how much faster the sound unit's clock runs than named (the SNESdev wiki, "S-SMP")
  SILENCE = 160 # pairs no louder than that in a row: longer than any wave of the note passing nought
  PLAYED_ON = 10
  FRAMES = 120
  # Within this many pairs of the tick's own time, about a millisecond: a count of the sound unit's
  # timer is an eighth of one, and the console sends each frame's mark a little after the frame
  # begins, not always alike. Frames would put a note out by a fifth of a frame or more, some 160.
  NEAR = 48
  # The turns of a busy loop that make a pass take two and a half frames' work, so every such pass
  # takes three frames, however much the frame's sound work varies: measured in the emulator as the
  # test runs (SlowPassGames), since a count written down takes more or fewer frames as the lowering
  # gets quicker, and a slow game whose passes take six frames on some and seven on others has a gap
  # between them where the sound unit's frames cannot follow both.
  private def slow_work = (Ractor.current[:strikes_slow_work] ||= SlowPassGames.slow_pass_turns(:snes) * 5 / 3)

  # +notes+ notes +apart+ ticks apart, each +lasting+ ticks then a rest, at +rate+ ticks a second,
  # their keys +keys+ in turn. With +work+ each pass of the game counts that high first, and with
  # +song+ a tune of three parts, a note on each every sixteenth, plays beside them. The effect plays
  # on the first pass +played_on+ frames from power-on or later: counted in frames, not passes, since
  # the build with the tune sends a longer sound program and starts its passes later, and its notes
  # are compared with those of the build without at the same moments. With +filled+ the game keeps
  # that many more variables, each set once before the loop. Without +on_timer+ the effect counts frames;
  # with it the sound driver wakes +interrupts+ times a second, or twice as often as the effect ticks, or
  # 480 times a second where that is more than a frame can play (EffectStrikesHeard#driver_wakes).
  private def game(**) = VBlank.build("STRIKES", console: :snes, out: nil, err: nil, &game_code(**))

  # ...as a program, for a checked run.
  private def game_program(**)
    builder = Builder.new
    builder.instance_eval(&game_code(**))
    builder.finalize_program
    builder.program.copy.tap { |program| program.console = :snes }
  end

  private def game_code(rate:, apart:, lasting:, notes: 5, keys: [:E5], work: 0, song: false, played_on: PLAYED_ON,
                          slow_once_on: nil, filled: 0, on_timer: true, interrupts: nil)
    slow_once_turns = slow_work if slow_once_on
    struck = (0...notes).map { |n| Note.new(at: n * apart, key: keys[n % keys.size], length: lasting) }
    effect = Score.new(tempo: rate, ticks_per_beat: 60, length: notes * apart, plays_once: true, parts: [Part.new(notes: struck)])
    wakes = (interrupts || driver_wakes(:snes, rate) if on_timer)
    # A tune of a wave part and a noise part, a note on each every sixteenth (6 ticks of 24 a beat): on voices other than
    # the one the effect's notes are heard on, so its own notes are not taken for the effect's.
    sixteenths = ->(key, plays) { Part.new(plays: plays, notes: (0...16).map { |n| Note.new(at: n * 6, key: key, length: 5) }) }
    tune = Score.new(tempo: 120, ticks_per_beat: 24, length: 96, parts: [sixteenths.(:C3, :noise), sixteenths.(:C4, :wave)])
    proc do
      sound_driver interrupts_per_second: wakes if wakes
      if song
        music = songs(:music, [tune])
        music.play 0
      end
      # `var`: numbers that only take up room, by made-up names; an Array would be a list, kept
      # elsewhere.
      Array.new(filled) { |n| var(:"filled_#{n}", 0) }.each_with_index { |kept, n| kept.write_value(n) }
      sfx = sound_effects :sfx, { chime: effect }
      pass = 0
      started = 0
      busy = 0
      slowed = 0
      game_loop do
        pass += 1
        if started == 0 && frames_since_power_on >= played_on
          started = 1
          sfx.play :chime
        end
        repeat(work) { busy += 1 } if work.positive?
        if slow_once_on
          if slowed == 0 && frames_since_power_on >= slow_once_on
            slowed = 1
            repeat(slow_once_turns) { busy += 1 }
          end
        end
      end
    end
  end

  Heard = Data.define(:onsets, :pairs_a_second, :recording, :passes)

  # The sample pair, counted from power-on, each note is first heard at, the pairs a second, the
  # left speaker's recording, and how many passes the game played.
  private def heard(cartridge)
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
    reader.hearing(only: [:"voice#{DSP::CHANNEL_VOICES.fetch(1)}"])
    pairs = []
    FRAMES.times do
      reader.step(1)
      pairs.concat(reader.last_frame_samples.each_slice(2).map { |pair| pair.map(&:abs).max })
    end
    quiet_for = SILENCE
    onsets = pairs.each_with_index.filter_map do |loudness, at|
      rises = quiet_for >= SILENCE && loudness > HEARD_ABOVE
      quiet_for = loudness > HEARD_ABOVE ? 0 : quiet_for + 1
      at if rises
    end
    Heard.new(onsets: onsets, pairs_a_second: Rational(pairs.size, FRAMES) / VBlank::Console::SUPER_NINTENDO.frame_seconds,
              recording: VBlank::Diagnostics::SoundRecording.heard_in(reader, frames: FRAMES, speaker: :left),
              passes: reader.var(:pass))
  ensure
    reader&.close
  end

  private def wake_pairs(rate) = 32_040.0 / driver_wakes(:snes, rate)

  private def assert_struck_apart(rate:, apart:, lasting:, notes: 5, near: NEAR, **)
    sound = heard(game(rate: rate, apart: apart, lasting: lasting, notes: notes, **))
    yield sound if block_given?
    expected = apart * sound.pairs_a_second / rate

    assert_equal notes, sound.onsets.size, "every note heard on its own: #{sound.onsets.inspect}"
    # The first note is struck as the effect starts, at the frame's start (Reference::Player#advance);
    # the notes after it are struck on their ticks.
    sound.onsets.drop(1).each_cons(2) do |was, now|
      assert_in_delta expected, now - was, near, "notes #{apart} ticks apart at #{rate} a second: #{sound.onsets.inspect}"
    end
  end

  # A driver's own interrupt (`interrupts_per_second:`): 8000 / 0x60, a timer's divider worked out, is
  # 83 and a third a second, 384 of the sound unit's samples apart. A tempo of 51 ticks a second is
  # counted on it, so notes two ticks apart are three or four interrupts apart, and each key-on falls
  # on the interrupts' grid.
  INTERRUPTS = Rational(8000, 0x60)
  INTERRUPT_SAMPLES = 384
  KEY_ON = 0x4C
  GRID_NEAR = 24 # samples, under a millisecond: the wake keys its note on a little after it begins, by the work it does first

  def test_notes_on_a_drivers_interrupt_are_struck_on_its_grid
    rom = game(rate: 51, apart: 2, lasting: 1, notes: 8, interrupts: INTERRUPTS)
    key_ons = VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      Array.new(FRAMES) { probe.step.sound_writes }.flatten.select do |write|
        write.chip == :dsp && write.address == KEY_ON && write.value.positive?
      end
    end
    gaps = key_ons.map(&:sample).each_cons(2).map { |was, now| now - was }

    assert_equal 7, gaps.size, "a key-on for every note"
    gaps.each do |gap|
      interrupts = (gap / INTERRUPT_SAMPLES).round

      assert_includes 2..4, interrupts, "notes two ticks apart: #{gaps.map(&:to_f).inspect}"
      assert_in_delta interrupts * INTERRUPT_SAMPLES, gap, GRID_NEAR, "on the interrupts' grid: #{gaps.map(&:to_f).inspect}"
    end
    # The first note is struck at the wake that took the request in; the six after it are two ticks of 51 a second
    # apart each, 3.27 wakes of 83 and a third a second, which come to 20 of them, give or take the one that a tick's
    # place among the wakes moves.
    later = gaps.drop(1).sum / INTERRUPT_SAMPLES
    assert_in_delta 6 * 2 * INTERRUPTS / 51, later, 1, "six gaps of two ticks: #{gaps.map(&:to_f).inspect}"
  end

  def test_notes_a_frame_and_a_fifth_of_ticks_apart_are_struck_as_far_apart_as_their_ticks
    assert_struck_apart(rate: 50, apart: 3, lasting: 1)
  end

  # A game whose variables fill the first 8K of work RAM keeps the runtime's tables past it
  # (Memory#reserve_table), where each read of the line ahead is a byte longer (Memory#indexed). Its
  # effects still build, and strike as far apart as their ticks.
  FILLING = 2100

  def test_a_game_that_fills_the_first_8k_strikes_its_notes_as_far_apart_as_their_ticks
    assert_struck_apart(rate: 50, apart: 3, lasting: 1, filled: FILLING)
  end

  def test_a_game_that_fills_the_first_8k_plays_its_effect_as_the_interpreter_does
    VBlank::IR::Backends::SNES::CheckedRun.new.run(game_program(rate: 50, apart: 3, lasting: 1, filled: FILLING), frames: PLAYED_ON + 30)
  end

  # The first note is struck at the first wake past the blank that took the request in (IR::SoundTimeline): the
  # same blank the effect counted in frames is struck at, so at most one wake later. Asked for from six frames
  # running, each holding the timer's wake at a different place.
  FIRST_HEARD_FROM = (10..15)
  def test_the_first_note_is_heard_at_the_first_wake_after_the_frame_the_effect_is_taken_up
    FIRST_HEARD_FROM.each do |played_on|
      timed = heard(game(rate: 50, apart: 3, lasting: 1, played_on: played_on))
      framed = heard(game(rate: 50, apart: 3, lasting: 1, played_on: played_on, on_timer: false))
      wake_pairs = timed.pairs_a_second / (driver_wakes(:snes, 50) * SOUND_UNIT)
      late = timed.onsets.first - framed.onsets.first

      assert_operator late, :>=, -NEAR, "asked for from frame #{played_on}: the timed effect is no earlier than the framed one"
      assert_operator late, :<=, wake_pairs + NEAR, "asked for from frame #{played_on}: heard within a wake of it"
    end
  end

  # Four ticks a frame: each note falls on the wake its tick comes at. The driver wakes as often as the program fits (266 and
  # two thirds a second), little more than a wake a tick, so a note is out by a wake at most from where its tick falls.
  def test_notes_on_later_ticks_of_a_frame_are_struck_at_their_own_ticks
    assert_struck_apart(rate: 240, apart: 5, lasting: 2, near: wake_pairs(240) + NEAR)
  end

  # A game whose pass takes several frames plays the music of all of them as its wait ends, one after
  # the other, and sends them together: each frame's notes are struck a frame after the one before's,
  # their ticks apart, not all at once as they come.
  def test_a_game_slower_than_the_frames_strikes_its_notes_as_far_apart_as_their_ticks
    assert_struck_apart(rate: 50, apart: 3, lasting: 1, notes: 8, keys: %i[A5 E5], work: slow_work) do |sound|
      assert_operator sound.passes, :<=, FRAMES / 2, "every pass takes two frames or more"
    end
  end

  # One pass that takes several frames sends their notes together, struck a frame apart, so they are
  # late. The passes after it are each a frame again, and their notes come back to their ticks within
  # SETTLED_FRAMES of it, rather than staying late by the frames the slow pass took.
  SLOW_ONCE_ON = 24
  SETTLED_FRAMES = 50
  def test_notes_after_one_slow_pass_come_back_to_their_ticks
    steady = heard(game(rate: 50, apart: 3, lasting: 1, notes: 24, keys: %i[A5 E5]))
    slowed = heard(game(rate: 50, apart: 3, lasting: 1, notes: 24, keys: %i[A5 E5], slow_once_on: SLOW_ONCE_ON))
    settled_from = (SLOW_ONCE_ON + SETTLED_FRAMES) * steady.pairs_a_second * VBlank::Console::SUPER_NINTENDO.frame_seconds
    expected = steady.onsets.select { |at| at >= settled_from }
    got = slowed.onsets.select { |at| at >= settled_from - NEAR }.first(expected.size)

    refute_empty expected
    assert_equal expected.size, got.size, "notes after the slow pass: #{got.inspect}, steady: #{expected.inspect}"
    expected.zip(got).each { |want, have| assert_in_delta want, have, NEAR, "notes after the slow pass: #{got.inspect}, steady: #{expected.inspect}" }
  end

  # The two recordings of the effect's voice sound alike, the one standard way
  # (Diagnostics::SoundMatch): lined up, then each note's start and end, and the loudness, pitch and
  # tone in each window of a fixed length that the voice sounds all through and no note starts in.
  # A short note has few such windows or none. Something must be heard: two silent recordings would
  # have nothing to differ in.
  private def assert_recordings_alike(expected, got)
    match = VBlank::Diagnostics::SoundMatch.compare(expected, got)

    assert_operator match.notes, :>, 0, "nothing is heard to compare"
    assert_predicate match, :match?, match.report
    match
  end

  # The notes the effect plays where pitches are compared beside a tune: eight for the comparison,
  # after one more. It reads no pitch in a window that holds a note's start, and the first note is
  # in no other window. So each note's wave is read too, the first one's with the rest.
  PITCHED_NOTES = 9

  private def pitched(rate:, apart:, lasting:, keys: %i[A5 E5], **)
    heard(game(rate: rate, apart: apart, lasting: lasting, notes: PITCHED_NOTES, keys: keys, **))
  end

  # The length of the effect's voice's wave a little after each of +sound+'s note starts, in pairs:
  # the middle distance between its rises through nought over PITCH_WINDOW pairs. A5's wave is 55
  # pairs at the emulator's 48,000 a second and E5's 73. Two right builds differ by a pair at most,
  # and a semitone moves the length by three or more.
  PITCH_WINDOW = 400
  WAVE_NEAR = 2
  private def wave_lengths(sound)
    sound.onsets.map do |at|
      rises = sound.recording.samples[(at + 60)...(at + 60 + PITCH_WINDOW)].each_cons(2).each_with_index
                   .filter_map { |(was, now), i| i if was.negative? && !now.negative? }
      apart = rises.each_cons(2).map { |a, b| b - a }.sort
      apart.empty? ? 0 : apart[apart.size / 2]
    end
  end

  private def assert_same_wave_lengths(alone, beside)
    assert_equal PITCHED_NOTES, alone.onsets.size
    assert_equal PITCHED_NOTES, beside.onsets.size
    expected = wave_lengths(alone)
    got = wave_lengths(beside)
    expected.zip(got).each do |want, have|
      assert_in_delta want, have, WAVE_NEAR, "each note's wave beside the tune: #{got.inspect}, alone: #{expected.inspect}"
    end
  end

  # The sound unit's program plays a tune beside the effect, writing both at its wakes. Each of the
  # effect's notes is still heard at its own pitch, as without the tune: its wave is as long, and
  # the two recordings sound alike. They are lined up first, since a build with a tune sends a
  # longer sound program and asks for the effect a little later.
  def test_each_note_keeps_its_own_pitch_beside_a_tune
    alone = pitched(rate: 50, apart: 3, lasting: 2)
    beside = pitched(rate: 50, apart: 3, lasting: 2, song: true)

    assert_same_wave_lengths alone, beside
    assert_recordings_alike alone.recording, beside.recording
  end

  # Nearly two ticks a frame, on 133 wakes a second: the most the program fits beside a tune of two parts is 8000/60
  # (dividers of 56 and below were refused when this was written), and an effect must tick less often than the driver wakes.
  LATER_TICK_WAKES = Rational(8000, 60)
  private def on_later_ticks(apart:, lasting:, **) = pitched(rate: 100, apart: apart, lasting: lasting, interrupts: LATER_TICK_WAKES, **)

  # Notes five ticks apart are six and two thirds wakes apart, so each falls at another place
  # between two wakes than the one before. A note of 20 ms is too short for the comparison's
  # windows, so only its wave is read.
  def test_each_note_on_later_ticks_keeps_its_own_pitch_beside_a_tune
    assert_same_wave_lengths on_later_ticks(apart: 5, lasting: 2), on_later_ticks(apart: 5, lasting: 2, song: true)
  end

  # The same ticks and wakes with notes long enough for the comparison to read: seven ticks apart,
  # lasting five.
  def test_longer_notes_on_later_ticks_sound_alike_beside_a_tune
    alone = on_later_ticks(apart: 7, lasting: 5)
    beside = on_later_ticks(apart: 7, lasting: 5, song: true)

    assert_equal PITCHED_NOTES, beside.onsets.size
    assert_recordings_alike alone.recording, beside.recording
  end

  # The keys the effect plays with one note a semitone up: its sixth, or its first.
  SIXTH_NOTE_SHARP = %i[A5 E5 A5 E5 A5 F5 A5 E5 A5].freeze
  FIRST_NOTE_SHARP = %i[As5 E5 A5 E5 A5 E5 A5 E5 A5].freeze

  # The nearest wrong: one note a semitone off. A note in the middle is found both ways, and the
  # first by its wave.
  def test_one_note_a_semitone_off_beside_a_tune_is_a_difference
    alone = pitched(rate: 50, apart: 3, lasting: 2)
    beside = pitched(rate: 50, apart: 3, lasting: 2, keys: SIXTH_NOTE_SHARP, song: true)
    first = pitched(rate: 50, apart: 3, lasting: 2, keys: FIRST_NOTE_SHARP, song: true)

    assert_raises(Minitest::Assertion) { assert_same_wave_lengths alone, beside }
    failure = assert_raises(Minitest::Assertion) { assert_recordings_alike alone.recording, beside.recording }
    assert_match "the pitch is", failure.message
    assert_raises(Minitest::Assertion) { assert_same_wave_lengths alone, first }
  end

  # The nearest wrong on later ticks, in the short notes and in the longer ones.
  def test_one_note_a_semitone_off_on_later_ticks_is_a_difference
    short = on_later_ticks(apart: 5, lasting: 2)
    short_wrong = on_later_ticks(apart: 5, lasting: 2, keys: SIXTH_NOTE_SHARP, song: true)
    long = on_later_ticks(apart: 7, lasting: 5)
    long_wrong = on_later_ticks(apart: 7, lasting: 5, keys: SIXTH_NOTE_SHARP, song: true)

    assert_raises(Minitest::Assertion) { assert_same_wave_lengths short, short_wrong }
    failure = assert_raises(Minitest::Assertion) { assert_recordings_alike long.recording, long_wrong.recording }
    assert_match "the pitch is", failure.message
  end

  # A burst of ticks, each striking a note of its own, then +held+ held: however long the burst, the
  # held note sounds at its own pitch, since the sound unit's program writes a note's pitch and its
  # key-on in one wake. Recorded over frames HELD_FRAMES, while the note is held.
  #
  # The effect ticks 250 times a second, and the driver wakes 8000/30 times a second, the most the program fits
  # (MOST_WAKES_A_SECOND): the effect must tick less often than the driver wakes.
  HELD_FRAMES = (20...36)
  private def held_note(burst, held: :G5)
    notes = (0...burst).map { |n| Note.new(at: n, key: n.even? ? :C4 : :C6, length: 1) }
    notes << Note.new(at: burst, key: held, length: 120)
    effect = Score.new(tempo: 250, ticks_per_beat: 60, length: burst + 120, plays_once: true, parts: [Part.new(notes: notes)])
    cartridge = VBlank.build("STRIKES", console: :snes, out: nil, err: nil) do
      sound_driver interrupts_per_second: MOST_WAKES_A_SECOND
      sfx = sound_effects :sfx, { chime: effect }
      pass = 0
      game_loop do
        pass += 1
        sfx.play :chime if pass == PLAYED_ON
      end
    end
    whole = heard(cartridge).recording
    pairs_a_frame = whole.samples.size / FRAMES
    VBlank::Diagnostics::SoundRecording.new(samples: whole.samples[(HELD_FRAMES.begin * pairs_a_frame)...(HELD_FRAMES.end * pairs_a_frame)],
                                            rate: whole.rate, frame_seconds: whole.frame_seconds)
  end

  # The fewest windows of the held note the comparison reads in HELD_FRAMES: all but the one the
  # recording starts in.
  HELD_WINDOWS = 4

  # Held to the same note with no burst before it.
  def test_a_note_after_more_ticks_than_the_line_holds_sounds_at_its_own_pitch
    alone = held_note(0)

    [8, 16].each do |burst|
      assert_operator assert_recordings_alike(alone, held_note(burst)).windows, :>=, HELD_WINDOWS, "a burst of #{burst}"
    end
  end

  # The nearest wrong: the held note a semitone off.
  def test_a_held_note_a_semitone_off_is_a_difference
    failure = assert_raises(Minitest::Assertion) { assert_recordings_alike(held_note(0), held_note(16, held: :Gs5)) }

    assert_match "the pitch is", failure.message
  end

  # The checked run holds the sound unit's registers to the interpreter's log at every pass, those
  # whose notes are still listed to be struck among them: it reads the registers as those commands
  # leave them. A frame's notes are struck a little after their ticks, so a tick late in a frame is
  # still listed as the frame ends.
  def test_the_checked_run_reads_the_registers_at_every_pass_while_notes_wait_to_be_struck
    frames = PLAYED_ON + 30
    run = VBlank::IR::Backends::SNES::CheckedRun.new.run(game_program(rate: 50, apart: 3, lasting: 1), frames: frames)
    quiet = VBlank::IR::Backends::SNES::CheckedRun.new.run(game_program(rate: 50, apart: 3, lasting: 1, played_on: frames * 2),
                                                            frames: frames)

    assert_equal quiet.dsp_reads.size, run.dsp_reads.size
  end

  # ### The game's own sound over an effect
  #
  # The game's `beep` or `wave` on a driver's timer is made at the blank that ends the pass that
  # asked for it, and the effect's next tick on that voice writes over it, as the interpreter's
  # sound program says. Each is heard at that blank, within an eighth of a frame, and at a tick a
  # frame and a fifth it is gone again before the frame ends.

  GAME_SOUND_NEAR = Rational(1, 8)
  GAME_SOUND_RATE = 50

  # The two measures of a game's sound, on made-up samples. Its frame's last samples are short
  # where the sound is held, and also where it comes back after a long run of the effect's note, or
  # where the frame's end cuts that note's wave short. The long run is found after its onset.
  def test_the_measures_of_a_sound_held_to_the_frames_end
    held = square_samples(20, 534)
    back = square_samples(20, 200) + square_samples(120, 120) + square_samples(20, 214)
    cut = square_samples(20, 200) + square_samples(120, 120) + square_samples(3, 12) + square_samples(32, 32)

    assert_equal [[true, false], [true, true], [true, true]], [held, back, cut].map { |frame| measures_of(frame) }
  end

  private def measures_of(last_frame)
    low = square_samples(120, 534)
    heard = game_sound_onset(Array.new(EffectStrikesHeard::SOUNDED_ON) { low } + [last_frame])
    [heard.held_to_frame_end, heard.long_run_after_onset]
  end

  # +count+ samples that cross nought every +half+.
  private def square_samples(half, count) = Array.new(count) { |at| (at / half).even? ? 9 : -9 }

  def test_the_games_beep_is_heard_at_the_blank_over_four_ticks_a_frame
    heard = assert_game_sound_heard_at_blank(:beep, rate: RATE)

    assert heard.long_run_after_onset, "the beep held to the frame's end, though the effect writes the voice on every tick"
  end

  def test_the_games_beep_over_an_effect_is_rewritten_by_the_effects_next_tick
    heard = assert_game_sound_heard_at_blank(:beep, rate: GAME_SOUND_RATE)

    assert heard.long_run_after_onset, "the beep held to the frame's end, though the effect writes the voice on every tick"
  end

  def test_the_games_wave_over_an_effect_is_rewritten_by_the_effects_next_tick
    heard = assert_game_sound_heard_at_blank(:wave, rate: GAME_SOUND_RATE)

    assert heard.long_run_after_onset, "the wave held to the frame's end, though the effect writes the voice on every tick"
  end

  def test_the_tune_taking_back_a_voice_the_effect_lets_go_is_heard_on
    assert_tune_heard_after_effect_lets_go(:snes)
  end

  # The game's +sound+ asked over the effect ticking +rate+ times a second: the checked run holds
  # the cartridge to the interpreter, and the sound is first heard at the blank that ends the pass
  # that asked for it.
  private def assert_game_sound_heard_at_blank(sound, rate:)
    VBlank::IR::Backends::SNES::CheckedRun.new.run(game_sound_program(:snes, sound, rate), frames: EffectStrikesHeard::FRAMES)
    heard = game_sound_heard(console: :snes, on_timer: true, sound: sound, rate: rate)

    refute_nil heard.onset, "the game's #{sound} heard over the effect"
    assert_in_delta EffectStrikesHeard::SOUNDED_ON + 1, heard.onset, GAME_SOUND_NEAR, "the game's #{sound} first heard"
    heard
  end
end
