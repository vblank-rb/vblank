# frozen_string_literal: true

require "test_helper"

# A song note that falls by a set number of attenuation steps every tick (`fall:` on a Score::Note, Audio::NoteFall)
# on a Genesis. The PSG has no way to fade, so the runtime moves the voice's attenuation (Runtime::Sound's
# rt_sound_falls), and the chip's register has to be where the interpreter's answer, NoteFall#attenuation_at, says
# after every frame. The cartridge is also held to the interpreter's sound log (Genesis::CheckedRun).
class TestGenesisSongFalls < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites

  # 54 ticks a second: a tick is 10/9 of a frame, so the drops land on uneven frames.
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

  # The value of a voice's attenuation register after each pass, from the pass its note was struck on.
  private def attenuations(parts, voice)
    run = Genesis::CheckedRun.new.run(program_playing(parts), frames: FRAMES)
    register = Chip.psg_volume_register(voice)
    seen = run.chip_reads.map { |_, (psg, _)| psg.fetch(register) }
    struck = seen.index { |value| value != Chip::SILENT }
    seen.drop(struck)
  end

  private def expected(fall, start) = (0...FRAMES).map { |frames| fall.attenuation_at(start, frames) }

  private def fall_of(note) = Score::Part.new(notes: [note]).to_voice(Score::Timing.new(Score.new(tempo: TEMPO, ticks_per_beat: 1, length: 30, parts: [])), 30, "A part").events.first[VBlank::Audio::Music::Part::FALL_SLOT]

  def test_a_square_note_drops_four_steps_every_tick
    note = Score::Note.new(at: 0, key: :A4, volume: 15, fall: { steps: 4, every: 1 })
    heard = attenuations([Score::Part.new(notes: [note])], 0)

    assert_equal expected(fall_of(note), 0).first(8), heard.first(8)
    assert_equal [0, 4, 8, 12, 15], heard.first(8).uniq
  end

  def test_a_fall_that_waits_starts_late
    note = Score::Note.new(at: 0, key: :A4, volume: 15, fall: { steps: 2, every: 1, after: 4 })
    heard = attenuations([Score::Part.new(notes: [note])], 0)

    assert_equal expected(fall_of(note), 0).first(10), heard.first(10)
    assert_equal [0, 2], heard.first(5).uniq
  end

  def test_a_note_struck_quieter_falls_from_where_it_is
    note = Score::Note.new(at: 0, key: :A4, volume: 6, fall: { steps: 1, every: 1 })
    heard = attenuations([Score::Part.new(notes: [note])], 0)

    start = Chip::ATTENUATION.fetch(6)
    assert_equal start, heard.first
    assert_equal expected(fall_of(note), start).first(8), heard.first(8)
  end

  def test_a_noise_hit_falls
    note = Score::Note.new(at: 0, key: :C4, volume: 15, fall: { steps: 4, every: 1 })
    heard = attenuations([Score::Part.new(notes: [note], plays: :noise)], Chip::NOISE_VOICE)

    assert_equal expected(fall_of(note), 0).first(8), heard.first(8)
  end

  def test_a_plain_note_after_a_falling_one_holds_its_volume
    notes = [Score::Note.new(at: 0, key: :A4, length: 3, volume: 15, fall: { steps: 4, every: 1 }),
             Score::Note.new(at: 4, key: :A4, length: 10, volume: 15)]
    heard = attenuations([Score::Part.new(notes: notes)], 0)

    assert_equal [0] * 6, heard[6, 6]
  end
end
