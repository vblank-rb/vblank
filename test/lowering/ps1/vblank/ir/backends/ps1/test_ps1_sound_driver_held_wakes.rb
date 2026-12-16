# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "ps1_pass_work"
require "ractor_workers"
require "delegate"

# A wake of the sound driver's timer that cannot be played when its moment comes: the game's own
# code is in the player, interrupts are off, or the blank before it has not been served. Each is
# played once it can be, in its place among the blanks' wakes.
#
# The game plays a looping recording too short to last a frame, which every blank's wake logs as it
# comes round, so where a timer's wake falls among the blanks can be read in the sound log.
class TestPS1SoundDriverHeldWakes < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # stands a method of the runtime in for another while it builds

  PS1 = VBlank::IR::Backends::PS1
  SoundClock = PS1::Runtime::SoundClock
  Game = SoundMomentsGame

  # Turns of the loop below that take about +frames+ frames: it is three instructions a turn.
  def self.turns_for(frames) = (frames * 190_000).round

  # An assembler that puts a loop in after every call of the routine in a register +register+,
  # with interrupts off for it where +held+.
  class DelayedAfterCall < SimpleDelegator
    def initialize(asm, register, turns)
      super(asm)
      @register = register
      @turns = turns
    end

    def jalr(register, &)
      __getobj__.jalr(register, &)
      return unless register == @register

      asm = __getobj__
      asm.li(:t8, @turns)
      asm.label("delayed_after_call")
      asm.addiu(:t8, :t8, -1)
      asm.bne(:t8, :zero, "delayed_after_call")
    end
  end

  # An assembler that puts a loop in ahead of every read of +place+.
  class DelayedBeforeLoad < SimpleDelegator
    def initialize(asm, place, turns)
      super(asm)
      @place = place
      @turns = turns
      @loops = 0
    end

    def lw(register, place, base, &)
      wait_out if place == @place
      __getobj__.lw(register, place, base, &)
    end

    private def wait_out
      asm = __getobj__
      @loops += 1
      asm.li(:t8, @turns)
      asm.label("delayed_before_load_#{@loops}")
      asm.addiu(:t8, :t8, -1)
      asm.bne(:t8, :zero, "delayed_before_load_#{@loops}")
    end
  end

  private def console = VBlank::Console.described(:ps1)

  # A driver that wakes once a frame, +lines+ screen lines after each blank.
  private def wake_after_the_blank(lines)
    first = ((2 * console.cycles_a_frame) + (lines * console.cycles_a_line)) / console.cycles_a_second
    { interrupts_per_second: Rational(console.cycles_a_second, console.cycles_a_frame), first_wake_at: first }
  end

  private def game(driver, turns: 0, this_frame: false)
    tune = Game.tune
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval do
      enable_sound
      sound_driver(**driver)
      clip = sample :clip, pcm: (([100] * 15) + ([-100] * 15)).pack("c*"), rate: 13_000
      music = songs :music, [tune]
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        clip.play loop: true if count == 0
        music.play 0 if count == 1
        music.play 0, this_frame: true if this_frame && count == 14
        repeat(turns) { busy += 1 } if turns.positive? && count == 14
        count.store! count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  private def assert_plays_as_the_interpreter(program, frames: 40)
    PS1::CheckedRun.new.run(program, frames: frames) # raises where the two part
  end

  def test_a_timer_and_a_recording
    assert_plays_as_the_interpreter(game(wake_after_the_blank(100)))
  end

  def test_wakes_on_the_blank_itself_come_after_the_blanks_wake_in_a_long_pass
    turns = PS1PassWork.turns_ending_within(800..1000)
    assert_plays_as_the_interpreter(game(wake_after_the_blank(0), turns: turns))
  end

  # The blank comes while a request played where it was asked has the player, so its wake waits
  # for the player. So must the timer's wake a line after it.
  def test_a_blank_that_comes_while_the_game_has_the_player_is_served_before_the_wakes_after_it
    delayed = lambda do |asm, at, songs, effects, timer|
      __real_emit_play_here(DelayedAfterCall.new(asm, :s0, TestPS1SoundDriverHeldWakes.turns_for(1.5)), at, songs, effects, timer)
    end
    program = game(wake_after_the_blank(20), this_frame: true)
    while_swapped(SoundClock, :emit_play_here, delayed) { assert_plays_as_the_interpreter(program) }
  end

  # A request with `this_frame: true` is played as the game's code reaches it. A pass that works
  # for frames first reaches it late, after the wakes of those frames, and it is heard there: it
  # is not put back ahead of them. So it is logged after what those wakes logged. The interpreter's
  # passes take no time, so this is held to the same game with no work, not to the interpreter.
  def test_a_request_reached_after_frames_of_work_is_heard_after_the_wakes_of_those_frames
    turns = PS1PassWork.turns_ending_within(800..1000)
    at_once = blanks_logged_before_the_song(0)
    late = blanks_logged_before_the_song(turns)

    assert_operator late - at_once, :>=, 3, "the blanks' wakes in the frames of work came first"
  end

  private def blanks_logged_before_the_song(turns)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    tune = Game.tune
    driver = wake_after_the_blank(100)
    builder.instance_eval do
      enable_sound
      sound_driver(**driver)
      clip = sample :clip, pcm: (([100] * 15) + ([-100] * 15)).pack("c*"), rate: 13_000
      music = songs :music, [tune]
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        clip.play loop: true if count == 0
        if count == 14
          repeat(turns) { busy += 1 } if turns.positive?
          music.play 0, this_frame: true
        end
        count.store! count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    played = PS1::HeadlessRun.new.run(builder.program, frames: 50).audio_played
    first_note = played.index { |entry| entry[0] == :note }
    played.first(first_note).count([:sample, :clip])
  end

  # Interrupts off for more than two of the driver's wakes. The timer has one interrupt to raise
  # for them, and each is still played.
  def test_every_wake_is_played_after_interrupts_were_off_for_more_than_two_of_them
    delayed = lambda do |asm, at, level_from|
      place = at.call(PS1::Runtime::DriverTimer::PUBLISHED)
      __real_emit_publish(DelayedBeforeLoad.new(asm, place, TestPS1SoundDriverHeldWakes.turns_for(0.7)), at, level_from)
    end
    program = game({ interrupts_per_second: 300 })
    while_swapped(PS1::Runtime::DriverTimer, :emit_publish, delayed) { assert_plays_as_the_interpreter(program, frames: 24) }
  end
end
