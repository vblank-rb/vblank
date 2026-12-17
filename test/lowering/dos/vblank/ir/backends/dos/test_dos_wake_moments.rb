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

  def moments(arrivals) = DOS::WakeMoments.new(arrivals, RAISES, lines_a_frame: 449)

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

  # The wake clock set at the retrace of clock 3000 from a counter read at 3200 (200 cycles after
  # it), so it runs 200
  # cycles behind: an interrupt raised within 200 cycles after a wake's moment is taken as before
  # it.
  def synced = [start, arrival(:retrace_latched, 3200), arrival(:clock_set, 3210)]

  def test_a_wake_the_runtimes_clock_takes_an_interrupt_early_for_waits_for_the_next
    arrivals = [*synced, *ticks, arrival(:wake, 3435), arrival(:wake_returns, 3440)].sort_by(&:cycle)
    assert_nil difference(arrivals, { 1 => QUARTER_OF_FRAME_3 })
  end

  def test_a_wake_waiting_beyond_what_the_clock_being_behind_explains_is_late
    arrivals = [*synced, *ticks, arrival(:wake, 3685), arrival(:wake_returns, 3690)].sort_by(&:cycle)
    assert_match(/was entered at clock 3685, .*, after the next interrupt was taken at clock 3685, though the interrupt that could play it was raised at clock 3550/,
                 difference(arrivals, { 1 => QUARTER_OF_FRAME_3 }))
  end

  def test_ticks_found_held_by_a_reader_put_the_clock_behind_by_a_tick_each
    held = ticks.map { |tick| tick.cycle == 3310 ? arrival(:tick, 3310, 0, 1) : tick }
    arrivals = [*synced, *held, arrival(:wake, 3560), arrival(:wake_returns, 3565)].sort_by(&:cycle)
    counter = DOS::WakeMoments::Counter.new(cycles: 0, rounding: 0, ticks_a_frame: 8)
    assert_nil DOS::WakeMoments.new(arrivals, RAISES, lines_a_frame: 449, counter: counter).timing_difference({ 1 => QUARTER_OF_FRAME_3 })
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

  # Turns that make a pass take one frame or three, as the run's own count of the frames it took
  # says (the first
  # test below holds that to the frames the passes took, not to the turns' count).
  LONG_PASS_TURNS = 22_500

  def test_a_cartridge_at_150_wakes_a_second_is_in_order
    played(game(150))
  end

  def test_a_cartridge_at_a_high_wake_rate_is_in_order
    played(game(560), frames: 30)
  end

  def test_a_cartridge_with_passes_of_up_to_three_frames_is_in_order
    run = played(LongPassGame.program(LONG_PASS_TURNS), frames: 60)
    took = (1..8).map { |pass| run.frames_took(pass) }
    assert_operator took.max, :>=, 3, "some pass is three frames long"
  end

  def test_a_cartridge_whose_timer_interrupt_leaves_its_wakes_to_the_pass_end_is_refused
    batched = ->(asm, _at, _timer) { asm.label("rt_music_timer_wake").then { asm.ret } }
    message = refused_by_the_wake_check_only(Runtime::Music, :emit_timer_wake, batched, game(150))
    assert_match(/was played where the pass ended, at clock \d+, though the interrupt raised at clock \d+ \(in frame \d+ at line \d+\) could have played it/, message)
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
