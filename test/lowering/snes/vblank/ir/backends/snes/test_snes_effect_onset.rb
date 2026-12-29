# frozen_string_literal: true

require "test_helper"

# Where in its frame a sound effect starts on a Super Nintendo. The game asks the sound chip for a
# note through the four APU ports, and the chip keys the voice on when the note's writes reach it
# (fullsnes, "SNES APU Main CPU Communication Port"), so everything the 65816 does before sending
# them moves the note's first sample later in the frame. A console's own drivers send a request
# straight to its effect by number, at a fixed cost: how many other effects a game declares, played
# or not, must not move where a note starts.
#
# The effect is heard alone on its voice, recorded from the frame the game turns its sound on, and
# held to the same game declaring one other effect the one standard way (Diagnostics::SoundMatch).
class TestSNESEffectOnset < Minitest::Test
  DSP = VBlank::IR::Backends::SNES::DSPWrites
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  PLAYED_ON = 20
  FRAMES_LOOKED_AT = PLAYED_ON + 12
  PORT_ZERO = 0x2140  # The first of the four ports to the sound unit
  FRAME_SAMPLES = 533 # 32,000 samples a second over about 60 frames

  # One effect played on pass PLAYED_ON, with +unplayed+ others declared beside it that never play,
  # all of +group+ (none for nil).
  private def game(unplayed, group: nil, played_on: PLAYED_ON)
    note = ->(key) { Score.new(tempo: 150, priority: 5, group: group, parts: [Part.new(notes: [Note.new(at: 0, key: key, length: 8)])]) }
    effects = { select: note.call(:E5) }
    unplayed.times { |n| effects[:"quiet#{n}"] = note.call(:C4) }
    VBlank.build("ONSET", console: :snes, out: nil, err: nil) do
      sfx = sound_effects :sfx, effects
      pass = 0
      game_loop do
        pass += 1
        sfx.play :select if pass == played_on
      end
    end
  end

  # What one playing of +cartridge+ gives: the frame, from 0, on which it turns its sound on
  # (+sound_on+), the samples from the first word of its blank to the sound unit to the effect's
  # key-on, to the hundredth (+key_on_after_blank+), and the effect's voice heard alone for
  # FRAMES_LOOKED_AT frames from the sound turning on (+recording+). The frames before are the sound
  # unit being sent what it holds, more for a game of more effects where they play from the sound
  # unit's program.
  Played = Data.define(:sound_on, :key_on_after_blank, :recording)

  private def played(cartridge)
    writes = frames_of_writes(cartridge)
    sound_on = writes.index do |frame|
      frame.any? { |write| write.chip == :dsp && write.address == DSP::FLAGS && (write.value & DSP::SWITCHES) == DSP::SOUND_ON }
    end
    Played.new(sound_on: sound_on, key_on_after_blank: key_on_after_blank(writes.flatten),
               recording: effect_voice_recording(cartridge, sound_on))
  end

  private def frames_of_writes(cartridge)
    VBlank::Playthroughs::Probe.open(cartridge) do |probe|
      probe.watch_sound
      Array.new(FRAMES_LOOKED_AT) { probe.step.sound_writes }
    end
  end

  # From the first word of its blank to the effect's key-on, the first in +writes+ (DSP::KEY_ON).
  private def key_on_after_blank(writes)
    keyed = writes.find { |write| write.chip == :dsp && write.address == DSP::KEY_ON && write.value.positive? }
    blank = writes.select { |write| write.chip == :port && write.address == PORT_ZERO && write.sample <= keyed.sample }
                  .chunk_while { |before, after| after.sample - before.sample < FRAME_SAMPLES / 2 }.to_a.last.first
    (keyed.sample - blank.sample).round(2)
  end

  private def effect_voice_recording(cartridge, sound_on)
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
    reader.hearing(only: [:"voice#{DSP::CHANNEL_VOICES.fetch(1)}"])
    reader.step(sound_on + FRAMES_LOOKED_AT)
    VBlank::Diagnostics::SoundRecording.heard_in(reader, frames: FRAMES_LOOKED_AT, speaker: :left)
  ensure
    reader&.close
  end

  # The effect starts as long after the sound turns on in +got+ as in +expected+, and sounds the
  # same (Diagnostics::SoundMatch). Both are played by one emulator, so no start-up lies between
  # them, and they are held to the quarter of a frame a note's start may be apart, not lined up any
  # further.
  private def assert_effect_heard_alike(expected, got, message)
    match = VBlank::Diagnostics::SoundMatch.compare(expected.recording, got.recording,
                                                    max_lag_seconds: VBlank::Diagnostics::SoundMatch::ONSET_APART_SECONDS)

    assert_operator match.notes, :>, 0, "#{message}: the effect is never heard"
    assert_predicate match, :match?, "#{message}: #{match.report}"
  end

  # The counts of effects declared beside the one played that the tests compare: two of each kind of
  # boot, the last four either side of the most the sound program takes (EffectWakeCost#fits?).
  DECLARED = [1, 2, 8, 9, 16, 17, 24, 25, 26, 27].freeze

  def test_an_effect_starts_at_the_same_sample_however_many_effects_are_declared
    assert_same_onsets(nil)
  end

  # An effect of a group looks for the one of its group sounding before it starts.
  def test_an_effect_of_a_group_starts_at_the_same_sample_however_many_its_group_has
    assert_same_onsets(:menu)
  end

  # Games of each count in DECLARED, all of +group+: the effect is heard as long after the sound
  # turns on in each as in the first, and its key-on is written as long after its blank's first word
  # to the sound unit in every game whose sound turns on at the same frame from power-on. A game of
  # more effects sends more to the sound unit first, so its sound can turn on a frame later. The
  # key-on is timed from the blank's word, not by the sample it is first heard at: a frame is not a
  # whole number of the sound chip's samples (fullsnes, "SNES APU DSP"), and where a blank falls
  # among them moves by part of one with the console's work before it, which is enough to move the
  # first sample heard by a few where the key-on falls near the chip's reading of it. Several counts
  # boot together on each of two frames at least, and each is held to the others; which counts those
  # are moves as the program's length does.
  private def assert_same_onsets(group)
    heard = DECLARED.to_h { |unplayed| [unplayed, played(game(unplayed, group: group))] }
    first = heard.fetch(DECLARED.first)
    heard.each { |unplayed, one| assert_effect_heard_alike first, one, "with #{unplayed} other effects declared" }
    booted = heard.group_by { |_, one| one.sound_on }.values.select { |games| games.size > 1 }
    assert_operator booted.size, :>=, 2, "counts that boot together, on two frames at least: #{heard.transform_values(&:sound_on)}"
    booted.each do |games|
      keyed = games.to_h { |unplayed, one| [unplayed, one.key_on_after_blank] }
      assert_equal 1, keyed.values.uniq.size, "samples from the blank's first word to the key-on, among games booting on one frame: #{keyed.inspect}"
    end
  end

  # The nearest wrong: the same effect asked for a pass later starts a frame late.
  def test_an_effect_a_frame_late_is_a_difference
    on_time = played(game(1))
    late = played(game(1, played_on: PLAYED_ON + 1))

    failure = assert_raises(Minitest::Assertion) { assert_effect_heard_alike on_time, late, "a pass later" }

    assert_match(/starts [\d.]+/, failure.message)
  end
end
