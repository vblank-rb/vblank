# frozen_string_literal: true

require "test_helper"

# A square note that names its pitch in hertz (`hz:` on a Score::Note), between the keys. The PSG's period is
# round(3579545 / (32 * hz)), so a retail driver's own tuning (period 252, 443.9 Hz, where the key A4 is period 254)
# is written exactly. It is also held to the interpreter's sound log after every pass (Genesis::CheckedRun).
class TestGenesisSongHz < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites

  TEMPO = 3240
  FRAMES = 14

  private def program_playing(notes)
    score = Score.new(tempo: TEMPO, ticks_per_beat: 1, length: 30, plays_once: true, parts: [Score::Part.new(notes: notes)])
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count.write_value count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  private def periods(notes)
    run = Genesis::CheckedRun.new.run(program_playing(notes), frames: FRAMES)
    register = Chip.psg_tone_register(0)
    run.chip_reads.map { |_, (psg, _)| psg.fetch(register) }.uniq
  end

  def test_a_note_at_443_9_hz_writes_period_252_where_the_key_writes_254
    assert_includes periods([Score::Note.new(at: 0, hz: 443.9)]), 252
    assert_includes periods([Score::Note.new(at: 0, key: :A4)]), 254
  end

  def test_the_period_a_retail_driver_wrote_is_written_back_from_its_own_frequency
    [252, 100, 17, 1000].each do |period|
      hz = Rational(Chip::PSG_CLOCK, 32 * period)

      assert_includes periods([Score::Note.new(at: 0, hz: hz)]), period, "period #{period}"
    end
  end
end
