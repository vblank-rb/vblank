# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "ractor_workers"
require "delegate"
require "ps1_pass_work"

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
    assert_nil difference(arrivals, { 1 => WakeAt.new(line: 5, frame: 1, on_blank: false) })
  end

  def test_a_wake_that_a_look_could_serve_and_the_next_one_did_is_late
    arrivals = start + [arrival(:look, 5), arrival(:look, 6), arrival(:wake), arrival(:wake_returns)]
    message = difference(arrivals, { 1 => WakeAt.new(line: 5, frame: 1, on_blank: false) })
    assert_match(/wake 1, at line 5 of the clock, in frame 1 was due at a look at line 5/, message)
  end

  def test_a_wake_entered_at_a_look_before_its_line_is_early
    arrivals = start + [arrival(:look, 4), arrival(:wake), arrival(:wake_returns)]
    assert_match(/entered by a look at line 4 of the clock, before its line/, difference(arrivals, { 1 => WakeAt.new(line: 5, frame: 1, on_blank: false) }))
  end

  def test_a_wake_entered_before_the_blank_of_its_frame_has_had_its_wake_is_played_too_soon
    arrivals = start + [arrival(:look, 300), arrival(:wake), arrival(:wake_returns)]
    assert_match(/while only 1 blanks were served, before the blank that starts frame 2/,
                 difference(arrivals, { 1 => WakeAt.new(line: 300, frame: 2, on_blank: false) }))
  end

  # A wake exactly on a blank is ahead of that blank's work: entered before it, and late after.
  def test_a_wake_on_the_blank_is_entered_before_that_blanks_work
    on_blank = { 1 => WakeAt.new(line: 263, frame: 2, on_blank: true) }
    irq = arrival(:blank_irq, 0, 1)
    before_work = [irq, arrival(:look, 263), arrival(:wake), arrival(:wake_returns), arrival(:blank_wake)]
    assert_nil difference(start + before_work, on_blank)

    after = start + [irq, arrival(:look, 260), arrival(:blank_wake), arrival(:look, 263), arrival(:wake), arrival(:wake_returns)]
    assert_match(/exactly on the blank of frame 2 and was entered after that blank's work/, difference(after, on_blank))
  end

  # The line timer can reach the blank's line before the blank's own interrupt comes. A wake on the
  # blank entered then has not had the blank it is heard by.
  def test_a_wake_on_the_blank_entered_before_that_blanks_interrupt_is_refused
    early = start + [arrival(:timer_irq, 0, 1), arrival(:look, 263), arrival(:wake), arrival(:wake_returns)]
    assert_match(/exactly on the blank of frame 2 and was entered before that blank's interrupt came/,
                 difference(early, { 1 => WakeAt.new(line: 263, frame: 2, on_blank: true) }))
  end

  def test_a_wake_held_for_its_blank_is_entered_at_the_first_look_after_that_blank
    arrivals = start + [arrival(:look, 300), arrival(:blank_wake), arrival(:look, 300), arrival(:wake), arrival(:wake_returns)]
    assert_nil difference(arrivals, { 1 => WakeAt.new(line: 300, frame: 2, on_blank: false) })
  end

  def test_a_wake_held_past_the_look_after_its_blank_is_late
    arrivals = start + [arrival(:blank_wake), arrival(:look, 300), arrival(:look, 301), arrival(:wake), arrival(:wake_returns)]
    assert_match(/was due at a look at line 300/, difference(arrivals, { 1 => WakeAt.new(line: 300, frame: 2, on_blank: false) }))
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

  def moments(arrivals) = PS1::WakeMoments.new(arrivals, nil, [], 1)

  def timed(kind, cycle, *words) = Arrival.new(kind: kind, cycle: cycle, words: words)

  def test_a_voice_started_inside_a_wake_is_in_its_place
    arrivals = [timed(:wake, 100), timed(:wake_returns, 200)]
    assert_nil moments(arrivals).key_write_difference([[PS1::WakeMoments::KEY_REGISTERS.first, 1, 150]])
  end

  def test_a_voice_started_between_wakes_is_refused
    arrivals = [timed(:wake, 100), timed(:wake_returns, 200), timed(:wake, 300), timed(:wake_returns, 400)]
    assert_match(/started or let go at clock 250/, moments(arrivals).key_write_difference([[PS1::WakeMoments::KEY_REGISTERS.first, 1, 250]]))
  end

  def test_a_blank_found_waiting_while_the_pass_is_not_ending_must_be_served_before_the_next_interrupt
    left = [timed(:blank_irq, 10, 0, 1), timed(:blank_serving, 20, 0), timed(:blank_wake, 30), timed(:blank_irq, 40, 0, 1)]
    assert_nil moments(left).deferral_difference
    batched = [timed(:blank_irq, 10, 0, 1), timed(:blank_serving, 20, 0), timed(:timer_irq, 40, 0, 1), timed(:blank_wake, 50)]
    assert_match(/left it to the wait/, moments(batched).deferral_difference)
  end

  def test_a_blank_found_waiting_while_the_pass_is_ending_may_be_left_to_the_wait
    ending = [timed(:blank_irq, 10, 0, 1), timed(:blank_serving, 20, 1), timed(:blank_irq, 40, 0, 1)]
    assert_nil moments(ending).deferral_difference
  end

  KEY_ON = PS1::WakeMoments::KEY_REGISTERS.first
  KEY_OFF = PS1::WakeMoments::KEY_REGISTERS.last - 2

  def key_entries(meant, writes) = moments([timed(:wake, 100), timed(:wake_returns, 200)]).key_entry_difference({ 1 => meant }, writes)

  def test_a_voice_let_go_in_its_wake_is_in_order
    assert_nil key_entries([[:silence, [0, 0, 0, 1]]], [[KEY_OFF, 0b1000, 150]])
  end

  def test_a_voice_let_go_after_its_wake_is_refused
    assert_match(/let go voices 1000, and the writes to the sound chip inside the wake let go 0000/,
                 key_entries([[:silence, [0, 0, 0, 1]]], [[KEY_OFF, 0b1000, 250]]))
  end

  def test_a_voice_let_go_and_started_again_in_one_wake_is_written_as_started
    meant = [[:key_off, 1], [:key_on, 1]]
    assert_nil key_entries(meant, [[KEY_ON, 0b10, 150]])
    assert_match(/start voices 0010, and .* start 0000/, key_entries(meant, [[KEY_OFF, 0b10, 150]]))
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
      sound_driver(**driver)
      music = songs :music, [tune]
      count = 0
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

  # Answers the blank some screen lines late, as a game's long stretch with interrupts off does.
  class AnsweredLate < SimpleDelegator
    def label(name)
      __getobj__.label(name)
      return unless name == "rt_sound_blank"

      __getobj__.li(:t8, 8_000)
      __getobj__.label("answered_late")
      __getobj__.addiu(:t8, :t8, -1)
      __getobj__.bne(:t8, :zero, "answered_late")
    end
  end

  # Sets the line timer's target a number of lines off from the wake's line, as the runtime writes
  # it.
  class TargetShifted < SimpleDelegator
    def initialize(asm, by)
      super(asm)
      @by = by
    end

    def sh(rt, imm, base)
      if imm == (VBlank::Console::PS1Hardware::TIMER1_TARGET & 0xFFFF)
        __getobj__.addiu(:t0, :t0, @by)
        __getobj__.andi(:t0, :t0, 0xFFFF)
      end
      __getobj__.sh(rt, imm, base)
    end
  end

  # Starts the wake clock a number of lines off from the blank it is at: the count it takes as its
  # nought a number of lines more than the timer's, where the blank's interrupt read it, so the
  # clock runs that many lines behind the timer's own count and its wakes come early.
  class NoughtOff < SimpleDelegator
    def initialize(asm, by)
      super(asm)
      @by = by
      @read_blank_line = false
    end

    def lw(rt, imm, base)
      __getobj__.lw(rt, imm, base)
      if rt == :t0 && !@seen
        @seen = true
        @read_blank_line = true
      end
    end

    def sw(rt, imm, base)
      if rt == :t0 && @read_blank_line
        __getobj__.addiu(:t0, :t0, @by)
        @read_blank_line = false
      end
      __getobj__.sw(rt, imm, base)
    end
  end

  # Serves each blank's wake from the game's wait whatever the pass is doing, as if the pass were
  # always ending.
  class BlankWakesAtTheWait < SimpleDelegator
    def bne(rs, rt, label)
      return __getobj__.b(label) if [rs, rt, label] == [:t1, :zero, "rt_sound_blank_run"]

      __getobj__.bne(rs, rt, label)
    end
  end

  # A game on a 120 a second driver whose every pass is a loop of work as long as +turns+ say, with
  # its song playing.
  private def long_pass_game(turns)
    tune = Game.tune
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval do
      sound_driver(interrupts_per_second: 120)
      music = songs :music, [tune]
      count = 0
      total = 0
      func(:work) { repeat(turns) { total = total + 3 } }
      game_loop do
        music.play 0 if count == 1
        count = count + 1
        call :work
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  # Turns that make a pass about two frames and a half long: its end 100 to 160 lines into the
  # second frame after the blank it began before, as the pass's measure (PS1PassWork) counts, so it
  # takes three blanks.
  private def long_pass_turns = PS1PassWork.turns_ending_within((263 + 100)..(263 + 160))

  private def played_with(owner, name, wrapper, program, frames: 40)
    message = nil
    while_swapped(owner, name, wrapper) { message = disagreement_of(program, frames: frames) }
    message
  end

  def test_a_cartridge_with_a_pass_of_two_frames_and_a_half_is_in_order
    played(long_pass_game(long_pass_turns), frames: 40)
  end

  def test_a_cartridge_at_a_wake_rate_of_480_a_second_is_in_order
    played(game({ interrupts_per_second: 480 }), frames: 30)
  end

  # Writes made before the program's first instruction are the BIOS's and are left out
  # (SoundClock#spu_writes). One the program makes as it starts is its own.
  def test_a_cartridge_that_lets_a_voice_go_as_it_starts_is_refused
    stray = lambda do |asm, h|
      __real_emit_sound_quiet(asm, h)
      asm.sh(:zero, 0x1F80_1D8C & 0xFFFF, :s1) # key off, voices 0 to 15
    end
    assert_match(/outside every wake/, played_with(Runtime::Boot, :emit_sound_quiet, stray, game({ interrupts_per_second: 120 })))
  end

  def test_a_run_whose_clock_never_sees_the_program_start_cannot_answer
    unseen = ->(code, place, **kept) { __real_new(code, place, **kept, first_instructions: [0, 0]) }
    while_swapped(PS1::SoundClock, :new, unseen) do
      assert_raises(VBlank::IR::Backends::RunComparison::CannotAnswer) do
        PS1::CheckedRun.new.run(game({ interrupts_per_second: 120 }), frames: 10)
      end
    end
  end

  def test_a_cartridge_whose_timer_target_is_a_line_late_is_refused
    late = ->(asm, at, plan) { __real_emit_step(TargetShifted.new(asm, 1), at, plan) }
    assert_match(/raised no interrupt at that line/, played_with(Runtime::DriverTimer, :emit_step, late, game({ interrupts_per_second: 120 })))
  end

  def test_a_cartridge_whose_timer_target_is_eight_lines_late_is_refused
    late = ->(asm, at, plan) { __real_emit_step(TargetShifted.new(asm, 8), at, plan) }
    assert_match(/raised no interrupt at that line/, played_with(Runtime::DriverTimer, :emit_step, late, game({ interrupts_per_second: 120 })))
  end

  def test_a_cartridge_whose_timer_target_is_never_reached_is_refused
    never = ->(asm, at, plan) { __real_emit_step(TargetShifted.new(asm, -1), at, plan) }
    assert_match(/raised no interrupt at that line/, played_with(Runtime::DriverTimer, :emit_step, never, game({ interrupts_per_second: 600 }), frames: 30))
  end

  def test_a_cartridge_whose_wake_clock_starts_twenty_lines_off_is_refused
    off = ->(asm, at, plan, **how) { __real_emit_start(NoughtOff.new(asm, 20), at, plan, **how) }
    assert_match(/was entered at clock \d+, before its line began/, played_with(Runtime::DriverTimer, :emit_start, off, game({ interrupts_per_second: 120 })))
  end

  def test_a_cartridge_that_leaves_every_blank_of_a_long_pass_to_the_wait_is_refused
    left = ->(asm, at) { __real_emit_timer_blank(BlankWakesAtTheWait.new(asm), at) }
    message = played_with(Runtime::SoundClock, :emit_timer_blank, left, long_pass_game(long_pass_turns))
    assert_match(/found a blank waiting for its wake with the pass not ending, and left it to the wait/, message)
  end

  def test_a_cartridge_whose_wake_writes_its_voices_to_the_chip_at_the_wait_is_refused
    unkeyed = lambda do |asm, at, memory, plan, songs:, effects:, level:|
      __real_emit_wake(Without.new(asm, "rt_timer_wake_song_done", "rt_sound_keys"), at, memory, plan, songs: songs, effects: effects, level: level)
    end
    message = played_with(Runtime::DriverTimer, :emit_wake, unkeyed, game({ interrupts_per_second: 120 }))
    assert_match(/logged entries that start voices .* the rest are written outside it/, message)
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
    batched = lambda do |asm, at, **settings|
      __real_emit_interrupt(Without.new(asm, "rt_interrupt_timer_wakes", "rt_sound_blank"), at, **settings)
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

  # The wakes come a few lines after each blank, and the blank is answered later than that, so
  # a wake of the blank's frame is due when its work is done: taking it first is one blank ahead.
  def test_a_cartridge_that_serves_a_wake_before_the_blank_that_starts_its_frame_is_refused
    late = ->(asm, at) { __real_emit_timer_blank(AnsweredLate.new(asm), at) }
    while_swapped(Runtime::SoundClock, :emit_timer_blank, late) { played(game(wake_after_the_blank(5))) }

    ahead = ->(asm, at) { __real_emit_timer_blank(OneBlankAhead.new(AnsweredLate.new(asm)), at) }
    message = nil
    while_swapped(Runtime::SoundClock, :emit_timer_blank, ahead) { message = disagreement_of(game(wake_after_the_blank(5))) }
    assert_match(/was entered while only \d+ blanks were served, before the blank that starts frame \d+/, message)
  end
end
