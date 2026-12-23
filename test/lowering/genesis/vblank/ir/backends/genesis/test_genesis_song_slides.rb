# frozen_string_literal: true

require "test_helper"

# A square note that slides its pitch, stepped by the 68000, which plays the songs of a game whose
# sound stays off the Z80. The PSG has no slide of its own, and the interpreter logs a slide only as
# the voice entry's slide, so the checked run holds the voice's tone to the shared model
# (Genesis::ChipWrites::SlidingVoice) by the wakes of the sound driver, or by the frames the player
# has run where the game names no driver.
class TestGenesisSongSlides < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Score = VBlank::Audio::Score

  TONE = Genesis::ChipWrites.psg_tone_register(0)

  # The note begins at setup, or with `now: true` on pass 10 where +now+.
  private def sliding_program(wakes, now: false)
    part = Score::Part.new(notes: [Score::Note.new(at: 0, key: :C5, length: 30)], slide_down: { every: 1, shift: 5 })
    tune = Score.new(tempo: 150, ticks_per_beat: 4, parts: [part])
    begin_on = now ? 10 : 0
    game = VBlank.game("68000 SLIDES", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes if wakes
      music = songs :music, [tune]
      music.play 0 if begin_on == 0
      passes = var :passes, 0
      game_loop do
        passes += 1
        music.play 0, now: true if passes == begin_on
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  def test_the_checked_run_passes_a_sliding_note_with_and_without_a_driver
    [nil, 120].each do |wakes|
      run = Genesis::CheckedRun.new.run(sliding_program(wakes), frames: 60)

      assert(run.audio.any? { |entry| entry.first == :voice }, "a note was struck")
    end
  end

  # With no driver the game is read once a frame, so a voice that holds at each read the tone of the
  # read before is a slide one frame late.
  def test_a_slide_a_frame_late_is_named_by_the_checked_run
    late = Class.new(Genesis::CheckedRun) do
      define_method(:chip_reads) do
        reads = super()
        reads.first(1) + reads.each_cons(2).map do |(logged_before, (before, _)), (logged, (psg, fm))|
          next [logged, [psg, fm]] unless logged == logged_before

          [logged, [psg.dup.tap { |registers| registers[TONE] = before[TONE] }, fm]]
        end
      end
    end
    [false, true].each do |now|
      failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        late.new.run(sliding_program(nil, now: now), frames: 60)
      end

      assert_match(/sliding voice 0 holds tone \d+, .*the slide says \d+/, failure.message)
    end
  end

  # A note begun now is struck between two of the player's steps, so its slide counts from the
  # next one.
  def test_a_sliding_note_begun_now_is_counted_from_the_next_step
    [nil, 40, 75].each do |wakes|
      run = Genesis::CheckedRun.new.run(sliding_program(wakes, now: true), frames: 60)

      assert(run.audio.any? { |entry| entry.first == :voice }, "a note was struck")
    end
  end
end
