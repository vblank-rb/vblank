# frozen_string_literal: true

require "test_helper"

# SNES::SoundStamps#mark_seen: where the sound unit read the counter a blank wrote. The reader of
# a pass's places goes by it to say which wake did that blank's work
# (HeadlessRun#wake_keeping_blank_work).
class TestSNESSoundStamps < Minitest::Test
  SNES = VBlank::IR::Backends::SNES

  Write = Struct.new(:to, :address, :value, :dsp_clocks, :master_clocks)
  Read = Struct.new(:port, :value, :dsp_clocks, :master_clocks)
  Tick = Struct.new(:dsp_clocks, :master_clocks)
  Arrival = Struct.new(:which, :master_clocks)
  Look = Struct.new(:value, :tick_dsp_clocks)
  Probe = Struct.new(:writes, :reads, :ticks, :arrivals, :looks) do
    def take_sound_writes = [0, writes]
    def take_port_reads = [0, reads]
    def take_timer_ticks = [0, ticks || []]
    def take_timer_looks = [0, looks || []]
    def take_arrivals = [0, arrivals || []]
    def log_arrivals_at(*) = self
  end

  # Stamps that were told where the blank's interrupt is done (as HeadlessRun does) and then
  # given the probe's logs.
  private def stamps_of(probe)
    interrupt = SNES::SoundStamps::Interrupt.new(start: 0x8000, done: 0x8100)
    SNES::SoundStamps.new(console).tap { |stamps| stamps.start(probe, blank_interrupt: interrupt) }.take(probe)
  end

  private def console = VBlank::Console.described(:snes)

  # The sound unit's clocks in one master clock cycle's worth, as SoundStamps scales them.
  private def clocks_a_frame = Rational(console.cycles_a_frame) * 32 * console.sound_unit_hz / console.cycles_a_second

  # Each blank's counter written +late+ clocks after its frame, and read +read_after+ clocks after.
  private def stamps_of_blanks(counters, ticks: [])
    writes = counters.map do |number, late, _|
      Write.new(:port, 0, number, ((number * clocks_a_frame) + late).round, (number * console.cycles_a_frame) + late)
    end
    reads = counters.map { |number, late, read_after| Read.new(0, number, ((number * clocks_a_frame) + late + read_after).round) }
    SNES::SoundStamps.new(console).take(Probe.new(writes, reads, ticks))
  end

  def test_a_blank_is_seen_where_the_sound_unit_read_its_counter
    stamps = stamps_of_blanks([[1, 0, 400], [2, 90, 300]])
    clock = Rational(console.cycles_a_second) / (32 * console.sound_unit_hz)

    assert_in_delta 400 * clock, stamps.mark_seen(1) - console.cycles_a_frame, clock, "the first, written at its frame"
    assert_in_delta (90 + 300) * clock, stamps.mark_seen(2) - (2 * console.cycles_a_frame), clock, "the second, written 90 clocks late"
  end

  # Where wake 1 starts, 200 clocks after blank 1's counter was written and 400 before it was read.
  def test_a_wake_that_started_before_a_counter_was_read_is_told_from_one_after
    stamps = stamps_of_blanks([[1, 0, 400]], ticks: [Tick.new((1 * clocks_a_frame).round + 200)])

    assert stamps.tick_before_counter_read?(1, 1), "the tick fell between the write and the read"
  end

  def test_a_wake_that_started_after_a_counter_was_read_is_not_before_it
    stamps = stamps_of_blanks([[1, 0, 400]], ticks: [Tick.new((1 * clocks_a_frame).round + 401)])

    refute stamps.tick_before_counter_read?(1, 1), "the tick fell after the read"
  end

  def test_a_wake_or_a_read_not_stamped_is_not_before_a_counter_read
    stamps = stamps_of_blanks([[1, 0, 400]], ticks: [])

    refute stamps.tick_before_counter_read?(1, 1), "no tick"
    unread = SNES::SoundStamps.new(console).take(Probe.new([Write.new(:port, 0, 1, 1000, 100)], [], [Tick.new(1100)]))
    refute unread.tick_before_counter_read?(1, 1), "counter not read"
  end

  # A blank's interrupt writes its counter (port 0 alone) and then a turn (ports 2, 3, 1, then
  # 0), the last write at master clock 140; the interrupt's work is done at +done+. The sound
  # unit reads the turn when its program next looks, which is no part of the question: it can
  # be long after the interrupt is done.
  private def stamps_of_a_turn(done:, read: 9000, start: 90)
    writes = [Write.new(:port, 0, 0x10, 1000, 100),
              Write.new(:port, 2, 5, 1010, 110), Write.new(:port, 3, 0, 1010, 120),
              Write.new(:port, 1, 7, 1012, 130), Write.new(:port, 0, 0x11, 1012, 140)]
    reads = [Read.new(0, 0x10, 1005, 105), Read.new(0, 0x11, 1020, read)]
    stamps_of(Probe.new(writes, reads, [], done && [Arrival.new(0, start), Arrival.new(1, done)]))
  end

  # The writes of blank 1's counter alone, then blank 2's counter carried by a turn's number, that
  # turn written at master clock +written+ inside (or after) the interrupt that ran from +start+ to
  # +done+.
  private def stamps_of_a_carried_counter(written: 140, start: 90, done: 500, counter: 0x21, looks: [])
    writes = [Write.new(:port, 0, 0x10, 1000, 20), Write.new(:port, 2, 5, 1010, written - 30), Write.new(:port, 3, 0, 1010, written - 20),
              Write.new(:port, 1, 7, 1012, written - 10), Write.new(:port, 0, counter, 1012, written)]
    stamps_of(Probe.new(writes, [Read.new(0, counter, 1020, 9000)], [Tick.new(1012)], [Arrival.new(0, start), Arrival.new(1, done)], looks))
  end

  def test_a_turn_that_moves_the_counter_is_that_blanks_mark
    stamps = stamps_of_a_carried_counter

    assert_equal 2, stamps.blanks_seen
    assert stamps.counter_written_with_turn?(2)
    assert stamps.requests_sent_in_blank?(2)
  end

  # Blank 2 wrote 0x21 after the word numbered 0x10: a look finding its counter takes the blank
  # first.
  def test_a_look_that_found_the_blanks_counter_takes_the_blank_before_its_wake
    [0x21, 0x20].each do |found|
      assert stamps_of_a_carried_counter(looks: [Look.new(found, 1012)]).looked_and_took_blank?(1, 2), "found #{found}"
    end
  end

  def test_a_look_without_the_blanks_counter_leaves_the_blank_for_after_the_wake
    [0x10, 0x11, nil].each do |found|
      refute stamps_of_a_carried_counter(looks: [Look.new(found, 1012)]).looked_and_took_blank?(1, 2), "found #{found.inspect}"
    end
    refute stamps_of_a_carried_counter.looked_and_took_blank?(1, 2), "no look"
  end

  def test_a_counter_alone_carries_no_requests
    refute stamps_of_a_carried_counter.requests_sent_in_blank?(1)
  end

  def test_a_turn_written_after_the_interrupt_returned_carries_no_requests_for_its_blank
    refute stamps_of_a_carried_counter(written: 600).requests_sent_in_blank?(2)
  end

  # Mailbox 0 held 0x10, the number of the word before, until blank 2's turn wrote 0x21.
  def test_a_wake_whose_look_found_the_byte_before_the_blanks_write_started_without_the_requests
    assert stamps_of_a_carried_counter(looks: [Look.new(0x10, 1012)]).looked_before_requests?(1, 2)
  end

  # A look that found the words, or the counter stored alone before them, was after the blank's
  # write.
  def test_a_wake_whose_look_found_a_new_byte_did_not_miss_the_requests
    [0x21, 0x20].each do |found|
      refute stamps_of_a_carried_counter(looks: [Look.new(found, 1012)]).looked_before_requests?(1, 2), format("found %#x", found)
    end
  end

  def test_a_wake_with_no_look_after_its_tick_is_not_excused
    refute stamps_of_a_carried_counter(looks: [Look.new(nil, 1012)]).looked_before_requests?(1, 2)
    refute stamps_of_a_carried_counter.looked_before_requests?(1, 2)
    refute stamps_of_a_carried_counter(looks: [Look.new(0x10, 1012)]).looked_before_requests?(2, 2), "no such wake"
  end

  def test_a_wake_whose_look_found_the_blanks_write_took_in_the_requests
    assert stamps_of_a_carried_counter(looks: [Look.new(0x21, 1012)]).looked_after_requests?(1, 2)
    refute stamps_of_a_carried_counter(looks: [Look.new(0x10, 1012)]).looked_after_requests?(1, 2), "the old byte"
    refute stamps_of_a_carried_counter(written: 600, looks: [Look.new(0x21, 1012)]).looked_after_requests?(1, 2), "not the blank's paths"
  end

  def test_requests_that_did_not_go_by_the_blanks_paths_are_not_excused
    refute stamps_of_a_carried_counter(written: 600, looks: [Look.new(0x10, 1012)]).looked_before_requests?(1, 2)
  end

  def test_a_turn_that_leaves_the_counter_is_not_a_blank
    assert_equal 1, stamps_of_a_carried_counter(counter: 0x11).blanks_seen
  end

  def test_a_turn_written_before_the_blanks_work_was_done_was_sent_within_it
    assert stamps_of_a_turn(done: 500).words_sent_within_blank_work?(1)
  end

  def test_a_turn_the_sound_unit_read_after_the_blanks_work_was_done_was_still_sent_within_it
    assert stamps_of_a_turn(done: 500, read: 501).words_sent_within_blank_work?(1)
  end

  def test_a_turn_written_after_the_blanks_work_was_done_was_not_sent_within_it
    refute stamps_of_a_turn(done: 139).words_sent_within_blank_work?(1)
  end

  def test_a_turn_written_at_the_moment_the_blanks_work_was_done_was_not_sent_within_it
    refute stamps_of_a_turn(done: 140).words_sent_within_blank_work?(1)
  end

  def test_a_turn_with_no_arrival_at_the_end_of_the_blanks_work_was_not_sent_within_it
    refute stamps_of_a_turn(done: nil).words_sent_within_blank_work?(1)
  end

  def test_an_arrival_before_the_counter_was_written_is_another_blanks
    refute stamps_of_a_turn(done: 600, start: 150).words_sent_within_blank_work?(1), "the interrupt began after the counter was written, so it is another blank's"
  end

  # A blank whose first turn (command +first+) went in its interrupt (master clocks 90 to 150) and
  # whose second was written at +written+. The send of the rest is held from 300 to 400 (arrival
  # places 2, 3 and 4); +more+ are the other blanks.
  private def stamps_of_a_split(first: 0x47, written: 320, more: [])
    writes = [Write.new(:port, 0, 0x00, 900, 50), Write.new(:port, 0, 0x10, 1000, 100), Write.new(:port, 2, 5, 1010, 110), Write.new(:port, 3, 0, 1010, 120),
              Write.new(:port, 1, first, 1012, 130), Write.new(:port, 0, 0x11, 1012, 140),
              Write.new(:port, 2, 5, 1100, written - 30), Write.new(:port, 3, 0, 1100, written - 20),
              Write.new(:port, 1, 7, 1100, written - 10), Write.new(:port, 0, 0x12, 1100, written)]
    arrivals = [Arrival.new(0, 90), Arrival.new(1, 150), Arrival.new(2, 300), Arrival.new(3, 390), Arrival.new(4, 400)]
    arrivals += more.map { |at| Arrival.new(0, at) }
    probe = Probe.new(writes, [Read.new(0, 0x10, 1005, 105)], [], arrivals)
    interrupt = SNES::SoundStamps::Interrupt.new(start: 0x8000, done: 0x8100)
    rest = SNES::SoundStamps::Hold.new(set: 0x8200, free: 0x8300, done: 0x8400)
    SNES::SoundStamps.new(console).tap { |stamps| stamps.start(probe, blank_interrupt: interrupt, holds: [rest], rest_hold: rest) }.take(probe)
  end

  def test_a_turn_sent_with_the_rest_of_its_blank_was_sent_by_the_runtime
    stamps = stamps_of_a_split

    assert stamps.words_split?(2)
    assert stamps.words_sent_within_blank_work?(2)
  end

  def test_a_turn_sent_late_after_a_first_turn_with_nothing_behind_it_is_not_excused
    refute stamps_of_a_split(first: 7).words_sent_within_blank_work?(2)
  end

  def test_a_turn_of_the_rest_written_outside_its_send_is_not_excused
    refute stamps_of_a_split(written: 500).words_sent_within_blank_work?(2)
  end

  def test_a_turn_of_the_rest_written_after_another_blank_came_is_not_excused
    refute stamps_of_a_split(more: [200]).words_sent_within_blank_work?(2)
  end

  def test_a_blank_that_sent_no_turn_has_nothing_sent_within_its_work
    counter_only = stamps_of(Probe.new([Write.new(:port, 0, 0x10, 1000, 100)], [], [], [Arrival.new(0, 90), Arrival.new(1, 500)]))

    refute counter_only.words_sent_within_blank_work?(1)
  end

  # The blank's interrupt runs 90 to 150, its counter and turn written at 100 and 140 as above; a
  # hold of the mailboxes is set at +set+, the owed marks are sent from +free+, and the section
  # ends at +done+ (arrival places 2, 3 and 4). The turn is written at +written+, and +more+ are
  # the other arrivals at the blank's start.
  private def stamps_of_a_hold(set: 50, free: 160, done: 300, written: 200, more: [])
    writes = [Write.new(:port, 0, 0x10, 1000, 100), Write.new(:port, 2, 5, 1010, 110), Write.new(:port, 3, 0, 1010, 120),
              Write.new(:port, 1, 7, 1012, 130), Write.new(:port, 0, 0x11, 1012, written)]
    arrivals = [Arrival.new(0, 90), Arrival.new(1, 150), Arrival.new(2, set), Arrival.new(3, free), Arrival.new(4, done)]
    arrivals += more.map { |at| Arrival.new(0, at) }
    probe = Probe.new(writes, [Read.new(0, 0x10, 1005, 105)], [], arrivals)
    interrupt = SNES::SoundStamps::Interrupt.new(start: 0x8000, done: 0x8100)
    hold = SNES::SoundStamps::Hold.new(set: 0x8200, free: 0x8300, done: 0x8400)
    SNES::SoundStamps.new(console).tap { |stamps| stamps.start(probe, blank_interrupt: interrupt, holds: [hold]) }.take(probe)
  end

  # A counter read at +before+ and a `now: true` request's turn read at +read+, the sound unit's
  # clocks, a timer tick at 1000 between, whose look found +found+ in mailbox 0. The answers are
  # [the wake took the request before it started, the wake started without it].
  private def beside_a_tick(before:, read:, found:)
    writes = [Write.new(:port, 0, 0x10, 900, 100),
              Write.new(:port, 2, 5, 950, 110), Write.new(:port, 3, 0, 950, 120),
              Write.new(:port, 1, 7, 950, 130), Write.new(:port, 0, 0x11, 950, 140)]
    probe = Probe.new(writes, [Read.new(0, 0x10, before), Read.new(0, 0x11, read)], [Tick.new(1000)], [], [Look.new(found, 1000)])
    stamps = stamps_of(probe)
    call = SNES::SoundStamps::SentCall.new(moment: 0, flushed: true, turn: Turn.new(read), effects: [],
                                           numbers: [0x11], at: 1, delay: 0)
    [stamps.took_call_before_waking?(1, call, BESIDE_A_TICK), stamps.woke_without_call?(1, call)]
  end

  Turn = Struct.new(:seen)

  # Master clocks: a few hundred of the sound unit's.
  BESIDE_A_TICK = 10_912

  def test_a_program_that_looked_at_an_unread_turn_takes_the_request_before_its_wake
    assert_equal [true, false], beside_a_tick(before: 1005, read: 1100, found: 0x10)
    assert_equal [true, false], beside_a_tick(before: 990, read: 1100, found: 0x11)
  end

  def test_a_program_that_looked_at_what_it_had_read_woke_without_the_request
    assert_equal [false, true], beside_a_tick(before: 990, read: 1100, found: 0x10)
  end

  # A program that held a wake back for turns longer than the console takes to send them.
  def test_a_request_read_long_after_the_tick_is_not_taken_before_the_wake
    assert_equal [false, false], beside_a_tick(before: 1005, read: 3000, found: 0x10)
  end

  def test_a_request_read_before_the_tick_was_not_taken_between_the_tick_and_its_wake
    assert_equal false, beside_a_tick(before: 960, read: 990, found: 0x11).first
  end

  # A `now: true` send reached at master clock 200, its turn written at 3,000, with a blank's
  # interrupt running from 500 to 2,500 between.
  def test_the_time_of_an_interrupt_inside_a_send_is_not_the_sends
    writes = [Write.new(:port, 0, 0x10, 2, 100),
              Write.new(:port, 2, 5, 4, 2_970), Write.new(:port, 3, 0, 4, 2_980),
              Write.new(:port, 1, 7, 4, 2_990), Write.new(:port, 0, 0x11, 4, 3_000)]
    arrivals = [Arrival.new(0, 500), Arrival.new(1, 2_500), Arrival.new(2, 200), Arrival.new(3, 3_100)]
    probe = Probe.new(writes, [Read.new(0, 0x10, 3, 105)], [], arrivals)
    interrupt = SNES::SoundStamps::Interrupt.new(start: 0x8000, done: 0x8100)
    call = SNES::SoundStamps::Call.new(start: 0x8200, done: 0x8300)
    stamps = SNES::SoundStamps.new(console).tap { |built| built.start(probe, blank_interrupt: interrupt, call: call) }.take(probe)

    assert_equal 800, stamps.calls.first.delay
  end

  def test_a_turn_written_at_the_owed_send_of_a_hold_the_blank_came_inside_was_sent_by_the_runtime
    stamps = stamps_of_a_hold

    assert stamps.words_sent_within_blank_work?(1)
    assert stamps.words_sent_by_owed_mark?(1)
  end

  def test_a_turn_written_after_the_section_ended_was_not_sent_by_the_runtime
    refute stamps_of_a_hold(written: 300).words_sent_within_blank_work?(1)
  end

  def test_a_turn_written_before_the_owed_send_began_was_not_sent_by_the_runtime
    refute stamps_of_a_hold(written: 159).words_sent_within_blank_work?(1)
  end

  def test_a_hold_set_after_the_blank_came_was_not_one_it_came_inside
    refute stamps_of_a_hold(set: 120).words_sent_within_blank_work?(1)
  end

  def test_a_hold_freed_before_the_blank_came_was_not_one_it_came_inside
    refute stamps_of_a_hold(free: 80).words_sent_within_blank_work?(1)
  end

  def test_a_turn_written_after_another_blank_came_was_not_sent_by_the_runtime
    refute stamps_of_a_hold(more: [180]).words_sent_within_blank_work?(1)
  end

  def test_a_turn_written_inside_the_interrupt_was_not_sent_by_the_owed_send
    stamps = stamps_of_a_hold(written: 140)

    assert stamps.words_sent_within_blank_work?(1)
    refute stamps.words_sent_by_owed_mark?(1)
  end

  # A song sent at a row is three writes (ports 2, 1 and 0), the last at master clock 140. The
  # blank's interrupt is logged first (arrivals 0 and 1), then the row send (2 and 3).
  private def stamps_of_a_row_song(entered:, sent:)
    writes = [Write.new(:port, 0, 0x10, 1000, 100), Write.new(:port, 2, 5, 1010, 110),
              Write.new(:port, 1, SNES::Runtime::SoundProgram::ROW_SONG, 1012, 130),
              Write.new(:port, 0, 0x11, 1012, 140)]
    arrivals = [Arrival.new(2, entered), Arrival.new(3, sent)].select(&:master_clocks)
    probe = Probe.new(writes, [Read.new(0, 0x10, 1005, 105)], [], arrivals)
    blank = SNES::SoundStamps::Interrupt.new(start: 0x8000, done: 0x8100)
    send = SNES::SoundStamps::Interrupt.new(start: 0x8200, done: 0x8300)
    SNES::SoundStamps.new(console).tap { |stamps| stamps.start(probe, blank_interrupt: blank, row_send: send) }.take(probe)
  end

  def test_a_row_word_written_inside_the_row_send_was_sent_within_it
    assert stamps_of_a_row_song(entered: 90, sent: 500).row_word_sent_within_work?(-10**9)
  end

  def test_a_row_word_written_after_the_row_send_had_sent_was_not_sent_within_it
    refute stamps_of_a_row_song(entered: 90, sent: 139).row_word_sent_within_work?(-10**9)
  end

  def test_a_row_word_written_before_the_row_send_was_entered_was_not_sent_within_it
    refute stamps_of_a_row_song(entered: 141, sent: 500).row_word_sent_within_work?(-10**9)
  end

  def test_a_row_word_with_no_row_send_arrival_was_not_sent_within_it
    refute stamps_of_a_row_song(entered: nil, sent: nil).row_word_sent_within_work?(-10**9)
  end

  def test_a_counter_not_read_or_not_written_has_no_moment
    unread = SNES::SoundStamps.new(console).take(Probe.new([Write.new(:port, 0, 1, 1000, 100)], []))

    assert_nil unread.mark_seen(1), "written and not read"
    assert_nil unread.mark_seen(2), "not written"
  end
end
