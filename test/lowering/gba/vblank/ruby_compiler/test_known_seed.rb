# frozen_string_literal: true

require "test_helper"
require "vblank/live"
require "digest"
require "fileutils"
require "open3"
require "rbconfig"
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

  # +game+ built with the seed, as a test's library call builds it: with no record of what it reads.
  private def build_with_seed(game, settings: {})
    VBlank::RubyCompiler::KnownSeed.with(folder: @folder, forced: true) do
      game.build_rom(console: :gba, settings: settings, from_cache: false, out: StringIO.new, err: StringIO.new)
    end
  end

  private def forget_what_was_logged
    @said.truncate(0)
    @said.rewind
  end

  # The cartridge of +game+, built as `vblank run` builds: allowed to start from the places kept
  # for a game since edited, unless +from_kept_places+ is false, as for `vblank build`.
  private def digest_of(game, forced: true, from_kept_places: true)
    built = lambda do |*|
      Digest::SHA256.hexdigest(game.build_rom(console: :gba, from_cache: false, out: StringIO.new, err: StringIO.new).buffer.to_s)
    end
    VBlank::RubyCompiler::KnownSeed.with(folder: @folder, forced: forced) do
      from_kept_places ? VBlank::RubyCompiler::KnownSeed.starting_from_kept_places(err: StringIO.new, &built) : built.call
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

  # A nil test of a sprite is played only once the game settled without it, and not where its other
  # side holds a line no build makes.
  private def game_testing_a_sprite(reads_a_file:)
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
          seen += reads_a_file ? File.read("none").size : 1
        end
      end
      game_loop do
        pass += 1
        call :look
        call :make if pass == 3
      end
    end
  end

  def test_a_game_that_tests_a_sprite_for_nil_is_built_the_same_from_its_seed
    first = digest_of(game_testing_a_sprite(reads_a_file: false))
    rounds_without_a_seed = setup_runs
    forget_setup_runs
    second = digest_of(game_testing_a_sprite(reads_a_file: false))

    assert_equal first, second
    assert_equal 1, setup_runs, "the seed holds which tests are played"
    assert_operator rounds_without_a_seed, :>, 1
  end

  # The settled game is kept, with the sprite's test answered, whether or not a reading was refused.
  def test_an_unchanged_game_with_a_refused_nil_test_is_built_in_one_round
    first = digest_of_recorded_build(game_testing_a_sprite(reads_a_file: true))
    rounds_from_nothing = setup_runs
    forget_setup_runs
    second = digest_of_recorded_build(game_testing_a_sprite(reads_a_file: true))

    assert_equal first, second
    assert_equal 1, setup_runs, "the unchanged game starts from what was kept"
    assert_operator rounds_from_nothing, :>, 1
  end

  # An edit that gives the other side such a line: the seed says the test is played.
  def test_a_seed_that_plays_a_nil_test_does_not_refuse_a_game_whose_other_side_cannot_be_built
    digest_of(game_testing_a_sprite(reads_a_file: false))
    seeded = digest_of(game_testing_a_sprite(reads_a_file: true))
    FileUtils.rm_f(Dir.glob(File.join(@folder, "*.known")))

    assert_equal digest_of(game_testing_a_sprite(reads_a_file: true)), seeded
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

  private def digest_of_shareable_build = digest_of(shareable_game)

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

  # --- an unchanged game, and one edited since ---

  # The block, a build, run with what it reads recorded, as `vblank build` and `vblank run` run
  # theirs. The temporary folder stands for the game's: a build also reads the files of constants
  # other tests made there, which would make the record one that is never current.
  private def recording(&)
    VBlank::Live::BuildInputs.recording(game_folder: Dir.tmpdir, &)
  end

  private def digest_of_recorded_build(game)
    digest = nil
    recording { digest = digest_of(game, from_kept_places: false) }
    digest
  end

  private def digest_with_no_seed(game)
    Digest::SHA256.hexdigest(game.build_rom(console: :gba, from_cache: false, out: StringIO.new, err: StringIO.new).buffer.to_s)
  end

  # A line that takes no nil, so that the read it is given stops the game.
  LINE_TAKING_NO_NIL = "(0..v).each { |n| s += n } if k < 3"

  # Edits of one line of a game, before and after, around reads tried as nil.
  EDITS_AROUND_TRIED_READS = [
    [LINE_TAKING_NO_NIL, "s += 1"], ["s += 1", LINE_TAKING_NO_NIL], [LINE_TAKING_NO_NIL, "(0..2).each { |n| s += n } if k < 3"],
    [LINE_TAKING_NO_NIL, "s += v ? 1 : 2"], ["h[0] = v if r == 1", "s += 1"], ["s += 1", "h[0] = v if r == 1"],
    ["f.move_to(v, 4) if k < 3", "f.move_to(v || 0, 4)"], ["f.move_to(v || 0, 4)", "f.move_to(v, 4) if k < 3"],
    ["w = v\n s += w || 1", "w = v\n s += 1"], ["w = v\n s += 1", "w = v\n s += w || 1"],
    ["if r == 1\n#{LINE_TAKING_NO_NIL}\nend", "if r == 1\ns += 1\nend"], ["s += 1", "s += 1"],
    [LINE_TAKING_NO_NIL, "#{LINE_TAKING_NO_NIL} # as before"]
  ].freeze

  # A game edited and played with `vblank run` is the game a build from nothing makes, whatever was
  # tried as nil in the build before the edit.
  def test_an_edited_game_started_from_kept_places_is_the_game_built_from_nothing
    EDITS_AROUND_TRIED_READS.each_with_index do |(before, after), at|
      path = File.join(@folder, "edited_#{at}.rb")
      digest_of(written_game(path, before, at))
      edited = written_game(path, after, at + 100)

      assert_equal digest_with_no_seed(edited), digest_of(edited), "#{before.inspect} changed to #{after.inspect}"
    end
  end

  # The kept places try no read, so a line the edit adds that takes no nil refuses nothing of
  # theirs: the read is tried after the seeded round, as in a build from nothing.
  def test_a_line_that_takes_no_nil_added_to_an_edited_game_builds_as_from_nothing
    path = File.join(@folder, "refused_try.rb")
    digest_of(written_game(path, "w = xs[k % 4]\n s += 1", 0))
    edited = written_game(path, "w = xs[k % 4]\n s += 1\n (0..w).each { |n| s += n } if k < 3", 100)
    forget_what_was_logged
    seeded = digest_of(edited)

    assert_match(/\[known seed\] used: \d+ places, one round/, @said.string)
    assert_equal digest_with_no_seed(edited), seeded
  end

  # A place that a `func` gives a sprite of setup's keeps a number while a line asks it for nil. An
  # edit that takes the line out takes the number out, and one that puts it back brings it back.
  def test_an_edit_of_a_nil_test_of_a_picked_up_sprite_is_the_game_built_from_nothing
    path = File.join(@folder, "picked_up.rb")
    asked = "s += held ? 1 : 100"
    [asked, "s += 1", asked, "s += held ? 2 : 100"].each_with_index do |line, at|
      edited = game_picking_up(path, line, at * 100)

      assert_equal digest_with_no_seed(edited), digest_of(edited), "edit #{at}, #{line.inspect}"
    end
  end

  # The game whose `look` runs +line+, written as #written_game writes one.
  private def game_picking_up(path, line, age)
    File.write(path, <<~GAME)
      VBlank.game "PICKED", consoles: %i[gba] do
        image(:dot, "r" => :red) { (["rrrrrrrr"] * 8).join("\\n") }
        item = sprite(:dot, at: [0, 0])
        held = nil
        k = s = 0
        func(:pick_up) { held = item }
        func(:look) { #{line} }
        game_loop do
          k += 1
          call :look
          call :pick_up if k == 3
        end
      end
    GAME
    File.utime(Time.now + age, Time.now + age, path)
    Module.new.module_eval(File.read(path), path, 1)
  end

  # The game whose loop runs +line+, written to +path+ and read as a game file is, +age+ seconds on
  # from now so that each writing of the file is seen.
  private def written_game(path, line, age)
    File.write(path, <<~GAME)
      VBlank.game "EDITED", consoles: %i[gba] do
        image(:dot, "r" => :red) { (["rrrrrrrr"] * 8).join("\\n") }
        f = sprite(:dot, at: [0, 0])
        xs = [1, 2, 3]
        h = [0]
        k = s = v = w = r = 0
        game_loop do
          k += 1
          v = xs[k % 5]
          #{line}
          r = 1
        end
      end
    GAME
    File.utime(Time.now + age, Time.now + age, path)
    Module.new.module_eval(File.read(path), path, 1)
  end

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
    game = game_reading_past_the_end(ends_range: true)
    first = digest_of_recorded_build(game)
    forget_setup_runs

    again = digest_of_recorded_build(game)

    assert_equal 1, setup_runs, "what was kept is the whole answer, so one reading builds it"
    assert_equal first, again
    assert_equal digest_with_no_seed(game), again
  end

  def test_a_game_that_reads_a_changed_file_is_built_from_nothing
    modulus_file = File.join(@folder, "modulus")
    File.write(modulus_file, "4")
    game = game_reading_by_a_modulus(modulus_file)
    digest_of_recorded_build(game)
    File.write(modulus_file, "3")
    forget_setup_runs

    edited = digest_of_recorded_build(game)
    runs = setup_runs

    assert_equal digest_with_no_seed(game), edited, "the same source gives the same cartridge, whatever was built before"
    assert_operator runs, :>, 1

    # An edit after which the game still takes more than two readings: what its build keeps serves
    # the next one.
    File.write(modulus_file, "5")
    edited = digest_of_recorded_build(game)
    forget_setup_runs

    assert_equal edited, digest_of_recorded_build(game)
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

        stopping = VBlank::Cartridge::EvaluatedGame.new(settled.stopping_again([]), options: options).settled_block

        refute_predicate stopping, :tried_nil_answers?, "kept findings took the stops away again"
      end
    end
  end

  def test_a_build_allowed_to_start_from_kept_places_says_so_only_when_it_stands
    calls = 0
    said = StringIO.new
    digest_of_build # keeps the places

    result = VBlank::RubyCompiler::KnownSeed.starting_from_kept_places(err: said) do |err|
      build_with_seed(game_counting_runs)
      calls += 1
      err.puts "from places of a game since edited" if calls == 1
      raise VBlank::BuildError, "from places of a game since edited" if calls == 1

      err.puts "from nothing"
      :built
    end

    assert_equal [2, :built], [calls, result]
    assert_equal "from nothing\n", said.string
  end

  def test_a_refusal_of_a_build_that_started_from_nothing_is_told_at_once
    calls = 0
    said = StringIO.new

    assert_raises(VBlank::BuildError) do
      VBlank::RubyCompiler::KnownSeed.starting_from_kept_places(err: said) do |err|
        calls += 1
        err.puts "the reasons"
        raise VBlank::BuildError, "stopped"
      end
    end

    assert_equal 1, calls
    assert_equal "the reasons\n", said.string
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
    digest_of_recorded_build(game)

    assert_equal 1, setup_runs
    assert_empty Dir.glob(File.join(@folder, "*.*.known"))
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
