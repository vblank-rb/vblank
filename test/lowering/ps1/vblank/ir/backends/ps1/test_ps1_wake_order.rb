# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "ractor_workers"
require "delegate"

# Each wake of a PlayStation program's sound driver timer held to the order the program's routines
# were
# reached in (PS1::WakeOrder), by the checked run (PS1::CheckedRun): once on arrivals written by
# hand, to
# show each way a wake can go wrong is told, and once on cartridges built with the runtime made
# wrong in
# the nearest way.
class TestPS1WakeOrder < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands methods of the runtime in for others while it builds

  PS1 = VBlank::IR::Backends::PS1
  Runtime = PS1::Runtime
  Arrival = PS1::SoundClock::Arrival
  WakeAt = PS1::WakeOrder::WakeAt
  Game = SoundMomentsGame

  # --- arrivals written by hand ---

  def arrival(kind, *words) = Arrival.new(kind: kind, cycle: 0, words: words)

  # The first pass took one blank, whose wake has been played.
  def start = [arrival(:clock_starts, 1), arrival(:blank_wake)]

  def wake_with(*entries) = [arrival(:look, 5), arrival(:wake), *entries, arrival(:wake_returns)]

  def difference(arrivals, wakes) = PS1::WakeOrder.new(arrivals).wake_order_difference(wakes)

  def test_a_wake_entered_at_the_first_look_at_its_line_is_in_order
    arrivals = start + [arrival(:look, 3), arrival(:look, 5), arrival(:wake), arrival(:wake_returns)]
    assert_nil difference(arrivals, { 1 => WakeAt.new(line: 5, frame: 1) })
  end

  def test_a_wake_that_a_look_could_serve_and_the_next_one_did_is_late
    arrivals = start + [arrival(:look, 5), arrival(:look, 6), arrival(:wake), arrival(:wake_returns)]
    message = difference(arrivals, { 1 => WakeAt.new(line: 5, frame: 1) })
    assert_match(/wake 1, at line 5 of the clock, in frame 1 was due at a look at line 5/, message)
  end

  def test_a_wake_entered_at_a_look_before_its_line_is_early
    arrivals = start + [arrival(:look, 4), arrival(:wake), arrival(:wake_returns)]
    assert_match(/entered by a look at line 4 of the clock, before its line/, difference(arrivals, { 1 => WakeAt.new(line: 5, frame: 1) }))
  end

  def test_a_wake_entered_before_the_blank_of_its_frame_has_had_its_wake_is_played_too_soon
    arrivals = start + [arrival(:look, 300), arrival(:wake), arrival(:wake_returns)]
    assert_match(/while only 1 blanks were served, before the blank that starts frame 2/,
                 difference(arrivals, { 1 => WakeAt.new(line: 300, frame: 2) }))
  end

  def test_a_wake_held_for_its_blank_is_entered_at_the_first_look_after_that_blank
    arrivals = start + [arrival(:look, 300), arrival(:blank_wake), arrival(:look, 300), arrival(:wake), arrival(:wake_returns)]
    assert_nil difference(arrivals, { 1 => WakeAt.new(line: 300, frame: 2) })
  end

  def test_a_wake_held_past_the_look_after_its_blank_is_late
    arrivals = start + [arrival(:blank_wake), arrival(:look, 300), arrival(:look, 301), arrival(:wake), arrival(:wake_returns)]
    assert_match(/was due at a look at line 300/, difference(arrivals, { 1 => WakeAt.new(line: 300, frame: 2) }))
  end

  def test_an_interrupt_that_leaves_its_wakes_to_the_wait_is_a_wake_batched_there
    arrivals = start + [arrival(:timer_irq, 0, 1), arrival(:blank_irq, 0, 1)]
    assert_match(/line timer's interrupt came with the clock going and the player free, and did not look/, difference(arrivals, {}))
  end

  def test_an_interrupt_while_the_game_has_the_player_need_not_look
    arrivals = start + [arrival(:timer_irq, 1, 1), arrival(:blank_irq, 0, 1), arrival(:look, 0)]
    assert_nil difference(arrivals, {})
  end

  def test_a_wake_entered_with_no_look_before_it_is_refused
    assert_match(/no look at the wake clock before it/, difference(start + [arrival(:wake)], {}))
  end

  def test_the_entries_of_a_wake_are_those_logged_between_its_arrival_and_its_return
    order = PS1::WakeOrder.new(start + [arrival(:entry)] + wake_with(arrival(:entry), arrival(:entry)) + [arrival(:entry)])
    assert_equal [1, 2], order.entry_ordinals(1)
    assert_equal 4, order.entry_count
  end

  # --- cartridges ---

  # A driver that wakes once a frame, +lines+ screen lines after each blank.
  private def wake_after_the_blank(lines)
    console = VBlank::Console.described(:ps1)
    first = ((2 * console.cycles_a_frame) + (lines * console.cycles_a_line)) / console.cycles_a_second
    { interrupts_per_second: Rational(console.cycles_a_second, console.cycles_a_frame), first_wake_at: first }
  end

  private def game(driver)
    tune = Game.tune
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval do
      enable_sound
      sound_driver(**driver)
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 1
        count = count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  private def played(program, frames: 40) = PS1::CheckedRun.new.run(program, frames: frames)

  private def disagreement_of(program, frames: 40)
    assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) { played(program, frames: frames) }.message
  end

  # Drops the call that makes one thing of the runtime happen.
  class Without < SimpleDelegator
    def initialize(asm, after_label, routine)
      super(asm)
      @after_label = after_label
      @routine = routine
      @last_label = nil
    end

    def label(name)
      @last_label = name
      __getobj__.label(name)
    end

    def jal(name, &)
      return if name == @routine && @last_label == @after_label

      __getobj__.jal(name, &)
    end
  end

  # Adds one to a wake's line as the runtime works out when it is due: a wake one line late.
  class OneLineLate < SimpleDelegator
    def addu(rd, rs, rt)
      __getobj__.addu(rd, rs, rt)
      __getobj__.addiu(:t3, :t3, 1) if [rd, rs, rt] == %i[t3 t3 t0]
    end
  end

  # Lets the blank wake that the timer's wakes of a frame wait for come one blank later than it
  # should.
  class OneBlankAhead < SimpleDelegator
    def addiu(rt, rs, immediate)
      __getobj__.addiu(rt, rs, immediate)
      __getobj__.addiu(rt, rs, immediate) if [rt, rs, immediate] == [:s0, :s0, 1]
    end
  end

  def test_a_cartridge_whose_wakes_come_at_their_lines_is_in_order
    played(game({ interrupts_per_second: 120 }))
  end

  def test_a_cartridge_at_a_high_timer_rate_is_in_order
    played(game({ interrupts_per_second: 600 }), frames: 30)
  end

  def test_a_cartridge_with_wakes_just_after_each_blank_is_in_order
    played(game(wake_after_the_blank(0)))
  end

  def test_a_cartridge_whose_timer_interrupt_leaves_its_wakes_to_the_wait_is_refused
    batched = lambda do |asm, at, counting:, timer:, sound:|
      __real_emit_interrupt(Without.new(asm, "rt_interrupt_timer_wakes", "rt_sound_blank"), at, counting: counting, timer: timer, sound: sound)
    end
    message = nil
    while_swapped(Runtime::Frame, :emit_interrupt, batched) { message = disagreement_of(game({ interrupts_per_second: 120 })) }
    assert_match(/line timer's interrupt came with the clock going and the player free, and did not look/, message)
  end

  def test_a_cartridge_that_serves_each_wake_a_line_late_is_refused
    late = ->(asm, at, label) { __real_emit_due(OneLineLate.new(asm), at, label) }
    message = nil
    while_swapped(Runtime::DriverTimer, :emit_due, late) { message = disagreement_of(game({ interrupts_per_second: 120 })) }
    assert_match(/was due at a look at line \d+ of the clock and not entered by it/, message)
  end

  def test_a_cartridge_that_serves_a_wake_before_the_blank_that_starts_its_frame_is_refused
    ahead = ->(asm, at) { __real_emit_timer_blank(OneBlankAhead.new(asm), at) }
    message = nil
    while_swapped(Runtime::SoundClock, :emit_timer_blank, ahead) { message = disagreement_of(game(wake_after_the_blank(0))) }
    assert_match(/was entered while only \d+ blanks were served, before the blank that starts frame \d+/, message)
  end
end
