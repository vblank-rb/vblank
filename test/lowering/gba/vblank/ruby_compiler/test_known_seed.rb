# frozen_string_literal: true

require "test_helper"
require "digest"
require "fileutils"
require "stringio"
require "tmpdir"

# A game on the compiler is built again until a round finds no place it did not know was played. The places a
# build settled on are kept, and the next build of the game starts with them and takes one round, as long as that
# round finds nothing new and writes every place the seed holds.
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
  def initialize(block, options)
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

class TestKnownSeed < Minitest::Test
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

  private def digest_of(game, forced: true)
    VBlank::RubyCompiler::KnownSeed.with(folder: @folder, forced: forced) do
      Digest::SHA256.hexdigest(game.build_rom(console: :gba, from_cache: false, out: StringIO.new, err: StringIO.new).buffer.to_s)
    end
  end

  # A read past the end of an Array whose answer no line uses: tried as nil once the game settled.
  # With +ends_range+ a line refuses the nil, and the read stops the game after all.
  private def game_reading_past_the_end(ends_range:)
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
        (0..last).each { |n| ball.x += n } if ends_range && (ball.x & 7) < 3
        fill_rect ball.x, 10, 8, 8, :white
      end
    end
  end

  # A game that makes an object each pass, among as many as +count_file+ names that setup made. The
  # count is read by setup, so two counts are one game to the seed, as an edit of the source is.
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

  # An edit that lowers the count: the seed holds the size the room had for the count before.
  def test_a_seed_kept_for_more_objects_than_setup_now_makes_does_not_size_their_room
    count_file = File.join(@folder, "count")
    File.write(count_file, "12")
    digest_of(game_replacing_dots(count_file))
    File.write(count_file, "8")
    seeded = digest_of(game_replacing_dots(count_file))
    FileUtils.rm_f(Dir.glob(File.join(@folder, "*.known")))

    assert_equal digest_of(game_replacing_dots(count_file)), seeded
  end

  # What is kept is what the game knew before the try, which the next build makes again.
  def test_a_game_with_a_read_tried_as_nil_is_built_the_same_from_its_seed
    [false, true].each do |ends_range|
      FileUtils.rm_rf(@folder)
      first = digest_of(game_reading_past_the_end(ends_range: ends_range))
      rounds_without_a_seed = setup_runs
      forget_setup_runs
      second = digest_of(game_reading_past_the_end(ends_range: ends_range))
      rounds = setup_runs
      forget_setup_runs

      assert_equal first, second
      assert_operator rounds, :<, rounds_without_a_seed, "the seed saves the rounds before the try"
      assert_match(/known seed.*used/, @said.string)
    end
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

  # A place found in an early round and never written again stays known in an unseeded build too, so the seed records it
  # as unneeded and the seeded round is the same round.
  def test_a_place_the_settled_build_left_unwritten_and_the_seed_records_is_accepted
    first = digest_of_build
    add_unwritten_place_to_the_kept_seed(recorded: true)
    forget_setup_runs
    second = digest_of_build

    assert_equal first, second
    assert_equal 1, setup_runs
    assert_match(/known seed.*used/, @said.string)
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

    assert_raises(ArgumentError) { seed.read }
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

  private def digest_of_shareable_build
    VBlank::RubyCompiler::KnownSeed.with(folder: @folder, forced: true) do
      Digest::SHA256.hexdigest(shareable_game.build_rom(console: :gba, from_cache: false, out: StringIO.new, err: StringIO.new).buffer.to_s)
    end
  end

  def test_a_seed_that_lacks_a_place_is_rejected_and_the_bytes_are_the_same
    first = digest_of_build
    rounds_without_a_seed = setup_runs
    keep_the_seed_with(&:clear)
    forget_setup_runs
    second = digest_of_build

    assert_equal first, second
    assert_equal rounds_without_a_seed + 1, setup_runs, "the seeded round is thrown away and the game is built as without a seed"
  end

  def test_a_seed_that_was_rejected_twice_in_a_row_is_left_alone_for_a_while
    first = digest_of_build
    rounds_without_a_seed = setup_runs
    keep_the_seed_with(strikes: 2) { |_known| nil }
    forget_setup_runs
    second = digest_of_build

    assert_equal first, second
    assert_equal rounds_without_a_seed, setup_runs, "a good seed with two strikes is not tried, so the game takes its usual rounds"
  end

  def test_a_seed_that_is_accepted_loses_its_strikes
    digest_of_build
    keep_the_seed_with(strikes: 1) { |_known| nil }
    digest_of_build
    forget_setup_runs
    digest_of_build

    assert_equal 1, setup_runs, "the seed was accepted after one strike, and is still tried"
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

  private def add_unwritten_place_to_the_kept_seed(recorded: false)
    keep_the_seed_with(unneeded_extra: recorded) do |known|
      known << VBlank::RubyCompiler::Places::Key.new(file: "elsewhere.rb", scope_start: 1, name: :never_written)
    end
  end

  # Writes the kept seed again after the block changes its list of places.
  private def keep_the_seed_with(strikes: 0, unneeded_extra: false)
    path = Dir.glob(File.join(@folder, "*.known")).first
    entry = Marshal.load(File.binread(path))
    known = entry.known.dup
    yield known
    File.binwrite(path, Marshal.dump(entry.with(known: known, strikes: strikes,
                                                unneeded: unneeded_extra ? (known - entry.known).to_a : entry.unneeded)))
  end
end
