# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "ractor_workers"

# The timer chip's counter read together with the interrupt controller's raised flag
# (Runtime::Music.emit_counter_now), at the moment a tick is due. A DOS program on its sound
# driver's timer reads the counter as each retrace begins, to set its wake clock and to count the
# frames a pass took. DOSBox shows IRQ 0 raised a few counts before the counter reloads, so a read
# just before a tick finds the flag up and the count still small. The game is built with the
# timer's start put off by a busy loop, so that a tick falls just after the retrace's read, on
# every frame: the loop's turns are worked out from the run itself (the tick's place against the
# retrace, and the cycles a turn takes), never written down.
class TestDOSTimerCounterRead < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands a method of the runtime in for another while it builds

  DOS = VBlank::IR::Backends::DOS
  Runtime = DOS::Runtime

  # Cycles after the retrace a tick is raised at, as the emulator records the raise. DOSBox shows
  # the interrupt raised some way ahead of that, so a tick this far after the retrace is shown
  # raised as the counter is read, with the counter yet to reload...
  AFTER_THE_READ = 100
  # ...and one this far after it is shown raised while the program polls for the retrace, and is
  # taken before the program sees the retrace and reads the counter.
  BEFORE_THE_READ = 40
  # And one this far after it is raised while the pass's close holds interrupts off, playing the
  # wakes of the frame just ended.
  DURING_THE_CLOSE = 360
  # And one this far after it is raised just after the close, as the pass is let go by the reader
  # that held it.
  AFTER_THE_CLOSE = 400
  # And one this far before it, served before the retrace: the counter is read near the same count
  # a reload whose interrupt is held back reads at, and must still be read as served.
  SERVED_BEFORE_THE_RETRACE = -4000

  # The turns of the busy loop the measuring runs take: enough to move the tick by thousands of
  # cycles, far less than a tick apart.
  MEASURING_TURNS = 4_000

  private def game = SoundMomentsGame.program(console: :dos, driver: { interrupts_per_second: 150 }, song_on: { 1 => nil })

  # The game's timer started +turns+ turns of a busy loop later than it is built to start.
  private def with_timer_started_late(turns, &)
    late = lambda do |asm, memory|
      asm.push(:ecx)
      asm.mov(:ecx, turns)
      asm.label("rt_timer_start_put_off")
      asm.dec(:ecx)
      asm.jne("rt_timer_start_put_off")
      asm.pop(:ecx)
      __real_emit_timer_start(asm, memory)
    end
    turns.positive? ? while_swapped(Runtime, :emit_timer_start, late, &) : yield
  end

  # The raises of the game played for a few frames with its timer started +turns+ late.
  private def raises_with_timer_late(turns)
    with_timer_started_late(turns) do
      run = DOS::HeadlessRun.new
      run.run(game, frames: 4)
      run.sound_clock.raises
    end
  end

  # How many cycles after the second retrace of +raises+ its next tick is raised.
  private def tick_after_retrace(raises)
    retrace = raises.select { |raised| raised.kind == :retrace }.map(&:clock)[1]
    raises.find { |raised| raised.kind == :timer && raised.clock >= retrace }.clock - retrace
  end

  # The busy loop's turns that put a tick +after+ cycles after each retrace: putting the start off
  # moves every tick later by the same cycles.
  private def turns_for_tick_after_retrace(after)
    plain_raises = raises_with_timer_late(0)
    plain = tick_after_retrace(plain_raises)
    cycles_a_turn = Rational(tick_after_retrace(raises_with_timer_late(MEASURING_TURNS)) - plain, MEASURING_TURNS)
    tick_apart = plain_raises.select { |raised| raised.kind == :timer }.map(&:clock).each_cons(2).map { |a, b| b - a }.min
    ((after - plain) % tick_apart / cycles_a_turn).round
  end

  # The game played on the checked run with a tick +after+ cycles after each retrace.
  private def assert_plays_with_tick_after_retrace(after)
    with_timer_started_late(turns_for_tick_after_retrace(after)) do
      run = DOS::CheckedRun.new
      run.run(game, frames: 12)
      raises = run.sound_clock.raises
      apart = raises.select { |raised| raised.kind == :timer }.map(&:clock).each_cons(2).map { |a, b| b - a }.min
      assert_in_delta after % apart, tick_after_retrace(raises), 20, "the tick falls where it was put"
    end
  end

  def test_a_tick_just_after_the_retraces_read_plays_as_the_interpreter_does
    assert_plays_with_tick_after_retrace(AFTER_THE_READ)
  end

  def test_a_tick_between_the_retrace_and_its_read_plays_as_the_interpreter_does
    assert_plays_with_tick_after_retrace(BEFORE_THE_READ)
  end

  def test_a_tick_raised_during_the_pass_close_plays_as_the_interpreter_does
    assert_plays_with_tick_after_retrace(DURING_THE_CLOSE)
  end

  def test_a_tick_raised_as_a_reader_lets_the_pass_go_plays_as_the_interpreter_does
    assert_plays_with_tick_after_retrace(AFTER_THE_CLOSE)
  end

  def test_a_tick_served_before_the_retrace_is_read_as_served
    assert_plays_with_tick_after_retrace(SERVED_BEFORE_THE_RETRACE)
  end

  # A song whose four parts change their notes on every wake, so a tick that plays a wake keeps
  # the processor for longer than half the timer's period.
  private def busy_handler_game
    score = VBlank::Audio::Score
    notes = ->(key) { (0...8).map { |at| score::Note.new(at: at, key: at.even? ? key : :D4, length: 1) } }
    parts = [score::Part.new(notes: notes.call(:C4)), score::Part.new(notes: notes.call(:E4)),
             score::Part.new(plays: :wave, notes: notes.call(:G4)), score::Part.new(plays: :noise, notes: notes.call(:C5))]
    tune = score.new(tempo: 375, ticks_per_beat: 24, length: 8, parts: parts)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :dos))
    builder.instance_eval do
      enable_sound
      sound_driver(interrupts_per_second: 150)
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

  # A handler that runs past a retrace can delay the program's sight of it, which the frames since
  # the last read are rounded through (Runtime::Music.emit_frames_taken_raised_to_retraces_seen).
  # The read can be no later than the retrace lasts, two lines, far less than half a period; a
  # handler that outlasts the retrace makes the wait miss it instead, and the retrace recount takes
  # that frame. Here handlers of more than half a period run across retraces, and the wakes stay on
  # their moments.
  def test_a_timer_handler_longer_than_half_a_period_across_a_retrace_plays_as_the_interpreter_does
    run = DOS::CheckedRun.new
    run.run(busy_handler_game, frames: 40)
    arrivals = run.sound_clock.arrivals
    retraces = run.sound_clock.raises.select { |raised| raised.kind == :retrace }.map(&:clock)
    half_period = Rational(Runtime.timer_count(DOS::Screen.of(busy_handler_game)) * RubyDOSEmulator::Core::CYCLES_A_SECOND,
                           2 * VBlank::Console::DOSHardware::PIT_CLOCK)
    ticks = arrivals.each_index.select { |at| arrivals[at].kind == :tick }
    across = ticks.each_cons(2).count do |from, to|
      ended = arrivals[from...to].select { |arrival| arrival.kind == :wake_returns }.last or next false
      ended.cycle - arrivals[from].cycle > half_period && retraces.any? { |clock| clock.between?(arrivals[from].cycle, ended.cycle) }
    end
    assert_operator across, :>, 0, "a handler of more than half a period ran across a retrace"
  end

  # The message of the refusal of the game with a tick AFTER_THE_READ, built with +method+ of
  # Runtime::Music stood in for by +stand_in+.
  private def refusal_with_tick_after_the_read(method, stand_in)
    turns = turns_for_tick_after_retrace(AFTER_THE_READ)
    while_swapped(Runtime::Music, method, stand_in) do
      with_timer_started_late(turns) do
        assert_raises(VBlank::IR::Backends::RunComparison::Disagreement, VBlank::IR::Backends::RunComparison::CannotAnswer) do
          DOS::CheckedRun.new.run(game, frames: 12)
        end.message
      end
    end
  end

  # The runtime as it was: a period taken off whenever the interrupt shows raised, whatever the
  # count. That read alone once made the frames a pass took come out wrong, and the pass's close
  # played a run of frames' wakes at once; with a reload held back counted, the clock it sets is
  # a tick behind, and a wake comes a tick late.
  def test_a_raised_interrupt_read_without_its_count_is_refused
    whatever_the_count = lambda do |asm, period, latched: nil|
      h = VBlank::Console::DOSHardware
      asm.mov(:al, 0)
      asm.label(latched) if latched
      asm.out_byte(h::PIT_COMMAND)
      asm.in_byte(h::PIT_COUNTER_0)
      asm.mov(:cl, :al)
      asm.in_byte(h::PIT_COUNTER_0)
      asm.mov(:ah, :al)
      asm.mov(:al, :cl)
      asm.movzx(:eax, :ax)
      asm.push(:eax)
      asm.mov(:al, h::PIC_READ_RAISED)
      asm.out_byte(h::INTERRUPT_CONTROLLER)
      asm.in_byte(h::INTERRUPT_CONTROLLER)
      asm.test(:al, 1)
      asm.pop(:eax)
      served = "rt_music_counter_served_#{asm.here}"
      asm.je(served)
      asm.sub(:eax, period)
      asm.label(served)
    end
    assert_match(/after the next interrupt was taken/, refusal_with_tick_after_the_read(:emit_counter_now, whatever_the_count))
  end

  # The runtime as it was: the clock set from the read alone, as if no tick were served between the
  # read and the pass's close, so a tick raised just after the read leaves the clock a tick behind.
  def test_a_clock_set_without_the_ticks_served_since_the_read_is_refused
    read_alone = lambda do |asm, at, memory, timer|
      period = Runtime.timer_count(memory.screen)
      asm.label("rt_music_clock_set")
      asm.push(:edx)
      asm.mov(:eax, at.call(Runtime::Music::RETRACE_PHASE))
      asm.mov(:edx, timer.frame_units / Runtime::TICKS_A_FRAME)
      asm.mul(:edx)
      asm.mov(:ecx, period)
      asm.div(:ecx)
      asm.neg(:eax)
      asm.mov(at.call(Runtime::Music::TICK_POS), :eax)
      asm.mov(at.call(Runtime::Music::TICK_COUNT), 0)
      asm.pop(:edx)
    end
    assert_match(/after the next interrupt was taken/, refusal_with_tick_after_the_read(:emit_clock_set_to_retrace, read_alone))
  end
end
