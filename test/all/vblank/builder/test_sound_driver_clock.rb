# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game changes its sound driver's clock between the frame's pace and a timer, with the timer's
# own first wake, at a point it names (`sound_driver_clock`). The interpreter plays the song's notes
# on the wakes of whichever clock is running, and this test works those wakes out from the
# console's numbers and the driver's rate, then holds every note to one of them.
class TestSoundDriverClock < Minitest::Test
  CONSOLE = :gbc
  RATE = Rational(4096, 68)
  DELAY = Rational(1, 4)
  TO_TIMER_PASS = 10
  TO_FRAMES_PASS = 40
  FRAMES = 70

  private def program = (@program ||= build_program)

  private def build_program
    SoundMomentsGame.program(console: CONSOLE, driver: { interrupts_per_second: RATE }, song_on: { 0 => nil },
                             clock_on: { TO_TIMER_PASS => [:timer, { first_wake_after: DELAY }], TO_FRAMES_PASS => [:frames, {}] })
  end

  private def timeline = (@timeline ||= VBlank::IR::SoundTimeline.of(program))

  # The blank that stamps what the pass numbered +pass+ sent (pass c starts at blank c + 1, as
  # SoundMomentsGame says).
  private def stamp_of(pass) = timeline.blank(timeline.plain_stamp_frame(pass + 1, pass + 2))

  private def note_moments
    player = VBlank::IR::Backends::Reference.new
    player.run(program, frames: FRAMES)
    SoundMomentsGame.notes_of(player, :"music.0").map(&:moment)
  end

  private def cycles_a_second = VBlank::Console.described(CONSOLE).cycles_a_second

  # The timer's wakes after the switch: the first one after the delay, then a period apart, up to
  # the first one that comes at or after the switch back, which hears it.
  private def timer_wakes
    switch_back = stamp_of(TO_FRAMES_PASS)
    first = stamp_of(TO_TIMER_PASS) + (DELAY * cycles_a_second)
    wakes = []
    moment = first
    loop do
      wakes << moment
      break if moment >= switch_back

      moment += timeline.wake_period
    end
    wakes
  end

  private def blank_wakes(frames) = frames.map { |frame| timeline.blank(frame) }

  def test_every_note_falls_on_a_wake_of_the_clock_that_was_running
    in_frames_before = blank_wakes(1..(stamp_of(TO_TIMER_PASS) / timeline.blank(1)).to_i)
    in_frames_after = blank_wakes(1..FRAMES).select { |moment| moment > timer_wakes.last }
    allowed = in_frames_before + timer_wakes + in_frames_after
    moments = note_moments

    stray = moments - allowed
    assert_empty stray, "notes that no wake of the running clock made"
  end

  def test_notes_play_on_frame_pace_then_on_the_timer_then_on_frame_pace_again
    moments = note_moments
    switched = stamp_of(TO_TIMER_PASS)
    back = timer_wakes.last

    assert moments.any? { |moment| moment <= switched }, "notes before the switch"
    assert moments.any? { |moment| moment > switched && moment < back }, "notes on the timer"
    assert moments.any? { |moment| moment > back }, "notes after the switch back"
  end

  def test_the_song_stands_still_until_the_timers_first_wake
    moments = note_moments
    first_wake = stamp_of(TO_TIMER_PASS) + (DELAY * cycles_a_second)

    assert_empty moments.select { |moment| moment > stamp_of(TO_TIMER_PASS) && moment < first_wake }
    assert_operator moments.find { |moment| moment > stamp_of(TO_TIMER_PASS) }, :>=, first_wake, "the first note after the change is on the timer"
  end

  def test_the_timer_wakes_are_a_period_apart_not_a_frame
    on_timer = note_moments.select { |moment| moment >= timer_wakes.first && moment <= timer_wakes.last }
    gaps = on_timer.each_cons(2).map { |before, after| after - before }

    assert_includes gaps, timeline.wake_period, "two notes on neighbouring wakes of the timer"
  end

  # A console whose cartridge does not change its driver's clock yet refuses the game in plain
  # words, where it would otherwise sound on other beats than the interpreter's.
  def test_a_console_that_does_not_make_the_change_refuses_it
    %i[gba snes genesis ps1 dos].each do |console|
      game = SoundMomentsGame.program(console: console, driver: { interrupts_per_second: RATE }, song_on: { 0 => nil },
                                      clock_on: { 3 => [:timer, {}] })
      findings = VBlank::IR::Guardrails::Checks::SoundDriverNotMadeYet.new.detect(game)

      assert(findings.any? { |finding| finding.message.include?("sound_driver_clock") }, "#{console} refuses the clock change")
    end
  end

  def test_a_clock_change_needs_the_driver_to_name_its_timer
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { sound_driver_clock :timer } }

    assert_match(/interrupts_per_second/, error.message)
  end

  def test_the_frame_clock_has_no_first_wake
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        sound_driver interrupts_per_second: RATE
        sound_driver_clock :frames, first_wake_after: 1
      end
    end

    assert_match(/first_wake_after/, error.message)
  end

  def test_an_unknown_clock_is_refused
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        sound_driver interrupts_per_second: RATE
        sound_driver_clock :tick
      end
    end

    assert_match(/:timer/, error.message)
  end
end
