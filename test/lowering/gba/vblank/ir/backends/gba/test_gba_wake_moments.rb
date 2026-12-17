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
end
