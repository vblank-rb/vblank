# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# The interpreter records the moment of each wake of a game that changes its sound driver's clock,
# in the order they ran: the wakes come at the blanks, then a delay and a period apart on the
# timer, then at the blanks again, so no formula over the whole run gives them.
class TestSoundWakeMoments < Minitest::Test
  RATE = Rational(4096, 68)
  DELAY = Rational(195, 4096)
  TO_TIMER_PASS = 10
  TO_FRAMES_PASS = 40
  FRAMES = 70

  private def played(clock_on, this_frame_on: {})
    program = SoundMomentsGame.program(console: :gbc, driver: { interrupts_per_second: RATE }, song_on: { 0 => nil },
                                       clock_on: clock_on, this_frame_on: this_frame_on)
    [Reference.new.run(program, frames: FRAMES), VBlank::IR::SoundTimeline.of(program)]
  end

  def test_the_wakes_follow_the_frame_pace_then_the_timer_then_the_frame_pace
    player, timeline = played({ TO_TIMER_PASS => [:timer, { first_wake_after: DELAY }], TO_FRAMES_PASS => [:frames, {}] })
    moments = player.sound_wake_moments
    frame = timeline.blank(1)
    switched = moments.index { |moment| moment % frame != 0 }
    back = moments.rindex { |moment| moment % frame != 0 }

    assert_equal (1..switched).map { |blank| blank * frame }, moments.first(switched), "a wake at each blank before the change"
    assert_equal timeline.blank(TO_TIMER_PASS + 2) + (DELAY * VBlank::Console.described(:gbc).cycles_a_second), moments[switched],
                 "the first wake on the timer is the delay after the blank that stamped the change"
    assert_equal timeline.wake_period, moments[switched + 1] - moments[switched], "then a period apart"
    assert_operator moments.last, :>, moments[back], "wakes come again after the change back"
    assert_equal 0, moments.last % frame, "and they are at the blanks"
  end

  # The change back is stamped with its pass's other requests at the blank that ends the pass. The
  # first wake at or after that blank hears it, and the frame's pace takes over at the blank after
  # that wake.
  def test_the_frame_pace_takes_over_at_the_blank_after_the_wake_that_heard_the_change_back
    player, timeline = played({ TO_TIMER_PASS => [:timer, { first_wake_after: DELAY }], TO_FRAMES_PASS => [:frames, {}] })
    moments = player.sound_wake_moments
    frame = timeline.blank(1)
    heard = moments.index { |moment| moment >= timeline.blank(TO_FRAMES_PASS + 2) }

    assert_operator moments[heard] % frame, :!=, 0, "the wake that hears it is a timer wake, between two blanks"
    assert_equal ((moments[heard] / frame).floor + 1) * frame, moments[heard + 1]
  end

  # A request for a song `this_frame: true` plays where the game asks. The clock change the pass
  # sent before it is not that request: it is stamped with the pass's other requests at the blank
  # that ends the pass, so the timer's first wake is still the delay after that blank.
  def test_a_clock_change_sent_before_a_this_frame_request_waits_for_the_blank_that_ends_its_pass
    player, timeline = played({ TO_TIMER_PASS => [:timer, { first_wake_after: DELAY }] }, this_frame_on: { TO_TIMER_PASS => 0 })
    moments = player.sound_wake_moments
    switched = moments.index { |moment| moment % timeline.blank(1) != 0 }

    assert_equal timeline.blank(TO_TIMER_PASS + 2) + (DELAY * VBlank::Console.described(:gbc).cycles_a_second), moments[switched]
  end

  def test_a_game_that_never_changes_its_clock_records_none
    player, = played({})

    assert_empty player.sound_wake_moments
  end
end
