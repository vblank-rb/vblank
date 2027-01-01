# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "dos_moved_build"
require "dos_slow_calls"

# THE TIMER'S TICKS DURING A CALL BACK TO REAL MODE (Runtime::Flat, "The timer during a call"). DOSBox answers DOS's calls
# itself, so a timer tick never lands inside one and a build that lost those ticks would pass every other test. These make it
# land: the run puts a few instructions of its own in front of DOS's INT 21h (in the interrupt table's free vectors 68h to
# 6Fh), which wait for two timer interrupts, as a real DOS waits on a disk. Each save the game makes then takes ticks: one not
# counted slows the game's clock, and one not given to a song moves its writes late.
class TestDOSFlatTicksInCalls < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # A checked run whose DOS is slow, from the first pass.
  class SlowDOSRun < DOS::CheckedRun
    include DOSSlowCalls::Run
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
      probe.poke_linear(DOSSlowCalls::SHIM_AT, DOSSlowCalls.shim_before(probe.peek_linear(DOSSlowCalls::DOS_VECTOR_AT, 4)))
      probe.poke_linear(DOSSlowCalls::DOS_VECTOR_AT, DOSSlowCalls.vector)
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
      probe.poke_linear(DOSSlowCalls::SHIM_AT, DOSSlowCalls.shim_before(probe.peek_linear(DOSSlowCalls::DOS_VECTOR_AT, 4)))
      probe.poke_linear(DOSSlowCalls::DOS_VECTOR_AT, DOSSlowCalls.vector)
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

# A build that serves the timer's and the Sound Blaster's interrupts while DOS works
# (DOS::Runtime::ReflectedInterrupts), which no build does on its own yet
# (DOS#reflects_interrupts?).
class ReflectingDOS < VBlank::IR::Backends::DOS
  private

  def reflects_interrupts?(_program) = true
end

# The controller's mask as the card's interrupt reaches it from real mode, noted by a few
# instructions of the test's own in the build: how many such interrupts went up, how many
# halves were mixed with every line but the timer's masked, and whether DOS's mask was ever
# not put back. Kept in low memory, in the 16 bytes at 0040:00F0 past what the runtime keeps.
class MaskWatchingX86 < VBlank::IR::Backends::DOS::X86
  NOTES_AT = 0x4FC
  UP_COUNT_AT = NOTES_AT
  MASKED_MIX_COUNT_AT = NOTES_AT + 1
  MASK_BEFORE_AT = NOTES_AT + 2
  MASK_LEFT_CHANGED_AT = NOTES_AT + 3
  TIMER_ALONE = 0xFE

  def label(name)
    super
    case name
    when "rt_reflect_sound_up" then note_mask_before
    when "rt_sample_mix" then count_masked_mix
    when "rt_reflect_sound_down" then check_mask_after
    end
  end

  private

  def note(at) = mem(nil, at, seg: :fs, size: 8, wide: true)

  # AX is free here: the segments are about to be set through it.
  def note_mask_before
    mov_segment(:ax, :flat0)
    mov(:fs, :ax)
    in_byte(0x21)
    mov(note(MASK_BEFORE_AT), :al)
    inc(note(UP_COUNT_AT))
  end

  def count_masked_mix
    push(:eax)
    pushf
    in_byte(0x21)
    cmp(:al, TIMER_ALONE)
    jne("mask_watch_unmasked")
    inc(note(MASKED_MIX_COUNT_AT))
    label("mask_watch_unmasked")
    popf
    pop(:eax)
  end

  # AX is free here: the way down loads it next.
  def check_mask_after
    in_byte(0x21)
    cmp(:al, note(MASK_BEFORE_AT))
    je("mask_watch_put_back")
    mov(note(MASK_LEFT_CHANGED_AT), 1)
    label("mask_watch_put_back")
  end
end

class MaskWatchingDOS < ReflectingDOS
  private

  def assembler(flat:) = MaskWatchingX86.new(flat: flat)
end

# The same again with sound served through DOS's calls: a song goes on at its own moments and a
# recording plays on, however long DOS takes. The tests above run too, on a build that counts its
# ticks in the program's own routine.
class TestDOSFlatSoundThroughCalls < TestDOSFlatTicksInCalls
  class ReflectingSlowRun < TestDOSFlatTicksInCalls::SlowDOSRun
    private

    def cartridge_builder = ReflectingDOS.new
  end

  # A slow-DOS run that only listens: a pass DOS holds for several frames is not the interpreter's.
  class ListeningRun < DOS::HeadlessRun
    include DOSSlowCalls::Run

    private

    def cartridge_builder = ReflectingDOS.new
  end

  # A write each 35 ticks of 700 a second: three or four frames apart at the screen's 70 a second.
  STEADY = Array.new(40) { |n| [0xa0, 0x20 + n, 35] }.freeze
  # Each call of DOS's takes three frames of eight timer interrupts, and a save makes three calls or
  # more.
  THREE_FRAMES = 24

  private def build_of(program) = ReflectingDOS.new.build(program)

  private def slow_run(_program, halts: 2) = ReflectingSlowRun.new(halts: halts)

  private def listening_run(_program, halts:) = ListeningRun.new(halts: halts)

  private def steady_song_and_one_save
    VBlank.game("FLATTICKS", consoles: %i[dos], variants: { dos: :none }) do
      screen :bitmap
      tune = chip_song :tune, chip: :adlib, writes: STEADY, ticks_per_second: 700
      best = save_var :best, 5
      pass = 0
      game_loop do
        pass += 1
        tune.play if pass == 3
        best += 2 if pass == 20
      end
    end.program(console: :dos)
  end

  private def recording_and_one_save(saving:)
    pcm = ([100] * 8 + [-100] * 8) * 500 # one second at its rate
    VBlank.game("FLATTICKS", consoles: %i[dos], variants: { dos: :none }) do
      screen :bitmap
      beat = sample :beat, pcm: pcm, rate: 8000
      best = save_var :best, 5
      pass = 0
      game_loop do
        pass += 1
        beat.play if pass == 3
        best += 2 if saving && pass == 20
      end
    end.program(console: :dos)
  end

  # A song and a looped recording, with a save every sixth pass. +room+ is never written: it is
  # where the test puts a routine of its own.
  private def sounding_and_saving
    pcm = ([90] * 8 + [-90] * 8) * 1000
    VBlank.game("FLATREGS", consoles: %i[dos], variants: { dos: :none }) do
      screen :bitmap
      room = Array.new(800, 0)
      tune = chip_song :tune, chip: :adlib, writes: STEADY, ticks_per_second: 700
      beat = sample :beat, pcm: pcm, rate: 11_025
      best = save_var :best, 5
      pass = 0
      game_loop do
        pass += 1
        room[pass % 300] = 0 if pass > 2_000_000
        tune.play if pass == 3
        beat.play(loop: true) if pass == 3
        best += 1 if pass % 6 == 0
      end
    end.program(console: :dos)
  end

  private def mask_watching(program) = MaskWatchingDOS.new.build(program)

  private def probing(exe)
    Dir.mktmpdir("dos-flat-probe") do |dir|
      path = File.join(dir, "GAME.EXE")
      exe.write(path)
      probe = VBlank::Diagnostics::DOSProbe.new(path)
      yield probe
    ensure
      probe&.close
    end
  end

  # DOS's interrupts reach code that goes up to protected mode and back: every register, segment
  # and flag of what it interrupted must come back.
  def test_an_interrupt_served_while_dos_works_changes_no_register
    exe = build_of(sounding_and_saving)
    probing(exe) do |probe|
      probe.step(2)
      room = Array(exe.built.lists.fetch(:room)).first + 8
      data = probe.peek_linear(VBlank::Diagnostics::DOSMemory::DATA_SEGMENT_AT, 2).unpack1("v")
      at = ((data << 4) + room + 15) & ~15
      check = DOSSlowCalls.register_check(probe.peek_linear(DOSSlowCalls::DOS_VECTOR_AT, 4), rounds: 3000)
      probe.poke_linear(at, check)
      probe.poke_linear(DOSSlowCalls::DOS_VECTOR_AT, [0, at >> 4].pack("vv"))
      probe.step(150)
      calls, errors = probe.peek_linear(at + DOSSlowCalls::CHECK_CALLS_AT, 8).unpack("VV")

      assert_operator calls, :>, 10, "DOS was not called"
      assert_equal 0, errors, "an interrupt gave back a register, a segment or a flag changed"
    end
  end

  def test_the_cards_half_is_mixed_with_every_other_line_masked
    exe = mask_watching(sounding_and_saving)
    probing(exe) do |probe|
      probe.poke_linear(MaskWatchingX86::NOTES_AT, "\0" * 4)
      probe.poke_linear(DOSSlowCalls::SHIM_AT, DOSSlowCalls.shim_before(probe.peek_linear(DOSSlowCalls::DOS_VECTOR_AT, 4), halts: THREE_FRAMES))
      probe.poke_linear(DOSSlowCalls::DOS_VECTOR_AT, DOSSlowCalls.vector)
      probe.step(150)
      up, masked, _, left_changed = probe.peek_linear(MaskWatchingX86::NOTES_AT, 4).unpack("C4")

      assert_operator up, :>, 5, "no interrupt of the card's went up from real mode"
      assert_equal up, masked, "a half was mixed from real mode with another line let through"
      assert_equal 0, left_changed, "DOS's mask was not put back"
    end
  end

  def test_a_songs_writes_go_on_at_their_moments_while_dos_works
    program = steady_song_and_one_save
    run = slow_run(program, halts: THREE_FRAMES)
    run.run(program, frames: 80)
    notes = run.opl_writes.filter_map { |frame, register, _| frame if register == 0xa0 }
    apart = notes.each_cons(2).map { |before, after| after - before }

    assert_operator notes.size, :>, 15, "the song did not go on"
    assert_includes 2..5, apart.min, "writes that came due while DOS worked were made in a bunch: #{apart.inspect}"
    assert_includes 2..5, apart.max, "the song stopped while DOS worked: #{apart.inspect}"
  end

  # The frame the recording was last heard in.
  private def last_heard(program)
    run = listening_run(program, halts: THREE_FRAMES)
    run.run(program, frames: 110)
    run.loudest_each_frame.rindex { |loudest| loudest > 1000 }
  end

  def test_a_recording_plays_on_while_dos_works
    assert_in_delta last_heard(recording_and_one_save(saving: false)), last_heard(recording_and_one_save(saving: true)), 2,
                    "the card played its last half over and over while DOS worked, so the recording ended late"
  end
end

# The same with the code above 1 MB, where the routines that go up from real mode are reached in the
# low copy and the handlers in the copy above.
class TestDOSFlatSoundThroughCallsMoved < TestDOSFlatSoundThroughCalls
  include DOSMovedBuild

  UNDER_SMALL_PLAIN_BYTES = TestDOSFlatTicksInCallsMoved::UNDER_SMALL_PLAIN_BYTES

  # A slow-DOS checked run of a moved build.
  class ReflectingSlowMovedRun < ReflectingSlowRun
    include DOSMovedBuild::MovedCartridge

    private

    def cartridge_builder = ReflectingDOS.new(conventional_bytes: @conventional_bytes)
  end

  class ListeningMovedRun < ListeningRun
    include DOSMovedBuild::MovedCartridge

    private

    def cartridge_builder = ReflectingDOS.new(conventional_bytes: @conventional_bytes)
  end

  private def plain_builder = ReflectingDOS.new

  private def mask_watching(program) = MaskWatchingDOS.new(conventional_bytes: small_limit(program)).build(program)

  private def build_of(program)
    exe = ReflectingDOS.new(conventional_bytes: small_limit(program)).build(program)
    assert exe.built.labels.key?(DOS::Runtime::Flat::LOW_END), "the build kept its code below 1 MB"
    exe
  end

  private def slow_run(program, halts: 2) = ReflectingSlowMovedRun.new(conventional_bytes: small_limit(program), halts: halts)

  private def listening_run(program, halts:) = ListeningMovedRun.new(conventional_bytes: small_limit(program), halts: halts)

  private def small_limit(program) = limit_for(program, under: UNDER_SMALL_PLAIN_BYTES)
end
