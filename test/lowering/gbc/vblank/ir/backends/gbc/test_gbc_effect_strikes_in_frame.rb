# frozen_string_literal: true

require "test_helper"
require "effect_strikes_heard"

# A sound effect on the sound driver's timer, played by the Color's sound program at the driver's
# wakes. Its notes are as far apart in time as their ticks, not rounded to their frames:
# a tick of 50 a second is a frame and a fifth, so notes three ticks apart are 60 milliseconds
# apart, where frames would put them three or four frames apart, 50 or 67.
#
# Measured in the emulator's sound: where each note is first heard, rising out of the silence the
# one before it left, in frames from power-on: the frame whose sound holds it, and how far through
# that frame's sample pairs it is.
class TestGBCEffectStrikesInFrame < Minitest::Test
  include EffectStrikesHeard

  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  HEARD_ABOVE = 1000 # well under a note, and above the voice ringing as it falls quiet after a rest
  SILENCE = 120 # pairs no louder than that in a row: longer than any wave of the note passing nought
  PLAYED_ON = 10
  FRAMES = 120
  # Within a millisecond and a half of the tick's own time. A line is some 109 microseconds and the
  # timer's count some 122, and fourteen notes in a row measured here lie within a millisecond of
  # one another against their ticks: a strike that comes while interrupts are held off, as the
  # sprite table is copied in the blank, waits for them. Frames would put a note out by a fifth of a
  # frame or more, 3 milliseconds.
  NEAR_SECONDS = Rational(3, 2000)
  # The pass of a game that does this much work in each takes two frames or more (the test checks).
  SLOW_WORK = 3000

  # +notes+ notes +apart+ ticks apart, each +lasting+ ticks then a rest, at +rate+ ticks a second.
  # With +work+ each pass of the game counts that high first. The effect plays on pass +played_on+.
  # The sound driver wakes twice as often as the effect ticks, or 477 times a second where that is
  # more than a frame can play (EffectStrikesHeard#driver_wakes).
  private def game(rate:, apart:, lasting:, notes: 5, work: 0)
    struck = (0...notes).map { |n| Note.new(at: n * apart, key: :E5, length: lasting) }
    effect = Score.new(tempo: rate, ticks_per_beat: 60, length: notes * apart, plays_once: true,
                       parts: [Part.new(notes: struck)])
    wakes = driver_wakes(:gbc, rate)
    VBlank.build("STRIKES", console: :gbc, out: nil, err: nil) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      sfx = sound_effects :sfx, { chime: effect }
      pass = var :pass, 0
      busy = var :busy, 0
      game_loop do
        pass += 1
        sfx.play :chime if pass == PLAYED_ON
        repeat(work) { busy += 1 } if work.positive?
      end
    end
  end

  Heard = Data.define(:onsets, :passes)

  # The frame, with the share of it gone by, each note is first heard at, and how many passes the
  # game played. The sound switching on at power-on is heard first, and is not a note.
  private def heard(cartridge, frames: FRAMES)
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
    quiet_for = SILENCE
    onsets = []
    frames.times do |frame|
      reader.step(1)
      next if frame < PLAYED_ON - 1

      pairs = reader.last_frame_samples.each_slice(2).map { |pair| pair.map(&:abs).max }
      pairs.each_with_index do |loudness, at|
        onsets << (frame + Rational(at, pairs.size)) if quiet_for >= SILENCE && loudness > HEARD_ABOVE
        quiet_for = loudness > HEARD_ABOVE ? 0 : quiet_for + 1
      end
    end
    Heard.new(onsets: onsets, passes: reader.var(:pass))
  ensure
    reader&.close
  end

  private def assert_struck_apart(rate:, apart:, lasting:, notes: 5, **)
    sound = heard(game(rate: rate, apart: apart, lasting: lasting, notes: notes, **))
    yield sound if block_given?
    frame_seconds = VBlank::Console::COLOR.frame_seconds
    expected = Rational(apart, rate) / frame_seconds
    shown = sound.onsets.map { |at| at.to_f.round(3) }

    assert_equal notes, sound.onsets.size, "every note heard on its own: #{shown.inspect}"
    # The first note is struck as the effect starts, at the frame's start (Reference::Player#advance);
    # the notes after it are struck on their ticks.
    sound.onsets.drop(1).each_cons(2) do |was, now|
      assert_in_delta expected, now - was, NEAR_SECONDS / frame_seconds,
                      "notes #{apart} ticks apart at #{rate} a second, #{expected.to_f.round(3)} frames: #{shown.inspect}"
    end
  end

  def test_notes_a_frame_and_a_fifth_of_ticks_apart_are_struck_as_far_apart_as_their_ticks
    assert_struck_apart(rate: 50, apart: 3, lasting: 1)
  end

  # Four ticks a frame: each note falls on whichever of its frame's ticks it does, two and a half
  # frames apart, so each is heard alone.
  def test_notes_on_later_ticks_of_a_frame_are_struck_at_their_own_ticks
    assert_struck_apart(rate: 240, apart: 10, lasting: 3)
  end

  # A game whose pass takes several frames plays their music one after the other as its wait comes:
  # each frame's notes are struck a frame after the one before's, their ticks apart from when they
  # are listed, not all at once because the lines of the frames they fell in have gone by.
  def test_a_game_slower_than_the_frames_strikes_its_notes_as_far_apart_as_their_ticks
    assert_struck_apart(rate: 50, apart: 3, lasting: 1, notes: 8, work: SLOW_WORK) do |sound|
      assert_operator sound.passes, :<=, FRAMES / 2, "every pass takes two frames or more"
    end
  end

  # An effect from the left speaker alone over a song on another voice from the right. The
  # speakers' switches hold every voice's, so a note of the song must change its own alone.
  # Heard as how many of the right speaker's samples are louder than the song's quiet drums
  # while the effect plays: not the effect's notes themselves.
  RIGHT_LOUD = 4000
  RIGHT_LOUD_MOST = 64

  private def right_speaker_loud_samples(with_effect)
    drums = Score.new(tempo: 150, ticks_per_beat: 4,
                      parts: [Part.new(plays: :noise, pan: :right, notes: (0...8).map { |n| Note.new(at: n, key: :C4, length: 1, volume: 2) })])
    struck = (0...8).map { |n| Note.new(at: n * 3, key: :E5, length: 2, volume: 15) }
    effect = Score.new(tempo: 50, ticks_per_beat: 60, length: 24, plays_once: true, parts: [Part.new(pan: :left, notes: struck)])
    cartridge = VBlank.build("STRIKES", console: :gbc, out: nil, err: nil) do
      enable_sound
      sound_driver interrupts_per_second: 100
      music = songs :music, [drums]
      sfx = sound_effects :sfx, { chime: effect }
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0
        sfx.play :chime if with_effect && pass == PLAYED_ON
      end
    end
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
    right = []
    (PLAYED_ON + 30).times do |frame|
      reader.step(1)
      right.concat(reader.last_frame_samples.each_slice(2).map { |pair| pair.last.abs }) if frame > PLAYED_ON + 2
    end
    right.count { |loudness| loudness > RIGHT_LOUD }
  ensure
    reader&.close
  end

  def test_a_songs_speaker_write_keeps_the_effects_speaker
    alone = right_speaker_loud_samples(false)
    over = right_speaker_loud_samples(true)

    assert_operator over, :<=, alone + RIGHT_LOUD_MOST, "the right speaker's loud samples with the effect from the left: #{over}, the song alone: #{alone}"
  end

  # An effect from the left speaker alone, its notes each ended by a rest. A rest sends its voice to
  # both speakers (a rest has no side), and must do so only once the voice is quiet: switched
  # first, the note still sounding is heard from the right for the moment between the two writes.
  # Heard as how many of the right speaker's samples are loud while the effect plays, on a timer
  # (a sound driver waking 100 times a second) and once a frame.
  private def right_speaker_loud_samples_of_rests(on_timer)
    struck = (0...8).map { |n| Note.new(at: n * 3, key: :E5, length: 2, volume: 15) }
    effect = Score.new(tempo: 50, ticks_per_beat: 60, length: 24, plays_once: true, parts: [Part.new(pan: :left, notes: struck)])
    cartridge = VBlank.build("STRIKES", console: :gbc, out: nil, err: nil) do
      enable_sound
      sound_driver interrupts_per_second: 100 if on_timer
      sfx = sound_effects :sfx, { chime: effect }
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play :chime if pass == PLAYED_ON
      end
    end
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
    right = []
    (PLAYED_ON + 30).times do |frame|
      reader.step(1)
      right.concat(reader.last_frame_samples.each_slice(2).map { |pair| pair.last.abs }) if frame > PLAYED_ON - 2
    end
    right.count { |loudness| loudness > RIGHT_LOUD }
  ensure
    reader&.close
  end

  def test_a_rest_on_a_timer_moves_its_voice_to_both_speakers_after_it_is_quiet
    assert_equal 0, right_speaker_loud_samples_of_rests(true)
  end

  def test_a_rest_once_a_frame_moves_its_voice_to_both_speakers_after_it_is_quiet
    assert_equal 0, right_speaker_loud_samples_of_rests(false)
  end

  def test_the_tune_taking_back_a_voice_the_effect_lets_go_is_heard_on
    assert_tune_heard_after_effect_lets_go(:gbc)
  end

  # A game of many effects on the timer keeps them in the banks and plays them from rows
  # (Runtime::EffectTable, whose start is rt_sfx_started), which start and move on what was asked for
  # as the routines each effect has of its own do. Forty effects of twelve notes, some asked for while
  # they still sound, checked against the interpreter pass by pass.
  TABLE_EFFECTS = 40
  TABLE_KEYS = %i[C5 E5 G5 B5].freeze

  private def table_game
    effects = Array.new(TABLE_EFFECTS) do |n|
      notes = (0...12).map { |k| Note.new(at: k * 2, key: TABLE_KEYS[(n + k) % TABLE_KEYS.size], length: 1) }
      [:"e#{n}", Score.new(tempo: 125, ticks_per_beat: 24, length: 24, plays_once: true, parts: [Part.new(notes: notes)])]
    end.to_h
    proc do
      enable_sound
      sound_driver interrupts_per_second: 100 # twice the effects' 50 ticks a second
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        list.play count % TABLE_EFFECTS if count % 5 == 2
        list.play 0 if count % 7 == 3
        count.store! count + 1
      end
    end
  end

  def test_effects_kept_in_the_banks_start_and_move_on_as_the_interpreter_does
    code = table_game
    built = VBlank.build("TABLE", console: :gbc, out: nil, err: nil, &code)
    builder = Builder.new
    builder.instance_eval(&code)
    builder.finalize_program
    program = builder.program.copy.tap { |copy| copy.console = :gbc }

    assert built.built.code.key?("rt_sfx_started"), "the effects are played from their rows"
    VBlank::IR::Backends::GBC::CheckedRun.new.run(program, frames: 200) # raises where the two part
  end
end
