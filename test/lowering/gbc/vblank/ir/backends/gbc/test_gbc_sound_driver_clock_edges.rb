# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# An edge of a game that changes its sound driver's clock, played against the interpreter: several
# changes to the timer that one wake hears together.
class TestGBCSoundDriverClockEdges < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  # A driver that wakes every other frame (30 a second), so that a wake hears a change up to a
  # frame after the blank that ends its pass.
  private def program(clock_on)
    SoundMomentsGame.program(console: :gbc, driver: { interrupts_per_second: 30 }, song_on: { 0 => nil },
                             tune: SoundMomentsGame.tune(ticks_per_beat: 12), chime: slow_chime, clock_on: clock_on)
  end

  # The chime's ticks, 25 a second, are fewer than the driver's wakes.
  private def slow_chime
    notes = [0, 2].map { |at| SoundMomentsGame::Score::Note.new(at: at, key: :A5, length: 1) }
    SoundMomentsGame::Score.new(tempo: 125, ticks_per_beat: 12, length: 3, plays_once: true,
                                parts: [SoundMomentsGame::Score::Part.new(plays: :noise, notes: notes)])
  end

  private def played(clock_on) = GBC::CheckedRun.new.run(program(clock_on), frames: 70)

  def test_two_changes_to_the_timer_heard_by_one_wake_play_as_the_interpreter_does
    [20, 21, 22].each do |pass|
      run = played({ 10 => [:timer, { first_wake_after: Rational(1, 24) }],
                     pass => [:timer, { first_wake_after: Rational(1, 12) }],
                     pass + 1 => [:timer, { first_wake_after: Rational(1, 8) }] })

      assert_operator run.sound_entries_made.size, :>, 10, "pass #{pass}"
    end
  end
end
