# frozen_string_literal: true

require "test_helper"

# The checker's one wake of latitude (SNES::RequestStampMoves) is on the wake that hears a request, not on the
# effect's start. Under `effects_start: :on_next_tick` an effect starts on the first tick after it is heard, so a
# request the cartridge heard one wake after the interpreter's starts a whole tick later there. The move must
# still be made, by one wake of hearing, and a request heard two wakes late must still be left to be reported.
class TestSNESRequestStampMoves < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Reference = VBlank::IR::Backends::Reference
  Score = VBlank::Audio::Score

  Started = Data.define(:entry, :wake)
  FakeStamps = Struct.new(:span, :ticks, :row_seen, :within_work, :written, :found_by) do
    def words_span(_frame) = span
    # The wakes whose look after their tick is said to have found the blank's write.
    def looked_after_requests?(wake, _frame) = Array(found_by).include?(wake)

    # The look after a wake's tick found the old byte where the tick came before the write,
    # which is the blank's requests' first word where no test says otherwise.
    def looked_before_requests?(wake, _frame)
      at = within_work ? (written == :never ? nil : written || span&.last) : nil
      !at.nil? && ticks.call(wake) <= at
    end
    def tick_moment(number) = ticks.call(number)
    def row_word_seen(_moment) = row_seen
    def words_sent_within_blank_work?(_frame) = within_work
    def row_word_sent_within_work?(_moment) = within_work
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
                    effect_ticks: ticks, rows: [], row_seen: nil, entry: EFFECT, others: [], within_work: true, written: nil, found_by: [],
                    stops: [[], []], recordings: [[], []])
    stamps = FakeStamps.new(span, ->(number) { @timeline.timer_wake(number) }, row_seen, within_work, written, found_by)
    SNES::RequestStampMoves.new(timeline: @timeline, stamps: stamps, rows: rows, heard_effects: heard, effect_ticks: effect_ticks,
                                starts_on_tick: starts_on_tick)
                           .moves([Started.new(entry: entry, wake: Reference::Wake.timer(start)),
                                   *others.map { |other, wake, _| Started.new(entry: other, wake: Reference::Wake.timer(wake)) }],
                                  [[took_start, entry], *others.map { |other, _, took| [took, other] }], stops: stops, recordings: recordings)
  end

  # The interpreter's stop on wake +heard+, and on +took+ the cartridge's, which names the tune.
  private def stop_heard(heard, took) = [[Started.new(entry: [:stop_music], wake: Reference::Wake.timer(heard))], [[took, [:stop_music, :tune]]]]

  def test_a_request_heard_one_wake_late_moves_the_hearing_one_wake_whatever_the_ticks_distance
    # The wake that heard it started just before the word was read, so it could not have; the next one could.
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    found = moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1)

    assert_equal [@frame], found.plain.keys
    assert_equal @timeline.timer_wake(@heard) + 1, found.plain[@frame], "stamped just after the wake that did not hear it"
  end

  # The hearing one wake late is excused only where the 65816 wrote the words before the
  # interrupt that sent them was done; written after it, the send came late and no tick
  # explains it.
  def test_a_request_written_after_the_blanks_work_was_done_is_not_moved_late
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    assert_empty moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1, within_work: false).plain
  end

  def test_a_row_request_sent_outside_the_row_send_is_not_moved_late
    row = @timeline.timer_wake(@heard) - 1
    seen = @timeline.timer_wake(@heard) + 1

    assert_empty moves(span: nil, took_start: @heard + (2 * TICK_WAKES) - 1, rows: [row], row_seen: seen, within_work: false).by_row
  end

  def test_a_request_written_after_the_blanks_work_may_still_be_heard_a_wake_early
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard - 1) - 2, last: @timeline.timer_wake(@heard - 1) - 1)

    assert_equal [@frame], moves(span: span, took_start: @heard - 1, within_work: false).plain.keys
  end

  def test_a_request_heard_one_wake_early_moves_the_hearing_one_wake_back
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard - 1) - 2, last: @timeline.timer_wake(@heard - 1) - 1)

    found = moves(span: span, took_start: @heard - 1)

    assert_equal [@frame], found.plain.keys
    assert_equal @timeline.timer_wake(@heard - 1) - 1, found.plain[@frame]
  end

  # The tick fell before the write and the look after it found the request there.
  def test_a_request_the_earlier_wakes_look_found_moves_the_hearing_back_whatever_its_tick
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard - 1) + 1, last: @timeline.timer_wake(@heard - 1) + 2)

    assert_empty moves(span: span, took_start: @heard - 1).plain, "no look found it"
    assert_equal [@frame], moves(span: span, took_start: @heard - 1, found_by: [@heard - 1]).plain.keys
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

  # Where effects start when heard, the start is the hearing: the wake of the start has the blank between it and the
  # wake before, a start one wake off is moved, and no hearing need be recorded.
  def test_where_effects_start_when_heard_the_start_is_the_hearing
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    found = moves(span: span, took_start: @heard + 1, start: @heard, starts_on_tick: false, heard: [])

    assert_equal [@frame], found.plain.keys
    assert_equal @timeline.timer_wake(@heard) + 1, found.plain[@frame]
  end

  def test_where_effects_start_when_heard_a_start_six_wakes_off_is_not_one_wake_of_latitude
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard + 5) + 1, last: @timeline.timer_wake(@heard + 5) + 2)

    found = moves(span: span, took_start: @heard + TICK_WAKES, start: @heard, starts_on_tick: false)

    assert_empty found.plain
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

  # A wake that heard late is held to the write that carried the blank's requests: the tick
  # before that write found no words, and one after it did.
  private def written_at(clocks) = @timeline.timer_wake(@heard) + clocks

  private def late(written, **rest)
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 10, last: @timeline.timer_wake(@heard) + 20)
    moves(span: span, took_start: @heard + 1, start: @heard, starts_on_tick: false, heard: [], written: written, **rest)
  end

  def test_a_tick_just_before_the_requests_write_is_moved
    assert_equal [@frame], late(written_at(1)).plain.keys
  end

  def test_a_tick_at_the_requests_write_is_moved
    assert_equal [@frame], late(written_at(0)).plain.keys
  end

  def test_a_tick_after_the_requests_write_is_not_moved
    assert_empty late(written_at(-1)).plain
    assert_empty late(written_at(-200)).plain
  end

  # A blank whose counter went alone, or whose turn went after its interrupt returned, has no such
  # write.
  def test_requests_that_did_not_go_in_the_blanks_write_are_not_moved
    assert_empty late(:never).plain
  end

  def test_a_songs_start_heard_one_wake_late_is_moved_on_the_blanks_write
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    assert_equal [@frame], moves(span: span, took_start: @heard + 2, start: @heard + 1, entry: SONG, starts_on_tick: false).plain.keys
  end

  def test_an_effect_beside_a_song_heard_by_the_same_wake_is_moved_with_it
    assert_equal [@frame], late(written_at(1), others: [[SONG, @heard + 1, @heard + 1]]).plain.keys
  end

  # A song heard early keeps the old refusal: its stamp would move on the evidence of a word alone.
  def test_a_songs_start_heard_one_wake_early_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard - 1) - 2, last: @timeline.timer_wake(@heard - 1) - 1)

    assert_empty moves(span: span, took_start: @heard, start: @heard + 1, entry: SONG, starts_on_tick: false).plain
  end

  def test_a_stop_heard_one_wake_late_is_moved_whatever_tune_the_cartridges_log_names
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    found = moves(span: span, took_start: @heard + TICK_WAKES - 1, stops: stop_heard(@heard, @heard + 1))

    assert_equal [@frame], found.plain.keys
  end

  def test_a_stop_heard_two_wakes_late_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    assert_empty moves(span: span, took_start: @heard + TICK_WAKES - 1, stops: stop_heard(@heard, @heard + 2)).plain
  end

  # Nothing shows the console taking a stop in a wake before the interpreter does, so none is moved.
  def test_a_stop_heard_one_wake_early_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard - 1) - 2, last: @timeline.timer_wake(@heard - 1) - 1)

    found = moves(span: span, took_start: @heard + TICK_WAKES - 1, stops: stop_heard(@heard, @heard - 1))

    assert_empty found.plain
  end

  # The interpreter's play of a recording on wake +heard+, and on +took+ the cartridge's.
  private def play_heard(heard, took) = [[Started.new(entry: [:sample, :long], wake: Reference::Wake.timer(heard))], [[took, [:sample, :long]]]]

  # A play on wake @heard by the interpreter and +took+ by the cartridge, sent in a blank's write
  # made +written+ clocks after that wake began, beside an effect that agrees, so that only the
  # play can move anything.
  private def play_late(written, took: @heard + 1)
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 10, last: @timeline.timer_wake(@heard) + 20)
    moves(span: span, took_start: @heard, start: @heard, starts_on_tick: false, heard: [],
          written: written == :never ? :never : written_at(written), recordings: play_heard(@heard, took))
  end

  def test_a_play_of_a_recording_heard_one_wake_late_is_moved_on_the_blanks_write
    assert_equal [@frame], play_late(1).plain.keys
  end

  # Nearest wrong: a wake late where the tick came after the write, or with no write to show.
  def test_a_play_heard_one_wake_late_with_no_look_that_missed_it_is_not_moved
    assert_empty play_late(-1).plain
    assert_empty play_late(:never).plain
  end

  def test_a_play_heard_two_wakes_late_is_not_moved
    assert_empty play_late(1, took: @heard + 2).plain
  end

  def test_a_play_heard_one_wake_early_is_moved_on_the_words_alone
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard - 1) - 2, last: @timeline.timer_wake(@heard - 1) - 1)

    found = moves(span: span, took_start: @heard + TICK_WAKES - 1, recordings: play_heard(@heard, @heard - 1))

    assert_equal [@frame], found.plain.keys
  end

  def test_a_play_heard_one_wake_early_whose_earlier_wake_began_before_the_words_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard - 1) + 1, last: @timeline.timer_wake(@heard - 1) + 2)

    assert_empty moves(span: span, took_start: @heard + TICK_WAKES - 1, recordings: play_heard(@heard, @heard - 1)).plain
  end

  # A song sent at a row is moved on the word of its own row, which is all of its evidence.
  def test_a_songs_start_sent_at_a_row_is_moved_on_its_rows_word
    row = @timeline.timer_wake(@heard) - 1
    seen = @timeline.timer_wake(@heard) + 1

    found = moves(span: nil, took_start: @heard + 2, start: @heard + 1, entry: SONG, rows: [row], row_seen: seen, starts_on_tick: false)

    assert_equal [row], found.by_row.keys
  end

  # A request sent at a row is moved on its row's word, with a start worked out from the hearing as a plain one is.
  def test_a_row_request_heard_one_wake_late_moves_on_its_rows_word_whatever_the_ticks_distance
    row = @timeline.timer_wake(@heard) - 1
    seen = @timeline.timer_wake(@heard) + 1

    found = moves(span: nil, took_start: @heard + (2 * TICK_WAKES) - 1, rows: [row], row_seen: seen)

    assert_equal [row], found.by_row.keys
    assert_equal @timeline.timer_wake(@heard) + 1, found.by_row[row]
  end

  def test_a_row_request_whose_word_was_read_across_the_later_wake_is_not_moved
    row = @timeline.timer_wake(@heard) - 1
    seen = @timeline.timer_wake(@heard + 1) + 1

    assert_empty moves(span: nil, took_start: @heard + (2 * TICK_WAKES) - 1, rows: [row], row_seen: seen).by_row
  end

  # The early direction: the wake before the hearing must have begun after the first word was read. One that began
  # before it read nothing of the request, so the cartridge was not a wake early.
  def test_a_request_whose_earlier_wake_began_before_the_first_word_is_not_moved_early
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard - 1) + 1, last: @timeline.timer_wake(@heard - 1) + 2)

    assert_empty moves(span: span, took_start: @heard - 1).plain
  end

  def test_a_row_request_whose_earlier_wake_began_before_the_word_is_not_moved_early
    row = @timeline.timer_wake(@heard) - 1
    seen = @timeline.timer_wake(@heard - 1) + 1

    assert_empty moves(span: nil, took_start: @heard - 1, rows: [row], row_seen: seen).by_row
  end

  # An effect heard twice before one tick starts once, and moving either hearing leaves the other to start it where it
  # started, so the hearing to move is not there to find.
  def test_an_effect_heard_twice_before_one_tick_is_not_moved
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    found = moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1, heard: [hearing(@heard), hearing(@heard + 2)])

    assert_empty found.plain
  end

  def test_an_effect_of_another_name_heard_before_the_tick_does_not_stop_the_move
    span = SNES::SoundStamps::Span.new(first: @timeline.timer_wake(@heard) + 1, last: @timeline.timer_wake(@heard) + 2)

    found = moves(span: span, took_start: @heard + (2 * TICK_WAKES) - 1, heard: [hearing(@heard), hearing(@heard + 2, name: :boop)])

    assert_equal [@frame], found.plain.keys
  end

  # What the interpreter records as heard comes from its run, so the names, the wakes and the ticks are tied to it
  # here: a driver that keeps only the last request leaves out an effect another replaced before the wake, which
  # started nothing, and so has no hearing to move.
  def test_the_interpreter_records_the_effects_a_wake_heard_and_the_wakes_that_ticked
    all = played_by_the_interpreter(keeps_last_request: false)
    last = played_by_the_interpreter(keeps_last_request: true)

    assert_equal [[:"sfx.low", 3], [:"sfx.high", 3], [:"sfx.low", 18]], all.heard_effects.first(3).map { |heard| [heard.name, heard.wake] }
    assert_equal [[:"sfx.high", 3], [:"sfx.low", 18], [:"sfx.high", 19]], last.heard_effects.first(3).map { |heard| [heard.name, heard.wake] }
    assert_equal [3, 6, 8, 11], last.effect_tick_wakes.first(4)
  end

  private def played_by_the_interpreter(keeps_last_request:)
    score = lambda do |key|
      Score.new(tempo: 30, ticks_per_beat: 24, length: 12, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key)])])
    end
    effects = { low: score.call(:C4), high: score.call(:G5) }
    program = VBlank.game("HEARD", consoles: %i[snes]) do
      screen :bitmap
      sound_driver interrupts_per_second: Rational(8000, 250), effects_start: :on_next_tick, keeps_last_request: keeps_last_request
      list = sound_effects :sfx, effects
      count = 0
      game_loop do
        list.play :low if count % 29 == 3
        list.play :high if count % 29 == 4
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
    Reference.new.tap { |interpreter| interpreter.run(program, frames: 60) }
  end
end
