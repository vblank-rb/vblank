# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "sound_moments_game"

# The Genesis's checked run holds each wake of a sound driver's timer to the order the 68000 reached
# its routines in (Genesis::WakeOrder), and each entry to the wake that made it. The real
# cartridge's arrivals are read by the emulator (Genesis::SoundClock); the nearest-wrong cartridges
# here are the same arrivals moved the way a lowering that played its wakes wrongly would move them.
class TestGenesisWakeOrder < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Arrival = Genesis::SoundClock::Arrival
  MadeEntry = VBlank::IR::Backends::RunComparison::MadeEntry

  LINE = 3420
  FRAME = 262 * LINE

  Wake = Data.define(:number, :clock)
  Timed = Data.define(:entry, :moment, :wake)

  # Arrivals of the kinds given at the lines of a frame given: [kind, frame, line], where a frame
  # begins at its blank (frame 0 is the cartridge's first, where the interpreter's clock starts).
  private def arrivals(*placed)
    placed.map { |kind, frame, line| Arrival.new(kind, (frame * FRAME) + (line * LINE).round) }.sort_by(&:cycle)
  end

  private def difference(placed, moments)
    order = Genesis::WakeOrder.new(arrivals(*placed), frame: FRAME, cycles_a_line: LINE)
    order.wake_order_difference(moments)
  end

  # Where the line interrupt ticks: every eight lines of the picture, from the picture's eighth
  # line (the blank's 38 lines come first). A tick whose beam line is at or past +defers_from+, in
  # a frame the pass is waiting in, leaves what is due to the wait.
  BLANK_LINES = Genesis::Runtime::Wakes::BLANK_LINES
  # The beam's lines the line interrupt reads, one tick each.
  TICK_COUNTERS = (7..223).step(8).to_a.freeze

  private def ticks(frame, waiting: false, defers_from: 186, counters: TICK_COUNTERS)
    counters.flat_map do |counter|
      at = [:tick, frame, BLANK_LINES + counter + 0.2]
      waiting && counter >= defers_from ? [at, [:tick_defers, frame, BLANK_LINES + counter + 0.3]] : [at]
    end
  end

  # The blank of each frame of the run and the picture's ticks after it: a pass that is busy, or
  # waiting in the frames given (the blank that ends the wait leaves its wakes to the wait). The
  # pass is marked as waiting at the first frame of each stretch, unless +marked+ is false.
  private def run_of_frames(waiting_in: [], marked: true, defers_from: 186, counters: TICK_COUNTERS)
    (0..4).flat_map do |frame|
      blank = [[:blank, frame, 0]]
      blank << [:blank_defers, frame, 0.2] if waiting_in.include?(frame - 1)
      blank << [:wait_marked, frame, 1] if marked && waiting_in.include?(frame) && !waiting_in.include?(frame - 1)
      [*blank, *ticks(frame, waiting: waiting_in.include?(frame), defers_from: defers_from, counters: counters)]
    end
  end

  # Where the wait plays what the interrupts left it, and the pass stops being marked as waiting.
  private def wait_serves(frame) = [[:wait_serves, frame, 3], [:wait_unmarked, frame, 3.05]]

  # A moment +lines+ lines past the blank of frame +frame+.
  private def moment_at(frame, lines) = (frame * FRAME) + (lines * LINE).round

  # The picture's line (counted from the blank) of the first tick at or after +counter+.
  private def line_of_tick_after(counter) = BLANK_LINES + (7..223).step(8).find { |tick| tick >= counter }

  def test_a_wake_the_first_tick_after_it_serves_is_in_order
    line = line_of_tick_after(100)
    placed = [*run_of_frames, [:wake, 1, line + 0.4], [:wake_returns, 1, line + 0.5]]

    assert_nil difference(placed, 1 => moment_at(1, BLANK_LINES + 100))
  end

  def test_a_wake_in_the_last_lines_before_a_blank_is_served_by_the_blank
    placed = [*run_of_frames, [:wake, 2, 0.4], [:wake_returns, 2, 0.5]]

    assert_nil difference(placed, 1 => moment_at(1, 261.5))
  end

  def test_two_wakes_one_tick_serves_are_in_order
    line = line_of_tick_after(100)
    placed = [*run_of_frames, [:wake, 1, line + 0.4], [:wake_returns, 1, line + 0.5], [:tick_again, 1, line + 0.55],
              [:wake, 1, line + 0.6], [:wake_returns, 1, line + 0.7]]

    assert_nil difference(placed, 1 => moment_at(1, BLANK_LINES + 100), 2 => moment_at(1, BLANK_LINES + 101))
  end

  # The pass was waiting as the tick came at or past the line the interrupt stops serving on: it
  # leaves the wake to the wait, which plays it once the picture is copied.
  def test_a_wake_a_tick_leaves_to_the_wait_is_in_order
    placed = [*run_of_frames(waiting_in: [1]), [:wait_begins, 1, 2], *wait_serves(2), [:wake, 2, 3.2],
              [:wake_returns, 2, 3.5], [:wait_over, 2, 4]]

    assert_nil difference(placed, 1 => moment_at(1, BLANK_LINES + 190))
  end

  def test_a_wake_a_blank_leaves_to_the_wait_is_in_order
    placed = [*run_of_frames(waiting_in: [1]), *wait_serves(2), [:wake, 2, 3.2], [:wake_returns, 2, 3.5], [:wait_over, 2, 4]]

    assert_nil difference(placed, 1 => moment_at(1, 261.5))
  end

  # A lowering that plays its wakes with the pass: the pass reaches its wait after the blank, and
  # the wait plays the wake a frame after its moment.
  def test_a_wake_batched_at_the_wait_a_frame_late_is_out_of_order
    placed = [*run_of_frames, [:wait_serves, 2, 40], [:wake, 2, 60], [:wake_returns, 2, 61]]

    assert_match(/wake 1.*after the next .* had come/, difference(placed, 1 => moment_at(1, BLANK_LINES + 100)))
  end

  # Item 1: the blank interrupt plays a wake from mid-picture, entered after the next blank.
  def test_a_wake_from_mid_picture_entered_by_the_next_blank_is_out_of_order
    placed = [*run_of_frames, [:wake, 2, 1], [:wake_returns, 2, 2]]

    assert_match(/wake 1.*after the next tick had come/, difference(placed, 1 => moment_at(1, BLANK_LINES + 62)))
  end

  # Item 2: a wake due at a line, entered at a line far later in the same frame.
  def test_a_wake_a_line_interrupt_enters_a_hundred_lines_late_is_out_of_order
    placed = [*run_of_frames, [:wake, 1, 250], [:wake_returns, 1, 251]]

    assert_match(/wake 1.*after the next tick had come/, difference(placed, 1 => moment_at(1, 100)))
  end

  def test_a_wake_entered_one_tick_late_is_out_of_order
    line = line_of_tick_after(100) + 8
    placed = [*run_of_frames, [:wake, 1, line + 0.4], [:wake_returns, 1, line + 0.5]]

    assert_match(/wake 1.*after the next tick had come/, difference(placed, 1 => moment_at(1, BLANK_LINES + 100)))
  end

  # Item 3: the wait may play only what falls where the interrupt itself leaves it, with no number
  # of lines to say where that is. A wake due at the last tick before it serves, played by the wait.
  def test_a_wake_due_before_the_last_tick_that_serves_is_out_of_order_when_the_wait_plays_it
    placed = [*run_of_frames(waiting_in: [1]), *wait_serves(2), [:wake, 2, 3.2], [:wake_returns, 2, 3.5], [:wait_over, 2, 4]]

    assert_match(/wake 1.*before the tick/, difference(placed, 1 => moment_at(1, BLANK_LINES + 180)))
  end

  # Item 4: a wake the wait plays comes before the game's next pass, not after more blanks.
  def test_a_wake_the_wait_plays_after_another_blank_is_out_of_order
    placed = [*run_of_frames(waiting_in: [1]), *wait_serves(2), [:wait_over, 2, 4], [:wake, 3, 1], [:wake_returns, 3, 2]]

    assert_match(/wake 1.*next pass had begun/, difference(placed, 1 => moment_at(1, 261.5)))
  end

  def test_a_wake_the_wait_plays_a_frame_late_is_out_of_order
    placed = [*run_of_frames(waiting_in: [1, 2]), *wait_serves(3), [:wake, 3, 3.2], [:wake_returns, 3, 3.5], [:wait_over, 3, 4]]

    assert_match(/wake 1.*wait/, difference(placed, 1 => moment_at(1, 261.5)))
  end

  def test_a_wake_entered_before_its_moment_is_out_of_order
    placed = [*run_of_frames, [:wake, 0, 120], [:wake_returns, 0, 121]]

    assert_match(/wake 1.*before its moment/, difference(placed, 1 => moment_at(1, BLANK_LINES + 100)))
  end

  # Item 5: a wake that logs nothing is held the same: every wake of the interpreter is in the
  # moments, and one the cartridge never entered is told.
  def test_a_wake_the_cartridge_never_entered_is_out_of_order
    line = line_of_tick_after(100)
    placed = [*run_of_frames, [:wake, 1, line + 0.4], [:wake_returns, 1, line + 0.5]]

    assert_match(/wake 2.*never entered/, difference(placed, 1 => moment_at(1, BLANK_LINES + 100), 2 => moment_at(2, BLANK_LINES + 20)))
  end

  # Two wakes due before a tick that leaves them to the wait are played by it back to back, the
  # second entered after the first, though the ticks that left them were all before the first.
  def test_two_wakes_two_ticks_leave_to_the_wait_are_in_order
    placed = [*run_of_frames(waiting_in: [1]), *wait_serves(2), [:wake, 2, 3.2], [:wake_returns, 2, 3.3],
              [:wake, 2, 3.4], [:wake_returns, 2, 3.5], [:wait_over, 2, 4]]

    assert_nil difference(placed, 1 => moment_at(1, BLANK_LINES + 190), 2 => moment_at(1, BLANK_LINES + 205))
  end

  def test_two_wakes_one_tick_leaves_to_the_wait_are_in_order
    placed = [*run_of_frames(waiting_in: [1]), *wait_serves(2), [:wake, 2, 3.2], [:wake_returns, 2, 3.3],
              [:wake, 2, 3.4], [:wake_returns, 2, 3.5], [:wait_over, 2, 4]]

    assert_nil difference(placed, 1 => moment_at(1, BLANK_LINES + 190), 2 => moment_at(1, BLANK_LINES + 190.5))
  end

  # The second wake is due after the last tick of the picture, so the blank leaves it, and the first
  # was left by the tick before.
  def test_a_wake_a_tick_leaves_and_one_the_blank_leaves_are_in_order
    placed = [*run_of_frames(waiting_in: [1]), *wait_serves(2), [:wake, 2, 3.2], [:wake_returns, 2, 3.3],
              [:wake, 2, 3.4], [:wake_returns, 2, 3.5], [:wait_over, 2, 4]]

    assert_nil difference(placed, 1 => moment_at(1, BLANK_LINES + 219), 2 => moment_at(1, BLANK_LINES + 223.5))
  end

  # A read of the beam in the last line of the picture is a tick of the picture, not of the blank.
  def test_a_tick_that_reads_the_last_line_of_the_picture_serves
    ticked = run_of_frames.reject { |kind, frame, line| frame == 1 && kind == :tick && line > BLANK_LINES + 220 }
    placed = [*ticked, [:tick, 1, BLANK_LINES + 223.95], [:wake, 1, BLANK_LINES + 223.97], [:wake_returns, 1, BLANK_LINES + 223.98]]

    assert_nil difference(placed, 1 => moment_at(1, BLANK_LINES + 222.5))
  end

  # The line interrupt leaves a wake to the wait only while the pass is waiting, and only from the
  # line the runtime names (Wakes::DEFER_FROM_LINE). Each of these is a cartridge leaving it
  # wrongly, in the nearest way.
  private def waited(placed_run, moments)
    placed = [*placed_run, *wait_serves(2), [:wake, 2, 3.2], [:wake_returns, 2, 3.5], [:wait_over, 2, 4]]
    difference(placed, moments)
  end

  def test_a_tick_that_leaves_a_wake_to_the_wait_from_the_picture_top_is_out_of_order
    message = waited(run_of_frames(waiting_in: [1], defers_from: 0), 1 => moment_at(1, BLANK_LINES + 50))

    assert_match(/wake 1.*left it to the wait /, message)
    assert_includes message, "before line #{Genesis::Runtime::Wakes::DEFER_FROM_LINE}"
  end

  def test_a_tick_that_leaves_a_wake_to_the_wait_while_the_pass_is_busy_is_out_of_order
    message = waited(run_of_frames(waiting_in: [1], marked: false), 1 => moment_at(1, BLANK_LINES + 190))

    assert_match(/wake 1.*left it to the wait .*not waiting/, message)
  end

  def test_a_tick_that_leaves_a_wake_one_line_before_the_defer_line_is_out_of_order
    from = Genesis::Runtime::Wakes::DEFER_FROM_LINE
    counters = [*TICK_COUNTERS.select { |counter| counter < from }, from - 1, *TICK_COUNTERS.select { |counter| counter >= from }]
    message = waited(run_of_frames(waiting_in: [1], defers_from: from - 1, counters: counters),
                     1 => moment_at(1, BLANK_LINES + from - 1.5))

    assert_match(/wake 1.*left it to the wait .*before line #{from}/, message)
  end

  # The line itself leaves it, and the tick that serves it there is the one out of order.
  def test_a_tick_that_leaves_a_wake_at_the_defer_line_is_in_order_and_one_that_serves_it_is_not
    from = Genesis::Runtime::Wakes::DEFER_FROM_LINE
    counters = [*TICK_COUNTERS.select { |counter| counter < from }, from, *TICK_COUNTERS.select { |counter| counter > from }]
    moments = { 1 => moment_at(1, BLANK_LINES + from - 0.5) }

    assert_nil waited(run_of_frames(waiting_in: [1], defers_from: from, counters: counters), moments)
    served = [*run_of_frames(waiting_in: [1], defers_from: from + 1, counters: counters), *wait_serves(2),
              [:wake, 1, BLANK_LINES + from + 0.5], [:wake_returns, 1, BLANK_LINES + from + 0.6]]
    assert_match(/wake 1.*must leave it to the wait from line #{from}/, difference(served, moments))
  end

  def test_a_tick_that_serves_a_wake_it_must_leave_to_the_waiting_pass_is_out_of_order
    ticked = run_of_frames(waiting_in: [1], defers_from: 224)
    placed = [*ticked, *wait_serves(2), [:wake, 1, BLANK_LINES + 191.5], [:wake_returns, 1, BLANK_LINES + 191.6]]

    assert_match(/wake 1.*must leave it to the wait/, difference(placed, 1 => moment_at(1, BLANK_LINES + 190)))
  end

  def test_a_blank_that_leaves_a_wake_to_the_wait_while_the_pass_is_busy_is_out_of_order
    placed = [*run_of_frames(waiting_in: [1], marked: false), *wait_serves(2), [:wake, 2, 3.2], [:wake_returns, 2, 3.5]]

    assert_match(/wake 1.*left it to the wait .*not waiting/, difference(placed, 1 => moment_at(1, 261.5)))
  end

  def test_a_blank_that_serves_a_wake_it_must_leave_to_the_waiting_pass_is_out_of_order
    placed = [*run_of_frames, [:wait_marked, 1, 1], [:wake, 2, 0.4], [:wake_returns, 2, 0.5]]

    assert_match(/wake 1.*must leave it to the wait/, difference(placed, 1 => moment_at(1, 261.5)))
  end

  # A failure says where, as the interpreter counts: its frame (the cartridge's first blank is its
  # frame 1) and the picture's line.
  def test_a_failure_names_the_frame_and_the_picture_line
    line = line_of_tick_after(100)
    placed = [*run_of_frames, [:wake, 1, line + 8.4], [:wake_returns, 1, line + 8.5]]

    assert_match(/before the tick at frame 2, picture line #{line - BLANK_LINES}\b/, difference(placed, 1 => moment_at(1, BLANK_LINES + 100)))
  end

  # A sound asked `this_frame: true` starts at the call, so a note keyed between the call and its
  # return is the player's. One keyed a line before the call or after its return is not.
  def test_a_key_write_is_the_calls_only_between_the_call_and_its_return
    placed = [*run_of_frames, [:calling, 1, 100], [:call_returns, 1, 104]]
    order = Genesis::WakeOrder.new(arrivals(*placed), frame: FRAME, cycles_a_line: LINE)
    keyed_at = ->(line) { order.key_write_difference([[:fm, 0x28, 0xF0, moment_at(1, line)]]) }

    assert_nil keyed_at.(102)
    assert_match(/outside every wake/, keyed_at.(99))
    assert_match(/outside every wake/, keyed_at.(105))
  end

  # The checked run reads the beam's line where the 68000 starts the read, so the arrival is the
  # read's own moment: the label is on the read, not on the instruction after it.
  def test_the_labels_of_the_beam_reads_are_on_the_reads
    program = SoundMomentsGame.program(console: :genesis, song_on: { 1 => nil })
    rom = Genesis::CheckedRun.new.build(program)
    bytes = Dir.mktmpdir do |dir|
      path = File.join(dir, "game.bin")
      rom.write(path)
      File.binread(path)
    end
    move_byte_to_d0 = 0x1039 # move.b (xxx).l,d0

    %w[rt_wakes_line_read rt_wakes_line_reread].each do |label|
      assert_equal move_byte_to_d0, bytes.byteslice(rom.built.code.fetch(label), 2).unpack1("n"), label
    end
  end

  # An order read from arrivals with some lost proves nothing: the run stops, saying how many.
  def test_arrivals_the_emulator_dropped_stop_the_run
    clock = Genesis::SoundClock.new("rt_wakes_line_read" => 0x200)

    error = assert_raises(VBlank::IR::Backends::RunComparison::CannotAnswer) { clock.read(3, [[0x200, 7]]) }
    assert_match(/dropped 3/, error.message)
    assert_equal [Arrival.new(:tick, 7)], clock.read(0, [[0x200, 7]]).arrivals
  end

  # Each entry of a wake is made between the wake's arrival and its return, which the checked run
  # holds by asking the entry's moment against the wake's end
  # (RunComparison#wake_moments_difference).
  private def entries_difference(placed, made_at)
    order = Genesis::WakeOrder.new(arrivals(*placed), frame: FRAME, cycles_a_line: LINE)
    wake = Wake.new(1, :timer)
    timed = [Timed.new([:note, :tune, 440], FRAME + (100 * LINE), wake)]
    latest = ->(moment) { order.wake_end_cycle(1) - moment }
    made = [MadeEntry.new(entry: [:note, :tune, 440], moment: made_at)]
    Genesis::CheckedRun.wake_moments_difference(timed, made, latest: latest, ran_to: 4 * FRAME)
  end

  def test_an_entry_made_inside_its_wake_is_in_order
    placed = [*run_of_frames, [:wake, 1, 105], [:entry, 1, 106], [:wake_returns, 1, 108]]

    assert_nil entries_difference(placed, FRAME + (106 * LINE))
  end

  def test_an_entry_made_after_its_wake_returned_is_late
    placed = [*run_of_frames, [:wake, 1, 105], [:wake_returns, 1, 108], [:entry, 1, 109]]

    assert_match(/first entry/, entries_difference(placed, FRAME + (109 * LINE)))
  end

  def test_an_entry_made_before_its_wake_is_early
    placed = [*run_of_frames, [:wake, 1, 105], [:wake_returns, 1, 108]]

    assert_match(/before it/, entries_difference(placed, FRAME + (99 * LINE)))
  end

  # A call that runs over a frame's start holds the blank's interrupt off. The blank then plays
  # the wakes due by the frame's start, so one due after it is the first tick's, and one due
  # before it still has to be the blank's.
  def test_a_blank_taken_late_plays_the_wakes_due_by_its_frames_start
    tick = line_of_tick_after(0) + 0.4
    late = run_of_frames.map { |kind, frame, line| [kind, frame, kind == :blank && frame == 2 ? 10 : line] }
    placed = [*late, [:wake, 2, tick], [:wake_returns, 2, tick + 0.1]]

    assert_nil difference(placed, 1 => moment_at(2, 8))
    assert_match(/wake 1.*before the blank/, difference(placed, 1 => moment_at(1, 261.8)))
  end

  # Two sounds asked at their calls in one long pass: each call's entry is made between that call's
  # start and its return, so a second one made after its own call returned is told apart, though
  # the first was made in time.
  def test_each_call_holds_its_own_entries_to_itself
    moments = [FRAME + (100 * LINE), FRAME + (200 * LINE)]
    wake = VBlank::IR::Backends::Reference::Wake.blank(1)
    timed = moments.zip(%i[first second]).map { |moment, name| Timed.new([name], moment, wake) }
    calls = moments.to_h { |moment| [moment.to_r, 0..(4 * LINE)] }
    difference = lambda do |second|
      made = [MadeEntry.new(entry: [:first], moment: moments[0] + LINE), MadeEntry.new(entry: [:second], moment: moments[1] + second)]
      Genesis::CheckedRun.wake_moments_difference(timed, made, latest: 0, ran_to: 4 * FRAME, calls: calls)
    end

    assert_nil difference.(LINE)
    assert_match(/outside it/, difference.(5 * LINE))
    assert_match(/outside it/, difference.(3 * FRAME))
  end

  # The real cartridge's arrivals, each wake moved to just after the next time the game's pass
  # reaches its wait, as a lowering that plays its wakes with the pass would: the check the checked
  # run makes finds the first of them out of order against the interpreter's own wake moments.
  # --- the chips' key and loudness writes ---

  private def key_difference(placed, writes)
    Genesis::WakeOrder.new(arrivals(*placed), frame: FRAME, cycles_a_line: LINE).key_write_difference(writes)
  end

  KEY_PLACED = [[:blank, 0, 0], [:wake, 0, 10], [:wake_returns, 0, 11]].freeze

  def test_a_note_started_and_a_voice_made_loud_inside_a_wake_are_in_order
    inside = (10.5 * LINE).round
    assert_nil key_difference(KEY_PLACED, [[:fm, 0x28, 0xF0, inside], [:psg, 0, 0x90, inside + 1]])
  end

  def test_a_note_started_at_the_wait_after_its_wake_is_out_of_order
    after = (12 * LINE).round
    assert_match(/FM chip was started or let go at clock #{after} .* outside every wake/, key_difference(KEY_PLACED, [[:fm, 0x28, 0xF0, after]]))
  end

  def test_a_voice_made_loud_before_the_first_wake_is_out_of_order
    before = (5 * LINE).round
    assert_match(/PSG had its loudness set at clock #{before}/, key_difference(KEY_PLACED, [[:psg, 0, 0x9F, before]]))
  end

  def test_a_voice_set_while_the_pass_requests_are_applied_or_in_the_frames_own_steps_is_in_order
    placed = [[:blank, 0, 0], [:requests_applied, 0, 20], [:requests_applied_returns, 0, 21], [:frame_steps, 0, 30], [:frame_steps_return, 0, 31]]
    assert_nil key_difference(placed, [[:psg, 0, 0xB0, (20.5 * LINE).round], [:psg, 0, 0xF1, (30.5 * LINE).round]])
    assert_match(/outside every wake/, key_difference(placed, [[:psg, 0, 0xF1, (25 * LINE).round]]))
  end

  def test_writes_before_the_wakes_clock_starts_are_nobodys
    placed = [[:blank, 0, 0], [:clock_starts, 0, 5], [:wake, 0, 10], [:wake_returns, 0, 11]]
    assert_nil key_difference(placed, [[:psg, 0, 0x9F, 100]])
    assert_match(/outside every wake/, key_difference(placed, [[:psg, 0, 0x9F, (6 * LINE).round]]))
  end

  def test_other_writes_to_the_chips_are_not_held_to_a_wake
    outside = (12 * LINE).round
    assert_nil key_difference(KEY_PLACED, [[:fm, 0x30, 1, outside], [:psg, 0, 0x80, outside], [:psg, 0, 0x05, outside]])
  end

  def test_the_real_cartridges_wakes_batched_at_the_wait_are_out_of_order
    program = SoundMomentsGame.program(console: :genesis, song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
    run = Genesis::CheckedRun.new.run(program, frames: 60)
    timeline = VBlank::IR::Backends::Reference.new.run(program, frames: 60).sound_timeline
    frame = timeline.blank(1)
    counted = run.sound_clock.counted_arrivals
    line = VBlank::Console::GENESIS.cycles_a_line
    real = Genesis::WakeOrder.new(counted, frame: frame, cycles_a_line: line)
    batched = Genesis::WakeOrder.new(batched_at_the_wait(counted), frame: frame, cycles_a_line: line)

    # Every wake of the interpreter's run, as the checked run asks.
    blanks = run.sound_clock.blank_cycles
    moments = (1..timeline.wakes_before(blanks.last - blanks.first)).to_h do |number|
      [number, real.on_console_clock(timeline.timer_wake(number), interpreter_frame: frame)]
    end

    assert_operator moments.size, :>, 10
    assert_nil real.wake_order_difference(moments)
    assert_match(/wake \d+/, batched.wake_order_difference(moments))
  end

  # Each wake (its arrival to its return, and what lies between) put after the next arrival of the
  # game's wait, where one follows.
  private def batched_at_the_wait(arrivals)
    batched = []
    waiting = []
    wake = nil
    arrivals.each do |arrival|
      wake = [] if arrival.kind == :wake
      if wake
        wake << arrival
        (waiting.concat(wake) and wake = nil) if arrival.kind == :wake_returns
      else
        batched << arrival
        batched.concat(waiting.shift(waiting.size)) if arrival.kind == :wait_begins
      end
    end
    batched
  end

  # The real cartridge: the checked run plays a song and a chime on the timer against the
  # interpreter, and the emulator's arrivals show the wakes entered and returned, the entries made
  # inside them and the pass's wait begun and over.
  def test_the_cartridge_plays_wake_by_wake_as_the_interpreter_does
    program = SoundMomentsGame.program(console: :genesis, song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
    run = Genesis::CheckedRun.new.run(program, frames: 60)
    kinds = run.sound_clock.arrivals.map(&:kind)

    assert_operator run.sound_entries_made.size, :>, 20
    %i[blank wake wake_returns wait_begins wait_over entry].each { |kind| assert_includes kinds, kind }
  end

  # A timer fast enough that the line interrupt leaves two wakes to one wait, which plays them back
  # to back: the cartridge is right, and the check must find it so.
  def test_a_cartridge_on_a_fast_timer_plays_wake_by_wake_as_the_interpreter_does
    program = SoundMomentsGame.program(console: :genesis, driver: { interrupts_per_second: 480 }, song_on: { 1 => nil },
                                       chime_on: { 12 => nil, 30 => nil })
    run = Genesis::CheckedRun.new.run(program, frames: 60)
    kinds = run.sound_clock.arrivals.map(&:kind)

    assert_operator run.sound_entries_made.size, :>, 20
    assert_includes kinds, :tick_defers
  end
end
