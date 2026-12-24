# frozen_string_literal: true

require "test_helper"
require "heavy_copies_game"

# Where a Color cartridge on its sound driver's timer enters each wake, held to the interrupts the
# timer raised (Core#take_raises) and to the order the runtime's routines were reached in
# (GBC::TimerWakeOrder), with no allowance in dots. Real cartridges are played in the emulator
# by the checked run; the nearest-wrong ones are cartridges built to hold wakes the wrong way.
class TestGBCTimerWakeOrder < Minitest::Test
  runs_on_the_main_ractor! # a nearest-wrong cartridge is built with the runtime's hold window changed for the build

  GBC = VBlank::IR::Backends::GBC
  Arrival = GBC::SoundLog::Arrival
  TimerWakeOrder = GBC::TimerWakeOrder
  DriverTimer = GBC::Runtime::DriverTimer

  FRAMES = 200

  private def played(program, frames: FRAMES)
    run = GBC::CheckedRun.new
    run.run(program, frames: frames) # raises where the cartridge and the interpreter part
    run
  end

  # A game whose pass is short, so that it waits for the blank most of a frame and wakes come due in
  # that wait, with copies for the blank to make: where a wake held for them can be told from one
  # played at once.
  private def waiting_game = HeavyCopiesGame.game(cells: 4, sprites: 4).program(console: :gbc)

  # The runtime holds a wake for the blank's copies in the lines before the blank that
  # DriverTimer::LINES_HELD_BEFORE_BLANK says. This builds a cartridge held for +lines+ instead,
  # which
  # the check (which has the number as the runtime is written) holds to the written one.
  private def holding_for(lines, held: :LINES_HELD_BEFORE_BLANK)
    written = DriverTimer.const_get(held)
    DriverTimer.module_eval { remove_const(held) && const_set(held, lines) }
    yield
  ensure
    DriverTimer.module_eval { remove_const(held) && const_set(held, written) }
  end

  # The most copies the build lets a pass a frame long make, with wakes held for them and
  # others waiting for the next pass: each wake is decided before the next raise, and each held one
  # is played where the runtime's rule has it.
  def test_a_game_with_the_heaviest_copies_enters_each_wake_by_its_raise
    run = played(HeavyCopiesGame.game.program(console: :gbc))
    kinds = run.sound_arrivals.map(&:kind)

    assert_includes kinds, :wake_held, "a wake held for the blank's copies, which the rule is checked on"
    assert_includes kinds, :wake_waits, "a wake held for the next pass"
    assert_operator run.sound_raises.size, :>, 100
  end

  def test_a_game_with_short_passes_and_copies_enters_each_wake_by_its_raise
    played(waiting_game)
  end

  # Wakes at a rate where the interrupt for one is raised again before the last wake's work is over
  # in no more than a count or two of the timer: each is still decided before the raise after it.
  def test_a_fast_timer_enters_each_wake_by_its_raise
    played(HeavyCopiesGame.game(wakes: 450, cells: 0, sprites: 0).program(console: :gbc))
  end

  # The music of four voices on a timer of 450 a second beside bent rows, where a note of the tune
  # was keyed more than seven lines after its wake's moment: the wake is decided inside the raise
  # that follows its first (the lateness is the wake's own work and the display's interrupt let in
  # while it runs), and each wake held for the copies or the next pass is played where the rule
  # has it.
  private def bent_rows_game(wakes)
    tune = HeavyCopiesGame.tune
    VBlank.game("BENT TIMER", consoles: %i[gbc]) do
      screen :tiled
      image :bar, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      enable_sound
      sound_driver interrupts_per_second: wakes
      music = songs :music, [tune]
      music.play 0
      water.scroll_each_row { |row| row & 7 }
      game_loop {}
    end
  end

  def test_a_fast_timer_beside_bent_rows_enters_each_wake_by_its_raise
    run = played(bent_rows_game(450).program(console: :gbc))

    assert_includes run.sound_arrivals.map(&:kind), :wake_held
  end

  # A screen line on the emulator's clock, where the processor runs at twice the dots' rate.
  CYCLES_A_LINE = 912

  # Each arrival at a label of the timer's arming over +frames+ of +game+, as [label, cycle].
  private def arming_arrivals(game, frames:)
    rom = GBC::CheckedRun.new.build(game.program(console: :gbc))
    labels = %w[rt_timer_alarm_piece rt_timer_alarm_next_set rt_timer_arm_clear rt_timer_arm_set]
             .select { |name| rom.built.code.key?(name) }
    names = labels.to_h { |name| [rom.built.code.fetch(name).address, name] }
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.gbc") do |core|
      core.record_arrivals(names.keys)
      Array.new(frames) do
        core.run_frame
        core.take_arrivals.map { |arrival| [names.fetch(arrival.first), arrival.last] }
      end.flatten(1)
    end
  end

  # The alarm sets the timer with interrupts off only where the moment is already clear of a count:
  # the wait inside rt_timer_arm_write never goes round, so what is held off is one straight run of
  # instructions, and a row's interrupt is never late for it. The wait for a clear moment is made
  # with interrupts let in between looks, and ends inside a line though a row's interrupt lands on
  # every one.
  def test_the_alarm_never_waits_for_the_timer_with_interrupts_off
    arrivals = arming_arrivals(bent_rows_game(450), frames: 200)
    writes = arrivals.count { |label, _| label == "rt_timer_arm_set" }

    assert_operator writes, :>, 100
    assert_equal writes, arrivals.count { |label, _| label == "rt_timer_arm_clear" },
                 "the wait inside the write, with interrupts off, never goes round"

    looks = arrivals.reject { |label, _| label == "rt_timer_arm_clear" }
                    .slice_after { |label, _| label == "rt_timer_arm_set" }
                    .map { |arm| arm.reject { |label, _| label == "rt_timer_arm_set" }.map(&:last) + [arm.last.last] }
    assert_operator looks.map(&:size).max, :>, 2, "a wait was made, so this checks one"
    assert_operator looks.map { |cycles| cycles.last - cycles.first }.max, :<, CYCLES_A_LINE
  end

  # The nearest-wrong cartridges. The runtime that holds a wake for 60 lines before the blank, where
  # it is written to hold for ten, enters wakes it should have played at once.
  def test_a_cartridge_that_holds_wakes_for_sixty_lines_before_the_blank_is_refused
    error = holding_for(60) { assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { played(waiting_game, frames: 120) } }

    assert_match(/held for the blank's copies \d+\.\d lines before the blank, where the runtime holds from #{DriverTimer::LINES_HELD_BEFORE_BLANK}/, error.message)
  end

  # ...and one that holds every wake of the frame for the blank, so all of them come at the wait,
  # as a lowering that plays its wakes with the pass does.
  def test_a_cartridge_that_batches_every_wake_at_the_wait_is_refused
    error = holding_for(VBlank::Console::GBCHardware::SCREEN_HEIGHT) do
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { played(waiting_game, frames: 120) }
    end

    assert_match(/held for the blank's copies \d+\.\d lines before the blank, where the runtime holds from #{DriverTimer::LINES_HELD_BEFORE_BLANK}/, error.message)
  end

  # Bent rows hold from further before the blank, and a cartridge that holds from a line further
  # still is refused there too.
  def test_a_cartridge_that_holds_a_bent_screens_wakes_a_line_longer_than_the_runtime_does_is_refused
    nearest = DriverTimer::LINES_HELD_BEFORE_BLANK_BESIDE_BENT_ROWS + 1
    error = holding_for(nearest, held: :LINES_HELD_BEFORE_BLANK_BESIDE_BENT_ROWS) do
      assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        played(bent_rows_game(450).program(console: :gbc), frames: 120)
      end
    end

    assert_match(/where the runtime holds from #{DriverTimer::LINES_HELD_BEFORE_BLANK_BESIDE_BENT_ROWS}/, error.message)
  end

  # The interpreter's wakes are put on the cartridge's clock by the screen's own frame, so a timer
  # that runs a little fast is told from the screen: a cartridge that counts its timer in 511
  # dots where the chip counts 512 (a dot in 512 early, 196 cycles a wake, which a mean of the
  # blanks' arrivals would have hidden as it grew) is refused over a run of a few hundred frames.
  def test_a_cartridge_whose_timer_runs_a_dot_in_512_fast_is_refused
    written = DriverTimer::DOTS_A_COUNT
    DriverTimer.module_eval { remove_const(:DOTS_A_COUNT) && const_set(:DOTS_A_COUNT, 511) }
    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { played(waiting_game, frames: 300) }

    assert_match(/the Game Boy Color lowering and the interpreter disagree/, error.message)
  ensure
    DriverTimer.module_eval { remove_const(:DOTS_A_COUNT) && const_set(:DOTS_A_COUNT, written) }
  end

  # The same cartridge as built, held to the number as written, passes: the two above fail for what
  # they hold and not for the game.
  def test_the_game_the_nearest_wrong_cartridges_are_built_from_passes
    played(waiting_game, frames: 120)
  end

  # What the order holds, by arrivals made by hand: the first of the timer's raises at or after a
  # wake's moment, and the raise after it, whose clock the wake must be decided before.
  private def order_of(arrivals, raises, **settings)
    arrivals = arrivals.map { |kind, cycle| Arrival.new(kind, cycle) }
    TimerWakeOrder.new(arrivals, raises, line_cycles: 100, lines_held_before_blank: 10, frame_start: 15_400, **settings)
  end

  def test_a_wake_decided_within_a_raise_of_its_moment_is_in_order
    order = order_of([[:wake_decided, 1_100], [:timer_wake, 1_150]], [1_000, 2_000])

    assert_nil order.difference([900])
  end

  def test_a_wake_decided_after_the_raise_that_follows_its_first_is_a_raise_late
    order = order_of([[:wake_decided, 2_100], [:timer_wake, 2_150]], [1_000, 2_000, 3_000])

    assert_match(/after the next raise/, order.difference([900]))
  end

  def test_a_wake_held_inside_the_lines_before_the_blank_and_played_after_the_copies_is_in_order
    # The screen's frames are 154 lines of 100 cycles, from 15_400: the blank is next at 30_800.
    arrivals = [[:wait_begins, 29_000], [:wake_decided, 30_000], [:wake_held, 30_020], [:blank, 30_800], [:copies_done, 30_900],
                [:held_run, 30_950], [:timer_wake, 31_000], [:wait_over, 31_100]]

    assert_nil order_of(arrivals, [29_900, 40_000]).difference([29_800])
  end

  def test_a_wake_held_further_before_the_blank_than_the_runtime_holds_is_refused
    arrivals = [[:wait_begins, 25_000], [:wake_decided, 25_500], [:wake_held, 25_520], [:blank, 30_800], [:copies_done, 30_900],
                [:held_run, 30_950], [:timer_wake, 31_000], [:wait_over, 31_100]]

    assert_match(/lines before the blank, where the runtime holds from 10/, order_of(arrivals, [25_400, 40_000]).difference([25_300]))
  end

  def test_a_held_wake_played_after_the_games_own_code_is_refused
    arrivals = [[:wait_begins, 29_000], [:wake_decided, 30_000], [:wake_held, 30_020], [:blank, 30_800], [:copies_done, 30_900],
                [:wait_over, 31_000], [:held_run, 31_050], [:timer_wake, 31_100]]

    assert_match(/after the game's own code \(wait_over\)/, order_of(arrivals, [29_900, 40_000]).difference([29_800]))
  end

  def test_a_wake_that_waits_for_the_pass_and_is_played_as_the_wait_is_over_is_in_order
    arrivals = [[:wait_begins, 30_000], [:blank, 30_800], [:wake_decided, 31_500], [:wake_waits, 31_520], [:wait_over, 31_600],
                [:waiting_run, 31_650], [:timer_wake, 31_700]]

    assert_nil order_of(arrivals, [31_400, 40_000]).difference([31_300])
  end

  def test_a_wake_made_to_wait_with_the_game_not_at_the_end_of_its_pass_is_refused
    arrivals = [[:wait_begins, 20_000], [:wait_over, 20_500], [:wake_decided, 21_500], [:wake_waits, 21_520], [:waiting_run, 31_650],
                [:timer_wake, 31_700]]

    assert_match(/not at the end of its pass/, order_of(arrivals, [21_400, 40_000]).difference([21_300]))
  end

  # A wake held for the copies of a blank that the publish then ran past has no copies to wait for.
  private def held_over_rename(*after_hold)
    [[:wait_begins, 29_000], [:wake_decided, 30_000], [:wake_held, 30_020], [:blank, 30_800], *after_hold]
  end

  def test_a_wake_held_for_the_copies_of_a_blank_the_pass_ran_past_is_played_with_the_waiting_ones
    arrivals = held_over_rename([:waiting_run, 31_100], [:timer_wake, 31_150], [:pass_renamed, 31_200],
                                [:blank, 46_200], [:copies_done, 46_300], [:wait_over, 46_600])

    assert_nil order_of(arrivals, [29_900, 60_000]).difference([29_800])
  end

  # The nearest wrong cartridge: the wake left held, so it plays after the next blank's copies.
  def test_a_wake_left_held_over_a_renamed_pass_is_refused
    arrivals = held_over_rename([:waiting_run, 31_100], [:pass_renamed, 31_200], [:blank, 46_200],
                                [:copies_done, 46_300], [:held_run, 46_350], [:timer_wake, 46_400], [:wait_over, 46_600])

    assert_match(/wake 1.*ran past/, order_of(arrivals, [29_900, 60_000]).difference([29_800]))
  end

  # The publish plays the wake, and none of the game's own code may have run before it does.
  def test_a_wake_held_over_a_renamed_pass_and_played_after_the_games_own_code_is_refused
    arrivals = held_over_rename([:clip_call, 31_050], [:waiting_run, 31_100], [:timer_wake, 31_150],
                                [:pass_renamed, 31_200], [:blank, 46_200], [:copies_done, 46_300], [:wait_over, 46_600])

    assert_match(/wake 1.*game's own code/, order_of(arrivals, [29_900, 60_000]).difference([29_800]))
  end

  # A renamed pass ends on its second blank (46_200), so a wake held after that one is the next
  # pass's, as after the end of any pass.
  private def held_after_renamed_end
    [[:wait_begins, 29_000], [:blank, 30_800], [:pass_renamed, 31_200], [:blank, 46_200], [:wake_decided, 46_500],
     [:wake_held, 46_520], [:copies_done, 48_000], [:held_run, 48_100], [:wait_over, 48_500], [:waiting_run, 48_550],
     [:timer_wake, 48_600]]
  end

  def test_a_wake_held_past_the_end_of_a_renamed_pass_is_played_with_the_next_passs
    assert_nil order_of(held_after_renamed_end, [46_400, 61_000]).difference([46_300])
  end

  # The nearest wrong cartridge: the same play for a wake due before that end.
  def test_a_wake_held_before_the_end_of_a_renamed_pass_is_not_the_next_passs
    order = order_of(held_after_renamed_end, [46_110, 61_000])

    assert_match(/after the game's own code \(wait_over\)/, order.difference([46_100]))
  end

  # The publish can name the pass's end after a blank has begun since the wait did, or since the
  # rename: the pass then ends on the blank after (46_200), and a wake due past that one is the next
  # pass's.
  private def held_after_late_named_end
    [[:wait_begins, 29_000], [:pass_renamed, 29_500], [:blank, 30_800], [:pass_decided, 31_000],
     [:blank, 46_200], [:wake_decided, 46_500], [:wake_held, 46_520], [:copies_done, 48_000], [:held_run, 48_100],
     [:wait_over, 48_500], [:waiting_run, 48_550], [:timer_wake, 48_600]]
  end

  def test_a_wake_held_past_an_end_named_after_a_blank_is_played_with_the_next_passs
    assert_nil order_of(held_after_late_named_end, [46_400, 61_000]).difference([46_300])
  end

  # The nearest wrong cartridge: the same play for a wake due before that end.
  def test_a_wake_held_before_an_end_named_after_a_blank_is_not_the_next_passs
    order = order_of(held_after_late_named_end, [46_110, 61_000])

    assert_match(/after the game's own code \(wait_over\)/, order.difference([46_100]))
  end

  # ...and a wake due before the blank named is this pass's, which may not wait though a blank has
  # come since the rename.
  def test_a_wake_due_before_an_end_named_after_a_blank_is_refused_the_wait
    arrivals = [[:wait_begins, 29_000], [:pass_renamed, 29_500], [:blank, 30_800], [:pass_decided, 31_000],
                [:wake_decided, 40_100], [:wake_waits, 40_120], [:blank, 46_200], [:wait_over, 46_600],
                [:waiting_run, 46_650], [:timer_wake, 46_700]]

    assert_match(/not at the end of its pass/, order_of(arrivals, [40_000, 60_000]).difference([39_900]))
  end

  # A wake held for the copies past its pass's end is moved to the waiting ones with no arrival of
  # its own, and the run that plays it plays too a wake that comes due while it is still to be
  # played.
  private def queued_behind_a_moved_hold(*before_second_play)
    [[:wait_begins, 29_000], [:blank, 30_800], [:pass_renamed, 31_200], [:blank, 46_200], [:wake_decided, 46_500],
     [:wake_held, 46_520], [:copies_done, 48_000], [:held_run, 48_100], [:wait_over, 48_500], [:waiting_run, 48_550],
     [:wake_decided, 48_570], [:wake_waits, 48_580], [:timer_wake, 48_600], *before_second_play, [:timer_wake, 48_800]]
  end

  def test_a_wake_queued_behind_a_hold_moved_to_the_waiting_ones_is_played_by_their_run
    assert_nil order_of(queued_behind_a_moved_hold, [46_400, 48_560, 61_000]).difference([46_300, 48_540])
  end

  # The nearest wrong cartridge: the run ends with it still waiting.
  def test_a_wake_queued_behind_a_moved_hold_and_played_after_the_games_code_is_refused
    order = order_of(queued_behind_a_moved_hold([:call_now, 48_700]), [46_400, 48_560, 61_000])

    assert_match(/wake 2.*after the game's own code \(call_now\)/, order.difference([46_300, 48_540]))
  end

  # A wake held once a run is in progress is held for the copies of the blank to come, and was not
  # moved to that run: a wake that waits behind it waits where no wake waits.
  def test_a_wake_that_waits_behind_a_hold_made_after_the_run_began_is_refused
    arrivals = [[:wait_begins, 29_000], [:blank, 30_800], [:wake_decided, 30_900], [:wake_held, 30_920],
                [:waiting_run, 31_100], [:timer_wake, 31_150], [:pass_renamed, 31_200], [:pass_decided, 31_250],
                [:wake_decided, 45_600], [:wake_held, 45_620],
                [:wake_decided, 46_000], [:wake_waits, 46_020], [:blank, 46_200], [:copies_done, 46_300],
                [:held_run, 46_310], [:timer_wake, 46_350], [:wait_over, 46_600], [:waiting_run, 46_650],
                [:timer_wake, 46_700]]
    order = order_of(arrivals, [30_890, 45_590, 45_990, 61_000])

    assert_match(/wake 3.*not at the end of its pass/, order.difference([30_850, 45_580, 45_980]))
  end

  # A wake that comes due while the waiting ones are being played queues behind them, and the same
  # run of the routine plays it.
  private def queued_behind_a_run(*before_second_play)
    [[:wait_begins, 30_000], [:blank, 30_800], [:wake_decided, 31_000], [:wake_waits, 31_020], [:wait_over, 31_600],
     [:waiting_run, 31_650], [:wake_decided, 31_700], [:wake_waits, 31_710], [:timer_wake, 31_750], *before_second_play,
     [:timer_wake, 32_000]]
  end

  def test_a_wake_queued_behind_the_waiting_ones_is_played_by_the_run_in_progress
    assert_nil order_of(queued_behind_a_run, [30_860, 31_650, 60_000]).difference([30_850, 31_600])
  end

  # The nearest wrong cartridge: the run ends with it still waiting, and it plays after the game's
  # own code.
  def test_a_wake_queued_behind_the_waiting_ones_and_played_after_the_games_code_is_refused
    order = order_of(queued_behind_a_run([:call_now, 31_900]), [30_860, 31_650, 60_000])

    assert_match(/wake 2.*after the game's own code \(call_now\)/, order.difference([30_850, 31_600]))
  end

  # A run that was over before the game's code is not in progress: a wake queued behind another
  # after it is played by the next one.
  def test_a_wake_queued_after_an_earlier_passs_run_is_played_by_the_next
    arrivals = [[:waiting_run, 29_000], [:wait_begins, 30_000], [:blank, 30_800], [:wake_decided, 31_000], [:wake_waits, 31_020],
                [:wake_decided, 31_100], [:wake_waits, 31_120], [:wait_over, 31_600], [:waiting_run, 31_650],
                [:timer_wake, 31_750], [:timer_wake, 31_800]]

    assert_nil order_of(arrivals, [30_860, 31_050, 60_000]).difference([30_850, 31_000])
  end

  # A publish that ran past the blank it named ends the pass a blank later, and plays the wakes that
  # waited for the first. From there a wake waits for the blank after the one the publish ran past
  # (here at 46_200), as it did before for the first.
  private def renamed_pass_then(wake_at)
    [[:wait_begins, 30_000], [:blank, 30_800], [:wake_decided, 31_000], [:wake_waits, 31_020], [:waiting_run, 31_100],
     [:timer_wake, 31_150], [:pass_renamed, 31_200], [:wake_decided, wake_at], [:wake_waits, wake_at + 20],
     [:blank, 46_210], [:wait_over, 46_600], [:waiting_run, 46_650], [:timer_wake, 46_700]]
  end

  def test_a_wake_due_past_the_new_end_of_a_renamed_pass_may_wait_for_the_pass
    assert_nil order_of(renamed_pass_then(46_250), [30_860, 46_220, 60_000]).difference([30_850, 46_210])
  end

  # The blank the pass now ends on (46_200) is still of the pass, as the one it ran past was.
  def test_a_wake_due_on_the_new_end_of_a_renamed_pass_is_refused_the_wait
    order = order_of(renamed_pass_then(46_250), [30_860, 46_230, 60_000])

    assert_match(/wake 2.*not at the end of its pass/, order.difference([30_850, 46_200]))
  end

  # The nearest wrong cartridge: the old end kept, so a wake of the frame the pass now spans waits.
  def test_a_wake_made_to_wait_before_the_new_end_of_a_renamed_pass_is_refused
    order = order_of(renamed_pass_then(40_000), [30_860, 39_990, 60_000])

    assert_match(/wake 2.*not at the end of its pass/, order.difference([30_850, 39_900]))
  end

  # The blank begins on the screen's rhythm (here at 30_800), and its interrupt can be taken later
  # than a wake that comes due after it: the runtime counts that wake as past the blank.
  def test_a_wake_due_after_a_blank_whose_interrupt_is_not_yet_taken_may_wait_for_the_pass
    arrivals = [[:wait_begins, 30_000], [:wake_decided, 30_900], [:wake_waits, 30_920], [:blank, 30_950], [:wait_over, 31_600],
                [:waiting_run, 31_650], [:timer_wake, 31_700]]

    assert_nil order_of(arrivals, [30_860, 40_000]).difference([30_850])
  end

  # A pass of several frames: the blank after the wait began ended it, and the next blank comes with
  # the pass still running, so a wake held for that blank's copies is the pass's own.
  def test_a_wake_held_for_the_copies_in_a_pass_that_runs_past_the_blank_that_ended_the_wait_is_in_order
    arrivals = [[:wait_begins, 20_000], [:blank, 30_800], [:wait_over, 30_900], [:blank, 46_200], [:wake_decided, 46_250],
                [:wake_held, 46_270], [:copies_done, 46_400], [:held_run, 46_450], [:timer_wake, 46_500]]

    assert_nil order_of(arrivals, [46_200, 56_000]).difference([46_100])
  end

  # A pass whose copies take more than a frame: the blank at 30_800 ends the wait, one wake is
  # held in that blank and the next, due after it, behind the first; the copies go on past the
  # blank at 46_200. Both are played after the copies, the second though it is due after the
  # blank that ended the pass. +copies+ is when they are done, +play+ what follows.
  private def held_past_a_blank(copies:, play: %i[held_run timer_wake timer_wake wait_over], blank: 46_200)
    after = play.each_with_index.map { |kind, at| [kind, copies + 50 + (at * 100)] }
    arrivals = [[:wait_begins, 29_000], [:blank, 30_800], [:wake_decided, 31_000], [:wake_held, 31_020],
                [:wake_decided, 35_200], [:wake_held, 35_250], [:blank, blank], [:copies_done, copies], *after]
    order_of(arrivals.sort_by(&:last), [30_950, 35_100, 70_000]).difference([30_900, 35_000])
  end

  def test_wakes_held_for_copies_that_run_past_a_second_blank_are_played_after_the_copies
    assert_nil held_past_a_blank(copies: 46_400)
  end

  def test_a_wake_due_after_the_blank_played_after_copies_done_before_the_next_blank_is_refused
    assert_match(/held for the next pass, was played by something else/, held_past_a_blank(copies: 36_000))
  end

  def test_copies_done_just_before_the_second_blank_do_not_count_it
    assert_match(/held for the next pass, was played by something else/, held_past_a_blank(copies: 46_190))
  end

  def test_copies_that_run_past_two_more_blanks_are_refused
    assert_match(/held for the next pass, was played by something else/, held_past_a_blank(copies: 61_800))
  end

  def test_a_wake_held_past_a_second_blank_and_played_after_the_wait_is_over_is_refused
    assert_match(/after the game's own code \(wait_over\)/,
                 held_past_a_blank(copies: 46_400, play: %i[wait_over held_run timer_wake timer_wake]))
  end

  # The second wake here is due on the second blank itself, and held once that blank has begun,
  # before the processor has taken its interrupt. +copies+ is when the copies are done.
  private def held_as_a_second_blank_begins(copies:)
    arrivals = [[:wait_begins, 29_000], [:blank, 30_850], [:wake_decided, 31_000], [:wake_held, 31_020],
                [:wake_decided, 46_250], [:wake_held, 46_300], [:blank, 46_400], [:copies_done, copies], [:held_run, copies + 50],
                [:timer_wake, copies + 150], [:timer_wake, copies + 250], [:wait_over, copies + 350]]
    order_of(arrivals.sort_by(&:last), [30_950, 46_220, 90_000]).difference([30_900, 46_200])
  end

  def test_a_wake_held_as_a_second_blank_begins_is_played_after_the_copies_that_run_past_it
    assert_nil held_as_a_second_blank_begins(copies: 46_900)
  end

  def test_copies_that_run_past_a_third_blank_do_not_admit_a_wake_held_as_the_second_begins
    assert_match(/held for the next pass, was played by something else/, held_as_a_second_blank_begins(copies: 61_800))
  end

  # The second wake here is due 200 cycles after the second blank, so it is not one of the pass's
  # wakes, though its copies are still going.
  def test_a_wake_due_after_the_second_blank_and_played_with_the_copies_is_refused
    arrivals = [[:wait_begins, 29_000], [:blank, 30_850], [:wake_decided, 31_000], [:wake_held, 31_020],
                [:wake_decided, 46_450], [:wake_held, 46_500], [:blank, 46_600], [:copies_done, 46_900], [:held_run, 46_950],
                [:timer_wake, 47_050], [:timer_wake, 47_150], [:wait_over, 47_250]]

    assert_match(/held for the next pass, was played by something else/,
                 order_of(arrivals, [30_950, 46_420, 90_000]).difference([30_900, 46_400]))
  end

  # A title screen of tiles and then a game screen that is painted, so the first painted pass
  # has every tile of the screen to copy, more than a frame has time for. A song plays on the
  # timer at the Color's own rate, two wakes a frame, so one is due as the second blank begins.
  private def title_then_play_game
    VBlank.game("TITLE THEN PLAY", consoles: %i[gbc]) do
      screen :bitmap
      enable_sound
      sound_driver
      song(:gameplay) do
        tempo 140
        note :C4, :eighth
        note :E4, :eighth
      end
      state = :title
      scene :title do
        screen :tiled
        image(:dark, "#" => :black) { "########\n" * 8 }
        image(:light, "#" => rgb(2, 2, 2)) { "########\n" * 8 }
        tiles :backdrop, "#" => :dark, "$" => :light
        checks = (0...32).map { |row| (0...32).map { |column| (row + column).even? ? "#" : "$" }.join }
        background :board, tiles: :backdrop, map: checks
        draw_text "TITLE", :center, 40, :white
        state = :playing
      end
      scene :playing do
        clear_screen :black
        8.times { |dash| fill_rect 79, (dash * 20) + 2, 2, 12, :gray }
        play_song :gameplay
      end
      game_loop do
        case state
        when :title then call :title
        when :playing then call :playing
        end
      end
    end
  end

  def test_a_game_whose_first_painted_screen_is_copied_past_a_second_blank_enters_each_wake_by_its_raise
    run = played(title_then_play_game.program(console: :gbc), frames: 30)

    assert_includes run.sound_arrivals.map(&:kind), :wake_held
  end

  # A wake held behind one still being played after the copies, and due after the pass's blank,
  # waits for the next pass: its own copies are made already, and those of the next pass, a blank
  # later, do not make it a wake of this one.
  def test_a_wake_held_after_the_waits_copies_is_not_admitted_by_the_next_passs_copies
    arrivals = [[:wait_begins, 29_000], [:wake_decided, 30_000], [:wake_held, 30_020], [:blank, 30_800], [:copies_done, 31_000],
                [:held_run, 31_050], [:wake_decided, 31_100], [:wake_held, 31_120], [:timer_wake, 31_200], [:wait_over, 31_400],
                [:waiting_run, 31_500], [:timer_wake, 31_600], [:wait_begins, 40_000], [:blank, 46_200], [:copies_done, 46_400]]

    assert_nil order_of(arrivals, [29_900, 31_050, 70_000]).difference([29_800, 31_000])
  end

  def test_a_wake_held_for_the_pass_and_played_after_a_new_wait_began_is_refused
    arrivals = [[:wait_begins, 30_000], [:blank, 30_800], [:wake_decided, 31_500], [:wake_waits, 31_520], [:wait_over, 31_600],
                [:wait_begins, 31_650], [:waiting_run, 31_700], [:timer_wake, 31_750]]

    assert_match(/after the game's own code \(wait_begins\)/, order_of(arrivals, [31_400, 40_000]).difference([31_300]))
  end

  # Two wakes held for the copies, and the routine that plays them plays one and goes on: the other
  # is lost, though the copies are done and the game has gone on to its next pass.
  def test_a_held_wake_that_is_never_played_after_the_copies_is_refused
    arrivals = [[:wait_begins, 29_000], [:wake_decided, 30_000], [:wake_held, 30_020], [:wake_decided, 30_100], [:wake_held, 30_120],
                [:blank, 30_800], [:copies_done, 30_900], [:held_run, 30_950], [:timer_wake, 31_000], [:wait_over, 31_100]]

    assert_match(/wake 2.*never played/, order_of(arrivals, [29_900, 30_050, 60_000]).difference([29_800, 29_950]))
  end

  def test_a_wake_made_to_wait_that_is_never_played_after_the_wait_is_over_is_refused
    arrivals = [[:wait_begins, 30_000], [:blank, 30_800], [:wake_decided, 31_500], [:wake_waits, 31_520], [:wait_over, 31_600],
                [:waiting_run, 31_650], [:wait_begins, 31_700]]

    assert_match(/wake 1.*never played/, order_of(arrivals, [31_400, 60_000]).difference([31_300]))
  end

  # A wake held when the run ends before the copies are made is not lost: it is still to be played.
  def test_a_held_wake_the_run_ended_before_the_copies_of_is_in_order
    arrivals = [[:wait_begins, 29_000], [:wake_decided, 30_000], [:wake_held, 30_020]]

    assert_nil order_of(arrivals, [29_900, 60_000]).difference([29_800])
  end

  # A wake due exactly on the blank that ends the pass is the pass's own, as a driver in the blank's
  # interrupt hears what the pass sent: it is played with the held wakes after the copies, before
  # the game's next pass is taken up, so the pass's sound log holds it.
  private def wake_on_the_blank_held_in_the_blank
    [[:wait_begins, 29_000], [:blank, 30_800], [:wake_decided, 30_850], [:wake_held, 30_860], [:copies_done, 30_900],
     [:held_run, 30_950], [:timer_wake, 31_000], [:wait_over, 31_100]]
  end

  def test_a_wake_due_exactly_on_the_blank_is_the_passs_own
    assert_nil order_of(wake_on_the_blank_held_in_the_blank, [30_800, 40_000]).difference([30_800])
  end

  # The nearest wrong cartridge: the wake due on the blank is left for the next pass, played as
  # the wait is over, after the pass's log is read.
  def test_a_wake_due_exactly_on_the_blank_that_waits_for_the_next_pass_is_refused
    arrivals = [[:wait_begins, 29_000], [:blank, 30_800], [:wake_decided, 30_850], [:wake_held, 30_860], [:copies_done, 30_900],
                [:wait_over, 31_000], [:waiting_run, 31_050], [:timer_wake, 31_100]]

    assert_match(/was played by something else than the routine that plays held wakes/,
                 order_of(arrivals, [30_800, 40_000]).difference([30_800]))
  end

  # ...and nor is it left to the next pass with the routine that plays the waiting wakes.
  def test_a_wake_due_exactly_on_the_blank_marked_to_wait_for_the_next_pass_is_refused
    arrivals = [[:wait_begins, 29_000], [:blank, 30_800], [:copies_done, 30_900], [:wake_decided, 30_920], [:wake_waits, 30_930],
                [:wait_over, 31_000], [:waiting_run, 31_050], [:timer_wake, 31_100]]

    assert_match(/not at the end of its pass/, order_of(arrivals, [30_800, 40_000]).difference([30_800]))
  end

  def test_a_wake_due_exactly_on_the_second_blank_of_a_long_wait_marked_to_wait_is_refused
    arrivals = [[:wait_begins, 30_000], [:blank, 30_800], [:blank, 46_200], [:wake_decided, 46_300], [:wake_waits, 46_320],
                [:wait_over, 46_500], [:waiting_run, 46_550], [:timer_wake, 46_600]]

    assert_match(/not at the end of its pass/, order_of(arrivals, [46_200, 60_000]).difference([46_200]))
  end

  # The hold's window is the blank before the held wakes are played. A wake decided after they were
  # played, with the copies done, is played at once and never held: a hold there is the runtime
  # running a wake after the pass's copies are done, and it is refused.
  def test_a_wake_held_after_the_held_wakes_were_played_is_refused
    arrivals = [[:wait_begins, 29_000], [:blank, 30_800], [:copies_done, 30_900], [:held_run, 30_950],
                [:wake_decided, 31_000], [:wake_held, 31_020], [:wait_over, 31_100]]

    assert_match(/held for the blank's copies .* lines before the blank, where the runtime holds from 10/,
                 order_of(arrivals, [30_900, 40_000]).difference([30_800]))
  end

  # ...and a wake decided between the copies' end and the held wakes' play is still the blank's
  # to hold: the flag that stops a hold is set by the routine that plays them.
  def test_a_wake_held_between_the_copies_and_the_held_wakes_play_is_in_order
    arrivals = [[:wait_begins, 29_000], [:blank, 30_800], [:copies_done, 30_900], [:wake_decided, 30_920],
                [:wake_held, 30_930], [:held_run, 30_950], [:timer_wake, 31_000], [:wait_over, 31_100]]

    assert_nil order_of(arrivals, [30_800, 40_000]).difference([30_800])
  end

  def test_a_wake_never_decided_with_two_raises_gone_by_is_refused
    arrivals = [[:wake_decided, 1_100], [:timer_wake, 1_150]]

    assert_match(/wake 2.*never decided/, order_of(arrivals, [1_000, 2_000, 3_000, 4_000]).difference([900, 1_500]))
  end

  def test_a_timer_that_raised_nothing_is_refused
    assert_match(/raised no interrupt/, order_of([[:wake_decided, 1_100], [:timer_wake, 1_150]], []).difference([900]))
  end

  def test_records_the_emulator_dropped_are_refused
    assert_match(/dropped 3 records/, order_of([], [1_000, 2_000], records_missed: 3).difference([900]))
  end

  # A recording takes the timer, and the wakes come from the display's line match: a wake is due at
  # the start of the first line at or after its moment, and a wake decided a frame after that is
  # late.
  def test_a_wake_decided_on_its_line_in_a_game_with_a_recording_is_in_order
    arrivals = [[:wake_decided, 1_020], [:timer_wake, 1_050]]

    assert_nil order_of(arrivals, [], by_raises: false, frame_start: 400).difference([920])
  end

  def test_a_wake_decided_a_frame_after_its_line_in_a_game_with_a_recording_is_refused
    arrivals = [[:wake_decided, 16_500], [:timer_wake, 16_550]]

    assert_match(/after its line/, order_of(arrivals, [], by_raises: false, frame_start: 400).difference([920]))
  end

  def test_a_wake_decided_before_its_line_in_a_game_with_a_recording_is_refused
    arrivals = [[:wake_decided, 700], [:timer_wake, 750]]

    assert_match(/before its line/, order_of(arrivals, [], by_raises: false, frame_start: 400).difference([920]))
  end

  # The runtime sends a wake to the ones waiting for the pass where one waits, and never holds it.
  def test_a_wake_held_for_the_copies_behind_one_waiting_for_the_pass_is_refused
    arrivals = [[:wait_begins, 30_000], [:blank, 30_800], [:wake_decided, 31_500], [:wake_waits, 31_520], [:wake_decided, 31_600],
                [:wake_held, 31_620], [:wait_over, 31_700], [:waiting_run, 31_750], [:timer_wake, 31_800], [:timer_wake, 31_850]]

    assert_match(/held for the blank's copies.*while a wake waits/, order_of(arrivals, [31_400, 31_700, 70_000]).difference([31_300, 31_350]))
  end
end
