# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A request for a song `this_frame: true` plays where the game asks. A change of the sound driver's
# clock the pass sent before it is not that request: it waits for the blank that ends the pass, so
# the Color's cartridge hears it on the wake the interpreter does.
class TestGBCSoundDriverClockThisFrame < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  RATE = Rational(4096, 68)
  FIRST_WAKE = Rational(195, 4096)

  private def program(clock_on, this_frame_on)
    SoundMomentsGame.program(console: :gbc, driver: { interrupts_per_second: RATE }, song_on: { 0 => nil },
                             clock_on: clock_on, this_frame_on: this_frame_on)
  end

  def test_a_clock_change_to_the_timer_sent_before_a_this_frame_request_waits_for_its_wake
    run = GBC::CheckedRun.new.run(program({ 10 => [:timer, { first_wake_after: FIRST_WAKE }] }, { 10 => 0 }), frames: 70)

    assert_operator run.sound_entries_made.size, :>, 20
  end

  def test_a_clock_change_back_to_the_frame_sent_before_a_this_frame_request_waits_for_its_wake
    clocks = { 10 => [:timer, { first_wake_after: FIRST_WAKE }], 40 => [:frames, {}] }
    run = GBC::CheckedRun.new.run(program(clocks, { 40 => 0 }), frames: 70)

    assert_operator run.sound_entries_made.size, :>, 20
  end
end
