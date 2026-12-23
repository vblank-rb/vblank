# frozen_string_literal: true

require "test_helper"

# A square note that slides its pitch. The sound chip has no slide of its own, so the sound program
# steps it, and the interpreter logs a slide only as the voice entry's slide: the checked run holds
# the voice's pitch to the shared model (SNES::DSPWrites::SlidingVoice) by the wakes the program has
# played.
class TestSNESSongSlides < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  VOICE = SNES::DSPWrites::CHANNEL_VOICES.fetch(1) << 4
  PITCH = [VOICE + SNES::DSPWrites::PITCH_LOW, VOICE + SNES::DSPWrites::PITCH_HIGH].freeze

  # The note begins at setup, or with `now: true` on pass 10 where +now+.
  private def sliding_program(wakes, parts: [sliding_part], now: false)
    tune = Score.new(tempo: 150, ticks_per_beat: 4, parts: parts)
    begin_on = now ? 10 : 0
    game = VBlank.game("SLIDES", consoles: %i[snes]) do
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
    game.program(console: :snes)
  end

  private def sliding_part
    Score::Part.new(notes: [Score::Note.new(at: 0, key: :C5, length: 30)], slide_down: { every: 1, shift: 5 })
  end

  def test_the_checked_run_passes_a_sliding_note_with_and_without_a_driver
    [nil, 40, 125].each do |wakes|
      run = SNES::CheckedRun.new.run(sliding_program(wakes), frames: 60)

      assert(run.audio.any? { |entry| entry.first == :voice }, "a note was struck")
    end
  end

  # With no driver the game is read once a frame, so a voice that holds at each read the pitch of
  # the read before is a slide one frame late.
  def test_a_slide_a_frame_late_is_named_by_the_checked_run
    late = Class.new(SNES::CheckedRun) do
      define_method(:dsp_reads) do
        reads = super()
        reads.first(1) + reads.each_cons(2).map do |(logged_before, before), (logged, held)|
          next [logged, held] unless logged == logged_before

          [logged, held.dup.tap { |registers| PITCH.each { |at| registers.setbyte(at, before.getbyte(at)) } }]
        end
      end
    end
    [false, true].each do |now|
      failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        late.new.run(sliding_program(nil, now: now), frames: 60)
      end

      assert_match(/\$0[23] holds \$\h\h, \d+ frames into its slide/, failure.message)
    end
  end

  # A note begun now is struck between two of the player's steps, so its slide counts from the
  # next one.
  def test_a_sliding_note_begun_now_is_counted_from_the_next_step
    [nil, 40, 125].each do |wakes|
      run = SNES::CheckedRun.new.run(sliding_program(wakes, now: true), frames: 60)

      assert(run.audio.any? { |entry| entry.first == :voice }, "a note was struck")
    end
  end

  # Only the first square slides, as on the Advance, so a second square part's slide leaves its
  # voice on the note's own pitch, which the checked run holds it to.
  def test_a_second_square_parts_slide_leaves_its_pitch_alone
    run = SNES::CheckedRun.new.run(sliding_program(nil, parts: [sliding_part, sliding_part]), frames: 60)

    assert(run.audio.any? { |entry| entry.first == :voice && entry[1] == 2 }, "the second square struck a note")
  end

  # The second square's note is the first's here, so only the slide tells the two voices apart.
  def test_a_second_square_given_the_firsts_pitch_is_named_by_the_checked_run
    second = SNES::DSPWrites::CHANNEL_VOICES.fetch(2) << 4
    registers = [SNES::DSPWrites::PITCH_LOW, SNES::DSPWrites::PITCH_HIGH].map { |register| second + register }
    slid_too = Class.new(SNES::CheckedRun) do
      define_method(:dsp_reads) do
        super().map do |logged, held|
          [logged, held.dup.tap { |made| registers.zip(PITCH) { |to, from| made.setbyte(to, held.getbyte(from)) } }]
        end
      end
    end
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      slid_too.new.run(sliding_program(nil, parts: [sliding_part, sliding_part]), frames: 60)
    end

    assert_match(/\$1[23] holds \$\h\h, the log says \$\h\h/, failure.message)
  end
end
