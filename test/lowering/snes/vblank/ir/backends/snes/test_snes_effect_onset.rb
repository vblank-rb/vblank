# frozen_string_literal: true

require "test_helper"

# Where in its frame a sound effect starts on a Super Nintendo. The game asks the sound chip for a
# note through the four APU ports, and the chip keys the voice on when the note's writes reach it
# (fullsnes, "SNES APU Main CPU Communication Port"), so everything the 65816 does before sending
# them moves the note's first sample later in the frame. A console's own drivers send a request
# straight to its effect by number, at a fixed cost: how many other effects a game declares, played
# or not, must not move where a note starts.
#
# Measured in sample pairs of the frame the effect is first heard on, played alone on its voice.
class TestSNESEffectOnset < Minitest::Test
  DSP = VBlank::IR::Backends::SNES::DSPWrites
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  PLAYED_ON = 20
  HEARD_ABOVE = 400
  FRAMES_LOOKED_AT = PLAYED_ON + 12

  # One effect played on pass PLAYED_ON, with +unplayed+ others declared beside it that never play,
  # all of +group+ (none for nil).
  private def game(unplayed, group: nil)
    note = ->(key) { Score.new(tempo: 150, priority: 5, group: group, parts: [Part.new(notes: [Note.new(at: 0, key: key, length: 8)])]) }
    effects = { select: note.call(:E5) }
    unplayed.times { |n| effects[:"quiet#{n}"] = note.call(:C4) }
    VBlank.build("ONSET", console: :snes, out: nil, err: nil) do
      enable_sound
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play :select if pass == PLAYED_ON
      end
    end
  end

  # [the frame the effect is first heard on, counted from the frame the game turns its sound on,
  # the sample pair of that frame it starts at]. The frames before are the sound unit being sent
  # what it holds, more for a game of more effects where they play from the sound unit's program.
  private def onset(cartridge)
    sound_on = sound_on_frame(cartridge)
    reader = VBlank::Diagnostics::Verifier.new(cartridge, frames: 0)
    reader.hearing(only: [:"voice#{DSP::CHANNEL_VOICES.fetch(1)}"])
    FRAMES_LOOKED_AT.times do |frame|
      reader.step(1)
      next unless reader.loudest_by_frame.last > HEARD_ABOVE

      pairs = reader.last_frame_samples.each_slice(2).to_a
      return [frame - sound_on, pairs.index { |pair| pair.map(&:abs).max > HEARD_ABOVE }]
    end
    flunk "the effect is never heard"
  ensure
    reader&.close
  end

  # The frame, from 0, on which +cartridge+ turns its sound on (enable_sound's write to FLG).
  private def sound_on_frame(cartridge)
    VBlank::Playthroughs::Probe.open(cartridge) do |probe|
      probe.watch_sound
      (0...FRAMES_LOOKED_AT).find do
        probe.step.sound_writes.any? do |write|
          write.chip == :dsp && write.address == DSP::FLAGS && (write.value & DSP::SWITCHES) == DSP::SOUND_ON
        end
      end
    end
  end

  def test_an_effect_starts_at_the_same_sample_however_many_effects_are_declared
    few = onset(game(1))

    assert_same_onset few, onset(game(24)), "24 effects declared beside it, against 1"
  end

  # An effect of a group looks for the one of its group sounding before it starts.
  def test_an_effect_of_a_group_starts_at_the_same_sample_however_many_its_group_has
    few = onset(game(1, group: :menu))

    assert_same_onset few, onset(game(24, group: :menu)), "24 of its group declared beside it, against 1"
  end

  # The same frame, and the same sample within a sample: a frame is not a whole number of the sound
  # chip's 32,000 samples a second (fullsnes, "SNES APU DSP"), so where a frame's first sample falls
  # moves by part of one from one frame to the next, and two cartridges whose sound turns on at
  # different frames reach the effect's frame at different parts of a sample.
  private def assert_same_onset(expected, actual, message)
    assert_equal expected.first, actual.first, message
    assert_in_delta expected.last, actual.last, 1, message
  end
end
