# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# Each wake of an Advance cartridge's sound driver held to the console's own clock
# (GBA::WakeMoments): the interrupts the hardware raised and the places the processor reached,
# recorded by the emulator on the cartridge that ships. A cartridge that batches its wakes, plays
# them a raise late or runs its timer at the wrong rate plays the same notes as the right one, so
# the lighter checks of the sound (every note started, in order) let it through; these refuse it.
class TestGBAWakeMoments < Minitest::Test
  runs_on_the_main_ractor! # the nearest-wrong builds stand in for methods of the lowering while they build

  include VBlank::Testing::Pictures

  GBA = VBlank::IR::Backends::GBA
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note
  Console = VBlank::Console::ADVANCE
  FRAME = Console.cycles_a_frame

  ASKED_ON = [20, 33, 46, 59, 72].freeze
  FRAMES = 90
  FRAME_RATE = Rational(Console.cycles_a_second, FRAME)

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
  private def game(rate: 420, timers: 1, hold: nil, hold_rate: 7, holds: 30, turns: nil, wrong: nil, rows: nil)
    hit = effect
    stamp = rows ? { sent_after_rows: rows } : {}
    asked_on = ASKED_ON
    Thread.current[:gba_wrong] = wrong
    VBlank.build("GBAWAKES", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: rate
      sfx = sound_effects :sfx, { hit: hit }
      timers.times { |at| timer :"clock#{at}", per_second: 10 + at }
      if hold
        held = 0
        spun = 0
        timer(:hold, per_second: hold_rate).on_tick do
          if held < holds
            held = held + 1
            repeat(hold) { spun = spun + 1 }
          end
        end
      end
      count = 0
      # `var`: nothing reads it, and a plain number nothing reads is left out of the game.
      work = var(:work, 0)
      game_loop do
        asked_on.each { |pass| sfx.play :hit, **stamp if count == pass }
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

  # Every wake a whole frame apart and on a blank: no timer is claimed (GBA::DriverBlankClock),
  # and the screen's interrupt plays each wake.

  private def blank_game(rate: FRAME_RATE, **options) = game(rate: rate, **options)

  def test_a_game_whose_wakes_all_fall_on_blanks_claims_no_timer
    [blank_game, blank_game(rate: FRAME_RATE / 3), blank_game(timers: 4)].each do |built|
      assert_equal :vblank, GBA::SoundClock.play(built, frames: 4).clock_raise_kind
    end
    assert_equal 0, timer_enables(blank_game(timers: 0), frames: 30)
  end

  def test_wakes_on_the_blank_are_each_played_in_their_own_blanks_interrupt
    [FRAME_RATE, FRAME_RATE / 2, FRAME_RATE / 3].each { |rate| assert_in_order(blank_game(rate: rate)) }
  end

  def test_wakes_on_the_blank_are_played_in_them_while_passes_take_three_frames
    built = blank_game(turns: three_frame_turns)
    took = frames_each_pass_of(built)
    assert_includes 3..4, took.take(10).sum.fdiv(10).round, "a pass takes about three frames"
    assert_in_order(built, frames_a_pass: took)
  end

  # A wake off the blanks is a timer's, whatever its rate.
  def test_a_first_wake_in_mid_frame_is_the_timers
    built = VBlank.build("GBAMIDWAKE", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(16_777_216, 280_896), first_wake_at: Rational(3, 100)
      sfx = sound_effects :sfx, { hit: Score.new(tempo: 75, length: 4, plays_once: true, parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 2)])]) }
      game_loop { sfx.play :hit }
    end

    refute_equal :vblank, GBA::SoundClock.play(built, frames: 4).clock_raise_kind
  end

  # A timer's reload holds 4.01 seconds at most, and no timer is claimed here.
  def test_a_rate_or_first_wake_too_slow_for_a_timer_builds_when_every_wake_is_on_a_blank
    [blank_game(rate: FRAME_RATE / 300), blank_game_first_wake(360)].each do |built|
      assert_equal :vblank, GBA::SoundClock.play(built, frames: 4).clock_raise_kind
    end
  end

  # The clock that plays each wake on its blank answers what the timer's clock is asked, apart
  # from what only an interrupt of its own is asked (GBA#emit_irq_handler calls these where the
  # driver is on a timer or the line match).
  TIMER_ONLY_QUESTIONS = %i[emit_interrupt emit_blank_rest_wanted emit_blank_rest emit_blank_counted
                            emit_branch_if_wake_overdue].freeze

  def test_the_blank_clock_answers_every_question_the_timer_clock_does
    asked = GBA::DriverTimer.public_instance_methods(false) - TIMER_ONLY_QUESTIONS

    assert_empty asked - GBA::DriverBlankClock.public_instance_methods(false)
  end

  def test_requests_at_a_row_on_the_blank_clock_are_in_order
    [0, 100].each { |rows| assert_in_order(blank_game(rows: rows)) }
  end

  def test_requests_at_a_row_in_three_frame_passes_on_the_blank_clock_are_in_order
    built = blank_game(rows: 100, turns: three_frame_turns)

    assert_in_order(built, frames_a_pass: frames_each_pass_of(built))
  end

  def test_a_scene_change_on_the_blank_clock_is_in_order
    hit = effect
    tune = Score.new(tempo: 150, length: 8, parts: [Part.new(notes: (0...8).map { |at| Note.new(at: at, key: :C4, length: 1) })])
    built = VBlank.build("GBAWAKES", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(16_777_216, 280_896)
      sfx = sound_effects :sfx, { hit: hit }
      music = songs :music, [tune]
      count = 0
      mode = 0
      scene(:title) { music.play 0 if count == 2 }
      scene(:play) { sfx.play :hit if count % 9 == 4 }
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :play
        end
        count += 1
        mode = 1 if count == 20
      end
    end

    assert_in_order(built)
  end

  def test_a_recording_mixing_beside_the_blank_clock_is_in_order
    hit = effect
    built = VBlank.build("GBAWAKES", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(16_777_216, 280_896)
      buzz = sample :buzz, pcm: Array.new(4096) { |n| ((n % 32) * 4) - 64 }, rate: 8192
      sfx = sound_effects :sfx, { hit: hit }
      count = 0
      game_loop do
        buzz.play(loop: true) if count == 1
        sfx.play :hit if count % 9 == 4
        count += 1
      end
    end

    assert_in_order(built)
  end

  # What a game cannot ask of a driver on a timer is refused on a blank clock in the same words.
  # `now: true` is not among them: a driver the blank wakes once a frame takes it
  # (test_gba_sound_at_call_on_a_blank_woken_driver.rb).
  def test_what_a_timer_refuses_is_refused_on_the_blank_clock_too
    { "effects_at_once" => -> { build_blank_clock_refused(effects_at_once: 4) { |_, sfx| sfx.play :hit } },
      "sound_driver_clock" => -> { build_blank_clock_refused { |_, _| sound_driver_clock :frames } } }.each do |word, build|
      assert_match(/#{word}/, build.call, word)
    end
  end

  # What the build says as it refuses a game that does what the block does.
  private def build_blank_clock_refused(**driver, &does)
    said = StringIO.new
    hit = effect
    assert_raises(VBlank::BuildError) do
      VBlank.build("GBAREFUSE", console: :gba, out: nil, err: said) do
        screen :bitmap
        enable_sound
        sound_driver(interrupts_per_second: Rational(16_777_216, 280_896), **driver)
        sfx = sound_effects :sfx, { hit: hit }
        music = songs :music, [hit]
        game_loop { instance_exec(music, sfx, &does) }
      end
    end
    said.string
  end

  # The routine that answers a blank can be entered just before the blank is raised, by another
  # interrupt, and read the blank's flag when it gets there: the recording is moved so, and a
  # wake a tenth of a frame late in it is still refused.
  def test_a_routine_entered_before_its_blank_is_the_one_that_answered_it
    built = blank_game
    clock = GBA::SoundClock.play(built, frames: FRAMES)
    player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: FRAMES)
    wakes = clock.arrivals.select { |arrival| arrival.kind == :wake }
    returns = clock.arrivals.select { |arrival| arrival.kind == :wake_returns }
    number = 8
    span = wakes[number].cycle..returns[number].cycle
    entered = clock.arrivals.reverse_each.find { |arrival| arrival.kind == :enters && arrival.cycle < span.begin }
    raised = clock.raises.reverse_each.find { |raise| raise.kind == :vblank && raise.cycle <= span.begin }
    early = clock.arrivals.map { |arrival| arrival.equal?(entered) ? arrival.with(cycle: raised.cycle - 3) : arrival }

    assert_nil timing_over(clock, early, clock.writes, player)

    move = ->(event) { span.cover?(event.cycle) ? event.with(cycle: event.cycle + (FRAME / 10)) : event }
    late = early.map { |arrival| %i[wake wake_returns].include?(arrival.kind) ? move.call(arrival) : arrival }
    assert_match(/outside the interrupt that answered its blank/, timing_over(clock, late, clock.writes.map(&move), player).to_s)
  end

  private def timing_over(clock, arrivals, writes, player)
    recording = Clock.new(arrivals.sort_by.with_index { |a, at| [a.cycle, at] }, clock.raises, writes.sort_by(&:cycle), :vblank)
    GBA::WakeMoments.new(recording, player.sound_timeline, player.timed_audio, Console).timing_difference
  end

  # The nearest wrong: the clock starts its wakes a blank late, held to the right game's timeline.
  def test_a_blank_clock_a_blank_late_is_refused
    right = blank_game
    late = blank_game_first_wake(2)
    player = VBlank::IR::Backends::Reference.new.run(right.source_program, frames: FRAMES)
    moments = GBA::WakeMoments.new(GBA::SoundClock.play(late, frames: FRAMES), player.sound_timeline, player.timed_audio, Console)

    assert_match(/was not entered|outside the interrupt that answered its blank/, moments.timing_difference.to_s)
  end

  # The same game with its first wake +blanks+ blanks after the default, the second blank.
  private def blank_game_first_wake(blanks)
    hit = effect
    asked_on = ASKED_ON
    first = Rational((2 + blanks) * FRAME, Console.cycles_a_second)
    VBlank.build("GBAWAKES", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(Console.cycles_a_second, FRAME), first_wake_at: first
      sfx = sound_effects :sfx, { hit: hit }
      timer :clock0, per_second: 10
      count = 0
      # `var`: nothing reads it, and a plain number nothing reads is left out of the game.
      work = var(:work, 0)
      game_loop do
        asked_on.each { |pass| sfx.play :hit if count == pass }
        count = count + 1
      end
    end
  end

  # How often the program starts any of the four timers in +frames+ frames.
  private def timer_enables(built, frames:)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "timers.gba")
      built.write(path)
      core = RubyGBAEmulator::Core.new(path)
      begin
        controls = (0..3).map { |timer| VBlank::Console::Hardware::REG_TM0CNT_L + 2 + (4 * timer) }
        controls.each { |address| core.watch(address, true) }
        frames.times.sum do
          core.run_frame
          core.take_changes.count { |change| change[:now].anybits?(GBA::DriverTimer::ENABLED) }
        end
      ensure
        core.destroy
      end
    end
  end

  # A background bent a line at a time, a sprite on the first rows and a fade that changes each
  # frame, with three voices of shaped notes, a recording and effects to play on the blank: every
  # row of the picture, the first one too, is the interpreter's.
  def test_the_wake_on_the_blank_leaves_the_bent_first_row_as_the_interpreter_shows_it
    program = bent_shaped_program
    assert_backends_agree(program, frames: 20)
  end

  private def bent_shaped_program
    VBlank.game("BENTWAKE", consoles: %i[gba]) do
      screen :tiled
      enable_sound
      sound_driver interrupts_per_second: Rational(16_777_216, 280_896)
      instrument :tone, pcm: (0...4000).map { |n| ((n % 23) * 9) - 100 }, rate: 8000, note: :C4
      song(:tune) do
        tempo 150
        voice(:keys, plays: :tone, envelope: { attack: 0.05, release: 0.2 }) { |v| 8.times { |i| v.note(i.even? ? :C4 : :E4, :eighth) } }
        voice(:lead) { |v| 8.times { v.note :C5, :eighth } }
        voice(:bass) { |v| 8.times { v.note :C3, :eighth } }
      end
      play_song :tune
      buzz = sample :buzz, pcm: Array.new(4096) { |n| ((n % 32) * 4) - 64 }, rate: 8192
      sfx = sound_effects :sfx, { hit: Score.new(tempo: 75, length: 4, plays_once: true,
                                                 parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :A5, length: 2)])]) }
      image(:bar, "." => :blue, "#" => :red) { (["##......"] * 8).join("\n") }
      image(:ship, "#" => :white) { (["########"] * 8).join("\n") }
      tiles :set, "#" => :bar
      water = background :water, tiles: :set, map: Array.new(20) { "#" * 30 }
      pass = 0
      water.scroll_each_row { |row| (row + pass) % 8 }
      ship = sprite(:ship, at: [40, 0])
      game_loop do
        buzz.play(loop: true) if pass == 1
        sfx.play :hit if pass % 7 == 2
        ship.x = 40 + pass
        fade :black, pass % 20
        pass += 1
      end
    end.program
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

  # A game that stops its tune and starts another in one pass, so one wake silences the first
  # voice and starts a note on it, and the writes of its run.
  private def stop_and_play_recording
    @stop_and_play_recording ||= begin
      once_a_frame_rate = FRAME_RATE
      built = VBlank.build("GBASTOPPLAY", console: :gba, out: nil, err: nil) do
        screen :bitmap
        enable_sound
        sound_driver interrupts_per_second: once_a_frame_rate
        music = songs :music, [SoundMomentsGame.tune, SoundMomentsGame.tune]
        count = 0
        game_loop do
          music.play 0 if count == 2
          if count == 9
            stop_music
            music.play 1
          end
          count = count + 1
        end
      end
      player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: FRAMES)
      [GBA::SoundClock.play(built, frames: FRAMES), player]
    end
  end

  # What the voice check says of that run with its writes replaced by what the block makes of
  # them. It is given them, the write that silences the first voice in the wake that stops the
  # tune, and the write that starts the next note on it.
  private def stop_and_play_difference
    clock, player = stop_and_play_recording
    voice = GBA::SoundClock::TRIGGERS.fetch(1)
    silence, note = clock.writes.select { |write| write.address == voice }.each_cons(2).find do |first, second|
      first.value == GBA::SoundClock::TRIGGER_BIT && second.cycle - first.cycle < 5_000
    end
    refute_nil note, "one wake silences the voice and starts a note on it"
    writes = yield(clock.writes, silence, note)
    altered = Clock.new(clock.arrivals, clock.raises, writes, clock.clock_raise_kind)
    GBA::WakeMoments.new(altered, player.sound_timeline, player.timed_audio, Console).voice_write_difference
  end

  # +writes+ with +write+ made a second time straight after.
  private def written_twice(writes, write)
    writes.flat_map { |each| each.equal?(write) ? [each, GBA::SoundClock::ChipWrite.new(address: each.address, value: each.value, cycle: each.cycle + 2)] : [each] }
  end

  def test_the_silence_a_stopped_tune_writes_is_not_a_voice_started
    assert_nil(stop_and_play_difference { |writes| writes })
  end

  def test_a_second_start_in_the_wake_that_stops_a_tune_is_refused
    said = stop_and_play_difference { |writes, _, note| written_twice(writes, note) }

    assert_match(/meant voices started/, said.to_s)
  end

  def test_a_second_silence_in_the_wake_that_stops_a_tune_is_refused
    said = stop_and_play_difference { |writes, silence, _| written_twice(writes, silence) }

    assert_match(/meant voices started/, said.to_s)
  end

  def test_a_stopped_tunes_silence_does_not_stand_for_the_note_after_it
    said = stop_and_play_difference { |writes, _, note| writes.reject { |each| each.equal?(note) } }

    assert_match(/meant voices started/, said.to_s)
  end

  # The hardware's own writes to silence a square voice: its control register nought, then the
  # trigger bit with no pitch, the first at +cycle+.
  private def silencing_writes(voice, cycle)
    control = GBA::WakeMoments::CONTROL_REGISTERS.fetch(voice)
    [GBA::SoundClock::ChipWrite.new(address: control, value: 0, cycle: cycle),
     GBA::SoundClock::ChipWrite.new(address: GBA::SoundClock::TRIGGERS.fetch(voice), value: GBA::SoundClock::TRIGGER_BIT, cycle: cycle + 1)]
  end

  def test_a_stopped_tunes_silence_after_the_note_on_its_voice_is_refused
    said = stop_and_play_difference do |writes, silence, note|
      (writes.reject { |each| each.equal?(silence) } + silencing_writes(1, note.cycle + 2)).sort_by(&:cycle)
    end

    assert_match(/meant voices started/, said.to_s)
  end

  def test_a_silence_on_a_voice_the_stopped_tune_never_used_is_refused
    said = stop_and_play_difference do |writes, silence, _|
      (writes + silencing_writes(2, silence.cycle + 2)).sort_by(&:cycle)
    end

    assert_match(/meant voices started/, said.to_s)
  end

  # A tune of two square parts stopped while a sound effect holds one of its two voices: the
  # effect's voice is not the tune's to silence.
  def test_a_silence_on_a_voice_a_sound_effect_holds_is_refused
    once_a_frame_rate = FRAME_RATE
    hit = Score.new(tempo: 75, ticks_per_beat: 48, length: 100, plays_once: true,
                    parts: [Part.new(notes: [Note.new(at: 0, key: :A5, length: 100)])])
    built = VBlank.build("GBASTOPHELD", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: once_a_frame_rate
      sfx = sound_effects :sfx, { hit: hit }
      music = songs :music, [SoundMomentsGame.long_two_part_tune]
      count = 0
      game_loop do
        music.play 0 if count == 2
        sfx.play :hit if count == 5
        stop_music if count == 9
        count = count + 1
      end
    end
    player = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: FRAMES)
    clock = GBA::SoundClock.play(built, frames: FRAMES)
    stop = player.timed_audio.find { |timed| timed.entry == [:stop_music] }
    effect_voice = player.timed_audio.find { |timed| timed.entry[0] == :voice && timed.entry[2] == :"sfx.hit" }&.entry&.at(1)
    check = ->(writes) { GBA::WakeMoments.new(Clock.new(clock.arrivals, clock.raises, writes, clock.clock_raise_kind), player.sound_timeline, player.timed_audio, Console).voice_write_difference }

    assert_nil check.call(clock.writes)
    silence = clock.writes.find { |write| write.value == GBA::SoundClock::TRIGGER_BIT && GBA::SoundClock::TRIGGERS.value?(write.address) && write.cycle > clock.writes.first.cycle + (8 * FRAME) }
    refute_nil stop
    refute_nil silence, "the stop silences the voice the tune still holds"
    refute_equal GBA::SoundClock::TRIGGERS.fetch(effect_voice), silence.address
    added = silencing_writes(effect_voice, silence.cycle + 2)

    assert_match(/meant voices started/, check.call((clock.writes + added).sort_by(&:cycle)).to_s)
  end

  # A tune stopped with nothing after it: the silence is all its wake writes.
  def test_a_tune_stopped_with_nothing_after_it_starts_no_voice
    [420, FRAME_RATE].each do |rate|
      built = VBlank.build("GBASTOPONLY", console: :gba, out: nil, err: nil) do
        screen :bitmap
        enable_sound
        sound_driver interrupts_per_second: rate
        music = songs :music, [SoundMomentsGame.tune]
        count = 0
        game_loop do
          music.play 0 if count == 2
          stop_music if count == 9
          count = count + 1
        end
      end
      moments, = moments_of(built)

      assert_nil moments.voice_write_difference, "at #{rate.to_f.round(1)} wakes a second"
    end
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

  # A tune with a voice whose notes are shaped, so the screen's interrupt leaves its shape step
  # and mix until after the wake due on its blank (GBA#splits_blank_round_wake?). +rows+ bends two
  # backgrounds, which has the mix in the blank too.
  private def shaped_game(rate:, rows: false)
    VBlank.build("GBASHAPED", console: :gba, out: nil, err: nil) do
      screen(rows ? :tiled : :bitmap)
      enable_sound
      sound_driver interrupts_per_second: rate if rate
      instrument :tone, pcm: (0...4000).map { |n| ((n % 23) * 9) - 100 }, rate: 8000, note: :C4
      song(:tune) do
        tempo 150
        voice(:keys, plays: :tone, envelope: { attack: 0.05, release: 0.2 }) { |v| 8.times { |i| v.note(i.even? ? :C4 : :E4, :eighth) } }
        voice(:lead) { |v| 8.times { v.note :C5, :eighth } }
      end
      play_song :tune
      timer :clock, per_second: 10
      if rows
        image(:back_bar, "." => :blue, "#" => :red) { (["##......"] * 8).join("\n") }
        image(:front_bar, "." => :transparent, "#" => :white) { (["....##.."] * 8).join("\n") }
        tiles :back_set, "#" => :back_bar
        tiles :front_set, "#" => :front_bar
        back = background :back, tiles: :back_set, map: Array.new(20) { "#" * 30 }
        front = background :front, tiles: :front_set, map: Array.new(20) { "#" * 30 }
        back.scroll_each_row { |row| row % 8 }
        front.scroll_each_row { |row| -(row % 8) }
      end
      game_loop {}
    end
  end

  def test_a_shaped_songs_wakes_played_on_the_blank_are_in_order
    [FRAME_RATE, FRAME_RATE / 2, FRAME_RATE * 2, FRAME_RATE * 8].each do |rate|
      [false, true].each { |rows| assert_in_order(shaped_game(rate: rate, rows: rows)) }
    end
  end

  # Arrivals where the first wake's moment is the second blank (a wake a frame), and a timer's
  # raise a little after it.
  private def on_blank_moments(arrivals, raise_after: 900, blanks: [FRAME, FRAME * 2])
    timeline = VBlank::IR::SoundTimeline.new(console: Console, wakes_a_second: FRAME_RATE)
    started = [arrival(:enters, FRAME + 34), arrival(:clock_started, FRAME + 60), arrival(:leaves, FRAME + 100)]
    raises = blanks.map { |cycle| GBA::SoundClock::Raised.new(kind: :vblank, cycle: cycle) }
    clock = Clock.new(started + arrivals, raises + [raised((FRAME * 2) + raise_after)], [], :timer0)
    GBA::WakeMoments.new(clock, timeline, [], Console)
  end

  private def the_raises_own_part = a_part_with_no_wake((FRAME * 2) + 1200)

  def test_a_wake_on_the_blank_played_in_that_blanks_dispatch_before_the_timer_raises_is_in_order
    moments = on_blank_moments(a_wake_part((FRAME * 2) + 30) + the_raises_own_part)

    assert_nil moments.timing_difference
  end

  # The emulator's blanks fall further off the frame's grid with each frame, so the wake's blank
  # is found by counting blanks and not by its clock.
  def test_a_wake_on_a_blank_the_emulator_raised_late_is_in_order
    late = (FRAME * 2) + 100
    moments = on_blank_moments(a_wake_part(late + 30) + the_raises_own_part, blanks: [FRAME, late])

    assert_nil moments.timing_difference
  end

  # Past the wake's moment on the grid, but before its blank is raised.
  def test_a_wake_on_the_blank_played_before_that_blank_is_raised_late_is_refused
    late = (FRAME * 2) + 500
    moments = on_blank_moments(a_wake_part((FRAME * 2) + 100) + the_raises_own_part, blanks: [FRAME, late])

    assert_match(/wake 1 .*before its interrupt was raised/, moments.timing_difference.to_s)
  end

  def test_a_wake_on_a_blank_that_was_never_raised_is_not_matched_to_the_blank_before
    moments = on_blank_moments(a_wake_part((FRAME * 2) + 30) + the_raises_own_part, blanks: [FRAME])

    assert_match(/wake 1 .*before its interrupt was raised/, moments.timing_difference.to_s)
  end

  def test_a_wake_on_the_blank_played_before_the_raise_in_a_later_dispatch_is_refused
    arrivals = a_part_with_no_wake((FRAME * 2) + 30) + a_wake_part((FRAME * 2) + 200) + the_raises_own_part

    assert_match(/wake 1 .*before its interrupt was raised/, on_blank_moments(arrivals).timing_difference.to_s)
  end

  def test_a_wake_on_the_blank_played_before_that_blank_is_refused
    arrivals = a_wake_part((FRAME * 2) - 700) + the_raises_own_part

    assert_match(/wake 1 .*before its/, on_blank_moments(arrivals).timing_difference.to_s)
  end

  def test_a_wake_on_the_blank_played_twice_is_refused
    arrivals = a_wake_part((FRAME * 2) + 30) + a_wake_part((FRAME * 2) + 1200)

    assert_match(/more wakes were entered/, on_blank_moments(arrivals).timing_difference.to_s)
  end

  def test_a_wake_on_the_blank_not_played_is_refused
    arrivals = a_part_with_no_wake((FRAME * 2) + 30) + the_raises_own_part

    assert_match(/wake 1 .*was not entered/, on_blank_moments(arrivals).timing_difference.to_s)
  end

  # Off a blank there is no such state: entered after its moment and before its raise is early.
  def test_a_wake_off_the_blank_played_before_its_raise_is_refused
    at = first_wake_at
    moments = moments_over(a_wake_part(at + 30) + a_part_with_no_wake(at + 1200), [raised(at + 900)])

    assert_match(/wake 1 .*before its interrupt was raised/, moments.timing_difference.to_s)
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
  # background's line interrupt waits behind it, so a row would be drawn late by that long. So a
  # restart starts the timer as soon as it can: on the line RESTART_LINES_AHEAD after the one it
  # read to count from, and when the counting is not done by then, on the line twice as far on, and
  # so on (DriverTimer#emit_restart_routine). Each restart's timer-enable write is held to that
  # order, read from the console's own clock: the arrival just after the restart reads its line
  # (:restart_counts_from) and the write that enables the timer. A restart that starts its timer
  # one line further on (RESTART_LINES_AHEAD of 2) is a line late at every rate and every length of
  # run, where an average of holds needs more restarts than a test can play to tell it.
  #
  # A neighbour's handler lets the clock in while it runs (GBA#emit_nested_timer_handler), so a
  # long handler no longer makes the restarts these tests were first measured on: the restarts are
  # those a blank asks for, whatever the handler's length.
  RESTART_FRAMES = 600

  # The cycles from each restart's read of the line to the write that enables the timer, as lines
  # between them, with how many reads that restart made (it reads again each time it moves the line
  # on). Restarts that find the wake due start no timer, and are left out.
  private def restart_lines(clock)
    line = Console.cycles_a_line
    blank_phase = clock.raises.find { |raise| raise.kind == :vblank }.cycle % line
    line_of = ->(cycle) { (cycle - blank_phase) / line }
    enable = VBlank::Console::Hardware::REG_TM0CNT_L + (4 * clock.clock_raise_kind.to_s[-1].to_i) + 2
    enables = clock.writes.select { |write| write.address == enable && write.value.anybits?(0x80) }
    reads = clock.arrivals.select { |arrival| arrival.kind == :restart_counts_from }
    events = (reads.map { |read| [read.cycle, :read] } + enables.map { |write| [write.cycle, :enable] }).sort
    reads_made = 0
    last_read = nil
    events.each_with_object([]) do |(cycle, kind), restarts|
      if kind == :read
        reads_made += 1
        last_read = cycle
      elsif last_read
        restarts << [line_of.call(cycle) - line_of.call(last_read), reads_made]
        reads_made = 0
        last_read = nil
      end
    end
  end

  # The line a restart starts the timer on, from the line it read: the next one. Written here and
  # not read from DriverTimer, so a restart built for a later line fails.
  NEXT_LINE = 1

  # Each restart whose timer started on a line other than the one it should have, as
  # [lines on, times it read the line], over a game built as +wrong+ names (or the real one).
  private def restarts_off_order(rate:, hold:, hold_rate:, wrong: nil)
    clock = GBA::SoundClock.play(game(rate: rate, hold: hold, hold_rate: hold_rate, holds: 60, wrong: wrong),
                                 frames: RESTART_FRAMES)
    restarts = restart_lines(clock)
    assert_operator restarts.size, :>, 5, "the game restarts the timer"
    restarts.reject { |lines, reads| lines == NEXT_LINE << (reads - 1) }
  end

  private def assert_restart_holds(rate:, hold:, hold_rate:)
    assert_empty restarts_off_order(rate: rate, hold: hold, hold_rate: hold_rate),
                 "restarts that did not start the timer on the line they counted to"
  end

  # The nearest wrong cartridge, one that waits a line more before it starts the timer, at every
  # rate: its restarts all come a line late, however few the run holds.
  [[420, 5000, 7], [200, 14_000, 9], [120, 20_000, 7]].each do |rate, hold, hold_rate|
    define_method(:"test_a_restart_a_line_late_is_found_at_#{rate}_wakes_a_second") do
      late = restarts_off_order(rate: rate, hold: hold, hold_rate: hold_rate, wrong: :late_restart)
      assert_operator late.size, :>, 5
    end
  end

  def test_a_restart_of_the_timer_at_420_wakes_with_a_5000_turn_neighbour_handler_starts_the_timer_on_the_line_it_counted_to
    assert_restart_holds(rate: 420, hold: 5000, hold_rate: 7)
  end

  def test_a_restart_of_the_timer_at_420_wakes_with_a_9000_turn_neighbour_handler_starts_the_timer_on_the_line_it_counted_to
    assert_restart_holds(rate: 420, hold: 9000, hold_rate: 11)
  end

  def test_a_restart_of_the_timer_at_200_wakes_with_a_14000_turn_neighbour_handler_starts_the_timer_on_the_line_it_counted_to
    assert_restart_holds(rate: 200, hold: 14_000, hold_rate: 9)
  end

  def test_a_restart_of_the_timer_at_120_wakes_with_a_20000_turn_neighbour_handler_starts_the_timer_on_the_line_it_counted_to
    assert_restart_holds(rate: 120, hold: 20_000, hold_rate: 7)
  end
end
