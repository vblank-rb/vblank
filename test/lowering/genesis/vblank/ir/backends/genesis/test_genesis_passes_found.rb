# frozen_string_literal: true

require "test_helper"
require "delegate"
require "stringio"
require "tmpdir"
require "ractor_workers"

# A Genesis checked run reads a pass once a frame. A frame can end while the game has counted a
# pass and is still making its picture ready, before it marks itself as waiting, and the run must
# read the pass all the same (Genesis::HeadlessRun#waiting?). A game that does go on without
# waiting for the screen still fails, and so does one whose sound log misses a note of the pass
# the run stops in.
class TestGenesisPassesFound < Minitest::Test
  include RactorWorkers

  runs_on_the_main_ractor! # one test stands a wrong runtime in for the library's own

  Genesis = VBlank::IR::Backends::Genesis
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement

  # A runtime's assembler that leaves out the wait for the screen as pass PASS ends, and no other.
  # With +shown+ the pass's picture still goes to the screen, as it is drawn; without it the pass
  # goes on with nothing of it sent.
  class SkipsOneWait < SimpleDelegator
    PASS = 3

    def initialize(asm, passes, shown:)
      super(asm)
      @passes = passes
      @shown = shown
      @place = nil # the last label of the wait for the screen
    end

    def label(name)
      __getobj__.label(name)
      @place = name if name.start_with?("rt_show_pass")
    end

    # The first call of a pass that waits is the sleep for the blank.
    def jsr(target)
      return __getobj__.jsr(target) unless @place == "rt_show_pass_on"

      @place = nil
      __getobj__.cmp(:l, __getobj__.imm(PASS), @passes)
      __getobj__.branch(:eq, "rt_show_pass_no_wait")
      __getobj__.jsr(target)
      __getobj__.label("rt_show_pass_no_wait") if @shown
    end

    def rts
      __getobj__.label("rt_show_pass_no_wait") if @place == "rt_show_pass_shown" && !@shown
      @place = nil if @place == "rt_show_pass_shown"
      __getobj__.rts
    end
  end

  # The wait left out only for builds of the Ractor that asks, so a test playing beside this one
  # builds as ever.
  module WrongShowPass
    STAND_IN = Ractor.make_shareable(lambda do |asm, at, count, wakes: false, samples: false|
      skip = Ractor.current[:genesis_skips_one_wait]
      asm = SkipsOneWait.new(asm, at.call(VBlank::IR::Backends::Genesis::Runtime::Frame::PASSES), shown: skip == :shown) if skip
      __real_emit_show_pass(asm, at, count, wakes: wakes, samples: samples)
    end)
  end

  # A runtime's assembler whose sound log leaves out one entry, the one it would number +number+,
  # and logs every other.
  class LogsAllButOneEntry < SimpleDelegator
    def initialize(asm, number:, logged:, left_out:)
      super(asm)
      @number = number
      @logged = logged
      @left_out = left_out
    end

    def label(name)
      asm = __getobj__
      asm.label(name)
      return unless name == "rt_sound_log"

      asm.cmp(:w, asm.imm(@number), @logged)
      asm.branch(:ne, "rt_sound_log_whole")
      asm.tst(:w, @left_out)
      asm.branch(:ne, "rt_sound_log_whole")
      asm.move(:w, asm.imm(1), @left_out)
      asm.rts
      asm.label("rt_sound_log_whole")
    end
  end

  # The entry left out only for builds of the Ractor that asks (see WrongShowPass).
  module WrongSoundLog
    STAND_IN = Ractor.make_shareable(lambda do |asm, at, samples, memory|
      number = Ractor.current[:genesis_leaves_out_entry]
      if number
        memory.reserve("test entry left out", 2)
        logged = at.call(VBlank::IR::Backends::Genesis::Runtime::Sound::LOGGED)
        asm = LogsAllButOneEntry.new(asm, number: number, logged: logged, left_out: at.call("test entry left out"))
      end
      __real_emit_log(asm, at, samples, memory)
    end)
  end

  # A pass of a cartridge's game, and how many entries its sound log held as a frame ended with the
  # pass counted and not yet shown.
  Counted = Data.define(:pass, :logged)

  # A map of +columns+ x +rows+ cells, two tiles scattered so that no stretch of it is like another,
  # and with +holes+ two cells in three empty.
  def self.scattered(columns, rows, seed:, holes: false)
    random = Random.new(seed)
    Array.new(rows) do
      Array.new(columns) { holes && random.rand(3).positive? ? " " : %w[r g][random.rand(2)] }.join
    end.join("\n")
  end

  # Two big maps one over the other, the one behind jumping every pass, so each pass works out a
  # whole new view as its wait begins, beside a recording. A pass spins +spun_at_first+ turns, and
  # one more for each pass before it, so that frames end at every point of a pass. With +timed+ a
  # timer counts its ticks meanwhile. With +music+ a song of two short notes plays round in place
  # of the recording, its frames moved on by the screen's interrupt, and both maps jump.
  def self.jumping(timed:, spun_at_first:, music: false)
    back = scattered(200, 90, seed: 5)
    front = scattered(200, 90, seed: 9, holes: true)
    wave = (([100] * 15) + ([-100] * 15)).freeze
    VBlank.game("PASSES", consoles: [:genesis]) do
      screen :tiled
      image(:red, "." => :red) { ([ "." * 8 ] * 8).join("\n") }
      image(:green, "." => :green) { ([ "." * 8 ] * 8).join("\n") }
      tiles :ground, "r" => :red, "g" => :green
      sky = background :sky, map: back, tiles: :ground
      hills = background :hills, map: front, tiles: :ground
      if music
        song :tune do
          tempo 200
          note :C5, :eighth
          note :E5, :eighth
        end
        play_song :tune
      else
        sample(:clip, pcm: wave, rate: 13_000).play(loop: true)
      end
      x = var :x, 0
      ticks = var :ticks, 0
      timer(:beat, per_second: 30).on_tick { ticks += 1 } if timed
      n = var :n, 0
      spun = var :spun, 0
      game_loop do
        n += 1
        repeat(n + spun_at_first) { spun += 1 }
        x = x == 0 ? 800 : 0
        sky.scroll_to x, x / 3
        hills.scroll_to x, x / 3 if music
      end
    end
  end

  def test_a_pass_still_making_its_picture_ready_as_a_frame_ends_is_read
    assert_every_pass_read(timed: false)
  end

  def test_a_pass_still_making_its_picture_ready_is_read_in_a_game_with_a_timer
    assert_every_pass_read(timed: true)
  end

  # Pass 3 counts itself and goes on, with no wait and nothing shown.
  def test_a_game_that_goes_on_from_one_pass_without_waiting_for_the_screen_fails
    error = assert_raises(Disagreement) { checked_skipping_one_wait(:unshown) }

    assert_match(/went on from pass #{SkipsOneWait::PASS} without waiting/, error.message)
  end

  # Pass 3 sends its picture as the screen is drawn and goes on, over the picture of the pass
  # before, which the run then never sees.
  def test_a_game_that_shows_one_pass_without_waiting_for_the_screen_fails
    assert_raises(VBlank::IR::Backends::RunComparison::StuckPass) { checked_skipping_one_wait(:shown) }
  end

  # The run finds its last pass counted and not yet waiting, and the screen's interrupt then moves
  # the music on by a frame before the wait: the frame's notes are in the log as the run ends.
  def test_the_music_a_frame_moves_after_the_last_pass_is_found_is_counted_with_it
    game, counted = game_with_music_after_its_last_pass_is_counted

    assert_equal counted.pass - 1, checked(game, frames: counted.pass - 1)[:n]
  end

  # The first note of that frame, left out of the cartridge's log.
  def test_a_note_the_cartridge_leaves_out_of_the_pass_the_run_stops_in_fails
    game, counted = game_with_music_after_its_last_pass_is_counted
    Ractor.current[:genesis_leaves_out_entry] = counted.logged

    error = assert_raises(Disagreement) do
      while_swapped(Genesis::Runtime::Sound, :emit_log, WrongSoundLog::STAND_IN) { checked(game, frames: counted.pass - 1) }
    end

    assert_match(/in the pass the run stopped in/, error.message)
  ensure
    Ractor.current[:genesis_leaves_out_entry] = nil
  end

  PASSES_SEARCHED = 600 # of one game, before a game of longer passes is tried
  EARLY_PASSES = 80 # of one game, where the run checked afterwards is to be short
  MOST_TURNS_TRIED = 3000

  # The checked run of a game on past a pass no frame ends with marked as waiting. Which game has
  # one, and at what pass, is found on the cartridge itself, so it is found however long the
  # runtime's code takes.
  private def assert_every_pass_read(timed:)
    game, missed = 0.step(MOST_TURNS_TRIED, PASSES_SEARCHED / 2).lazy.filter_map do |turns|
      game = self.class.jumping(timed: timed, spun_at_first: turns)
      missed = first_pass_not_seen_waiting(game)
      [game, missed] if missed
    end.first

    refute_nil game, "every pass of every game was marked as waiting as a frame ended, so this test tests nothing"
    assert_equal missed + 1, checked(game, frames: missed + 1)[:n]
  end

  # The first pass of +game+, of the first PASSES_SEARCHED, that no frame of its cartridge ends
  # with marked as waiting. Nil for none.
  private def first_pass_not_seen_waiting(game)
    on_cartridge(game) do |probe, places|
      passes_at, waiting_at = places.values_at(Genesis::Runtime::Frame::PASSES, Genesis::Runtime::Frame::WAITING)
      found = 0
      while found < PASSES_SEARCHED
        probe.step(1)
        next unless probe.read16(waiting_at) == 1

        passes = probe.read32(passes_at)
        break found + 1 if passes > found + 1

        found = passes
      end
    end
  end

  # A game with music, and a pass of it during which a frame of the music logs a note after a
  # frame has ended with the pass counted and not yet shown. Found on the cartridge itself.
  private def game_with_music_after_its_last_pass_is_counted
    game, counted = 0.step(MOST_TURNS_TRIED, 100).lazy.filter_map do |turns|
      game = self.class.jumping(timed: false, spun_at_first: turns, music: true)
      counted = first_pass_the_music_moves_after_counted(game)
      [game, counted] if counted
    end.first

    refute_nil game, "no frame of the music followed a counted pass in any game, so this test tests nothing"
    [game, counted]
  end

  # The first such pass of +game+, of its first EARLY_PASSES (Counted), or nil.
  private def first_pass_the_music_moves_after_counted(game)
    on_cartridge(game) do |probe, places|
      passes_at, shown_at, logged_at = places.values_at(Genesis::Runtime::Frame::PASSES, Genesis::Runtime::Frame::SHOWN,
                                                        Genesis::Runtime::Sound::LOGGED)
      found = 0
      while found < EARLY_PASSES
        probe.step(1)
        passes = probe.read32(passes_at)
        next unless passes > found

        found = passes
        next if passes < 2 || probe.read32(shown_at) >= passes

        logged = probe.read16(logged_at)
        late = false
        while probe.read32(shown_at) < passes
          late ||= probe.read16(logged_at) > logged # a frame of the music, the pass not shown yet
          probe.step(1)
        end
        break Counted.new(pass: passes, logged: logged) if late
      end
    end
  end

  # What the block makes of the cartridge of +game+ in the emulator, given where its runtime keeps
  # each of its names.
  private def on_cartridge(game)
    rom = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "PASSES.bin")
      rom.write(path)
      yield VBlank::Diagnostics::GenesisProbe.new(path), rom.built.runtime
    end
  end

  private def checked_skipping_one_wait(skip)
    Ractor.current[:genesis_skips_one_wait] = skip
    while_swapped(Genesis::Runtime::Frame, :emit_show_pass, WrongShowPass::STAND_IN) { checked(counting, frames: 8) }
  ensure
    Ractor.current[:genesis_skips_one_wait] = nil
  end

  private def checked(game, frames:) = Genesis::CheckedRun.new.run(game.program(console: :genesis), frames: frames)

  private def counting
    VBlank.game("COUNT", consoles: [:genesis]) do
      screen :tiled
      n = var :n, 0
      game_loop { n += 1 }
    end
  end
end
