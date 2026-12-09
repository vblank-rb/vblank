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
  FakeStamps = Struct.new(:span, :ticks, :row_seen) do
    def words_span(_frame) = span
    def tick_moment(number) = ticks.call(number)
    def row_word_seen(_moment) = row_seen
  end

  TICK_WAKES = 6
  EFFECT = [:sound_effect, :beep].freeze

  def setup
    @timeline = VBlank::IR::SoundTimeline.new(console: VBlank::Console.described(:snes), wakes_a_second: Rational(8000, 96))
    # A wake that has a blank between it and the wake before: the plain request of that blank is heard by it.
    @heard = (3..40).find { |wake| @timeline.blank((@timeline.timer_wake(wake) / @timeline.blank(1)).floor) > @timeline.timer_wake(wake - 1) }
    @frame = (@timeline.timer_wake(@heard) / @timeline.blank(1)).floor
  end

  # The wakes the effects' count came round on: a tick every TICK_WAKES wakes, one of them the interpreter's start.
  private def ticks = (0..5).map { |at| @heard - 1 + (TICK_WAKES * at) }

  private def hearing(wake, name: :beep) = Reference::HeardEffect.new(name: name, wake: wake)

  # The interpreter started EFFECT (or +entry+) on wake +start+, the first tick after its hearing, and the cartridge
  # started it on wake +took_start+.
  private def moves(span:, took_start:, starts_on_tick: true, heard: [hearing(@heard)], start: @heard + TICK_WAKES - 1,
                    effect_ticks: ticks, rows: [], row_seen: nil, entry: EFFECT, others: [])
    stamps = FakeStamps.new(span, ->(number) { @timeline.timer_wake(number) }, row_seen)
    SNES::RequestStampMoves.new(timeline: @timeline, stamps: stamps, rows: rows, heard_effects: heard, effect_ticks: effect_ticks,
                                starts_on_tick: starts_on_tick)
                           .moves([Started.new(entry: entry, wake: Reference::Wake.timer(start)),
                                   *others.map { |other, wake, _| Started.new(entry: other, wake: Reference::Wake.timer(wake)) }],
                                  [[took_start, entry], *others.map { |other, _, took| [took, other] }])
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
  # The start must be the first tick after the hearing it is worked out from: a hearing at or before the tick before
  # it was another request's, which that tick started.
  def test_a_start_with_no_hearing_since_the_tick_before_it_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    found = moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1, heard: [hearing(@heard)],
                  effect_ticks: [@heard - 1, @heard, *ticks.drop(1)])

    assert_empty found.plain
  end

  def test_a_start_with_no_hearing_recorded_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    assert_empty moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1, heard: []).plain
  end

  def test_a_cartridge_start_two_ticks_late_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    assert_empty moves(span: span, took_start: @heard + (3 * TICK_WAKES) - 1).plain
  end

  def test_a_cartridge_start_two_ticks_early_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard - 1) - 2, last: @timeline.timer_wake(@heard - 1) - 1)

    assert_empty moves(span: span, took_start: @heard - 1, start: @heard + TICK_WAKES - 1 + TICK_WAKES,
                       heard: [hearing(@heard + TICK_WAKES)]).plain
  end

  def test_a_cartridge_start_that_is_no_tick_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    assert_empty moves(span: span, took_start: @heard + TICK_WAKES + 1).plain
  end

  SONG = [:note, :tune].freeze

  # A plain request is moved by stamping its pass's blank, which moves a song's start of the pass too. A song's first
  # note sounds a wake after the wake that took it in, so a song heard by the wake the effect is moved from is held
  # to nothing by the effect's evidence.
  def test_a_plain_effect_is_not_moved_where_a_song_was_heard_by_the_same_wake
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    found = moves(span: span, took_start: @heard + 1, start: @heard, starts_on_tick: false, others: [[SONG, @heard + 1, @heard + 1]])

    assert_empty found.plain
  end

  def test_a_plain_effect_is_moved_where_no_song_was_heard_by_its_wake
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    assert_equal [@frame], moves(span: span, took_start: @heard + 1, start: @heard, starts_on_tick: false).plain.keys
  end

  # A song sent at a row is moved on the word of its own row, which is all of its evidence.
  def test_a_songs_start_sent_at_a_row_is_moved_on_its_rows_word
    row = @timeline.timer_wake(@heard) - 1
    seen = @timeline.timer_wake(@heard) + 1

    found = moves(span: nil, took_start: @heard + 2, start: @heard + 1, entry: SONG, rows: [row], row_seen: seen, starts_on_tick: false)

    assert_equal [row], found.by_row.keys
  end

  # A song's start never moves a plain stamp, whatever the words say.
  def test_a_plain_songs_start_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    assert_empty moves(span: span, took_start: @heard + 2, start: @heard + 1, entry: SONG, starts_on_tick: false).plain
  end
end
