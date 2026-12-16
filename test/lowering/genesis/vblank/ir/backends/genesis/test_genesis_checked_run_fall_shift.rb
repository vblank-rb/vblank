# frozen_string_literal: true

require "test_helper"

# Genesis::HeadlessRun moves a logged voice's fall by the shift the cartridge logged beside it
# (Runtime::Sound::LOG_SHIFT) before the checked run compares the log with the interpreter's. That
# is the cartridge's own word about its own fall, so the comparison only means something if a
# shift a little wrong is still found: the interpreter's fall, worked out from the song's loop
# (IR::Tunes.fall_shift), is the answer key. Here the shift the run reads is written over by one
# 256th of a frame, and by a whole frame, in a song that keeps the fraction of its loop.
class TestGenesisCheckedRunFallShift < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement

  FRAMES = 100

  private def program
    long = Score::Part.new(notes: [Score::Note.new(at: 0, key: :C4, length: 1, volume: 15, fall: { steps: 4, every: 1 })], length: 7)
    tunes = [Score.new(tempo: 140, ticks_per_beat: 24, exact_loop: true, parts: [long])]
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, tunes
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count.write_value count + 1
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  # A checked run that reads every logged fall's shift as +off+ (256ths of a frame) more than the cartridge logged.
  private def run_reading_shifts_off_by(off)
    Class.new(Genesis::CheckedRun) do
      define_method(:with_fall_shifted) { |entry, shift| super(entry, (shift + off) & 0xFFFF) }
    end.new
  end

  def test_the_cartridge_as_it_is_agrees_with_the_interpreter
    Genesis::CheckedRun.new.run(program, frames: FRAMES)
  end

  def test_a_shift_one_256th_of_a_frame_off_disagrees_with_the_interpreter
    assert_raises(Disagreement) { run_reading_shifts_off_by(1).run(program, frames: FRAMES) }
  end

  def test_a_shift_a_whole_frame_off_disagrees_with_the_interpreter
    assert_raises(Disagreement) { run_reading_shifts_off_by(256).run(program, frames: FRAMES) }
  end
end
