# frozen_string_literal: true

require "test_helper"
require "vblank/live"
require "digest"
require "fileutils"
require "made_up_original"
require "open3"
require "ractor_workers"
require "rbconfig"
require "stringio"
require "tmpdir"

# An object setup makes whose field per-frame code changes: a place the first round does not know is played.
SeedBall = Struct.new(:x)
SeedDot = Struct.new(:x, :y)

# A game written in a module, as a game file does: nothing in its block belongs to a scope, so it is
# cut loose from it.
module SeedShared
  RUNS_FILE = File.join(Dir.tmpdir, "known-seed-shared-#{Process.pid}")

  GAME = VBlank.game("SHARED", consoles: %i[gba]) do
    File.write(RUNS_FILE, "x", mode: "a")
    screen :bitmap
    ball = SeedBall.new(0)
    func :show do
      fill_rect ball.x, 10, 8, 8, :white
    end
    game_loop do
      ball.x += 1
      call :show
    end
  end
end

# Notes the setup block of each game a seed is asked for, in a test that sets
# Ractor.current[:seed_setups].
module SeedSetupLog
  def initialize(block, *, **)
    Ractor.current[:seed_setups]&.push(block.setup)
    super
  end
end
VBlank::RubyCompiler::KnownSeed.prepend(SeedSetupLog)

# Makes setting a file's times fail, as it does on a seed another user owns, in a test that sets
# Ractor.current[:refuse_to_touch].
module SeedTouchRefused
  def utime(*)
    raise Errno::EPERM if Ractor.current[:refuse_to_touch]

    super
  end
end
File.singleton_class.prepend(SeedTouchRefused)

# A game with a data pack, written to a file so a test can edit a number in its loop. A number setup
# makes and the loop changes needs a second round, so the build keeps its reading.
SEEDED_PACK_GAME = <<~RUBY
  ->(from, packs) do
    VBlank.game("SEEDPACK", consoles: %i[gba]) do
      screen :bitmap
      pack = data_pack(from: from, version: "1", cache: packs) do |slots|
        slots.numbers :out, count: 4, width: :byte, signed: false
        slots.fill_from_copy { |copy, given| given[:out][0] = copy.byte(0) }
      end
      out = table :out, pack[:out]
      ball = SeedBall.new(0)
      func :show do
        fill_rect ball.x, 10, 8, 8, :white
      end
      game_loop do
        ball.x += out[0]
        call :show
      end
    end
  end
RUBY

# A game on the compiler is built again until a round finds no place it did not know was played. The
# last round is kept with what the build read, and the next build of the game unchanged starts with
# all it knew and takes one round. A game that changed is built from nothing.
class TestKnownSeed < Minitest::Test
  include MadeUpOriginal
  include RactorWorkers

  # What stands in for KnownSeed.worth_keeping?.
  KEPT = Ractor.shareable_proc { |*| true }
  NOT_KEPT = Ractor.shareable_proc { |*| false }

  runs_on_the_main_ractor! # sets the folder the seed is kept in, and the logger, for the whole process

  def setup
    @folder = Dir.mktmpdir("known-seed-test")
    @said = StringIO.new
    @saved_logger = VBlank.logger
    VBlank.logger = VBlank::Logger.new(@said, level: :info)
    @runs_file = File.join(@folder, "setup-runs")
  end

  def teardown
    VBlank.logger = @saved_logger
    FileUtils.rm_rf(@folder)
  end

  # A number setup makes that per-frame code changes: the first build does not know it is played, so a second is needed.
  private def game_counting_runs
    runs_file = @runs_file
    VBlank.game("SEEDED", consoles: %i[gba]) do
      File.write(runs_file, "x", mode: "a")
      screen :bitmap
      ball = SeedBall.new(0)
      func :show do
        fill_rect ball.x, 10, 8, 8, :white
      end
      game_loop do
        ball.x += 1
        call :show
      end
    end
  end

  # How many times setup ran since #forget_setup_runs: a file the game's setup appends to, since what setup keeps in
  # a variable is put back before each round.
  private def setup_runs = File.exist?(@runs_file) ? File.size(@runs_file) : 0

  private def forget_setup_runs = FileUtils.rm_f(@runs_file)

  private def digest_of_build(forced: true) = digest_of(game_counting_runs, forced: forced)

  # +game+ built with the seed, as a test's library call builds it: with no record of what it reads.
  private def build_with_seed(game, settings: {})
    VBlank::RubyCompiler::KnownSeed.with(folder: @folder, forced: true) do
      game.build_rom(console: :gba, settings: settings, from_cache: false, out: StringIO.new, err: StringIO.new)
    end
  end

  # The routine of a data pack is kept with the files the process read, and every build writes the
  # kept reading again, so it must not be among them.
  def test_a_data_pack_is_read_unbuilt_again_after_an_edit_and_a_build_with_nothing_changed
    with_unpacking("compiled") { assert_equal "hit", pack_lookup_of_an_unchanged_build_after_an_edit }
  end

  def test_the_pack_of_a_plain_run_is_read_again_after_an_edit_and_a_build_with_nothing_changed
    assert_equal "hit: the pack kept for the plain run", pack_lookup_of_an_unchanged_build_after_an_edit
  end

  # Runs the block with VBLANK_UNPACK set to +way+. The class runs on the main Ractor, one test at
  # a time, since it sets state of the whole process already.
  private def with_unpacking(way)
    before = ENV.fetch("VBLANK_UNPACK", nil)
    ENV["VBLANK_UNPACK"] = way
    yield
  ensure
    ENV["VBLANK_UNPACK"] = before
  end

  # What the pack cache logs on a build with nothing changed, after a build, an edit of a number in
  # the game's loop and a build of that.
  private def pack_lookup_of_an_unchanged_build_after_an_edit
    lookup = nil
    with_folder_outside_the_temporary_one do |folder|
      file = File.join(folder, "game.rb")
      File.write(file, SEEDED_PACK_GAME)
      from = original(folder)
      build = lambda do
        VBlank::Original::RoutineBuild.forget_built
        forget_what_was_logged
        game = eval(File.read(file), TOPLEVEL_BINDING.dup, file, 1) # rubocop:disable Security/Eval -- a game file
        VBlank::Live::BuildInputs.recording(game_folder: folder) do
          VBlank::RubyCompiler::KnownSeed.with(folder: File.join(folder, "known"), forced: true) do
            cartridge_digest(game.call(from, File.join(folder, "packs")))
          end
        end
        @said.string[/\[data pack cache\] (.*)/, 1]
      end

      build.call
      File.write(file, SEEDED_PACK_GAME.sub("ball.x, 10,", "ball.x, 12,"))
      build.call

      assert_equal 1, Dir[File.join(folder, "known", "*.known")].size, "no reading was kept"
      lookup = build.call
    end
    lookup
  end

  # A game's folder is not the machine's folder for temporary files, whose reads a pack's routine
  # is not kept with.
  private def with_folder_outside_the_temporary_one
    base = VBlank.root.join(".cache", "vblank").tap(&:mkpath)
    folder = Dir.mktmpdir("known-seed-test-", base.to_s)
    yield folder
  ensure
    FileUtils.rm_rf(folder) if folder
  end

  private def forget_what_was_logged
    @said.truncate(0)
    @said.rewind
  end

  # The cartridge of +game+, built with what it reads recorded, as `vblank build` and `vblank run`
  # build. The temporary folder stands for the game's: a build also reads the files of constants
  # other tests made there, which would make the record one that is never current.
  private def digest_of(game, forced: true)
    digest = nil
    recording do
      VBlank::RubyCompiler::KnownSeed.with(folder: @folder, forced: forced) { digest = cartridge_digest(game) }
    end
    digest
  end

  private def recording(&) = VBlank::Live::BuildInputs.recording(game_folder: Dir.tmpdir, &)

  # The digest of the cartridge of +game+. Outside KnownSeed.with no build has anything kept to
  # start from, so this is a build from nothing.
  private def cartridge_digest(game)
    Digest::SHA256.hexdigest(game.build_rom(console: :gba, from_cache: false, out: StringIO.new, err: StringIO.new).buffer.to_s)
  end

  # A read past the end of an Array: tried as nil once the game settled. A line refuses the nil, and
  # the read stops the game after all.
  private def game_reading_past_the_end
    runs_file = @runs_file
    VBlank.game("SEEDED", consoles: %i[gba]) do
      File.write(runs_file, "x", mode: "a")
      screen :bitmap
      ball = SeedBall.new(0)
      items = [1, 2, 3]
      game_loop do
        ball.x += 1
        items[0] = ball.x & 3
        last = items[ball.x & 7]
        (0..last).each { |n| ball.x += n } if (ball.x & 7) < 3
        fill_rect ball.x, 10, 8, 8, :white
      end
    end
  end

  # A game that makes an object each pass, among as many as +count_file+ names that setup made. The
  # count is read by setup, so a change of it is an edit of the game.
  private def game_replacing_dots(count_file)
    VBlank.game("SEEDED", consoles: %i[gba]) do
      screen :bitmap
      count = Integer(File.read(count_file))
      dots = Array.new(count) { |i| SeedDot.new(i, i) }
      t = 0
      game_loop do
        t += 1
        dots[t % count] = SeedDot.new(t & 127, 1)
        dots.each { |dot| fill_rect dot.x, dot.y, 1, 1, :white }
      end
    end
  end

  def test_the_room_of_a_game_that_now_makes_fewer_objects_is_sized_for_those
    count_file = File.join(@folder, "count")
    File.write(count_file, "12")
    digest_of(game_replacing_dots(count_file))
    File.write(count_file, "8")

    assert_equal cartridge_digest(game_replacing_dots(count_file)), digest_of(game_replacing_dots(count_file))
  end

  # A nil test of a sprite is played only once the game settled without it, and not where its other
  # side holds a line no build makes, as here.
  private def game_testing_a_sprite
    runs_file = @runs_file
    VBlank.game("SEEDED", consoles: %i[gba]) do
      File.write(runs_file, "x", mode: "a")
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      me = nil
      func(:make) { me = sprite :dot, at: [3, 4] }
      func :look do
        if me
          me.x += 1
        else
          seen += File.read("none").size
        end
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 3
      end
    end
  end

  # The settled game is kept, with the sprite's test answered, whether or not a reading was refused.
  def test_an_unchanged_game_with_a_refused_nil_test_is_built_in_one_round
    first = digest_of(game_testing_a_sprite)
    rounds_from_nothing = setup_runs
    forget_setup_runs
    second = digest_of(game_testing_a_sprite)

    assert_equal first, second
    assert_equal 1, setup_runs, "the unchanged game starts from what was kept"
    assert_operator rounds_from_nothing, :>, 1
  end

  # A place that a `func` gives a sprite of setup's. The settled game keeps a number there, since a
  # line asks the place for nil.
  private def game_picking_up_a_sprite
    runs_file = @runs_file
    VBlank.game("SEEDED", consoles: %i[gba]) do
      File.write(runs_file, "x", mode: "a")
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      item = sprite(:dot, at: [3, 4])
      held = nil
      pass = seen = 0
      func(:pick_up) { held = item }
      func(:look) { seen += held ? 1 : 100 }
      game_loop do
        pass += 1
        call :look
        call :pick_up if pass == 3
      end
    end
  end

  def test_an_unchanged_game_that_picks_up_a_sprite_is_built_in_one_round
    first = digest_of(game_picking_up_a_sprite)
    forget_setup_runs
    second = digest_of(game_picking_up_a_sprite)

    assert_equal 1, setup_runs, "the unchanged game starts from what was kept"
    assert_equal first, second
    assert_equal cartridge_digest(game_picking_up_a_sprite), second
  end

  def test_the_second_build_takes_one_round_and_the_same_bytes
    first = digest_of_build
    rounds_without_a_seed = setup_runs
    forget_setup_runs
    second = digest_of_build

    assert_operator rounds_without_a_seed, :>, 1, "the game needs more than one round without a seed"
    assert_equal 1, setup_runs, "setup runs once with a seed"
    assert_equal first, second
    assert_match(/known seed.*used/, @said.string)
  end

  def test_a_seed_with_a_place_the_build_does_not_write_is_rejected_and_the_bytes_are_the_same
    first = digest_of_build
    rounds_without_a_seed = setup_runs
    add_unwritten_place_to_the_kept_seed
    forget_setup_runs
    second = digest_of_build

    assert_equal first, second
    assert_equal rounds_without_a_seed + 1, setup_runs, "the seeded round is thrown away and the game is built as without a seed"
    assert_match(/known seed.*rejected/, @said.string)
  end

  # A game that puts a part back asks whether a line made its object, and only a round that watches
  # the line can tell (SetupParts#unwatched_locals_asked). The seed says which line, so the seeded
  # round watches it and is the only one.
  def test_a_game_with_a_line_to_watch_takes_one_round_with_a_seed
    game = game_with_a_line_to_watch
    first = digest_of(game)
    forget_setup_runs
    second = digest_of(game)

    assert_equal 1, setup_runs, "setup runs once with a seed"
    assert_equal first, second
  end

  private def game_with_a_line_to_watch
    runs_file = @runs_file
    VBlank.game("WATCHED", consoles: %i[gba]) do
      File.write(runs_file, "x", mode: "a")
      screen :bitmap
      part :play
      ball = SeedBall.new(0).tap { |one| one.x = 3 }
      game_loop do
        ball.x += 1
        start_over :play if ball.x == 9
        fill_rect ball.x, 10, 8, 8, :white
      end
    end
  end

  # A game whose block captures nothing is made shareable (Cartridge::Game#shareable_if_possible),
  # and Ruby will not make a Binding from such a proc, which the seed key once asked for: the seed
  # was never read or kept.
  def test_the_game_of_a_module_is_cut_loose_from_its_scope
    Ractor.current[:seed_setups] = []
    digest_of_shareable_build

    assert_operator Ractor.current[:seed_setups].size, :>, 0, "the build asked for a seed"
    assert(Ractor.current[:seed_setups].all? { |setup| Ractor.shareable?(setup) }, "the block of a game in a module is made shareable")
  ensure
    Ractor.current[:seed_setups] = nil
    FileUtils.rm_f(SeedShared::RUNS_FILE)
  end

  def test_a_fault_in_the_key_is_raised_and_not_taken_for_a_missing_seed
    broken = Object.new
    def broken.setup = raise(ArgumentError, "key is broken")
    seed = VBlank::RubyCompiler::KnownSeed.new(broken, nil)

    assert_raises(ArgumentError) { seed.read_last_round }
  end

  def test_a_game_whose_block_captures_nothing_keeps_its_seed
    first = digest_of_shareable_build
    rounds_without_a_seed = shareable_setup_runs
    FileUtils.rm_f(SeedShared::RUNS_FILE)
    second = digest_of_shareable_build

    assert_operator rounds_without_a_seed, :>, 1, "the game needs more than one round without a seed"
    assert_equal 1, shareable_setup_runs, "setup runs once with a seed"
    assert_equal first, second
    assert_match(/known seed.*used/, @said.string)
  ensure
    FileUtils.rm_f(SeedShared::RUNS_FILE)
  end

  private def shareable_game = SeedShared::GAME

  private def shareable_setup_runs = File.exist?(SeedShared::RUNS_FILE) ? File.size(SeedShared::RUNS_FILE) : 0

  private def digest_of_shareable_build = digest_of(shareable_game)

  def test_a_seed_that_lacks_a_place_is_rejected_and_the_bytes_are_the_same
    first = digest_of_build
    rounds_without_a_seed = setup_runs
    change_the_kept_places(&:clear)
    forget_setup_runs
    second = digest_of_build

    assert_equal first, second
    assert_equal rounds_without_a_seed + 1, setup_runs, "the seeded round is thrown away and the game is built as without a seed"
  end

  def test_keeping_a_seed_removes_seeds_nothing_has_used_for_two_weeks
    stale = File.join(@folder, "#{'0' * 64}.known")
    File.binwrite(stale, "left by a build of an older compiler")
    thirty_days_ago = Time.now - (30 * 86_400)
    File.utime(thirty_days_ago, thirty_days_ago, stale)

    digest_of_build

    refute_path_exists stale
    assert_equal 1, Dir.glob(File.join(@folder, "*.known")).size, "the seed this build kept stays"
  end

  def test_reading_a_seed_counts_as_using_it
    digest_of_build
    kept = Dir.glob(File.join(@folder, "*.known")).first
    ten_days_ago = Time.now - (10 * 86_400)
    File.utime(ten_days_ago, ten_days_ago, kept)

    digest_of_build

    assert_operator File.mtime(kept), :>, Time.now - 60
  end

  def test_a_seed_that_cannot_be_touched_is_still_read
    digest_of_build
    forget_setup_runs
    Ractor.current[:refuse_to_touch] = true
    digest_of_build

    assert_equal 1, setup_runs, "the seed was read although its time could not be set"
  ensure
    Ractor.current[:refuse_to_touch] = nil
  end

  def test_what_a_build_that_stopped_half_way_left_beside_the_seeds_goes_with_the_old_ones
    left = File.join(@folder, "#{'1' * 64}.known.4242.99")
    File.binwrite(left, "half a seed")
    thirty_days_ago = Time.now - (30 * 86_400)
    File.utime(thirty_days_ago, thirty_days_ago, left)

    digest_of_build

    refute_path_exists left
  end

  def test_the_setting_turns_it_off
    saved = ENV.fetch("VBLANK_PARALLEL", nil)
    ENV["VBLANK_PARALLEL"] = "0"
    digest_of_build(forced: false)
    forget_setup_runs
    digest_of_build(forced: false)

    assert_operator setup_runs, :>, 1
    assert_empty Dir.glob(File.join(@folder, "*.known"))
  ensure
    ENV["VBLANK_PARALLEL"] = saved
  end

  private def add_unwritten_place_to_the_kept_seed
    change_the_kept_places do |known|
      known << VBlank::RubyCompiler::Places::Key.new(file: "elsewhere.rb", scope_start: 1, name: :never_written)
    end
  end

  # Writes the kept last round again after the block changes its list of places.
  private def change_the_kept_places
    change_what_is_kept do |settled|
      known = settled.start.known.dup
      yield known
      settled.with(start: settled.start.with(known: known))
    end
  end

  # Writes what the block makes of the kept last round in its place.
  private def change_what_is_kept
    path = Dir.glob(File.join(@folder, "*.known")).first
    File.binwrite(path, Marshal.dump(yield(Marshal.load(File.binread(path)))))
  end

  # --- an unchanged game, and one edited since ---

  # A game whose reads go past the end of an Array until +modulus_file+ says otherwise: what is kept
  # for the one is wrong for the other.
  private def game_reading_by_a_modulus(modulus_file)
    runs_file = @runs_file
    VBlank.game("SEEDED", consoles: %i[gba]) do
      File.write(runs_file, "x", mode: "a")
      screen :tiled
      modulus = Integer(File.read(modulus_file))
      ys = [4, 5, 6]
      last = 0
      t = 0
      game_loop do
        t += 1
        u = ys[t % modulus]
        draw_number t, :right, 10, :white, digits: 2
        last = u if u
        last = u
        draw_number last, :right, 20, :white, digits: 2 if last
      end
    end
  end

  def test_an_unchanged_game_is_read_once_stops_and_all_and_builds_the_same_bytes
    game = game_reading_past_the_end
    first = digest_of(game)
    assert_equal 1, @said.string.scan("last round kept").size, "of the readings that settled, the last is kept"
    forget_setup_runs

    again = digest_of(game)

    assert_equal 1, setup_runs, "what was kept is the whole answer, so one reading builds it"
    assert_equal first, again
    assert_equal cartridge_digest(game), again
  end

  def test_a_game_that_reads_a_changed_file_is_built_from_nothing
    modulus_file = File.join(@folder, "modulus")
    File.write(modulus_file, "4")
    game = game_reading_by_a_modulus(modulus_file)
    digest_of(game)
    File.write(modulus_file, "3")
    forget_setup_runs

    edited = digest_of(game)
    runs = setup_runs

    assert_equal cartridge_digest(game), edited, "the same source gives the same cartridge, whatever was built before"
    assert_operator runs, :>, 1

    # An edit after which the game still takes more than two readings: what its build keeps serves
    # the next one.
    File.write(modulus_file, "5")
    edited = digest_of(game)
    forget_setup_runs

    assert_equal edited, digest_of(game)
    assert_equal 1, setup_runs
  end

  # `vblank build` and `vblank run` build one game with other settings of the build, so each keeps a
  # last round of its own.
  def test_a_build_of_other_settings_keeps_a_last_round_of_its_own
    runs_file = @runs_file
    game = VBlank.game("SEEDED", consoles: %i[gba]) do
      File.write(runs_file, "x", mode: "a")
      screen :bitmap
      wide = setting(:wide, 8)
      xs = [4, 5, 6]
      last = 0
      t = 0
      game_loop do
        t += 1
        u = xs[t % 4]
        last = u if u
        last = u
        fill_rect last, 10, wide, 8, :white if last
      end
    end
    recording { build_with_seed(game, settings: {}) }
    forget_what_was_logged

    recording { build_with_seed(game, settings: { wide: 16 }) }

    refute_match(/used: the game is unchanged/, @said.string)
    forget_what_was_logged
    recording { build_with_seed(game, settings: {}) }

    assert_match(/used: the game is unchanged/, @said.string)
  end

  def test_a_build_again_to_keep_less_in_work_memory_keeps_its_stops
    reading_past_the_end = proc do
      screen :bitmap
      ball = SeedBall.new(0)
      items = [1, 2, 3]
      game_loop do
        ball.x += 1
        items[0] = ball.x & 3
        last = items[ball.x & 7]
        fill_rect ball.x, 10, 8, 8, :white
      end
    end
    options = VBlank::Cartridge::Options.new.with(console: :gba, consoles: %i[gba])
    VBlank::RubyCompiler::KnownSeed.with(folder: @folder, forced: true) do
      recording do
        VBlank::Console.for(:gba).load_lowering
        settled = VBlank::Cartridge::EvaluatedGame.new(VBlank.game_block(reading_past_the_end), options: options).settled_block
        assert_predicate settled, :tried_nil_answers?, "the game's first build tries its read as nil"

        unchanged = VBlank::Cartridge::EvaluatedGame.new(VBlank.game_block(reading_past_the_end), options: options).settled_block
        assert_match(/used: the game is unchanged/, @said.string)
        assert_predicate unchanged, :tried_nil_answers?, "a build from what was kept can be built again to keep less too"

        stopping = VBlank::Cartridge::EvaluatedGame.new(settled.stopping_again([]), options: options).settled_block

        refute_predicate stopping, :tried_nil_answers?, "kept findings took the stops away again"
      end
    end
  end

  def test_a_last_round_another_vblank_kept_is_not_used
    first = digest_of_build
    change_what_is_kept { |settled| settled.with(library: settled.library.merge("files" => "another")) }
    forget_setup_runs

    assert_equal first, digest_of_build
    assert_operator setup_runs, :>, 1
    assert_match(/miss: VBlank changed/, @said.string)
  end

  # The line that refuses the nil is gone with the file's word, and nothing else of the program is:
  # only the record of what was read tells the two apart (see the last test).
  def test_a_read_no_longer_refused_is_nil_as_in_a_build_from_nothing
    debug = File.join(@folder, "debug")
    File.write(debug, "on")
    stopping = digest_of(game_refusing_a_nil_by(debug))
    File.write(debug, "off")

    edited = digest_of(game_refusing_a_nil_by(debug))

    refute_equal stopping, edited
    assert_equal cartridge_digest(game_refusing_a_nil_by(debug)), edited
  end

  private def game_refusing_a_nil_by(debug)
    VBlank.game("REFUSED", consoles: %i[gba]) do
      screen :bitmap
      refusing = File.read(debug) == "on"
      ys = [4, 5, 6]
      last = 0
      t = 0
      game_loop do
        t += 1
        u = ys[t % 4]
        range = 0...u if refusing # rubocop:disable Lint/UselessAssignment
        last += u if t % 4 != 3
        fill_rect last % 200, 10, 8, 8, :white
      end
    end
  end

  # What is kept is one build's answer, so each of these builds has a place of its own for it, and
  # they do not write over one another in turn.
  def test_builds_of_one_block_that_differ_each_keep_a_last_round
    by_count = [2, 3].map { |count| proc { digest_of(game_of_dots(count)) } }
    by_console = %i[gba gbc].map { |console| proc { recording { build_on(console) } } }
    by_shortcuts = [[], [:place_checks]].map { |off| proc { recording { settle_with(off) } } }

    [by_count, by_console, by_shortcuts].each do |builds|
      FileUtils.rm_f(Dir.glob(File.join(@folder, "*.known")))
      builds.each(&:call)

      assert_equal 2, Dir.glob(File.join(@folder, "*.known")).size
    end
  end

  private def game_of_dots(count)
    VBlank.game("DOTS", consoles: %i[gba]) do
      screen :bitmap
      dots = Array.new(count) { |i| SeedDot.new(i, i) }
      game_loop do
        dots.each do |dot|
          dot.x += 1
          fill_rect dot.x & 127, dot.y, 1, 1, :white
        end
      end
    end
  end

  private def dot_block
    proc do
      screen :tiled
      ball = SeedBall.new(0)
      game_loop do
        ball.x += 1
        draw_number ball.x, 8, 8, :white, digits: 5
      end
    end
  end

  private def build_on(console)
    settle(VBlank.game_block(dot_block), VBlank::Cartridge::Options.new.with(console: console, consoles: %i[gba gbc]))
  end

  private def settle_with(off)
    settings = VBlank::RubyCompiler::Settings.new(shortcuts: VBlank::RubyCompiler::Shortcuts.without(*off))
    settle(VBlank::RubyCompiler.game_block(dot_block, settings), VBlank::Cartridge::Options.new.with(console: :gba, consoles: %i[gba]))
  end

  private def settle(block, options)
    VBlank::Console.for(options.console).load_lowering
    VBlank::RubyCompiler::KnownSeed.with(folder: @folder, forced: true) do
      VBlank::Cartridge::EvaluatedGame.new(block, options: options).settled_block
    end
  end

  # A change of such a game's text could not be seen, so nothing is kept to be taken for it.
  def test_a_game_whose_file_the_record_leaves_out_keeps_no_last_round
    file = File.join(@folder, "left_out.rb")
    File.write(file, <<~GAME)
      VBlank.game("LEFT OUT", consoles: %i[gba]) do
        screen :bitmap
        ball = Struct.new(:x).new(0)
        game_loop do
          ball.x += 1
          fill_rect ball.x, 10, 8, 8, :white
        end
      end
    GAME
    load file
    recording do
      VBlank::Live::BuildInputs.leave_out(@folder)
      build_with_seed(VBlank.registered_games.last)
    end

    assert_match(/game read 2 times/, @said.string)
    assert_empty Dir.glob(File.join(@folder, "*.known"))
  end

  # An object made once as the game plays is found by stopping the build and starting it again, and
  # what is kept says nothing of it.
  def test_a_game_that_makes_an_object_once_as_it_plays_keeps_no_last_round
    runs_file = @runs_file
    game = VBlank.game("MADE", consoles: %i[gba]) do
      File.write(runs_file, "x", mode: "a")
      screen :bitmap
      ball = nil
      t = 0
      game_loop do
        t += 1
        if t > 3
          ball ||= SeedBall.new(t)
          ball.x += 1
          fill_rect ball.x & 127, 10, 8, 8, :white
        end
      end
    end
    digest_of(game)

    assert_operator setup_runs, :>, 1
    assert_empty Dir.glob(File.join(@folder, "*.known"))
  end

  def test_a_last_round_not_worth_keeping_is_not_kept
    saved = ENV.fetch("VBLANK_PARALLEL", nil)
    ENV["VBLANK_PARALLEL"] = "1"
    [false, true].each do |worth|
      while_swapped(VBlank::RubyCompiler::KnownSeed, :worth_keeping?, worth ? KEPT : NOT_KEPT) do
        digest_of_build(forced: false)
      end

      assert_equal worth ? 1 : 0, Dir.glob(File.join(@folder, "*.known")).size
    end
  ensure
    ENV["VBLANK_PARALLEL"] = saved
  end

  # --- a kept round that is not the game's build, for a cause no record holds ---

  # A game whose +line+ is built only where +unseen+, a Hash of the test's that no record sees,
  # says so by the time of a later build.
  private def game_changed_unseen(unseen)
    VBlank.game("UNSEEN", consoles: %i[gba]) do
      screen :bitmap
      ball = SeedBall.new(0)
      other = SeedBall.new(3)
      balls = [SeedBall.new(1), SeedBall.new(2)]
      game_loop do
        ball.x += 1
        fill_rect ball.x & 127, 10, 8, 8, :white
        other.x += 1 if unseen[:moves]
        balls[ball.x & 1] = SeedBall.new(ball.x) if unseen[:makes]
        fill_rect (other.x + balls[0].x) & 127, 30, 8, 8, :red
      end
    end
  end

  def test_a_kept_round_that_finds_something_new_is_thrown_away
    { moves: /rejected: [1-9]\d* places added/, makes: /rejected: a once or a changing object/ }.each do |change, why|
      unseen = {}
      digest_of(game_changed_unseen(unseen))
      unseen[change] = true

      again = digest_of(game_changed_unseen(unseen))

      assert_match why, @said.string
      assert_equal cartridge_digest(game_changed_unseen(unseen)), again
      FileUtils.rm_f(Dir.glob(File.join(@folder, "*.known")))
    end
  end

  # A game that asks whether its sprite is there yet, only where +unseen+ says so. The build's own
  # answer is that it is, and with that the line builds nothing.
  private def game_asking_for_a_sprite_unseen(unseen)
    VBlank.game("UNSEEN", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = seen = 0
      me = nil
      func(:make) { me = sprite :dot, at: [3, 4] }
      func :look do
        seen += 1 if unseen[:asks] && !me
        seen += 10 if pass == 5
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 3
        draw_number seen, 10, 10, :white
      end
    end
  end

  def test_a_kept_round_with_a_nil_test_nothing_has_settled_is_thrown_away
    unseen = {}
    digest_of(game_asking_for_a_sprite_unseen(unseen))
    unseen[:asks] = true

    again = digest_of(game_asking_for_a_sprite_unseen(unseen))

    assert_match(/rejected: 0 places added, 0 not needed/, @said.string)
    assert_equal cartridge_digest(game_asking_for_a_sprite_unseen(unseen)), again
  end

  def test_a_kept_round_that_stops_is_thrown_away_and_the_game_built_from_nothing
    busy = File.join(@folder, "busy")
    first = digest_of(game_stopped_by(busy))
    File.write(busy, "")

    assert_equal first, digest_of(game_stopped_by(busy))
    assert_match(/rejected: the round stopped with RuntimeError/, @said.string)
  end

  # A game whose setup stops the first reading after the file +busy+ is made, as a full disk or a
  # network folder would, and not the next. A command takes the file away, which no record sees.
  private def game_stopped_by(busy)
    VBlank.game("STOPS", consoles: %i[gba]) do
      raise "the disk was busy" if `rm '#{busy}' 2>/dev/null && echo busy`.include?("busy")

      screen :bitmap
      ball = SeedBall.new(0)
      game_loop do
        ball.x += 1
        fill_rect ball.x, 10, 8, 8, :white
      end
    end
  end

  # A game whose reads past an Array's end depend on +modulus+, a line of Ruby that gives a number.
  # Its readings take long beside what keeping the last one does (the rows drawn give them work), so
  # a build in a process of its own keeps it.
  private def write_game_reading_by(path, modulus:, before: "")
    File.write(path, <<~GAME)
      #{before}
      VBlank.game "BY", consoles: %i[gba] do
        screen :bitmap
        modulus = #{modulus}
        xs = [4, 5, 6]
        last = 0
        t = 0
        game_loop do
          t += 1
          u = xs[t % modulus]
          last = u if u
          last = u
          fill_rect last, 10, 8, 8, :white if last
          48.times { |row| fill_rect row, 40, 1, 1, :red if last }
        end
      end
    GAME
  end

  # `vblank build` of the game at +path+ run as a person runs it, in a process of its own, its
  # places kept in the folder +known+ names: what it said, and the digest of the cartridge.
  private def vblank_build(path, known: "known")
    env = { "VBLANK_LOG" => "info", "VBLANK_PARALLEL" => "1", "VBLANK_CACHE_KNOWN_PATH" => File.join(@folder, known),
            "RUBYOPT" => [ENV.fetch("RUBYOPT", nil), "-r#{keeping_every_last_round}"].compact.join(" ") }
    out = File.join(@folder, "built.gba")
    command = [RbConfig.ruby, "-I", VBlank.root.join("lib").to_s, VBlank.root.join("bin", "vblank").to_s, "build", path, "-o", out]
    said, status = Open3.capture2e(env, *command)
    assert_predicate status, :success?, said
    [said, Digest::SHA256.file(out).hexdigest]
  end

  # A file that has a `vblank build` keep every last round. A small game's readings take about as
  # long as keeping them, so whether they are kept turns on how busy the machine is.
  private def keeping_every_last_round
    path = File.join(@folder, "keep_every_last_round.rb")
    File.write(path, <<~RUBY)
      require #{VBlank.root.join("lib", "vblank").to_s.dump}
      require #{VBlank.root.join("lib", "vblank", "ruby_compiler").to_s.dump}
      def (VBlank::RubyCompiler::KnownSeed).worth_keeping?(*) = true
    RUBY
    path
  end

  def test_vblank_build_of_an_unchanged_game_reads_it_once
    path = File.join(@folder, "unchanged.rb")
    write_game_reading_by(path, modulus: "4")

    first_said, first = vblank_build(path)
    said, again = vblank_build(path)

    assert_match(/known seed\] last round kept/, first_said)
    assert_match(/used: the game is unchanged/, said)
    assert_equal first, again
  end

  # A file that was not there when the game was built is no file the build read, so the record does
  # not see it appear. The game the kept findings make is another, so it is built from nothing.
  def test_an_edit_the_record_does_not_see_builds_what_a_build_from_nothing_builds
    path = File.join(@folder, "optional.rb")
    write_game_reading_by(path, modulus: "defined?(LOCAL_MODULUS) ? LOCAL_MODULUS : 4",
                                before: "begin\n  require_relative \"local\"\nrescue LoadError\n  nil\nend")
    vblank_build(path)
    File.write(File.join(@folder, "local.rb"), "LOCAL_MODULUS = 3\n")

    said, edited = vblank_build(path)
    _, from_nothing = vblank_build(path, known: "empty")

    refute_match(/used: the game is unchanged/, said)
    assert_equal from_nothing, edited
  end

  # What a build read is taken down after the game's files are loaded, so a file saved in between is
  # kept with its new text and the findings of its old.
  def test_a_file_saved_while_the_build_runs_is_built_from_nothing_next_time
    path = File.join(@folder, "saved.rb")
    File.write(File.join(@folder, "local.rb"),
               "LOCAL_MODULUS = 4\nFile.write(__FILE__, \"LOCAL_MODULUS = 3\\n\")\n")
    write_game_reading_by(path, modulus: "LOCAL_MODULUS", before: "require_relative \"local\"")
    vblank_build(path)

    said, edited = vblank_build(path)
    _, from_nothing = vblank_build(path, known: "empty")

    refute_match(/used: the game is unchanged/, said)
    assert_equal from_nothing, edited
  end

  def test_a_game_read_once_keeps_no_last_round
    runs_file = @runs_file
    game = VBlank.game("ONCE", consoles: %i[gba]) do
      File.write(runs_file, "x", mode: "a")
      screen :bitmap
      game_loop { fill_rect 1, 2, 3, 4, :white }
    end
    digest_of(game)

    assert_equal 1, setup_runs
    assert_empty Dir.glob(File.join(@folder, "*.known"))
  end

  def test_a_last_round_is_kept_where_what_it_saves_took_clearly_longer_than_keeping_it
    assert VBlank::RubyCompiler::KnownSeed.worth_keeping?(0.5, 0.05)
    refute VBlank::RubyCompiler::KnownSeed.worth_keeping?(0.1, 0.05)
  end

  def test_a_file_written_again_changes_the_state_of_its_folder
    file = File.join(@folder, "part.rb")
    File.write(file, "one")
    before = VBlank::RubyCompiler::KnownSeed.files_state(@folder)

    assert_equal before, VBlank::RubyCompiler::KnownSeed.files_state(@folder)

    File.write(file, "two")
    File.utime(Time.now, File.mtime(file) + 1, file)

    refute_equal before, VBlank::RubyCompiler::KnownSeed.files_state(@folder)
  end

  # The limit KnownSeed states. What a command prints is nothing the build read, and where all it
  # does is take away the reason a read stops the game, the program is the same with the stop kept:
  # the game then stops where a build from nothing gives nil.
  def test_an_unseen_input_that_only_takes_away_the_reason_for_a_stop_leaves_the_stop
    path = File.join(@folder, "limit.rb")
    File.write(path, <<~GAME)
      VBlank.game "LIMIT", consoles: %i[gba] do
        screen :bitmap
        debug = `cat '\#{File.join(__dir__, "debug")}' 2>/dev/null` == "on"
        ys = [4, 5, 6]
        last = 0
        t = 0
        game_loop do
          t += 1
          u = ys[t % 4]
          range = 0...u if debug
          last = last + u if t % 4 != 3
          fill_rect last % 200, 10, 8, 8, :white
          48.times { |row| fill_rect row, 40, 1, 1, :red }
        end
      end
    GAME
    File.write(File.join(@folder, "debug"), "on")
    vblank_build(path)
    File.delete(File.join(@folder, "debug"))

    said, kept = vblank_build(path)
    _, from_nothing = vblank_build(path, known: "empty")

    assert_match(/used: the game is unchanged/, said)
    refute_equal from_nothing, kept
  end
end
