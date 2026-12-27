# frozen_string_literal: true

require "test_helper"

# How far the interpreter moves the sound on past the end of a run, for a checker that read a
# console which went on waking it through the pass the run stopped in
# (Reference#play_sound_past_run_end): as many wakes as the screen frames of that pass hold, and
# not one more. A console that says it made more has a fault, or was counted wrong.
class TestReferenceSoundPastRunEnd < Minitest::Test
  # The PlayStation's frame is 566,122 of its cycles. At 200 wakes a second a wake is 169,344
  # cycles after the last, the first one that long after blank 1: about three and a third wakes a
  # frame. So the two frames after blank N, up to the blank that would end them, hold the wakes
  # numbered above (N - 1) x 566,122 / 169,344 and below (N + 1) x 566,122 / 169,344. That is six
  # or seven, by where the wakes stand at blank N: after blank 10 wakes 31 to 36, after blank 12
  # wakes 37 to 43.
  def test_a_timer_wakes_as_often_as_the_frames_hold_and_no_more
    { 10 => 6, 12 => 7 }.each do |passes, most|
      assert moved_on(timed_game(200), passes: passes, steps: most), "#{most} wakes after blank #{passes}"
      assert_nil moved_on(timed_game(200), passes: passes, steps: most + 1), "#{most + 1} wakes after blank #{passes}"
    end
  end

  # With no timer the blank wakes the sound, once a frame.
  def test_the_blank_wakes_once_a_frame
    assert moved_on(timed_game(nil), passes: 10, steps: 1)
    assert_nil moved_on(timed_game(nil), passes: 10, steps: 2)
  end

  private def moved_on(game, passes:, steps:)
    run = Reference.new.run(game.program(console: :ps1), frames: passes)
    run.play_sound_past_run_end(steps: steps, done: steps, frames: 1)
  end

  # A game whose sound driver wakes +rate+ times a second on a timer, or at the blank with none.
  private def timed_game(rate)
    VBlank.game("WAKES", consoles: [:ps1]) do
      rate ? sound_driver(interrupts_per_second: rate) : legacy_sound
      song(:tune) do
        tempo 150
        voice(:lead) { |v| v.note :C5, :whole }
      end
      play_song :tune
      game_loop { wait_vblank }
    end
  end
end
