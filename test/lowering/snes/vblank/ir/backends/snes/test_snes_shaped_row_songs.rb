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

  # Wake 543, in the one-part shaped game of 400 frames, is moved to ten samples before the
  # driver's clock puts it and the game played again, so a run that no longer fails is a check
  # that no longer holds.
  #
  # A tick found more than one count of the timer (4 samples) before its wake is another tick, even
  # in a game whose blank work puts other ticks up to that work late.
  def test_a_tick_found_more_than_a_timer_count_early_fails_the_checked_run
    early = Class.new(SNES::CheckedRun) do
      define_method(:off_clock_ticks_difference) do |program|
        per_sample = 1 / timeline.sample(1)
        moved = timeline.timer_wake(543) - (10 * per_sample)
        stamps.define_singleton_method(:tick_moment) { |number| number == 543 ? moved : super(number) }
        super(program)
      end
    end

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      early.new.run(shaped_one_part_game, frames: 400)
    end
    assert_match(/wake 543 started 10\.0 samples before/, error.message)
  end

  private def shaped_one_part_game = recorded_rows_game(6, envelope: SHAPE, parts: 1).program(console: :snes)

  # A note's key-off is due in the pass its shape falls to nothing, or later only where the read was
  # taken before that pass's own blank work. In this game that happens at pass 17 among others,
  # where the key-off is not yet due. A key-off a pass late, shown in pass 18's read as it stood
  # at pass 17, fails the run at pass 18.
  def test_a_key_off_a_pass_late_fails_the_checked_run
    program = recorded_rows_game(16, envelope: SHAPE).program(console: :snes)
    late = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) do |pass|
        read = super(pass)&.dup
        key_off = SNES::DSPWrites::KEY_OFF
        read&.setbyte(key_off, super(17).getbyte(key_off)) if pass == 18
        read
      end
    end

    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      late.new.run(program, frames: 300)
    end
    assert_match(/pass 18: the last note on voice \d was not keyed off/, error.message)
  end
end
