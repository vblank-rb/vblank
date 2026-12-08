# frozen_string_literal: true

require "test_helper"
require "stringio"

# The writes a song's noise hit makes to the PSG (Diagnostics::GenesisReading#watch_sound), frame by frame: the
# voice's loudness is written once when the note strikes, and a fall moves it from there on later frames.
class TestGenesisNoiseNoteWrites < Minitest::Test
  Chip = VBlank::IR::Backends::Genesis::ChipWrites
  Score = VBlank::Audio::Score

  # 54 ticks a second: a tick is 10/9 of a frame.
  TEMPO = 3240

  private def loudness_writes_by_frame(notes, decay: nil)
    score = Score.new(tempo: TEMPO, ticks_per_beat: 1, length: 10, plays_once: true,
                      parts: [Score::Part.new(plays: :noise, decay: decay, notes: notes)])
    rom = VBlank.build("NOISE", console: :genesis, out: StringIO.new, err: StringIO.new) do
      enable_sound
      music = songs :music, [score]
      count = var :count, 0
      game_loop do
        count += 1
        music.play 0 if count == 5
      end
    end
    loud = 0x90 | (Chip::NOISE_VOICE << 5)
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      (1..24).filter_map do |frame|
        written = probe.step.sound_writes.select { |write| write.chip == :psg && (write.value & 0xF0) == loud }.map { |write| write.value & 0x0F }
        [frame, written] unless written.empty?
      end
    end
  end

  def test_a_noise_hit_writes_its_loudness_once_on_the_frame_it_strikes
    notes = [Score::Note.new(at: 0, key: :C4, volume: 6, length: 3)]
    frames = loudness_writes_by_frame(notes)
    struck = frames.find { |_, written| written != [Chip::SILENT] }

    assert_equal [Chip::ATTENUATION.fetch(6)], struck.last
  end

  def test_a_hit_that_decays_steps_down_on_the_frames_after_it_strikes
    notes = [Score::Note.new(at: 0, key: :C4, volume: 6, length: 3)]
    struck, *after = loudness_writes_by_frame(notes).drop_while { |_, written| written == [Chip::SILENT] }

    assert_equal [Chip::ATTENUATION.fetch(6)], struck.last
    assert_equal [Chip::ATTENUATION.fetch(6) + 1, Chip::ATTENUATION.fetch(6) + 2], after.first(2).map { |_, written| written.first }
  end

  def test_a_hit_that_does_not_decay_writes_its_loudness_once
    notes = [Score::Note.new(at: 0, key: :C4, volume: 6, length: 3)]
    frames = loudness_writes_by_frame(notes, decay: :none)

    assert_equal [[Chip::ATTENUATION.fetch(6)]], frames.map(&:last).reject { |written| written == [Chip::SILENT] }
  end
end
