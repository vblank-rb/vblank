# frozen_string_literal: true

require "test_helper"

# WHEN THE HARDWARE RAISED AN INTERRUPT, and when the processor reached a place in the program, both
# on the console's own clock (Core#global_time), so a check of when a handler ran is held to when
# the hardware asked for it and not to anything the program says.
class TestAdvanceRaises < Minitest::Test
  include RubyGBAEmulatorTestSupport

  FRAME = 280_896
  Score = VBlank::Audio::Score
  TIMER_STEP = 1024 # a timer counted every 1024 cycles

  # A game on a driver whose timer wakes 100 times a second, so timer 0's interrupt is raised
  # for it, and the screen's every frame.
  def with_core(rate: 100)
    rom = VBlank.build("RAISES", console: :gba, code: "TRSE", maker: "01", out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: rate
      sfx = sound_effects :sfx, { hit: Score.new(tempo: 75, ticks_per_beat: 48, length: 4, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :A5, length: 2)])]) }
      count = var(:count, 0)
      game_loop do
        sfx.play :hit if count == 3
        count = count + 1
      end
    end
    core = RubyGBAEmulator::Core.new(write_rom(rom, "raises"))
    yield core, rom
  ensure
    core&.destroy
  end

  def test_the_screens_blank_is_raised_once_a_frame_a_frame_apart
    with_core do |core, _|
      core.watch_raises
      20.times { core.run_frame }
      blanks = core.take_raises.select { |kind, _| kind == :vblank }.map(&:last)

      assert_operator blanks.size, :>=, 19
      assert_equal [FRAME], blanks.each_cons(2).map { |from, to| to - from }.uniq
    end
  end

  # The timer counts on the console's prescaler, which runs from power-on, so every raise of one is a
  # whole number of steps from it.
  def test_a_timer_is_raised_on_the_grid_of_its_steps
    with_core do |core, _|
      core.watch_raises
      30.times { core.run_frame }
      timer = core.take_raises.select { |kind, _| kind.to_s.start_with?("timer") }.map(&:last)

      assert_operator timer.size, :>, 20
      assert_equal [0], timer.map { |clock| clock % TIMER_STEP }.uniq
    end
  end

  def test_nothing_is_recorded_before_it_is_asked_for_and_after_it_is_stopped
    with_core do |core, _|
      3.times { core.run_frame }
      assert_empty core.take_raises
      core.watch_raises
      3.times { core.run_frame }
      refute_empty core.take_raises
      core.stop_watching_raises
      3.times { core.run_frame }
      assert_empty core.take_raises
    end
  end

  def test_a_raise_that_fills_the_record_is_counted
    with_core(rate: 470) do |core, _|
      core.watch_raises
      600.times { core.run_frame } # over 4096 raises, never taken
      assert_operator core.raises_missed, :>, 0
    end
  end

  # The processor is recorded at the instruction it is about to run, with the clock then: the first
  # instruction of the interrupt routine comes soon after the raise that entered it.
  def test_an_arrival_at_the_interrupt_routine_follows_the_blank_that_entered_it
    with_core do |core, rom|
      routine = rom.built.routines.fetch(VBlank::IR::Backends::GBA::Placement::IRQ_ROUTINE).begin
      core.record_arrivals([routine])
      core.watch_raises
      5.times { core.run_frame }
      arrivals = core.take_arrivals
      blank = core.take_raises.find { |kind, _| kind == :vblank }.last
      after = arrivals.map(&:last).select { |clock| clock >= blank }.min

      assert_equal [routine], arrivals.map(&:first).uniq
      assert_operator after - blank, :<, 200, "the routine is entered within a few instructions of the raise"
    end
  end
end
