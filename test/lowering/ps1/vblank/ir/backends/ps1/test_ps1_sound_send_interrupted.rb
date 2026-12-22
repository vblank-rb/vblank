# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "ractor_workers"
require "delegate"

# A wake of the sound driver's timer takes requests off the front of the queue and moves the rest
# down. It comes from an interrupt, so it can land between the game reading how many requests wait
# and writing its own behind them.
#
# The window is a few instructions wide, so the test makes it wide: the program is built with a
# loop put in right after each read of the count, longer than the time from one wake to the next.
class TestPS1SoundSendInterrupted < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands a method of the lowering in for another while it builds

  Game = SoundMomentsGame
  DriverTimer = VBlank::IR::Backends::PS1::Runtime::DriverTimer

  # Turns of a loop of three instructions: longer than a wake's period, shorter than a frame.
  TURNS = 145_000

  # An assembler that puts the loop in after every load from +place+.
  class DelayedAfterLoad < SimpleDelegator
    def initialize(asm, place)
      super(asm)
      @place = place
      @loops = 0
    end

    def lw(register, place, base, &)
      __getobj__.lw(register, place, base, &)
      wait_out_a_wake if place == @place
    end

    private def wait_out_a_wake
      asm = __getobj__
      @loops += 1
      asm.li(:t8, TURNS)
      asm.label("delayed_after_load_#{@loops}")
      asm.addiu(:t8, :t8, -1)
      asm.bne(:t8, :zero, "delayed_after_load_#{@loops}")
    end
  end

  private def assert_plays_as_the_interpreter_with_a_wake_in_every_send(**settings)
    program = Game.program(console: :ps1, **settings)
    queued = VBlank::IR::Backends::PS1::Runtime::SoundClock::QUEUED
    delayed = lambda do |asm, at, stamps_calls|
      __real_emit_send(DelayedAfterLoad.new(asm, at.call(queued)), at, stamps_calls)
    end
    while_swapped(DriverTimer, :emit_send, delayed) do
      VBlank::IR::Backends::PS1::CheckedRun.new.run(program, frames: 60) # raises where the two part
    end
  end

  # The chime waits for the first wake after its pass, which comes while the next pass is sending
  # the bell.
  def test_a_wake_while_a_request_is_added_behind_one_that_waits
    assert_plays_as_the_interpreter_with_a_wake_in_every_send(chime_on: { 12 => nil, 40 => nil },
                                                              bell_on: { 13 => nil, 41 => nil })
  end

  def test_a_wake_while_a_request_at_a_screen_row_is_put_in
    assert_plays_as_the_interpreter_with_a_wake_in_every_send(chime_on: { 12 => nil, 40 => nil },
                                                              bell_on: { 13 => 250, 41 => 250 })
  end
end
