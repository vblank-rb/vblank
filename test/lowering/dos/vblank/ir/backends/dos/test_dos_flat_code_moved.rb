# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "stringio"
require "dos_moved_build"

# A flat build whose code does not fit below the first megabyte keeps it above 1 MB, with the
# art, and runs it from there (DOS::Runtime::Flat, "Code above 1 MB"). A small game is built as
# a big one is (DOSMovedBuild) and held to the interpreter by the checked run, and read in
# DOSBox with the machine's memory, its manager and its A20 line set by the test. A game padded
# past 600K of code moves at the usual limit.
class TestDOSFlatCodeMoved < Minitest::Test
  include DOSMovedBuild

  DOS = VBlank::IR::Backends::DOS
  Flat = DOS::Runtime::Flat
  Score = VBlank::Audio::Score

  MEMORY = "RUBY_DOS_EMULATOR_MEMORY"
  XMS = "RUBY_DOS_EMULATOR_XMS"

  WRITES = [
    [0x20, 0x21, 0], [0x23, 0x21, 0], [0x40, 0x3f, 0], [0x43, 0x00, 0], [0x60, 0xf0, 0],
    [0x63, 0xf0, 0], [0x80, 0x0f, 0], [0x83, 0x0f, 0], [0xa0, 0x41, 0], [0xb0, 0x32, 300],
    [0xb0, 0x12, 50]
  ].freeze

  ARROW = Array.new(48) do |i|
    column = i % 8
    row = i / 8
    next :red if row.zero?
    next :green if column.zero?

    column == row + 1 ? :white : :blue
  end.freeze

  # A song, a recording, a save, a fade, a turned sprite and two scenes, one handing on to the
  # other. +table_words+ makes the art bigger: a game whose art is large enough to need more
  # memory than a small machine has. +long_recordings+ makes what DOS loads bigger by 40,000
  # bytes each, as a recording stays below the first megabyte.
  private def game(table_words: 0, long_recordings: 0)
    VBlank.game("MOVED", consoles: %i[dos], variants: { dos: :none }) do
      screen :bitmap
      image :arrow, width: 8, height: 6, data: ARROW
      clear_screen :gray
      words = Array.new(table_words) { |n| n * 7 }
      big = table :big, words, width: :word if table_words.positive?
      ship = sprite :arrow, at: [150, 90], over_picture: true
      beat = sample :beat, pcm: ([100] * 8 + [-100] * 8) * 20, rate: 8000
      long = Array.new(long_recordings) do |i|
        sample :"long_#{i}", pcm: ([90 - i] * 8 + [i - 90] * 8) * 2500, rate: 8000
      end
      tune = chip_song :tune, chip: :adlib, writes: WRITES, ticks_per_second: 700
      best = save_var :best, 5
      angle = 0
      pass = 0
      state = 0
      moved = 0
      seen = 0
      scene(:title) do
        fill_rect 0, 0, 20, 20, :red
        state = 1 if pass == 4
      end
      scene(:play) do
        fill_rect 30, 0, 20, 20, :green
        fade :black, 40 if pass > 8
      end
      game_loop do
        pass += 1
        tune.play if pass == 3
        beat.play if pass == 6
        long.each { |recording| recording.play if pass == 1000 }
        angle += 7
        ship.face_angle angle
        moved += 1 if held(:right)
        seen = big[table_words - 1] if table_words.positive?
        best += 2 if pass % 4 == 0
        call({ 0 => :title, 1 => :play }, number: :state)
      end
    end
  end

  private def program_of(game) = game.program(console: :dos)

  # The bytes of +exe+ after what DOS loads: the code and art read by the program itself.
  private def tail_bytes(exe)
    exe.bytes.bytesize - (exe.bytes.unpack1("@8v") * 16) - loaded_bytes(exe)
  end

  private def moved_run(program, frames:, run: MovedRun, **options)
    moved_build(program)
    run.new(conventional_bytes: limit_for(program), **options).run(program, frames: frames)
  end

  private def with_settings(memory: nil, xms: nil)
    saved = [ENV.fetch(MEMORY, nil), ENV.fetch(XMS, nil)]
    ENV[MEMORY] = memory.to_s if memory
    ENV[XMS] = xms.to_s unless xms.nil?
    yield
  ensure
    ENV[MEMORY], ENV[XMS] = saved
  end

  # +exe+ (its bytes cut to +cut_to+ if given) running in DOSBox, not held at its start.
  private def played(exe, cut_to: nil)
    Dir.mktmpdir("dos-code-moved") do |dir|
      path = File.join(dir, "GAME.EXE")
      File.binwrite(path, exe.bytes.byteslice(0, cut_to || exe.bytes.bytesize))
      probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false)
      begin
        yield probe
      ensure
        probe.close
      end
    end
  end

  private def fault_mark(probe) = probe.peek_linear(Flat::FAULT_MARK_AT, 1).getbyte(0)

  def test_only_the_low_part_is_loaded_and_the_rest_is_read_from_the_end_of_the_file
    program = program_of(game)
    plain = DOS.new.build(program)
    exe = moved_build(program)
    low_end = exe.built.labels.fetch(Flat::LOW_END)

    assert_operator low_end, :<, exe.built.code, "the game's code is past the low part"
    assert_operator exe.built.labels.fetch("main"), :>=, low_end
    assert_operator loaded_bytes(exe), :<, loaded_bytes(plain) - UNDER_PLAIN_BYTES
    header_bytes = exe.bytes.unpack1("@8v") * 16
    tail = exe.bytes.byteslice(-tail_bytes(exe)..)
    assert_equal exe.bytes.byteslice(header_bytes, low_end), tail.byteslice(0, low_end),
                 "the low part is the start of the code read from the end of the file"
    assert_operator tail.bytesize, :>=, exe.built.code
  end

  def test_a_moved_game_matches_the_interpreter_with_a_memory_manager
    store = VBlank::IR::SaveImage.new
    with_settings(xms: true) { assert_moved_game_matches(store) }
  end

  def test_a_moved_game_matches_the_interpreter_without_a_memory_manager
    store = VBlank::IR::SaveImage.new
    with_settings(xms: false) { assert_moved_game_matches(store) }
  end

  private def assert_moved_game_matches(store)
    program = program_of(game)
    run = moved_run(program, frames: 24, save: store)

    assert_equal 1, run[:state]
    assert_operator run[:best], :>, 5, "the save was counted on"
  end

  # A song on a sound driver's timer: the checked run watches the program reach the labels of
  # its wakes, which are in the code above 1 MB.
  def test_a_song_on_a_timer_is_played_from_the_code_above_1_mb
    high = Score::Part.new(notes: [Score::Note.new(at: 0, key: :E5, length: 2)])
    low = Score::Part.new(notes: [Score::Note.new(at: 2, key: :C4, length: 2)])
    tune = Score.new(tempo: 132, ticks_per_beat: 1, length: 6, parts: [high, low])
    program = program_of(VBlank.game("MOVEDSONG", consoles: %i[dos]) do
      screen :bitmap
      sound_driver interrupts_per_second: 8000 / 96r
      music = songs :music, [tune]
      pass = 0
      game_loop do
        pass += 1
        music.play 0 if pass == 2
      end
    end)

    assert moved_run(program, frames: 60)
  end

  [true, false].each do |xms|
    manager = xms ? "with" : "without"
    define_method(:"test_too_little_memory_says_how_much_#{manager}_a_manager") do
      program = program_of(game(table_words: 500_000))
      exe = moved_build(program, limit: limit_for(program_of(game)))
      kilobytes = (tail_bytes(exe) + 1023) / 1024

      with_settings(memory: 2, xms: xms) do
        played(exe) do |probe|
          probe.step(60)
          shown = probe.text_screen

          assert_includes shown, "needs more memory above 1 MB"
          assert_includes shown.delete("\n"), "It needs #{kilobytes}K."
          assert_equal 0, fault_mark(probe), "it left, and did not fault"
        end
      end
    end
  end

  [100, 100_000].each do |cut|
    define_method(:"test_a_file_cut_short_by_#{cut}_bytes_says_it_could_not_be_read") do
      program = program_of(game(table_words: 20_000))
      exe = moved_build(program, limit: limit_for(program_of(game)))
      kept = [exe.bytes.bytesize - cut, exe.bytes.bytesize - tail_bytes(exe)].max

      assert_cut_file_refused(exe, kept)
    end
  end

  # Cut by 64K exactly, the file's end is where the loader expects it in its low 16 bits: only
  # the high ones differ. The recording makes what DOS loads more than 64K, so the seek still
  # lands inside the file and every byte asked for can be read.
  def test_a_file_cut_short_by_65536_bytes_says_it_could_not_be_read
    program = program_of(game(table_words: 40_000, long_recordings: 2))
    exe = moved_build(program, limit: limit_for(program_of(game(long_recordings: 2))))
    assert_operator loaded_bytes(exe), :>, 65_536
    assert_operator tail_bytes(exe), :>, 65_536

    assert_cut_file_refused(exe, exe.bytes.bytesize - 65_536)
  end

  private def assert_cut_file_refused(exe, kept)
    played(exe, cut_to: kept) do |probe|
      probe.step(60)
      shown = probe.text_screen

      assert_includes shown, "could not read all of its own file"
      assert_match(/GAME\.EXE/i, shown)
      assert_includes shown, "Copy the game to the disk again"
      assert_equal 0, fault_mark(probe)
    end
  end

  # A key down from the machine's first frame, while the program is still loading, is seen by
  # the game, and let go it stops being seen.
  def test_a_key_held_from_before_loading_reaches_the_game_and_is_let_go
    program = program_of(game)
    exe = moved_build(program)
    variables = exe.built.variables

    played(exe) do |probe|
      right = VBlank::IR::Buttons.mask(:right)
      probe.step(90, keys: right)
      held = probe.read32(variables.fetch(:moved))
      probe.step(20)
      let_go = probe.read32(variables.fetch(:moved))
      probe.step(20)

      assert_operator held, :>, 10, "the key held while it loaded was not seen"
      assert_equal let_go, probe.read32(variables.fetch(:moved)),
                   "the key stayed down after it was let go"
      assert_equal 0, fault_mark(probe)
    end
  end

  # A DOS whose calls turn the A20 line off, as a real one may. The routine is put in the
  # interrupt table's free vectors in front of INT 21h: it turns A20 off by port 92h and goes
  # on to DOS.
  class A20OffRun < MovedRun
    SHIM_AT = 0x1A0
    DOS_VECTOR_AT = 0x21 * 4
    # push ax / in al, 92h / and al, 0FDh / out 92h, al / pop ax / jmp far <DOS's>
    SHIM = [0x50, 0xE4, 0x92, 0x24, 0xFD, 0xE6, 0x92, 0x58, 0xEA].pack("C*").freeze

    private

    def press_before_first_pass
      super
      @core.poke(SHIM_AT, SHIM + @core.peek(DOS_VECTOR_AT, 4))
      @core.poke(DOS_VECTOR_AT, [SHIM_AT, 0].pack("vv"))
    end
  end

  # With no memory manager the block starts at 1 MB itself, in the 64K that wrap round to the
  # start of memory with the line off, and so does the code. A save calls DOS on every pass.
  def test_a_save_that_leaves_a20_off_finds_it_on_again_before_the_code_above_1_mb_runs
    program = program_of(game)

    with_settings(xms: false) do
      run = moved_run(program, frames: 24, run: A20OffRun)

      assert_operator run[:best], :>, 5
    end
  end

  # A build whose switching of A20 after a call no longer works: the write to port 92h that
  # turns it on again there is taken out of the built file, so a line left off stays off.
  class StuckA20Build < DOS
    GATE_WRITE = [0xE6, 0x92].pack("C*").freeze # out 92h, al
    NOPS = [0x90, 0x90].pack("C*").freeze

    def build(program, **options)
      exe = super
      from = (exe.bytes.unpack1("@8v") * 16) + exe.built.labels.fetch("rt_real_a20_off")
      at = exe.bytes.index(GATE_WRITE, from)
      raise "no write to port 92h where A20 is turned on again" unless at && at - from < 8

      exe.bytes[at, GATE_WRITE.bytesize] = NOPS
      exe
    end
  end

  # A checked run of such a build, on a DOS whose calls turn the line off.
  class StuckA20Run < A20OffRun
    private

    def cartridge_builder = StuckA20Build.new(conventional_bytes: @conventional_bytes)
  end

  # BIOS's count of its timer's ticks, 18.2 a second, and the tail of its keyboard buffer.
  BIOS_TICKS_AT = 0x46C
  KEY_BUFFER_TAIL_AT = 0x41C

  private def bios_ticks(probe) = probe.peek_linear(BIOS_TICKS_AT, 4).unpack1("V")
  private def key_buffer_tail(probe) = probe.peek_linear(KEY_BUFFER_TAIL_AT, 2).unpack1("v")

  [true, false].each do |xms|
    manager = xms ? "with" : "without"
    define_method(:"test_a20_that_stays_off_says_so_and_leaves_dos_#{manager}_a_manager") do
      program = program_of(game)
      exe = StuckA20Build.new(conventional_bytes: limit_for(program)).build(program)

      with_settings(xms: xms) do
        played(exe) do |probe|
          probe.step(90)
          assert_operator probe.read32(exe.built.variables.fetch(:best)), :>, 7,
                          "the game was not running yet"
          shim = A20OffRun::SHIM + probe.peek_linear(A20OffRun::DOS_VECTOR_AT, 4)
          probe.poke_linear(A20OffRun::SHIM_AT, shim)
          probe.poke_linear(A20OffRun::DOS_VECTOR_AT, [A20OffRun::SHIM_AT, 0].pack("vv"))
          probe.step(60)

          assert_includes probe.text_screen, "would not turn on its memory above 1 MB"
          assert_dos_left_fit(probe)
        end
      end
    end
  end

  # After the game has left: the BIOS's timer counts at its own rate (140 frames of the text
  # screen are two seconds), and a key reaches the BIOS's buffer.
  private def assert_dos_left_fit(probe)
    ticks = bios_ticks(probe)
    probe.step(140)
    assert_in_delta 36, bios_ticks(probe) - ticks, 3, "the timer was not given back to DOS"
    tail = key_buffer_tail(probe)
    probe.step(10, keys: VBlank::IR::Buttons.mask(:left))
    probe.step(5)
    refute_equal tail, key_buffer_tail(probe), "the keyboard was not given back to the BIOS"
  end

  def test_the_checked_run_names_a20_that_stayed_off
    program = program_of(game)
    run = StuckA20Run.new(conventional_bytes: limit_for(program))

    error = with_settings(xms: false) do
      assert_raises(VBlank::IR::Backends::RunComparison::StuckPass) do
        run.run(program, frames: 24)
      end
    end

    assert_match(/would not turn on its memory above 1 MB/, error.message)
  end

  # A game past 600K of code, so it moves at the usual limit and its code is past 2 MB in a
  # machine with a memory manager: the padding is bytes that do nothing, ahead of the game
  # loop, so the game's own routines and the waits are past it.
  class PaddedAssembler < DOS::X86
    PAD_BYTES = 640 * 1024

    def label(name)
      bytes([0x90].pack("C*") * PAD_BYTES) if name == "main"
      super
    end
  end

  class PaddedBuild < DOS
    private def assembler(flat:) = PaddedAssembler.new(flat: flat)
  end

  class PaddedRun < DOS::CheckedRun
    private

    def cartridge_builder = PaddedBuild.new
  end

  # Work that takes a good part of each frame, a save and a picture, on the Mode X screen.
  private def busy_game
    VBlank.game("PADDED", consoles: %i[dos], variants: { dos: :mode_x }) do
      screen :bitmap
      best = save_var :best, 5
      total = 0
      func(:hard_work) { repeat(3000) { total += 3 } }
      game_loop do
        best += 1
        call :hard_work
        fill_rect best & 63, 3, 20, 20, :red
      end
    end
  end

  def test_a_game_past_600k_of_code_moves_and_matches_the_interpreter
    program = program_of(busy_game)
    exe = PaddedBuild.new.build(program)

    assert exe.built.labels.key?(Flat::LOW_END), "the build kept its code below 1 MB"
    assert_operator exe.built.code, :>, 600 * 1024
    assert PaddedRun.new.run(program, frames: 12)
  end

  def test_the_profiler_names_the_routines_of_code_past_2_mb
    program = program_of(busy_game)
    plain, padded = [DOS.new, PaddedBuild.new].map do |lowering|
      lowering.build(program).profile(out: StringIO.new, settle: 4, frames: 8)
    end

    assert_match(/hard_work/, padded.game.first.routine)
    assert_in_delta plain.game.first.share, padded.game.first.share, 0.01
    assert_operator plain.idle_share, :>, 0.1
    assert_in_delta plain.idle_share, padded.idle_share, 0.01
  end

  # The code is read from another place and is the same bytes: the same picture, and as much of
  # each frame's time spent on the same passes.
  def test_the_game_draws_the_same_and_costs_the_same_with_its_code_moved
    program = program_of(game)
    low = DOS::CheckedRun.new.run(program, frames: 20)
    moved = moved_run(program, frames: 20)

    screens = [low, moved].map do |run|
      Array.new(200) { |y| Array.new(320) { |x| run.screen.pixel(x, y) } }
    end
    assert_equal screens.first, screens.last

    busy = [DOS.new.build(program), moved_build(program)].map do |rom|
      result = rom.profile(out: StringIO.new, settle: 12, frames: 20)
      (1 - result.idle_share) * frame_cycles(program)
    end
    # Only the look at the A20 line after each call to DOS is new, a few instructions for each
    # save.
    assert_in_delta busy.first, busy.last, 25
  end

  private def frame_cycles(program)
    screen = DOS::Screen.of(program)
    RubyDOSEmulator::Core::CYCLES * 1000 / screen.cycles_a_second.fdiv(screen.cycles_a_frame)
  end

  def test_the_profiler_names_the_games_routines_in_a_moved_build
    variants = { dos: :none }
    program = program_of(VBlank.game("MOVEDBUSY", consoles: %i[dos], variants: variants) do
      total = 0
      best = save_var :best, 5
      func(:hard_work) { repeat(3000) { total += 3 } }
      # Code enough that moving it frees more than the limit is put under the plain build.
      func(:rarely) { 3.times { 64.times { |i| total += i } } }
      game_loop do
        best += 1
        call :rarely if total == -1
        call :hard_work
      end
    end)
    result = moved_build(program).profile(out: StringIO.new, settle: 8, frames: 12)

    assert_match(/hard_work/, result.game.first.routine)
    assert_operator result.game.first.share, :>, 0.05
    outside = VBlank::Diagnostics::DOSProfiler::DOS_AND_BIOS
    dos = result.runtime.find { |routine| routine.routine.to_s == outside }
    assert_operator dos ? dos.share : 0, :<, result.game.first.share,
                    "the program's own code was counted as DOS's"
  end

  # What stays below the first megabyte and still does not fit is said to be what it is.
  def test_a_game_that_does_not_fit_with_its_code_moved_is_refused_in_words
    program = program_of(game)
    lowering = DOS.new(conventional_bytes: 10_000)
    error = assert_raises(DOS::Lowering::NotMadeYet) { lowering.build(program) }

    assert_match(/below the first megabyte/, error.message)
    assert_match(/its code and pictures are above 1 MB already/i, error.message)
    refute_match(/make the game's code smaller/, error.message)
  end
end
