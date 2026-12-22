# frozen_string_literal: true

require "test_helper"

# A song note that names the chip's own attenuation (`attenuation:` on a Score::Note). The PSG has 16 levels in 2
# decibel steps, and a `volume:` reaches only some of them, so the cartridge writes the number named exactly. It is also
# held to the interpreter's sound log after every pass (Genesis::CheckedRun).
class TestGenesisSongAttenuation < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites

  TEMPO = 3240
  FRAMES = 14

  private def program_playing(parts)
    score = Score.new(tempo: TEMPO, ticks_per_beat: 1, length: 30, plays_once: true, parts: parts)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count += 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  private def attenuations(parts, voice)
    run = Genesis::CheckedRun.new.run(program_playing(parts), frames: FRAMES)
    register = Chip.psg_volume_register(voice)
    seen = run.chip_reads.map { |_, (psg, _)| psg.fetch(register) }
    struck = seen.index { |value| value != Chip::SILENT }
    seen.drop(struck)
  end

  def test_a_square_note_holds_each_attenuation_the_chip_has_that_a_volume_cannot_reach
    [8, 10, 11, 13, 14].each do |attenuation|
      note = Score::Note.new(at: 0, key: :A4, attenuation: attenuation)

      assert_equal attenuation, attenuations([Score::Part.new(notes: [note])], 0).first, "attenuation #{attenuation}"
    end
  end

  def test_a_noise_hit_holds_its_attenuation
    note = Score::Note.new(at: 0, key: :C4, attenuation: 8)
    heard = attenuations([Score::Part.new(notes: [note], plays: :noise, decay: :none)], Chip::NOISE_VOICE)

    assert_equal 8, heard.first
  end

  def test_a_note_falls_from_its_attenuation
    note = Score::Note.new(at: 0, key: :A4, attenuation: 5, fall: { steps: 2, every: 1 })
    fall = Score::Part.new(notes: [note]).to_voice(Score::Timing.new(Score.new(tempo: TEMPO, ticks_per_beat: 1, length: 30, parts: [])), 30, "A part").events.first[VBlank::Audio::Music::Part::FALL_SLOT]
    heard = attenuations([Score::Part.new(notes: [note])], 0)

    assert_equal (0...FRAMES).map { |frames| fall.attenuation_at(5, frames) }.first(8), heard.first(8)
    assert_equal 5, heard.first
  end

  def test_a_plain_note_after_one_that_names_an_attenuation_holds_its_volume
    notes = [Score::Note.new(at: 0, key: :A4, length: 3, attenuation: 8), Score::Note.new(at: 4, key: :A4, length: 10, volume: 15)]
    heard = attenuations([Score::Part.new(notes: notes)], 0)

    assert_equal [8, 0], [heard.first, heard[6]]
  end
end
