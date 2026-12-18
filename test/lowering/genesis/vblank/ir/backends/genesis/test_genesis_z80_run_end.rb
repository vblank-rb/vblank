# frozen_string_literal: true

require "test_helper"

# How a run of a game whose Z80 plays the songs ends: the sound log the Z80 made is held to the
# interpreter's up to the blank that ends the last pass the interpreter played.
class TestGenesisZ80RunEnd < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  WAKES = 50

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def program_of(score)
    game = VBlank.game("Z80 RUN END", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  # Two square parts at 60 beats a minute, whose wake 50 falls in the run's last pass at 60 and 120
  # frames: the interpreter has played the wakes before the blank that ends the last pass, and the
  # Z80's log is held to those, not to a wake it began past that blank.
  def test_the_checked_run_ends_a_run_with_a_wake_in_its_last_pass_at_the_interpreters_wake
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 12, loop_from: 4,
                      parts: [Score::Part.new(notes: [note(0, :C4, 3), note(4, :E4, 2), note(8, :G4, 3, volume: 8)]),
                              Score::Part.new(notes: [note(0, :C3, 6, volume: 8), note(6, :G3, 3, volume: 0), note(9, :A3, 3)])])
    [60, 120].each do |frames|
      run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: frames) }

      assert_operator run.audio.size, :>=, 30, "#{frames} frames"
    end
  end
  # The entries past the interpreter's last pass may be those of one wake the Z80 entered after
  # the pass ended; the entries of a second wake are named.
  def test_entries_of_one_wake_past_the_last_pass_are_allowed_and_of_two_are_named
    assert_nil Genesis::CheckedRun.entries_past_last_pass_difference([])
    assert_nil Genesis::CheckedRun.entries_past_last_pass_difference([50, 50, 50, 50])
    assert_match(/2 wakes past the interpreter's last pass/, Genesis::CheckedRun.entries_past_last_pass_difference([50, 50, 51, 51]))
    assert_match(/2 wakes/, Genesis::CheckedRun.entries_past_last_pass_difference([-1, 50]))
  end

  # The run stops in the frame after the last blank it counted, so where wakes come closer than that
  # more than one can have begun; one more than the plan has moments for is named.
  def test_entries_of_as_many_wakes_as_the_plan_has_moments_for_are_allowed_and_one_more_is_named
    assert_nil Genesis::CheckedRun.entries_past_last_pass_difference([50, 50, 51, 51], most: 2)
    assert_match(/3 wakes past the interpreter's last pass/, Genesis::CheckedRun.entries_past_last_pass_difference([50, 51, 52], most: 2))
  end

  # Wakes 1.2 frames apart with a note nearly every wake: a run of 400 frames ends with the Z80 two
  # wakes past the interpreter's last pass.
  def test_the_checked_run_ends_a_run_with_two_wakes_past_its_last_pass
    score = Score.new(tempo: 90, ticks_per_beat: 24, length: 7, loop_from: 2,
                      parts: [Score::Part.new(notes: [note(0, :C4, 2), note(3, :E4, 1, volume: 8), note(5, :G4, 2)]),
                              Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5), note(4, :A5, 1, volume: 9)])])
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: 400) }

    assert_operator run.audio.size, :>=, 100
  end
end
