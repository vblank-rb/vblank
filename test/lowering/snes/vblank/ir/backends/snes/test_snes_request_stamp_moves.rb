# frozen_string_literal: true

require "test_helper"

# The checker's one wake of latitude (SNES::RequestStampMoves) is on the wake that hears a request, not on the
# effect's start. Under `effects_start: :on_next_tick` an effect starts on the first tick after it is heard, so a
# request the cartridge heard one wake after the interpreter's starts a whole tick later there. The move must
# still be made, by one wake of hearing, and a request heard two wakes late must still be left to be reported.
class TestSNESRequestStampMoves < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Reference = VBlank::IR::Backends::Reference

  Started = Data.define(:entry, :wake)
  FakeStamps = Struct.new(:span, :ticks) do
    def words_span(_frame) = span
    def tick_moment(number) = ticks.call(number)
    def row_word_seen(_moment) = nil
  end

  TICK_WAKES = 6
  EFFECT = [:sound_effect, :beep].freeze

  def setup
    @timeline = VBlank::IR::SoundTimeline.new(console: VBlank::Console.described(:snes), wakes_a_second: Rational(8000, 96))
    # A wake that has a blank between it and the wake before: the plain request of that blank is heard by it.
    @heard = (3..40).find { |wake| @timeline.blank((@timeline.timer_wake(wake) / @timeline.blank(1)).floor) > @timeline.timer_wake(wake - 1) }
    @frame = (@timeline.timer_wake(@heard) / @timeline.blank(1)).floor
  end

  private def moves(span:, took_start:, starts_on_tick: true)
    stamps = FakeStamps.new(span, ->(number) { @timeline.timer_wake(number) })
    heard = [Reference::HeardEffect.new(name: :beep, wake: @heard)]
    start = @heard + TICK_WAKES - 1
    SNES::RequestStampMoves.new(timeline: @timeline, stamps: stamps, rows: [], heard_effects: heard, starts_on_tick: starts_on_tick)
                           .moves([Started.new(entry: EFFECT, wake: Reference::Wake.timer(start))], [[took_start, EFFECT]])
  end

  def test_a_request_heard_one_wake_late_moves_the_hearing_one_wake_whatever_the_ticks_distance
    # The wake that heard it started just before the word was read, so it could not have; the next one could.
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    found = moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1)

    assert_equal [@frame], found.plain.keys
    assert_equal @timeline.timer_wake(@heard) + 1, found.plain[@frame], "stamped just after the wake that did not hear it"
  end

  def test_a_request_heard_one_wake_early_moves_the_hearing_one_wake_back
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard - 1) - 2, last: @timeline.timer_wake(@heard - 1) - 1)

    found = moves(span: span, took_start: @heard - 1)

    assert_equal [@frame], found.plain.keys
    assert_equal @timeline.timer_wake(@heard - 1) - 1, found.plain[@frame]
  end

  def test_a_request_heard_two_wakes_late_is_not_moved
    # Both of the next wakes started before the word was read.
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard + 1) + 1, last: @timeline.timer_wake(@heard + 1) + 2)

    found = moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1)

    assert_empty found.plain
  end

  def test_a_start_that_agrees_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    assert_empty moves(span: span, took_start: @heard + TICK_WAKES - 1).plain
  end

  def test_where_effects_start_when_heard_the_start_is_the_hearing
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard + 5) + 1, last: @timeline.timer_wake(@heard + 5) + 2)

    found = moves(span: span, took_start: @heard + TICK_WAKES, starts_on_tick: false)

    assert_equal [], found.plain.keys, "a start 6 wakes off is not one wake of latitude when the effect starts at once"
  end

  # For wake heard+1 to hear the request, it must begin after the LAST word was read; a start across the words is
  # a wake that read some of them, which is not one wake late but two.
  def test_a_later_wake_that_began_across_the_words_does_not_hear_the_request
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard + 1) + 1)

    assert_empty moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1).plain
  end

  def test_a_later_wake_that_began_at_the_last_word_does_not_hear_the_request
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard + 1))

    assert_empty moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1).plain
  end

  def test_a_later_wake_that_began_just_after_the_last_word_hears_the_request
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard + 1) - 1)

    assert_equal [@frame], moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1).plain.keys
  end
end
