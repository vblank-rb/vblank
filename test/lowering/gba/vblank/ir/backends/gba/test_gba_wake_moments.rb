# frozen_string_literal: true

require "test_helper"

# Each wake of an Advance cartridge's sound driver held to the console's own clock
# (GBA::WakeMoments): the interrupts the hardware raised and the places the processor reached,
# recorded by the emulator on the cartridge that ships. A cartridge that batches its wakes, plays
# them a raise late or runs its timer at the wrong rate plays the same notes as the right one, so
# the lighter checks of the sound (every note started, in order) let it through; these refuse it.
class TestGBAWakeMoments < Minitest::Test
  runs_on_the_main_ractor! # the nearest-wrong builds stand in for methods of the lowering while they build

  GBA = VBlank::IR::Backends::GBA
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note
  Console = VBlank::Console::ADVANCE
  FRAME = Console.cycles_a_frame

  ASKED_ON = [20, 33, 46, 59, 72].freeze
  FRAMES = 90

  # What the nearest-wrong builds change while a cartridge is made, switched on per thread so the
  # interpreter and every other build in the process are left as they are.
  module NearestWrong
    # Wakes a part in a thousand too far apart.
    module SlowTimeline
      def wake_period = Thread.current[:gba_wrong] == :slow_rate ? super * Rational(1001, 1000) : super

      # Every wake a wake late: the first one is a period after where it should be.
      def first_wake
        case Thread.current[:gba_wrong]
        when :a_wake_late then super + wake_period
        when :two_counts_early then super - (2 * GBA::DriverTimer::CYCLES_A_COUNT)
        when :one_count_early then super - GBA::DriverTimer::CYCLES_A_COUNT
        when :one_count_late then super + GBA::DriverTimer::CYCLES_A_COUNT
        else super
        end
      end
    end

    # The timer's interrupt never enabled, so what it has to say waits for the blank to ask.
    module DeafTimer
      def interrupt_bit = Thread.current[:gba_wrong] == :batched ? VBlank::Console::Hardware::IRQ_SERIAL : super
    end

    # A restart that starts the timer a line after the one its counts were taken from: after
    # the wait for that line, it waits for the line to change.
    module LateRestart
      private def emit_wait_for_line(target)
        super
        return unless Thread.current[:gba_wrong] == :late_restart

        top = @emitter.gensym
        @emitter.place_label(top)
        emit_read_line(GBA::TMP)
        @emitter.emit(GBA::ASM.cmp_reg(GBA::TMP, GBA::ACC))
        @emitter.emit_branch(:bcond, top, cond: :eq)
      end
    end
  end
  VBlank::IR::SoundTimeline.prepend(NearestWrong::SlowTimeline)
  GBA::DriverTimer.prepend(NearestWrong::DeafTimer)
  GBA::DriverTimer.prepend(NearestWrong::LateRestart)

  private def effect
    Score.new(tempo: 75, ticks_per_beat: 48, length: 4, plays_once: true,
              parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 2)])])
  end

  # A game that asks for a sound effect now and then on a driver of +rate+ wakes a second, with
  # +timers+ timers of its own (all four of them, so the driver takes the line match instead),
  # +hold+ turns of work in a timer's handler and +turns+ of work in each pass.
  private def game(rate: 420, timers: 1, hold: nil, hold_rate: 7, holds: 30, turns: nil, wrong: nil)
    hit = effect
    asked_on = ASKED_ON
    Thread.current[:gba_wrong] = wrong
    VBlank.build("GBAWAKES", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: rate
      sfx = sound_effects :sfx, { hit: hit }
      timers.times { |at| timer :"clock#{at}", per_second: 10 + at }
      if hold
        held = var(:held, 0)
        spun = var(:spun, 0)
        timer(:hold, per_second: hold_rate).on_tick do
          if held < holds
            held = held + 1
            repeat(hold) { spun = spun + 1 }
          end
        end
      end
      count = var(:count, 0)
      work = var(:work, 0)
      game_loop do
        asked_on.each { |pass| sfx.play :hit if count == pass }
        count = count + 1
        repeat(turns) { work = work + 1 } if turns
      end
    end
  ensure
    Thread.current[:gba_wrong] = nil
  end

  private def moments_of(built, frames_a_pass: nil)
    interpreter = VBlank::IR::Backends::Reference.new
    interpreter.frames_each_pass { |pass| frames_a_pass.fetch(pass - 1, frames_a_pass.last) } if frames_a_pass
    player = interpreter.run(built.source_program, frames: FRAMES)
    clock = GBA::SoundClock.play(built, frames: FRAMES)
    [GBA::WakeMoments.new(clock, player.sound_timeline, player.timed_audio, Console), player]
  end

  private def assert_in_order(built, frames_a_pass: nil)
    moments, = moments_of(built, frames_a_pass: frames_a_pass)

    assert_predicate moments, :started?, "the driver's clock started"
    assert_nil moments.timing_difference
    assert_nil moments.voice_write_difference
    moments
  end

  # What a check of the sound a pass at a time sees: every voice the interpreter started was
  # started on the chip, however late.
  private def voices_started_as_often_as_the_interpreter(built)
    clock = GBA::SoundClock.play(built, frames: FRAMES)
    player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: FRAMES)
    wanted = player.timed_audio.count { |timed| timed.entry.first == :voice && timed.wake&.timer? }
    got = clock.writes.count { |write| GBA::SoundClock::TRIGGERS.value?(write.address) && write.value.anybits?(GBA::SoundClock::TRIGGER_BIT) }
    [wanted, got]
  end

  private def assert_refused_though_every_voice_is_started(built, pattern)
    wanted, got = voices_started_as_often_as_the_interpreter(built)
    assert_operator wanted, :>, 0
    assert_equal wanted, got, "every voice is started, so a count of them lets it through"
    moments, = moments_of(built)
    assert_match pattern, moments.timing_difference.to_s
  end

  def test_a_timer_clock_at_420_wakes_a_second_is_in_order
    assert_in_order(game)
  end

  def test_a_line_match_clock_is_in_order
    assert_in_order(game(timers: 4))
  end

  # Eight a frame is the most a frame can play (the build refuses more).
  def test_a_timer_clock_at_a_high_wake_rate_is_in_order
    assert_in_order(game(rate: 470))
  end

  def test_a_timer_clock_with_passes_longer_than_a_frame_is_in_order
    built = game(turns: three_frame_turns)
    took = frames_each_pass_of(built)
    assert_includes 3..4, took.take(10).sum.fdiv(10).round, "a pass takes about three frames"
    moments, = moments_of(built, frames_a_pass: took)
    assert_nil moments.timing_difference
    assert_nil moments.voice_write_difference
  end

  # The same cartridge held to a pass a frame longer than it took: the sound the game asked for
  # in it is started a frame early, and which wake starts it is where the check says so.
  def test_a_sound_asked_in_a_long_pass_that_starts_a_frame_before_the_pass_ends_is_refused
    built = game(turns: three_frame_turns)
    took = frames_each_pass_of(built)
    longer = took.dup.tap { |passes| passes[0] += 1 }
    moments, = moments_of(built, frames_a_pass: longer)

    assert_match(/meant voices started/, moments.voice_write_difference.to_s)
  end

  # Two overflows while a handler holds interrupts off share one interrupt, and the one wake played
  # for it must not leave the other to the next blank (DriverTimer's LOOK), up to a frame late.
  def test_a_timer_clock_whose_neighbour_handler_holds_interrupts_off_for_several_wakes_is_in_order
    assert_in_order(game(rate: 420, hold: 5000))
  end

  # A neighbour's handler that holds interrupts off for +hold+ turns, +hold_rate+ times a second, at
  # a driver of +rate+ wakes a second: a hold of under a wake, of several wakes, and of more than a
  # frame, each starting where the wake falls in a frame differently. Swept across rates and
  # holds, these found the timer restarting a frame late, a wake played about thirty lines early,
  # and a blank lost while interrupts were held.
  #
  # Only the timing is held here, not which wake starts which voice: a held-off handler delays the
  # cartridge's own passes (the interpreter's handlers take no time), so the pass that asks for
  # a sound is a different frame on each side and the two do not mean the same wake.
  private def assert_hold_in_order(rate:, hold:, hold_rate:)
    moments, = moments_of(game(rate: rate, hold: hold, hold_rate: hold_rate, holds: 60))

    assert_predicate moments, :started?, "the driver's clock started"
    assert_nil moments.timing_difference
  end

  def test_a_driver_at_420_wakes_held_off_for_5000_turns_seven_times_a_second_is_in_order
    assert_hold_in_order(rate: 420, hold: 5000, hold_rate: 7)
  end

  def test_a_driver_at_420_wakes_held_off_for_9000_turns_seven_times_a_second_is_in_order
    assert_hold_in_order(rate: 420, hold: 9000, hold_rate: 7)
  end

  def test_a_driver_at_420_wakes_held_off_for_9000_turns_eleven_times_a_second_is_in_order
    assert_hold_in_order(rate: 420, hold: 9000, hold_rate: 11)
  end

  def test_a_driver_at_300_wakes_held_off_for_9000_turns_thirteen_times_a_second_is_in_order
    assert_hold_in_order(rate: 300, hold: 9000, hold_rate: 13)
  end

  def test_a_driver_at_200_wakes_held_off_for_14000_turns_nine_times_a_second_is_in_order
    assert_hold_in_order(rate: 200, hold: 14_000, hold_rate: 9)
  end

  def test_a_driver_at_120_wakes_held_off_for_20000_turns_seven_times_a_second_is_in_order
    assert_hold_in_order(rate: 120, hold: 20_000, hold_rate: 7)
  end

  def test_a_driver_at_60_wakes_held_off_for_30000_turns_five_times_a_second_is_in_order
    assert_hold_in_order(rate: 60, hold: 30_000, hold_rate: 5)
  end

  def test_a_driver_at_420_wakes_held_off_for_3000_turns_thirteen_times_a_second_is_in_order
    assert_hold_in_order(rate: 420, hold: 3000, hold_rate: 13)
  end

  def test_a_driver_at_470_wakes_held_off_for_7000_turns_seventeen_times_a_second_is_in_order
    assert_hold_in_order(rate: 470, hold: 7000, hold_rate: 17)
  end

  # Found by a sweep of correct cartridges: the raise after a hold is an overflow of the reload
  # left from before the hold, which lasts one raise past the arrivals of the hold's part.
  def test_a_driver_at_451_wakes_held_off_for_4000_turns_eight_times_a_second_is_in_order
    assert_hold_in_order(rate: 451, hold: 4000, hold_rate: 8)
  end

  def test_a_driver_at_451_wakes_held_off_for_4000_turns_nineteen_times_a_second_is_in_order
    assert_hold_in_order(rate: 451, hold: 4000, hold_rate: 19)
  end

  def test_a_driver_at_451_wakes_held_off_for_4000_turns_twenty_three_times_a_second_is_in_order
    assert_hold_in_order(rate: 451, hold: 4000, hold_rate: 23)
  end

  def test_a_driver_at_289_wakes_held_off_for_10000_turns_twenty_three_times_a_second_is_in_order
    assert_hold_in_order(rate: 289, hold: 10_000, hold_rate: 23)
  end

  def test_a_driver_at_401_wakes_held_off_for_10000_turns_nineteen_times_a_second_is_in_order
    assert_hold_in_order(rate: 401, hold: 10_000, hold_rate: 19)
  end

  def test_a_driver_at_350_wakes_held_off_for_18000_turns_twenty_three_times_a_second_is_in_order
    assert_hold_in_order(rate: 350, hold: 18_000, hold_rate: 23)
  end

  def test_a_driver_at_211_wakes_held_off_for_27000_turns_eight_times_a_second_is_in_order
    assert_hold_in_order(rate: 211, hold: 27_000, hold_rate: 8)
  end

  def test_a_driver_at_250_wakes_held_off_for_27000_turns_eight_times_a_second_is_in_order
    assert_hold_in_order(rate: 250, hold: 27_000, hold_rate: 8)
  end

  def test_a_driver_at_317_wakes_held_off_for_27000_turns_eight_times_a_second_is_in_order
    assert_hold_in_order(rate: 317, hold: 27_000, hold_rate: 8)
  end

  def test_a_driver_at_350_wakes_held_off_for_27000_turns_eight_times_a_second_is_in_order
    assert_hold_in_order(rate: 350, hold: 27_000, hold_rate: 8)
  end

  # The driver's clock needs one timer, whether or not a handler of the game's runs long: the
  # handler lets the blank and the clock in (GBA#emit_nested_timer_handler). With none spare it
  # takes the line match.
  private def assert_in_order_with_timers(timers:, hold:, hold_rate:, rate: 300)
    moments, = moments_of(game(rate: rate, timers: timers, hold: hold, hold_rate: hold_rate, holds: 60))

    assert_predicate moments, :started?, "the driver's clock started"
    assert_nil moments.timing_difference
    moments
  end

  def test_a_game_with_one_spare_timer_and_a_held_handler_is_in_order
    assert_in_order_with_timers(timers: 2, hold: 4000, hold_rate: 8)
  end

  # With no handler of the game's on a timer there are no blanks to recount, so one spare timer is
  # enough for the clock and the second is never taken.
  def test_a_game_with_one_spare_timer_and_no_timer_handler_keeps_a_timer_clock_and_is_in_order
    built = game(timers: 3)
    clock = GBA::SoundClock.play(built, frames: 4)

    assert_equal :timer3, clock.clock_raise_kind
    assert_in_order(built)
  end

  def test_a_game_with_no_spare_timer_and_a_held_handler_is_in_order
    assert_in_order_with_timers(timers: 3, hold: 4000, hold_rate: 8)
  end

  # A handler that runs longer than a frame lets the blank and the driver's interrupt nest inside
  # it (GBATEK, "GBA Interrupt Control"), so no blank is lost and no wake is a frame late, on the
  # line match too, which has no timer to recount blanks with.
  def test_a_line_match_clock_with_a_handler_running_10000_turns_at_8_a_second_is_in_order
    assert_in_order_with_timers(timers: 3, hold: 10_000, hold_rate: 8, rate: 300)
  end

  def test_a_line_match_clock_with_a_handler_running_10000_turns_at_19_a_second_is_in_order
    assert_in_order_with_timers(timers: 3, hold: 10_000, hold_rate: 19, rate: 211)
  end

  def test_a_line_match_clock_with_a_handler_running_18000_turns_at_23_a_second_is_in_order
    assert_in_order_with_timers(timers: 3, hold: 18_000, hold_rate: 23, rate: 420)
  end

  def test_a_line_match_clock_with_a_handler_running_27000_turns_at_3_a_second_is_in_order
    assert_in_order_with_timers(timers: 3, hold: 27_000, hold_rate: 3, rate: 300)
  end

  def test_a_line_match_clock_with_a_handler_running_27000_turns_at_8_a_second_is_in_order
    assert_in_order_with_timers(timers: 3, hold: 27_000, hold_rate: 8, rate: 211)
  end

  # The turns of the busy loop that make a pass of two and a half frames, so it ends in the middle
  # of its third frame wherever it starts: a pass's frames are measured on the emulator as the test
  # runs, from the turns of a first guess, and the turns scaled to what they took.
  private def three_frame_turns
    guess = 60_000
    frames_a_pass = FRAMES.fdiv(passes_played(game(turns: guess)))
    (guess * 2.5 / (frames_a_pass - 0.5)).round
  end

  # How many frames each pass of the cartridge took, from the frame the game's pass count was seen
  # to move on. The first pass is the one that sets up: it ends at the first blank, a frame before
  # the first pass of the loop is seen to move the count, and the loop's passes are the gaps
  # between the moves.
  private def frames_each_pass_of(built)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "passes.gba")
      built.write(path)
      core = RubyGBAEmulator::Core.new(path)
      at = built.built.var_addresses.fetch(:count)
      moved = []
      seen = core.bus_read32(at)
      (1..FRAMES).each do |frame|
        core.run_frame
        now = core.bus_read32(at)
        moved << frame if now != seen
        seen = now
      end
      [moved.first - 1] + moved.each_cons(2).map { |from, to| to - from }
    ensure
      core&.destroy
    end
  end

  private def passes_played(built)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "passes.gba")
      built.write(path)
      core = RubyGBAEmulator::Core.new(path)
      FRAMES.times { core.run_frame }
      core.bus_read32(built.built.var_addresses.fetch(:count))
    ensure
      core&.destroy
    end
  end

  def test_a_cartridge_whose_timer_runs_a_part_in_a_thousand_slow_is_refused
    assert_refused_though_every_voice_is_started(game(wrong: :slow_rate), /wake \d+ \(moment at frame \d+, line \d+\).*(raised no interrupt within a count|was entered)/)
  end

  def test_a_cartridge_whose_every_wake_is_a_raise_late_is_refused
    assert_refused_though_every_voice_is_started(game(wrong: :a_wake_late), /wake \d+ \(moment at frame \d+, line \d+\).*(raised no interrupt within a count|was entered)/)
  end

  # The check allows the prescaler's one step (WakeMoments): two steps early is not that state.
  def test_a_cartridge_whose_timer_runs_two_counts_early_is_refused
    assert_refused_though_every_voice_is_started(game(wrong: :two_counts_early), /wake 1 \(moment at frame 1, line \d+\): the timer raised no interrupt within a count/)
  end

  # The timer's first overflow is the start rounded down to a step plus the counts, exactly: the
  # check holds every raise to that (WakeMoments), with the start the write that enabled it.
  def test_the_first_raise_is_the_start_rounded_down_to_a_step_plus_the_counts
    built = game
    clock = GBA::SoundClock.play(built, frames: 4)
    address = VBlank::Console::Hardware::REG_TM0CNT_L + (4 * clock.clock_raise_kind.to_s[-1].to_i)
    enabled = clock.writes.find { |write| write.address == address + 2 && write.value.anybits?(0x80) }
    reload = clock.writes.reverse_each.find { |write| write.address == address && write.cycle <= enabled.cycle }
    counts = 0x10000 - reload.value
    first = clock.raises.find { |raised| raised.kind == clock.clock_raise_kind }

    assert_equal ((enabled.cycle / 1024) * 1024) + (counts * 1024), first.cycle
  end

  # One step is the least the program can be wrong by, and either way it is refused.
  def test_a_cartridge_whose_timer_runs_one_count_early_is_refused
    assert_refused_though_every_voice_is_started(game(wrong: :one_count_early), /wake \d+ \(moment at frame \d+, line \d+\)/)
  end

  def test_a_cartridge_whose_timer_runs_one_count_late_is_refused
    assert_refused_though_every_voice_is_started(game(wrong: :one_count_late), /wake \d+ \(moment at frame \d+, line \d+\)/)
  end

  def test_a_cartridge_whose_restart_starts_the_timer_a_line_late_is_refused
    assert_refused_though_every_voice_is_started(game(wrong: :late_restart), /wake \d+ \(moment at frame \d+, line \d+\).*(raised no interrupt within a count|was entered)/)
  end

  def test_a_cartridge_whose_timer_interrupt_leaves_its_wakes_to_the_blank_is_refused
    assert_refused_though_every_voice_is_started(game(wrong: :batched), /not answered before the next|within a count of no wake's moment|raised no interrupt/)
  end

  # Hand-made arrivals, raises and writes for the voice writes, which a built cartridge only
  # makes in the right place.
  Clock = Struct.new(:arrivals, :raises, :writes, :clock_raise_kind)

  private def arrival(kind, cycle) = GBA::SoundClock::Arrival.new(kind: kind, cycle: cycle)
  private def chip_write(cycle, address: GBA::SoundClock::TRIGGERS.fetch(1), value: 0x8000) = GBA::SoundClock::ChipWrite.new(address: address, value: value, cycle: cycle)

  private def hand_made(writes)
    period = Rational(Console.cycles_a_second, 420)
    timeline = VBlank::IR::SoundTimeline.new(console: Console, wakes_a_second: 420)
    started = FRAME # blank 1
    arrivals = [arrival(:enters, started + 34), arrival(:clock_started, started + 60), arrival(:leaves, started + 100)]
    wake_clock = started + period
    arrivals += [arrival(:enters, wake_clock.ceil + 34), arrival(:looks, wake_clock.ceil + 60), arrival(:wake, wake_clock.ceil + 100),
                 arrival(:wake_returns, wake_clock.ceil + 600), arrival(:looks_end, wake_clock.ceil + 620), arrival(:leaves, wake_clock.ceil + 640)]
    raises = [GBA::SoundClock::Raised.new(kind: :vblank, cycle: started), GBA::SoundClock::Raised.new(kind: :timer0, cycle: wake_clock.ceil + 4)]
    clock = Clock.new(arrivals, raises, writes, :timer0)
    [GBA::WakeMoments.new(clock, timeline, [], Console), wake_clock.ceil]
  end

  def test_a_voice_started_inside_a_wake_is_in_its_place
    _, wake_at = hand_made([])
    moments, = hand_made([chip_write(wake_at + 200)])

    refute_match(/outside every wake/, moments.voice_write_difference.to_s)
  end

  # A note written where the game waits and not in a wake.
  def test_a_voice_started_outside_every_wake_is_refused
    _, wake_at = hand_made([])
    moments, = hand_made([chip_write(wake_at + 5000)])

    assert_match(/a voice was started at frame \d+, line \d+ .*outside every wake/, moments.voice_write_difference)
  end
  # Arrival lists for the two states WakeMoments admits (see its comments), each beside the
  # nearest state that is not admitted. The clock starts at blank 1 and the first wake's moment
  # is a period on.
  private def first_wake_at = (FRAME + Rational(Console.cycles_a_second, 420)).ceil

  private def moments_over(arrivals, raises, writes = [])
    timeline = VBlank::IR::SoundTimeline.new(console: Console, wakes_a_second: 420)
    started = [arrival(:enters, FRAME + 34), arrival(:clock_started, FRAME + 60), arrival(:leaves, FRAME + 100)]
    blank = GBA::SoundClock::Raised.new(kind: :vblank, cycle: FRAME)
    clock = Clock.new(started + arrivals, [blank] + raises, writes, :timer0)
    GBA::WakeMoments.new(clock, timeline, [], Console)
  end

  private def raised(cycle) = GBA::SoundClock::Raised.new(kind: :timer0, cycle: cycle)

  # A part of the interrupt routine that answers the timer: it enters, looks, plays a wake
  # and finishes.
  private def a_wake_part(at) = [arrival(:enters, at), arrival(:looks, at + 26), arrival(:wake, at + 66), arrival(:wake_returns, at + 566), arrival(:looks_end, at + 586), arrival(:leaves, at + 606)]

  # A part that answers the timer and plays no wake.
  private def a_part_with_no_wake(at) = [arrival(:enters, at), arrival(:looks, at + 26), arrival(:looks_end, at + 66), arrival(:leaves, at + 86)]

  # The horizon is the last place the processor was seen to reach, so a run that ends inside a wake
  # still counts that wake. A wake left unentered by a run that went on past its moment fails.
  def test_a_wake_left_unentered_by_a_run_that_went_on_past_its_moment_is_refused
    at = first_wake_at
    moments = moments_over(a_part_with_no_wake(at + 30) + [arrival(:enters, at + 6000)], [raised(at + 4)])

    assert_match(/wake 1 .*was not entered/, moments.timing_difference.to_s)
  end

  def test_a_wake_entered_when_the_run_ends_inside_it_is_in_order
    at = first_wake_at
    moments = moments_over(a_wake_part(at + 30).first(3) + [arrival(:wake_returns, at + 700)], [raised(at + 4)])

    assert_nil moments.timing_difference
  end

  # A timer that nothing can write the reload of (another routine holds interrupts off) repeats
  # its last reload, and its raises drift from the moments: the hardware reloading by itself
  # (GBATEK, "GBA Timers": the reload value is taken at each overflow). The same raise with no
  # routine running is a timer at a rate of its own.
  private def a_drifting_raise_after_wake_1(holding:)
    at = first_wake_at
    hold = holding ? a_part_with_no_wake(at + 2000).first(3) : [arrival(:enters, at + 25_000), arrival(:leaves, at + 25_100)]
    ending = holding ? [arrival(:leaves, at + 30_000)] : []
    moments_over(a_wake_part(at + 30) + hold + ending, [raised(at + 4), raised(at + 20_000)])
  end

  def test_a_raise_that_drifts_from_every_moment_while_another_routine_holds_interrupts_off_is_not_held_to_one
    assert_nil a_drifting_raise_after_wake_1(holding: true).timing_difference
  end

  def test_the_same_raise_with_no_routine_running_is_a_timer_at_a_rate_of_its_own
    assert_match(/within a count of no wake's moment/, a_drifting_raise_after_wake_1(holding: false).timing_difference.to_s)
  end

  # The overflow after a hold is of the reload that was in force when its period began, in the
  # hold; the same overflow after a period that began where a wake could still write the reload
  # is a timer at a rate of its own.
  private def an_overflow_after_the_hold(period_began:)
    at = first_wake_at
    reload = chip_write(at - 100, address: VBlank::Console::Hardware::REG_TM0CNT_L, value: 0xFFDC)
    hold = a_part_with_no_wake(at + 2000).first(3) + [arrival(:leaves, at + 10_000)]
    later = [arrival(:enters, at + 25_000), arrival(:leaves, at + 25_100)] # the run goes on past the raises
    moments_over(a_wake_part(at + 30) + hold + later, [raised(at + 4), raised(period_began == :in_hold ? at + 2500 : at + 10_500), raised(at + 20_000)], [reload])
  end

  def test_the_overflow_after_a_hold_of_a_reload_left_from_before_it_is_not_held_to_a_moment
    assert_nil an_overflow_after_the_hold(period_began: :in_hold).timing_difference
  end

  def test_the_overflow_after_a_period_that_began_where_a_wake_could_write_the_reload_is_refused
    assert_match(/within a count of no wake's moment/, an_overflow_after_the_hold(period_began: :after_hold).timing_difference.to_s)
  end

  # On the line match, the first line at or after the wake's moment raises no interrupt of its own
  # where another handler is holding interrupts off through it: the routine plays the wake in the
  # first part after the hold (GBATEK, "GBA Interrupt Control"). The same missing raise where no
  # handler was running is a clock that raised nothing, and a wake left to a later part than that
  # first one is late.
  private def line_match_moments(arrivals)
    timeline = VBlank::IR::SoundTimeline.new(console: Console, wakes_a_second: 420)
    started = [arrival(:enters, FRAME + 34), arrival(:clock_started, FRAME + 60), arrival(:leaves, FRAME + 100)]
    blank = GBA::SoundClock::Raised.new(kind: :vblank, cycle: FRAME)
    clock = Clock.new(started + arrivals, [blank], [], :vcount)
    GBA::WakeMoments.new(clock, timeline, [], Console)
  end

  def test_a_wake_whose_line_came_while_another_handler_held_interrupts_off_is_played_in_the_first_part_after
    at = first_wake_at
    hold = a_part_with_no_wake(at - 3000).first(3) + [arrival(:leaves, at + 30_000)]

    assert_nil line_match_moments(hold + a_wake_part(at + 30_030)).timing_difference
  end

  def test_a_wake_whose_line_came_after_the_handler_returned_with_no_raise_is_refused
    at = first_wake_at
    hold = a_part_with_no_wake(at - 3000).first(3) + [arrival(:leaves, at - 1000)]

    assert_match(/the line match raised no interrupt/, line_match_moments(hold + a_wake_part(at + 30_030)).timing_difference.to_s)
  end

  def test_a_wake_left_to_a_later_part_than_the_first_after_the_hold_on_the_line_match_is_refused
    at = first_wake_at
    hold = a_part_with_no_wake(at - 3000).first(3) + [arrival(:leaves, at + 30_000)]
    later = a_part_with_no_wake(at + 30_030) + a_wake_part(at + 38_000)

    assert_match(/wake 1 .*after the part of the interrupt routine that answered its interrupt finished/, line_match_moments(hold + later).timing_difference.to_s)
  end

  # The raise that came in a hold could serve the wake: it is entered in the part that follows the
  # raise, or the check says it was not.
  def test_a_wake_played_in_the_first_part_after_the_raise_that_came_in_a_hold_is_in_order
    at = first_wake_at
    hold = a_part_with_no_wake(at - 3000).first(3)
    moments = moments_over(hold + [arrival(:leaves, at + 3000)] + a_wake_part(at + 3030), [raised(at + 4)])

    assert_nil moments.timing_difference
  end

  def test_a_wake_left_to_a_later_part_than_the_one_that_followed_the_raise_is_refused
    at = first_wake_at
    hold = a_part_with_no_wake(at - 3000).first(3)
    later = a_part_with_no_wake(at + 3030) + a_wake_part(at + 8000)
    moments = moments_over(hold + [arrival(:leaves, at + 3000)] + later, [raised(at + 4)])

    assert_match(/wake 1 .*after the part of the interrupt routine that answered its interrupt finished/, moments.timing_difference.to_s)
  end

  # A restart of the timer holds every other interrupt off for as long as it takes, and a bent
  # background's line interrupt waits behind it, so a row would be drawn late by that long. Measured
  # from the last wake of a part to the end of the part, on a driver held off by a neighbour's
  # handler: a restart that waited three lines ahead and counted a count at a time held it for
  # about three lines at the most and over two and a half on average.
  #
  # The bounds are set per game from what the cartridge measures, and a restart that starts its
  # timer a line further on (DriverTimer::RESTART_LINES_AHEAD of 2) averages about one and
  # nine-tenths lines in each of these but the first, so the means below tell it from the right one.
  # A neighbour's handler lets the clock in while it runs (GBA#emit_nested_timer_handler), so a
  # hold no longer makes the restarts these tests were first measured on: the restarts are those
  # a blank asks for, whatever the handler's length. A longer run, with more holds, finds enough
  # of them, and the bounds below are measured again on it.
  RESTART_FRAMES = 600

  private def assert_restart_holds(rate:, hold:, hold_rate:, mean_under:, max_under:)
    clock = GBA::SoundClock.play(game(rate: rate, hold: hold, hold_rate: hold_rate, holds: 60), frames: RESTART_FRAMES)
    held = []
    returned = nil
    clock.arrivals.sort_by(&:cycle).each do |arrival|
      returned = arrival.cycle if arrival.kind == :wake_returns
      next unless arrival.kind == :looks_end && returned

      held << arrival.cycle - returned
      returned = nil
    end
    restarts = held.select { |cycles| cycles > 300 } # a part that only finishes takes under 100

    assert_operator restarts.size, :>, 5, "the game restarts the timer"
    assert_operator restarts.max, :<, max_under * Console.cycles_a_line
    assert_operator restarts.sum.fdiv(restarts.size), :<, mean_under * Console.cycles_a_line
  end

  # Measured on 600 frames: mean 1.28 and longest 2.69 lines.
  def test_a_restart_of_the_timer_at_420_wakes_with_a_5000_turn_neighbour_handler_restarts_within_its_measured_lines
    assert_restart_holds(rate: 420, hold: 5000, hold_rate: 7, mean_under: 1.5, max_under: 2.8)
  end

  # Measured on 600 frames: mean 1.28 and longest 2.69 lines, the same whatever the hold.
  def test_a_restart_of_the_timer_at_420_wakes_with_a_9000_turn_neighbour_handler_restarts_within_its_measured_lines
    assert_restart_holds(rate: 420, hold: 9000, hold_rate: 11, mean_under: 1.5, max_under: 2.8)
  end

  # Measured on 600 frames: mean 1.61 and longest 2.70 lines.
  def test_a_restart_of_the_timer_at_200_wakes_with_a_14000_turn_neighbour_handler_restarts_within_its_measured_lines
    assert_restart_holds(rate: 200, hold: 14_000, hold_rate: 9, mean_under: 1.8, max_under: 2.85)
  end

  # Measured on 600 frames: mean 1.99 and longest 2.77 lines.
  def test_a_restart_of_the_timer_at_120_wakes_with_a_20000_turn_neighbour_handler_restarts_within_its_measured_lines
    assert_restart_holds(rate: 120, hold: 20_000, hold_rate: 7, mean_under: 2.2, max_under: 2.9)
  end
end
