# frozen_string_literal: true

require "test_helper"
require "recorded_row_games"

# A song of several recorded parts whose notes have a shape (an attack, a release) agrees with the
# interpreter pass by pass, including the key-off that ends each note, both where the rows are read
# by a table for each field and where they are read through a pointer.
class TestSNESShapedRowSongs < Minitest::Test
  include RecordedRowGames

  SNES = VBlank::IR::Backends::SNES
  SHAPE = { attack: 0.01, decay: 0.0, sustain: 1.0, release: 0.1 }.freeze

  def test_shaped_notes_in_a_song_of_sixty_four_rows_agree_with_the_interpreter
    program = recorded_rows_game(16, envelope: SHAPE).program(console: :snes)

    assert_operator SNES::CheckedRun.new.run(program, frames: 300).audio.size, :>, 0
  end

  def test_shaped_notes_in_a_song_of_two_hundred_and_sixty_rows_agree_with_the_interpreter
    program = recorded_rows_game(65, envelope: SHAPE).program(console: :snes)

    assert_operator SNES::CheckedRun.new.run(program, frames: 760).audio.size, :>, 0
  end

  # A wake whose tick the sound unit found a sample before the blank that ends pass 292, where the
  # driver's clock puts it a sample after, has its registers read with the next wake's. The run
  # counts that pass as read with the next wake (passes_read_with_the_next_wake), and passes.
  def test_a_tick_found_a_sample_before_its_blank_is_read_with_the_next_wake
    run = SNES::CheckedRun.new
    run.run(shaped_one_part_game, frames: 400)

    assert_equal 1, run.passes_read_with_the_next_wake
  end

  # Wake 404, in the one-part shaped game of 400 frames, is the tick found 0.8 samples before the
  # blank that ends pass 292, where the driver's clock puts it at that blank. Each test below moves
  # the thing it names and plays the game again, so a run that no longer fails is a check that no
  # longer holds.
  #
  # A tick found more than one count of the timer (4 samples) before its wake is another tick, even
  # in a game whose blank work puts other ticks up to that work late.
  def test_a_tick_found_more_than_a_timer_count_early_fails_the_checked_run
    early = Class.new(SNES::CheckedRun) do
      define_method(:off_clock_ticks_difference) do |program|
        per_sample = 1 / timeline.sample(1)
        stamps.define_singleton_method(:tick_moment) { |number| number == 404 ? super(number) - (10 * per_sample) : super(number) }
        super(program)
      end
    end

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      early.new.run(shaped_one_part_game, frames: 400)
    end
    assert_match(/wake 404 started 10\.\d samples before/, error.message)
  end

  # The wake the clock puts 5 samples after the blank, or before it, is not one found early by a
  # count's slack: pass 292 stays unread and fails.
  def test_a_wake_put_off_the_blank_by_more_than_a_count_fails_the_checked_run
    [5, -1].each do |samples_after_blank|
      moved = Class.new(SNES::CheckedRun) do
        define_method(:off_clock_ticks_difference) { |_program| nil }
        define_method(:recorded_voices_difference) do |program|
          per_sample = 1 / timeline.sample(1)
          at = (samples_after_blank * per_sample) + timeline.blank(@pass_reads[292].marks)
          timeline.define_singleton_method(:timer_wake) { |number| number == 404 ? at : super(number) }
          super(program)
        end
      end

      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement, samples_after_blank.to_s) do
        moved.new.run(shaped_one_part_game, frames: 400)
      end
      assert_match(/pass 292 was not read/, error.message)
    end
  end

  # Where the next wake's registers were not read either, nothing stands in for pass 292's.
  def test_a_pass_whose_next_wake_was_not_read_either_fails_the_checked_run
    unread = Class.new(SNES::CheckedRun) do
      define_method(:recorded_voices_difference) do |program|
        @dsp_by_wake.delete(404)
        super(program)
      end
    end

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      unread.new.run(shaped_one_part_game, frames: 400)
    end
    assert_match(/pass 292 was not read/, error.message)
  end

  private def shaped_one_part_game = recorded_rows_game(6, envelope: SHAPE, parts: 1).program(console: :snes)

  # A note's key-off is due in the pass its shape falls to nothing, or later only where the read was
  # taken before that pass's own blank work. In this game that happens once, at pass 99, where the
  # key-off is not yet due. A key-off a pass late, shown in pass 100's read as it stood at pass 99,
  # fails the run at pass 100.
  def test_a_key_off_a_pass_late_fails_the_checked_run
    program = recorded_rows_game(16, envelope: SHAPE).program(console: :snes)
    late = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) do |pass|
        read = super(pass)&.dup
        key_off = SNES::DSPWrites::KEY_OFF
        read&.setbyte(key_off, super(99).getbyte(key_off)) if pass == 100
        read
      end
    end

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      late.new.run(program, frames: 300)
    end
    assert_match(/pass 100: the last note on voice \d was not keyed off/, error.message)
  end
end
