# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "dos_moved_build"

# THE TIMER'S TICKS DURING A CALL BACK TO REAL MODE (Runtime::Flat, "The timer during a call"). DOSBox answers DOS's calls
# itself, so a timer tick never lands inside one and a build that lost those ticks would pass every other test. These make it
# land: the run puts a few instructions of its own in front of DOS's INT 21h (in the interrupt table's free vectors 68h to
# 6Fh), which wait for two timer interrupts, as a real DOS waits on a disk. Each save the game makes then takes ticks: one not
# counted slows the game's clock, and one not given to a song moves its writes late.
class TestDOSFlatTicksInCalls < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # DOS made slow: INT 21h waits for two timer interrupts, with interrupts on, and goes on to DOS's own. The routine is put
  # in the interrupt table's free vectors, and the vector DOS had is where it jumps on to (a far jump takes the offset
  # and then the segment, as a vector holds them).
  module SlowDOS
    SHIM_AT = 0x1A0
    DOS_VECTOR_AT = 0x21 * 4
    STI = 0xFB
    HLT = 0xF4
    JMP_FAR = 0xEA

    def self.shim_before(dos_vector) = [STI, HLT, HLT, JMP_FAR].pack("C*") + dos_vector
    def self.vector = [SHIM_AT, 0].pack("vv")
  end

  # A checked run whose DOS is slow, from the first pass.
  class SlowDOSRun < DOS::CheckedRun
    private

    def press_before_first_pass
      super
      @core.poke(SlowDOS::SHIM_AT, SlowDOS.shim_before(@core.peek(SlowDOS::DOS_VECTOR_AT, 4)))
      @core.poke(SlowDOS::DOS_VECTOR_AT, SlowDOS.vector)
    end
  end

  SONG = [
    [0x20, 0x21, 0], [0x23, 0x21, 0], [0x40, 0x3f, 0], [0x43, 0x00, 0], [0x60, 0xf0, 0], [0x63, 0xf0, 0],
    [0x80, 0x0f, 0], [0x83, 0x0f, 0], [0xa0, 0x41, 0], [0xb0, 0x32, 300], [0xb0, 0x12, 50]
  ].freeze

  private def singing_and_saving
    VBlank.game("FLATTICKS", consoles: %i[dos], variants: { dos: :none }) do
      screen :bitmap
      tune = chip_song :tune, chip: :adlib, writes: SONG, ticks_per_second: 700
      best = save_var :best, 5
      pass = 0
      game_loop do
        pass += 1
        tune.play if pass == 3
        best += 2 if pass % 4 == 0
      end
    end
  end

  private def saving_game(variant)
    variants = { dos: variant }
    VBlank.game("FLATTICKS", consoles: %i[dos], variants: variants) do
      screen :bitmap
      best = save_var :best, 5
      pass = 0
      game_loop do
        pass += 1
        best += 2
      end
    end
  end

  private def build_of(program) = DOS.new.build(program)

  private def slow_run(_program) = SlowDOSRun.new

  # The timer's ticks the game counted over +frames+ frames, with DOS made slow once the game is running.
  private def ticks_counted(game, frames)
    built = build_of(game.program(console: :dos))
    Dir.mktmpdir("dos-flat-ticks") do |dir|
      path = File.join(dir, "GAME.EXE")
      built.write(path)
      probe = VBlank::Diagnostics::DOSProbe.new(path)
      probe.poke_linear(SlowDOS::SHIM_AT, SlowDOS.shim_before(probe.peek_linear(SlowDOS::DOS_VECTOR_AT, 4)))
      probe.poke_linear(SlowDOS::DOS_VECTOR_AT, SlowDOS.vector)
      probe.step(frames)
      ticks = probe.read32(built.built.runtime.fetch("rt timer ticks"))
      probe.close
      ticks
    end
  end

  # The 16-bit build's own timer runs in the interrupt and keeps the count whatever DOS does; the
  # flat build's is the one that must be told. The count is the frames played, a whole number of
  # ticks to each (Runtime::TICKS_A_FRAME).
  def test_the_timers_ticks_that_come_during_a_save_are_counted
    frames = 60
    counted = ticks_counted(saving_game(:none), frames)

    assert_in_delta frames * VBlank::IR::Backends::DOS::Runtime::TICKS_A_FRAME, counted, 12,
                    "the ticks that came while DOS waited were lost to the game's clock"
  end

  # The song's wait is 300 ticks at 700 a second: 25 frames at 60 a second, whatever the saves in between take.
  def test_a_song_keeps_time_through_saves_that_take_timer_ticks
    program = singing_and_saving.program(console: :dos)
    run = slow_run(program)
    run.run(program, frames: 90)
    screen = DOS::Screen.of(program)
    start = run.opl_writes.find { |_, register, value| register == 0xb0 && value == 0x32 }&.first
    let_go = run.opl_writes.find { |_, register, value| register == 0xb0 && value == 0x12 }&.first

    refute_nil let_go, "the song did not reach its end: its ticks that came during a save were not given to it"
    assert_in_delta 300.0 / 700 * screen.cycles_a_second.fdiv(screen.cycles_a_frame), let_go - start, 2
  end

  # BIOS's keyboard buffer: where the head and tail words are (0040:001A and 001C); equal when no key waits in it.
  KEY_BUFFER_HEAD_AT = 0x41A

  private def keys_in_the_bios_buffer(probe)
    head, tail = probe.peek_linear(KEY_BUFFER_HEAD_AT, 4).unpack("vv")
    head == tail ? 0 : 1
  end

  # A key pressed while DOS is busy with a save reaches the game's buttons (held, here) and not the BIOS's buffer, which
  # nothing in the game reads and which fills with keys when the BIOS's own routine is the one that sees them.
  def test_a_key_pressed_during_a_save_reaches_the_game_and_not_the_bios_buffer
    game = VBlank.game("FLATKEYS", consoles: %i[dos], variants: { dos: :none }) do
      screen :bitmap
      best = save_var :best, 5
      seen = 0
      game_loop do
        best += 2
        seen += 1 if held(:left)
      end
    end
    built = build_of(game.program(console: :dos))
    Dir.mktmpdir("dos-flat-keys") do |dir|
      path = File.join(dir, "GAME.EXE")
      built.write(path)
      probe = VBlank::Diagnostics::DOSProbe.new(path)
      probe.poke_linear(SlowDOS::SHIM_AT, SlowDOS.shim_before(probe.peek_linear(SlowDOS::DOS_VECTOR_AT, 4)))
      probe.poke_linear(SlowDOS::DOS_VECTOR_AT, SlowDOS.vector)
      probe.step(10)
      probe.step(20, keys: VBlank::IR::Buttons.mask(:left))
      seen = probe.read32(built.built.variables.fetch(:seen))
      probe.step(10)
      buffered = keys_in_the_bios_buffer(probe)
      probe.close

      assert_operator seen, :>, 5, "the key was lost while DOS worked"
      assert_equal 0, buffered, "the key reached the BIOS's buffer"
    end
  end
end

# The same tests with the code above 1 MB (DOS::Runtime::Flat, "Code above 1 MB"), where what a
# return from a call runs depends on the code being up: the ticks and keys of a call must reach
# the game as they do when the code is below.
class TestDOSFlatTicksInCallsMoved < TestDOSFlatTicksInCalls
  include DOSMovedBuild

  # A slow-DOS checked run of a moved build.
  class SlowDOSMovedRun < SlowDOSRun
    include DOSMovedBuild::MovedCartridge
  end

  # These games have little code past the low part, so the limit is put only just under what
  # they take built plain.
  UNDER_SMALL_PLAIN_BYTES = 512

  private def build_of(program) = moved_build(program, limit: small_limit(program))

  private def slow_run(program)
    SlowDOSMovedRun.new(conventional_bytes: small_limit(program))
  end

  private def small_limit(program) = limit_for(program, under: UNDER_SMALL_PLAIN_BYTES)
end
