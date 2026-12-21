# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "ractor_workers"
require "delegate"

# Each wake of a DOS program's sound driver timer held to the machine's own clock (DOS::WakeMoments)
# by the
# checked run (DOS::CheckedRun): once on arrivals and raises written by hand, to show each way a
# wake can go wrong
# is told, and once on cartridges built with the runtime made wrong in the nearest way. The
# machine's clock is the
# emulator's own: the timer chip's IRQ 0 and the card's retrace as it raised them, and the
# processor's arrivals
# at the player's routines (DOS::SoundClock), never the runtime's count of its interrupts.
class TestDOSWakeMoments < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands methods of the runtime in for others while it builds

  DOS = VBlank::IR::Backends::DOS
  Runtime = DOS::Runtime
  Arrival = DOS::SoundClock::Arrival
  Raise = RubyDOSEmulator::Core::Raise
  WakeAt = DOS::WakeMoments::WakeAt
  Game = SoundMomentsGame

  # --- arrivals and raises written by hand ---

  # A frame is 1000 cycles long, its retrace at the 1000s, a timer interrupt raised every 125 (8 a
  # frame, the
  # first 50 past each retrace), and the interrupt taken 10 cycles later. The wake clock starts at
  # the second
  # retrace, 2000, with the first pass having taken 2 frames.
  RETRACES = (1..8).map { |n| Raise.new(kind: :retrace, clock: n * 1000) }.freeze
  TIMERS = (0...60).map { |n| Raise.new(kind: :timer, clock: 1050 + (n * 125)) }.freeze
  RAISES = (RETRACES + TIMERS).sort_by(&:clock).freeze

  def arrival(kind, cycle, *words) = Arrival.new(kind: kind, cycle: cycle, words: words)

  def start = arrival(:clock_starts, 2005, 2)

  # The interrupts taken 10 cycles after each is raised, with the wakes playing.
  def ticks = TIMERS.map { |raised| arrival(:tick, raised.clock + 10, 1, 0) }

  # The timer chip's counts are nothing finer than a cycle here, and the frame's eighth is a whole
  # number of them.
  COUNTER = DOS::WakeMoments::Counter.new(cycles: 0, rounding: 0, ticks_a_frame: 8, unit_cycles: 0)

  def moments(arrivals) = DOS::WakeMoments.new(arrivals, RAISES, lines_a_frame: 449, frame_cycles: 1000, counter: COUNTER)

  # A wake a quarter of the way into frame 3 (clock 3250): the first interrupt at or after it is
  # raised at 3300
  # (taken at 3310).
  QUARTER_OF_FRAME_3 = WakeAt.new(frame: 3, into: Rational(1, 4))

  def difference(arrivals, wakes) = moments(arrivals).timing_difference(wakes)

  def test_a_wake_entered_by_the_first_interrupt_at_or_after_its_moment_is_in_order
    arrivals = [start, *ticks, arrival(:wake, 3315), arrival(:wake_returns, 3330)].sort_by(&:cycle)
    assert_nil difference(arrivals, { 1 => QUARTER_OF_FRAME_3 })
  end

  def test_a_wake_entered_before_its_moment_is_refused
    arrivals = [start, *ticks, arrival(:wake, 3200), arrival(:wake_returns, 3210)].sort_by(&:cycle)
    assert_match(/wake 1 \(frame 3, 0\.25 of the way through it\) was entered at clock 3200, in frame 3 at line \d+, before its moment at clock 3250/,
                 difference(arrivals, { 1 => QUARTER_OF_FRAME_3 }))
  end

  def test_a_wake_entered_by_the_interrupt_after_the_first_opportunity_is_late
    arrivals = [start, *ticks, arrival(:wake, 3440), arrival(:wake_returns, 3450)].sort_by(&:cycle)
    assert_match(/was entered at clock 3440, .*, after the next interrupt was taken at clock 3435, though the interrupt that could play it was raised at clock 3300/,
                 difference(arrivals, { 1 => QUARTER_OF_FRAME_3 }))
  end

  def test_a_wake_never_entered_is_refused
    assert_match(/was never entered by the program: it entered 0 wakes/, difference([start, *ticks], { 1 => QUARTER_OF_FRAME_3 }))
  end

  def test_a_wake_played_where_the_pass_ends_is_late_when_an_interrupt_could_have_played_it
    arrivals = [start, *ticks, arrival(:close_wake, 4000), arrival(:close_wake_returns, 4010)].sort_by(&:cycle)
    assert_match(/was played where the pass ended, at clock 4000, though the interrupt raised at clock 3300/, difference(arrivals, { 1 => QUARTER_OF_FRAME_3 }))
  end

  def test_a_wake_between_the_last_interrupt_of_a_frame_and_its_retrace_is_played_where_the_pass_ends
    # Raised at 3925 is the last of frame 3 (taken 3935); a wake at 0.95 (3950) is after it, and the
    # next interrupt is raised at 4050.
    late = WakeAt.new(frame: 3, into: Rational(95, 100))
    arrivals = [start, *ticks, arrival(:close_wake, 4001), arrival(:close_wake_returns, 4010)].sort_by(&:cycle)
    assert_nil difference(arrivals, { 1 => late })
  end

  # The close of frame 3's pass begins at +begins+, with nothing left for it to play but the wake
  # at 0.95 (3950), whose first opportunity is the tick raised at 4050 and taken at 4060. It plays
  # that wake at +played+ and sets the clock at +clock_set+.
  LATE_IN_FRAME_3 = WakeAt.new(frame: 3, into: Rational(95, 100))

  private def close_of_frame_3(begins:, played:, clock_set:)
    close = [arrival(:close_begins, begins, 2, 2), arrival(:close_wake, played), arrival(:close_wake_returns, played + 4),
             arrival(:clock_set, clock_set)]
    difference([start, *ticks, *close].sort_by(&:cycle), { 1 => LATE_IN_FRAME_3 })
  end

  def test_a_wake_the_close_plays_after_a_tick_raised_while_it_holds_interrupts_off_is_in_order
    assert_nil close_of_frame_3(begins: 4040, played: 4052, clock_set: 4058)
  end

  # The nearest ways wrong: the tick raised before the close began (interrupts turned off earlier,
  # to hold the tick back), the wake played after the tick was taken, and a close that holds
  # interrupts off longer than its path takes.
  def test_a_wake_the_close_plays_after_a_tick_raised_before_it_began_is_late
    assert_match(/was played where the pass ended, at clock 4052, though the interrupt raised at clock 4050/,
                 close_of_frame_3(begins: 4051, played: 4052, clock_set: 4058))
  end

  def test_a_wake_the_close_plays_after_the_tick_was_taken_is_late
    assert_match(/was played where the pass ended, at clock 4061, though the interrupt raised at clock 4050/,
                 close_of_frame_3(begins: 4040, played: 4061, clock_set: 4067))
  end

  # A close whose interrupts played frames beyond the pass's sets no clock: it goes from its
  # frames to the delivery of what the pass asked for, and the delivery is not its own work.
  def test_a_close_that_sets_no_clock_is_held_to_its_path_up_to_its_delivery
    close = [arrival(:close_begins, 4040, 1, 2), arrival(:deliver, 4060), arrival(:deliver_returns, 4300),
             arrival(:close_ends, 4320)]
    assert_nil difference([start, *ticks, *close].sort_by(&:cycle), {})
  end

  def test_a_close_that_sets_no_clock_and_works_long_before_its_delivery_is_refused
    close = [arrival(:close_begins, 4040, 1, 2), arrival(:deliver, 4100), arrival(:deliver_returns, 4300),
             arrival(:close_ends, 4320)]
    assert_match(/the pass's close at clock 4040 .* kept interrupts off for 60 cycles/, difference([start, *ticks, *close].sort_by(&:cycle), {}))
  end

  def test_a_close_that_holds_interrupts_off_longer_than_its_path_takes_is_refused
    assert_match(/the pass's close at clock 4040 .* kept interrupts off for 34 cycles of its own work before it set the clock, more than the 31/,
                 close_of_frame_3(begins: 4040, played: 4052, clock_set: 4078))
  end

  def test_a_wake_found_held_by_a_reader_is_entered_by_the_next_interrupt
    held = ticks.map { |tick| tick.cycle == 3310 ? arrival(:tick, 3310, 0, 1) : tick }
    arrivals = [start, *held, arrival(:wake, 3440), arrival(:wake_returns, 3450)].sort_by(&:cycle)
    assert_nil difference(arrivals, { 1 => QUARTER_OF_FRAME_3 })
  end

  def test_an_interrupt_taken_after_the_next_was_raised_is_refused
    slow = ticks.map { |tick| tick.cycle == 3310 ? arrival(:tick, 3430, 1, 0) : tick }
    arrivals = [start, *slow, arrival(:wake, 3435), arrival(:wake_returns, 3440)].sort_by(&:cycle)
    assert_match(/was taken at clock 3430, after the next had been raised at clock 3425/, difference(arrivals, { 1 => QUARTER_OF_FRAME_3 }))
  end

  # The wake clock set from a counter read at 3010, 10 cycles after the retrace at 3000, by the poll
  # loop and the read path alone.
  def synced = [start, arrival(:retrace_seen, 3004), arrival(:read_path, 3006), arrival(:retrace_latched, 3010), arrival(:clock_set, 3020)]

  def test_a_wake_is_late_when_entered_after_the_next_interrupt_it_was_due_to
    arrivals = [*synced, *ticks, arrival(:wake, 3435), arrival(:wake_returns, 3440)].sort_by(&:cycle)
    assert_match(/after the next interrupt was taken at clock 3435, though the interrupt that could play it was raised at clock 3300/,
                 difference(arrivals, { 1 => QUARTER_OF_FRAME_3 }))
  end

  # The run's own delay from the retrace to the read is the program's least, where nothing but the
  # poll loop and the read path was reached between: a wake due within it of an interrupt may wait.
  def test_a_slow_poll_loop_and_read_path_alone_between_the_retrace_and_the_read_is_in_order
    arrivals = [start, arrival(:retrace_seen, 3100), arrival(:read_path, 3150), arrival(:retrace_latched, 3200)].sort_by(&:cycle)
    assert_nil difference(arrivals, {})
  end

  def test_a_wake_entered_between_the_retrace_and_the_counter_read_is_refused
    arrivals = [start, arrival(:wake, 3100), arrival(:wake_returns, 3110), arrival(:retrace_latched, 3200)].sort_by(&:cycle)
    assert_match(/reached wake at clock 3100 .* between the retrace at clock 3000 and the read of the timer's counter at clock 3200/,
                 difference(arrivals, {}))
  end

  def test_a_wake_played_where_the_pass_ends_before_the_counter_read_is_refused
    arrivals = [start, arrival(:close_wake, 3100), arrival(:close_wake_returns, 3110), arrival(:retrace_latched, 3200)].sort_by(&:cycle)
    assert_match(/between the retrace at clock 3000 and the read of the timer's counter/, difference(arrivals, {}))
  end

  def test_an_interrupt_handler_reached_between_the_retrace_and_the_counter_read_is_refused
    arrivals = [start, arrival(:retrace_seen, 3004), arrival(:tick, 3100, 1, 0), arrival(:retrace_latched, 3200)].sort_by(&:cycle)
    assert_match(/reached tick at clock 3100/, difference(arrivals, {}))
  end

  # A tick the processor takes after the retrace has begun and before the program has seen it
  # (the poll reads the card a little after the retrace begins) is the machine's, not the program's
  # work between the retrace and the read.
  def test_an_interrupt_handler_reached_before_the_program_saw_the_retrace_is_in_order
    arrivals = [start, arrival(:tick, 3005, 1, 0), arrival(:wake, 3010), arrival(:wake_returns, 3020),
                arrival(:retrace_seen, 3030), arrival(:read_path, 3032), arrival(:retrace_latched, 3040)].sort_by(&:cycle)
    assert_nil difference(arrivals, {})
  end

  # Only that tick's arrivals: anything else the program reached before it saw the retrace is
  # still work between the retrace and the read.
  def test_other_work_before_the_program_saw_the_retrace_is_refused
    arrivals = [start, arrival(:close_wake, 3005), arrival(:close_wake_returns, 3010),
                arrival(:retrace_seen, 3030), arrival(:read_path, 3032), arrival(:retrace_latched, 3040)].sort_by(&:cycle)
    assert_match(/reached close_wake at clock 3005 .* between the retrace at clock 3000/, difference(arrivals, {}))
  end

  # The read waits for that tick, here the one raised at 3050 and taken at 3060, and the wake it
  # plays is held to its moment all the same: one at 3040 (frame 3, 0.04 in) is the tick's to play.
  EARLY_IN_FRAME_3 = WakeAt.new(frame: 3, into: Rational(4, 100))

  private def read_after_the_tick_at_3060(wake_at)
    read = [arrival(:retrace_seen, 3070), arrival(:read_path, 3072), arrival(:retrace_latched, 3080)]
    (ticks + [start, arrival(:wake, wake_at), arrival(:wake_returns, wake_at + 5)] + read).sort_by(&:cycle)
  end

  def test_a_wake_played_by_a_tick_before_the_program_saw_the_retrace_is_in_order
    assert_nil difference(read_after_the_tick_at_3060(3061), { 1 => EARLY_IN_FRAME_3 })
  end

  def test_a_wake_left_to_the_tick_after_the_read_is_still_late
    assert_match(/after the next interrupt was taken at clock 3185, though the interrupt that could play it was raised at clock 3050/,
                 difference(read_after_the_tick_at_3060(3186), { 1 => EARLY_IN_FRAME_3 }))
  end

  def test_a_wake_after_a_tick_found_held_is_late_when_entered_a_tick_after_its_own_interrupt
    held = ticks.map { |tick| tick.cycle == 3310 ? arrival(:tick, 3310, 0, 1) : tick }
    # Wake 2 is half way into frame 3 (3500): its interrupt is raised at 3550, taken 3560.
    half = WakeAt.new(frame: 3, into: Rational(1, 2))
    arrivals = [*synced, *held, arrival(:wake, 3440), arrival(:wake_returns, 3450), arrival(:wake, 3690), arrival(:wake_returns, 3695)].sort_by(&:cycle)
    assert_match(/wake 2 .* was entered at clock 3690, .*though the interrupt that could play it was raised at clock 3550/,
                 difference(arrivals, { 1 => QUARTER_OF_FRAME_3, 2 => half }))
  end

  def test_a_wake_after_a_tick_found_held_is_in_order_when_entered_by_its_own_interrupt
    held = ticks.map { |tick| tick.cycle == 3310 ? arrival(:tick, 3310, 0, 1) : tick }
    half = WakeAt.new(frame: 3, into: Rational(1, 2))
    arrivals = [start, *held, arrival(:wake, 3440), arrival(:wake_returns, 3450), arrival(:wake, 3565), arrival(:wake_returns, 3570)].sort_by(&:cycle)
    assert_nil difference(arrivals, { 1 => QUARTER_OF_FRAME_3, 2 => half })
  end

  def test_interrupts_raised_at_a_different_rate_from_the_designed_one_are_refused
    slow = (0...30).map { |n| Raise.new(kind: :timer, clock: 1050 + (n * 250)) }
    arrivals = [start, *slow.map { |raised| arrival(:tick, raised.clock + 10, 1, 0) }, arrival(:wake, 3315), arrival(:wake_returns, 3330)].sort_by(&:cycle)
    order = DOS::WakeMoments.new(arrivals, (RETRACES + slow).sort_by(&:clock), lines_a_frame: 449, frame_cycles: 1000, counter: COUNTER)
    assert_match(/interrupts were raised 250 cycles apart, where 8 a frame of 1000 cycles is 125 apart/, order.timing_difference({ 1 => QUARTER_OF_FRAME_3 }))
  end

  def test_a_wake_with_no_interrupt_left_to_serve_it_is_refused
    held = ticks.map { |tick| tick.cycle > 3300 ? arrival(:tick, tick.cycle, 0, 1) : tick }
    arrivals = [start, *held, arrival(:close_wake, 4001), arrival(:close_wake_returns, 4010)].sort_by(&:cycle)
    assert_match(/no interrupt was left to play it/, difference(arrivals, { 1 => QUARTER_OF_FRAME_3 }))
  end

  def test_a_wake_after_the_last_interrupt_of_the_run_is_not_asked_of_it
    arrivals = [start, *ticks.first(20)]
    ended = DOS::WakeMoments.new(arrivals, RETRACES + TIMERS.first(20), lines_a_frame: 449, frame_cycles: 1000, counter: COUNTER)
    assert_nil ended.timing_difference({ 1 => WakeAt.new(frame: 4, into: Rational(1, 2)) })
  end

  def test_the_entries_of_a_wake_are_those_logged_between_its_arrival_and_its_end
    arrivals = [start, arrival(:entry, 2100), arrival(:wake, 3315), arrival(:entry, 3320), arrival(:entry, 3321), arrival(:wake_returns, 3330),
                arrival(:entry, 3400), arrival(:close_wake, 3990), arrival(:entry, 3991), arrival(:close_wake_returns, 3995)]
    order = moments(arrivals)
    assert_equal [1, 2], order.entry_ordinals(1)
    assert_equal [4], order.entry_ordinals(2)
    assert_equal 5, order.entry_count
  end

  # --- the chip's writes ---

  KEY = DOS::WakeMoments::KEY_REGISTER

  def write(register, value, clock) = [0, register, value, clock]

  def test_a_voice_started_inside_a_wake_is_in_its_place
    arrivals = [arrival(:wake, 100), arrival(:wake_returns, 200)]
    assert_nil moments(arrivals).key_write_difference([write(KEY + 1, 0x2E, 150)])
  end

  def test_a_voice_started_between_wakes_is_refused
    arrivals = [arrival(:wake, 100), arrival(:wake_returns, 200), arrival(:wake, 300), arrival(:wake_returns, 400)]
    assert_match(/voice 1 was started at clock 250, before the first retrace seen, outside every wake/,
                 moments(arrivals).key_write_difference([write(KEY + 1, 0x2E, 250)]))
  end

  def test_a_voice_let_go_where_the_pass_ends_is_in_its_place
    arrivals = [arrival(:close_wake, 100), arrival(:close_wake_returns, 200)]
    assert_nil moments(arrivals).key_write_difference([write(KEY, 0x2E, 120), write(KEY, 0x0E, 150)])
  end

  def test_a_voice_kept_down_by_a_pitch_write_outside_a_wake_is_no_change
    arrivals = [arrival(:wake, 100), arrival(:wake_returns, 200)]
    assert_nil moments(arrivals).key_write_difference([write(KEY, 0x2E, 150), write(KEY, 0x2F, 500)])
  end

  def test_a_voice_started_inside_a_song_started_where_the_game_asked_is_in_its_place
    arrivals = [arrival(:here, 100), arrival(:here_returns, 200)]
    assert_nil moments(arrivals).key_write_difference([write(KEY + 2, 0x2E, 199)])
  end

  def key_entries(meant, writes) = moments([arrival(:wake, 100), arrival(:wake_returns, 200)]).key_entry_difference({ 1 => meant }, writes)

  def chip_write(register, value) = DOS::ChipWrites::Write.new(register, value)

  def test_a_voice_started_in_its_wake_is_in_order
    assert_nil key_entries([chip_write(KEY + 3, 0x0E), chip_write(KEY + 3, 0x2E)], [write(KEY + 3, 0x0E, 120), write(KEY + 3, 0x2E, 150)])
  end

  def test_a_voice_started_after_its_wake_is_refused
    assert_match(/wake 1 logged entries that write the voices' keys 3\+, and the writes to the chip inside the wake are 3-: the rest are written outside it/,
                 key_entries([chip_write(KEY + 3, 0x0E), chip_write(KEY + 3, 0x2E)], [write(KEY + 3, 0x0E, 120), write(KEY + 3, 0x2E, 250)]))
  end
end

# The same, on cartridges built with the runtime made wrong in the nearest way: each is shown
# refused by the check, and
# the same game built right is in order.
# A game on a 150 a second driver whose every pass is a loop of work, with its song playing.
module LongPassGame
  # The frames the busy loop's pass takes on average over passes 2 to 7, as the program's own count
  # says.
  def self.frames_a_pass(turns)
    run = VBlank::IR::Backends::DOS::HeadlessRun.new
    run.run(program(turns), frames: 8)
    took = (2..7).map { |pass| run.frames_took(pass) }
    took.sum.fdiv(took.size)
  end

  FEWEST_CALIBRATING_FRAMES = 10

  # The turns of the busy loop that take one frame, measured in the emulator as the test runs: a
  # pass of +turns+ that takes +frames+ whole frames has more than frames - 1 frames' worth of turns
  # and no more than +frames+, so the middle of the two is taken from a pass of at least
  # FEWEST_CALIBRATING_FRAMES. A count written down would stop making passes of the frames it was
  # written for at the next speed-up of the lowering.
  def self.turns_a_frame
    @turns_a_frame ||= measure_turns_a_frame
  end

  def self.measure_turns_a_frame
    turns = 4_000
    6.times do
      frames = frames_a_pass(turns)
      return turns / (frames - 0.5) if frames >= FEWEST_CALIBRATING_FRAMES

      turns = frames <= 1 ? turns * 8 : (turns * (FEWEST_CALIBRATING_FRAMES + 2) / (frames - 1)).round
    end
    raise "no number of turns made a pass of #{FEWEST_CALIBRATING_FRAMES} frames"
  end

  # The turns of a pass that takes two and a half frames: it ends in the middle of its third frame,
  # however quick the lowering is, and so never near a retrace.
  def self.three_frame_turns = turns_for(Rational(5, 2))

  # The turns of a pass that takes +frames+ of the console's frames and a little: with frames 2 +
  # 1/50, it ends just after the second retrace and waits for the third.
  def self.turns_for(frames) = (turns_a_frame * frames).round

  def self.program(turns)
    tune = SoundMomentsGame.tune
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :dos))
    builder.instance_eval do
      enable_sound
      sound_driver(interrupts_per_second: 150)
      music = songs :music, [tune]
      count = var(:count, 0)
      work = var(:work, 0)
      game_loop do
        music.play 0 if count == 1
        count = count + 1
        repeat(turns) { work += 1 }
      end
    end
    builder.finalize_program
    builder.program
  end
end

class TestDOSWakeMomentsCartridges < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands methods of the runtime in for others while it builds

  DOS = VBlank::IR::Backends::DOS
  Runtime = DOS::Runtime
  Game = SoundMomentsGame

  private def game(rate, **options) = Game.program(console: :dos, driver: { interrupts_per_second: rate }, song_on: { 1 => nil }, **options)

  private def played(program, frames: 40)
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  # The checked run without the wake check (DOS::CheckedRun#wake_moments_difference), which holds
  # what it held before
  # it: the sound log at each pass's end and the chip's writes in order.
  class WithoutWakeMoments < DOS::CheckedRun
    private def wake_moments_difference(_program) = nil
  end

  private def disagreement_of(program, frames: 40)
    assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { played(program, frames: frames) }.message
  end

  # The program built with the runtime made wrong as +stand_in+ says, played with the wake check
  # off, which it
  # passes, and then on, which refuses it: the message of that refusal.
  private def refused_by_the_wake_check_only(owner, name, stand_in, program, frames: 40)
    message = nil
    while_swapped(owner, name, stand_in) do
      WithoutWakeMoments.new.run(program, frames: frames)
      message = disagreement_of(program, frames: frames)
    end
    message
  end

  def test_a_cartridge_at_150_wakes_a_second_is_in_order
    played(game(150))
  end

  def test_a_cartridge_at_a_high_wake_rate_is_in_order
    played(game(560), frames: 30)
  end

  def test_a_cartridge_with_passes_of_up_to_three_frames_is_in_order
    run = played(LongPassGame.program(LongPassGame.three_frame_turns), frames: 20)
    took = (2..8).map { |pass| run.frames_took(pass) }
    assert_equal [3], took.uniq, "every pass after the first takes three frames"
  end

  def test_a_cartridge_whose_timer_interrupt_leaves_its_wakes_to_the_pass_end_is_refused
    batched = ->(asm, _at, _timer) { asm.label("rt_music_timer_wake").then { asm.ret } }
    message = refused_by_the_wake_check_only(Runtime::Music, :emit_timer_wake, batched, game(150))
    assert_match(/was played where the pass ended, at clock \d+, though the interrupt raised at clock \d+ \(in frame \d+ at line \d+, \d+ cycles after its moment at clock \d+\) could have played it/, message)
  end

  # The runtime as it was: the timer chip's counter read after the wakes the pass's end plays, not
  # as the retrace begins, so the wake clock runs behind by as long as those wakes took.
  def test_a_cartridge_that_reads_the_timer_counter_after_the_wakes_the_pass_end_plays_is_refused
    without_the_read = lambda do |asm, memory, at|
      asm.label("rt_music_mark_retrace")
      asm.pushf
      asm.cli
      asm.push(:eax)
      asm.push(:ecx)
      Runtime::Music.emit_counter_now(asm, Runtime.timer_count(memory.screen))
      asm.mov(at.call(Runtime::Music::MARK_COUNT), :eax)
      asm.mov(:eax, at.call(Runtime::Frame::TIMER_TICKS))
      asm.mov(at.call(Runtime::Frame::TICKS_MARK), :eax)
      asm.pop(:ecx)
      asm.pop(:eax)
      asm.popf
      asm.ret
    end
    read_late = lambda do |asm, at, memory, timer|
      period = Runtime.timer_count(memory.screen)
      Runtime::Music.emit_counter_now(asm, period, latched: "rt_music_retrace_latched")
      asm.mov(:ecx, period)
      asm.test(:eax, :eax)
      asm.jle("rt_music_read_late_kept")
      asm.sub(:ecx, :eax)
      asm.label("rt_music_read_late_kept")
      asm.mov(at.call(Runtime::Music::RETRACE_PHASE), :ecx)
      Runtime::Music.__real_emit_clock_set_to_retrace(asm, at, memory, timer)
    end
    message = nil
    while_swapped(Runtime::Music, :emit_retrace_mark, without_the_read) do
      message = refused_by_the_wake_check_only(Runtime::Music, :emit_clock_set_to_retrace, read_late, game(150), frames: 30)
    end
    assert_match(/between the retrace at clock \d+ and the read of the timer's counter|after the next interrupt was taken|was played where the pass ended/, message)
  end

  # The runtime made to do other work between the retrace and the read: the interrupt's own routine
  # is called first, which the program has no reason to reach there.
  def test_a_cartridge_that_does_other_work_between_the_retrace_and_the_counter_read_is_refused
    working = lambda do |asm, memory, at|
      asm.label("rt_music_mark_retrace")
      asm.pushf
      asm.cli
      asm.push(:eax)
      asm.push(:ecx)
      asm.call("rt_music_timer_wake")
      Runtime::Music.emit_counter_now(asm, Runtime.timer_count(memory.screen), latched: "rt_music_retrace_latched")
      asm.mov(at.call(Runtime::Music::MARK_COUNT), :eax)
      asm.mov(:eax, at.call(Runtime::Frame::TIMER_TICKS))
      asm.mov(at.call(Runtime::Frame::TICKS_MARK), :eax)
      asm.pop(:ecx)
      asm.pop(:eax)
      asm.popf
      asm.ret
    end
    message = nil
    while_swapped(Runtime::Music, :emit_retrace_mark, working) do
      message = disagreement_of(game(150), frames: 30)
    end
    assert_match(/reached tick at clock \d+ .* between the retrace at clock \d+ and the read of the timer's counter/, message)
  end

  # The runtime as it was: a tick that finds the wakes held plays none and counts none, so the clock
  # runs a tick behind for each, and the wakes after it are a tick late.
  def test_a_cartridge_whose_held_ticks_are_not_counted_is_refused
    uncounted = ->(asm, _at, _timer) { asm.ret }
    program = LongPassGame.program(LongPassGame.turns_for(Rational(101, 50)))
    message = refused_by_the_wake_check_only(Runtime::Music, :emit_held_tick, uncounted, program, frames: 20)
    assert_match(/after the next interrupt was taken at clock \d+, though the interrupt that could play it was raised at clock/, message)
  end

  # The wake clock started a number of units off from the retrace it counts from.
  private def clock_started_off_by(units)
    lambda do |program|
      timer = __real_driver_timer(program)
      timer&.with(first_units: timer.first_units + units)
    end
  end

  private def tick_units_of(program) = DOS::Lowering::Sound.driver_timer(program).frame_units / Runtime::TICKS_A_FRAME

  def test_a_cartridge_whose_wake_clock_starts_an_eighth_of_a_tick_late_is_refused
    program = game(150)
    late = clock_started_off_by(tick_units_of(program) / 8)
    message = refused_by_the_wake_check_only(DOS::Lowering::Sound, :driver_timer, late, program, frames: 20)
    assert_match(/after the next interrupt was taken at clock \d+, though the interrupt that could play it was raised at clock/, message)
  end

  def test_a_cartridge_whose_wake_clock_starts_an_eighth_of_a_tick_early_is_refused
    program = game(150)
    early = clock_started_off_by(-(tick_units_of(program) / 8))
    message = refused_by_the_wake_check_only(DOS::Lowering::Sound, :driver_timer, early, program, frames: 20)
    assert_match(/before its moment at clock \d+/, message)
  end

  def test_a_cartridge_whose_wakes_are_a_part_in_a_thousand_too_far_apart_is_refused
    slow = lambda do |program|
      timer = __real_driver_timer(program)
      timer&.with(wake_units: timer.wake_units + [timer.wake_units / 1000, 1].max)
    end
    message = refused_by_the_wake_check_only(DOS::Lowering::Sound, :driver_timer, slow, game(150), frames: 30)
    assert_match(/was (entered|played)/, message)
  end
end
