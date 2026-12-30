# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "json"
require "running_child"

# A cache folder a game asks for by name is kept tidy for free: its own place, limits a game or a
# person may set, entries removed on use, and nothing removed from a folder VBlank did not make.
class TestKeptFolder < Minitest::Test
  include RunningChild

  KeptFolder = VBlank::Cartridge::KeptFolder
  DAY = 86_400

  def setup
    @repository = File.realpath(Dir.mktmpdir("kept-folder-test"))
    FileUtils.mkdir_p(File.join(@repository, ".git"))
    @game_file = File.join(@repository, "game.rb")
  end

  def teardown
    FileUtils.rm_rf(@repository)
  end

  private

  def folder(kind = "things", env: {}, **options)
    KeptFolder.for(kind, from: @game_file, env: env, **options)
  end

  def default_path(kind = "things") = File.join(@repository, ".cache", "vblank", kind)

  def age(path, days)
    stamp = Time.now - (days * DAY)
    File.utime(stamp, stamp, path)
  end

  # A file entry made days ago, in the folder of +kind+ before the folder is first asked for.
  def old_file(kind, name, days:, bytes: 10, folder_path: default_path(kind))
    FileUtils.mkdir_p(folder_path)
    File.binwrite(File.join(folder_path, name), "x" * bytes)
    age(File.join(folder_path, name), days)
  end

  def names(path) = Dir.children(path).reject { it.start_with?(".") }.sort

  # A link at +path+ to +target+, or a skip on a machine that does not let this user make one.
  private def link!(target, path)
    File.symlink(target, path)
  rescue NotImplementedError, Errno::EACCES, Errno::EPERM
    skip_for_machine "this machine does not let a test make a link"
  end

  public

  # --- where it is, and what limits it has ---

  # A data pack's routine is kept with the files the process read (Original::FilesRead), and the
  # files a kept folder keeps for itself, which another run may write or remove, are no input of it.
  def test_keeping_a_folder_notes_no_file_as_read
    FileUtils.mkdir_p(default_path("others"))
    File.write(File.join(default_path("others"), KeptFolder::MARKER), JSON.generate("kind" => "others", "days" => 1))

    read, = VBlank::Original::FilesRead.recording do
      folder("things").path
      folder("trees", entries: :folders).entry("one") { |building| File.write(File.join(building, "made"), "x") }
    end

    assert_empty read
  end

  def test_a_kind_with_no_settings_is_a_folder_of_its_own_in_the_repository_cache
    assert_equal default_path, folder.path
    assert_path_exists default_path
    assert_equal "*\n", File.read(File.join(@repository, ".cache", "vblank", ".gitignore"))
  end

  def test_a_relative_path_the_game_names_is_from_its_repository
    kept = folder("films", path: ".cache/films")

    assert_equal File.join(@repository, ".cache", "films"), kept.path
  end

  def test_a_person_moves_the_folder_with_the_kinds_variable_which_beats_the_games_path
    elsewhere = File.join(@repository, "elsewhere")
    found = folder("films", path: ".cache/films", env: { "VBLANK_CACHE_FILMS_PATH" => elsewhere })

    assert_equal elsewhere, found.path
  end

  def test_limits_come_from_the_kinds_variable_then_the_all_kinds_variable_then_the_game
    assert_equal [14, 256], folder.limits.to_h.values
    assert_equal [30, 64], folder(days: 30, megabytes: 64).limits.to_h.values
    all = { "VBLANK_CACHE_DAYS" => "7", "VBLANK_CACHE_MB" => "8" }

    assert_equal [7, 8], folder(days: 30, megabytes: 64, env: all).limits.to_h.values
    own = all.merge("VBLANK_CACHE_THINGS_DAYS" => "3", "VBLANK_CACHE_THINGS_MB" => "4")

    assert_equal [3, 4], folder(days: 30, env: own).limits.to_h.values
  end

  def test_a_size_of_nought_or_nil_means_no_cap
    assert_nil folder(megabytes: nil).limits.megabytes
    assert_nil folder(env: { "VBLANK_CACHE_MB" => "0" }).limits.megabytes
  end

  def test_a_setting_that_is_not_a_positive_number_is_refused_naming_the_variable
    bad = { "VBLANK_CACHE_THINGS_DAYS" => "soon" }
    error = assert_raises(KeptFolder::SettingError) { folder(env: bad) }
    assert_includes error.message, "VBLANK_CACHE_THINGS_DAYS"
    assert_raises(KeptFolder::SettingError) { folder(days: 0) }
  end

  def test_a_kind_that_is_not_a_name_is_refused
    assert_raises(ArgumentError) { folder("../elsewhere") }
  end

  # --- never in a folder VBlank did not make ---

  def test_a_path_that_holds_other_files_is_refused_and_nothing_in_it_is_removed
    mine = File.join(@repository, "src")
    old_file("things", "precious.rb", days: 400, folder_path: mine)

    error = assert_raises(KeptFolder::NotACache) { folder(path: mine).path }

    assert_includes error.message, mine
    assert_path_exists File.join(mine, "precious.rb")
  end

  def test_an_empty_or_new_path_is_taken_and_marked
    mine = File.join(@repository, "fresh")
    FileUtils.mkdir_p(mine)

    assert_equal mine, folder(path: mine).path
    assert_path_exists File.join(mine, KeptFolder::MARKER)
  end

  def test_a_folder_marked_before_is_taken_again
    mine = File.join(@repository, "again")
    folder(path: mine).path

    assert_equal mine, folder(path: mine).path
  end

  def test_the_default_place_adopts_what_an_older_version_left_there
    old_file("things", "left.bin", days: 1)

    assert_equal default_path, folder.path
    assert_equal ["left.bin"], names(default_path)
  end

  def test_a_folder_that_adopts_takes_files_that_are_there
    mine = File.join(@repository, "written")
    old_file("things", "game", days: 1, folder_path: mine)

    assert_equal mine, folder(path: mine, adopt: true).path
  end

  # --- tidy on use ---

  def test_files_unused_for_longer_than_the_age_go_when_the_folder_is_used
    old_file("things", "old", days: 20)
    old_file("things", "new", days: 2)

    folder.path

    assert_equal ["new"], names(default_path)
  end

  def test_files_past_the_cap_go_least_recently_used_first
    old_file("things", "a", days: 3, bytes: 400_000)
    old_file("things", "b", days: 2, bytes: 400_000)
    old_file("things", "c", days: 1, bytes: 400_000)

    folder(megabytes: 1).path

    assert_equal %w[b c], names(default_path)
  end

  def test_only_files_that_match_are_entries
    old_file("things", "notes.txt", days: 400)
    old_file("things", "old.known", days: 400)

    folder(matching: "*.known").path

    assert_equal ["notes.txt"], names(default_path)
  end

  def test_entry_folders_unused_past_the_age_go_and_a_used_one_stays
    keep = folder(entries: :folders)
    stale = keep.entry("stale") { |dir| File.write(File.join(dir, "core"), "x") }
    keep.entry("fresh") { |dir| File.write(File.join(dir, "core"), "x") }
    age(File.join(stale, "core"), 30)
    age(stale, 30)
    FileUtils.rm_f(File.join(default_path, FilePruner::MARKER))

    folder(entries: :folders).path

    assert_equal ["fresh"], names(default_path)
  end

  FilePruner = VBlank::Cartridge::FilePruner

  # --- an entry built once and shared ---

  def test_an_entry_is_built_once_and_found_after
    keep = folder(entries: :folders)
    builds = 0
    first = keep.entry("abc") { |dir| builds += 1 and File.write(File.join(dir, "core"), "built") }
    second = keep.entry("abc") { |_dir| builds += 1 }

    assert_equal first, second
    assert_equal 1, builds
    assert_equal "built", File.read(File.join(first, "core"))
  end

  def test_an_entry_a_build_failed_to_make_leaves_nothing_and_is_built_again
    keep = folder(entries: :folders)
    assert_raises(RuntimeError) do
      keep.entry("abc") do |dir|
        File.write(File.join(dir, "half"), "x")
        raise "no compiler"
      end
    end

    hidden = [".kept", ".locks", FilePruner::MARKER]
    left = Dir.children(default_path).reject { hidden.include?(it) }

    assert_empty left
    keep.entry("abc") { |dir| File.write(File.join(dir, "core"), "now") }

    assert_equal ["abc"], names(default_path)
  end

  def test_processes_that_start_together_build_an_entry_once
    keep = folder(entries: :folders)
    builds = Queue.new
    threads = Array.new(4) do
      Thread.new do
        keep.entry("abc") do |dir|
          builds << 1
          sleep 0.2
          File.write(File.join(dir, "core"), "built")
        end
      end
    end
    threads.each(&:join)

    assert_equal 1, builds.size
  end

  # A build takes the entry's lock exclusively after looking with it shared. In a process of its
  # own, stopped where the lock is never got.
  def test_an_entry_is_built_and_then_found_by_a_process_of_its_own
    code = <<~RUBY
      require "vblank"

      folder = VBlank::Cartridge::KeptFolder.for("things", entries: :folders, from: ARGV[0], env: {})
      2.times { folder.entry("abc") { |into| puts "built"; File.write(File.join(into, "core"), "x") } }
      puts "found"
    RUBY

    assert_equal "built\nfound\n", ruby_within(60, code, @game_file)
  end

  def test_an_entry_is_refused_in_a_folder_of_files
    assert_raises(ArgumentError) { folder.entry("abc") { |_dir| nil } }
  end

  def test_an_entry_whose_build_holds_the_lock_is_not_removed_by_a_prune
    keep = folder(entries: :folders)
    path = keep.entry("busy") { |dir| File.write(File.join(dir, "core"), "x") }
    age(File.join(path, "core"), 30)
    age(path, 30)
    FileUtils.rm_f(File.join(default_path, FilePruner::MARKER))

    File.open(File.join(default_path, ".locks", "busy.lock"), File::RDWR | File::CREAT) do |lock|
      lock.flock(File::LOCK_EX)
      folder(entries: :folders).path
    end

    assert_equal ["busy"], names(default_path)
  end

  def test_using_an_entry_counts_as_using_it
    keep = folder(entries: :folders)
    path = keep.entry("old") { |dir| File.write(File.join(dir, "core"), "x") }
    age(File.join(path, "core"), 30)
    age(path, 30)
    keep.entry("old") { |_dir| raise "built again" }
    FileUtils.rm_f(File.join(default_path, FilePruner::MARKER))

    folder(entries: :folders).path

    assert_equal ["old"], names(default_path)
  end

  # --- a kind nobody asks for any more ---

  def sibling(kind, days:, marked:)
    path = default_path(kind)
    FileUtils.mkdir_p(path)
    File.write(File.join(path, "entry"), "x")
    if marked
      File.write(File.join(path, KeptFolder::MARKER), JSON.generate("kind" => kind, "days" => 14))
      age(File.join(path, KeptFolder::MARKER), days)
    end
    age(File.join(path, "entry"), days)
    age(path, days)
    path
  end

  def test_a_marked_kind_nobody_has_used_for_its_own_age_is_removed_whole
    abandoned = sibling("gone-game", days: 30, marked: true)
    live = sibling("live-game", days: 2, marked: true)

    folder.path

    refute_path_exists abandoned
    assert_path_exists live
  end

  def test_a_folder_nobody_marked_is_never_removed_however_old
    unmarked = sibling("somebodys", days: 400, marked: false)

    folder.path

    assert_path_exists unmarked
  end

  def test_the_kind_asking_is_never_swept
    mine = sibling("things", days: 400, marked: true)

    folder.path

    assert_path_exists mine
  end

  def test_using_a_folder_refreshes_its_mark
    folder.path
    mark = File.join(default_path, KeptFolder::MARKER)
    age(mark, 5)
    folder.path

    assert_operator File.mtime(mark), :>, Time.now - 60
  end

  def test_a_link_in_the_cache_folder_is_never_followed_by_a_sweep
    outside = Dir.mktmpdir("kept-outside")
    File.write(File.join(outside, KeptFolder::MARKER), JSON.generate("days" => 1))
    age(File.join(outside, KeptFolder::MARKER), 400)
    FileUtils.mkdir_p(File.dirname(default_path))
    link!(outside, default_path("linked"))

    folder.path

    assert_path_exists File.join(outside, KeptFolder::MARKER)
  ensure
    FileUtils.rm_rf(outside)
  end

  # --- what a game or a damaged file could use to reach further than the cache ---

  def test_a_pattern_that_leaves_the_folder_or_names_hidden_files_is_refused
    ["../*", "sub/*", ".*", ".kept"].each do |pattern|
      assert_raises(ArgumentError, pattern) { folder(matching: pattern) }
    end
  end

  def test_a_default_place_that_is_a_link_to_another_folder_is_not_adopted
    elsewhere = File.join(@repository, "elsewhere")
    old_file("things", "precious", days: 400, folder_path: elsewhere)
    FileUtils.mkdir_p(File.dirname(default_path))
    link!(elsewhere, default_path)

    assert_raises(KeptFolder::NotACache) { folder.path }
    assert_path_exists File.join(elsewhere, "precious")
  end

  def test_a_marker_that_names_no_usable_days_never_makes_a_kind_abandoned
    [0, -5, "soon", nil, 0.0001].each_with_index do |days, index|
      path = default_path("odd-#{index}")
      FileUtils.mkdir_p(path)
      File.write(File.join(path, KeptFolder::MARKER), JSON.generate("days" => days))
      age(File.join(path, KeptFolder::MARKER), 0.5)
    end

    folder.path

    assert_equal 5, Dir.children(File.dirname(default_path)).count { it.start_with?("odd-") }
  end

  # --- a path a person names is never taken for a cache when it holds files ---

  def test_a_path_from_the_environment_that_holds_files_is_refused_even_for_a_kind_that_adopts
    mine = File.join(@repository, "projects")
    old_file("things", "notes.txt", days: 400, folder_path: mine)
    FileUtils.mkdir_p(File.join(mine, "game"))
    env = { "VBLANK_CACHE_THINGS_PATH" => mine }

    taking = folder(path: ".cache/things", adopt: true, env: env)

    assert_raises(KeptFolder::NotACache) { taking.path }
    assert_path_exists File.join(mine, "notes.txt")
    assert_path_exists File.join(mine, "game")
  end

  def test_an_empty_path_from_the_environment_is_taken
    mine = File.join(@repository, "projects")
    FileUtils.mkdir_p(mine)

    assert_equal mine, folder(env: { "VBLANK_CACHE_THINGS_PATH" => mine }, adopt: true).path
  end

  def test_a_game_that_adopts_still_takes_the_folder_it_names_itself
    mine = File.join(@repository, "written")
    old_file("things", "game", days: 1, folder_path: mine)

    assert_equal mine, folder(path: mine, adopt: true).path
  end

  # --- a number that is not finite ---

  def test_a_setting_that_is_not_a_finite_number_is_refused
    ["Infinity", "1e400", "NaN", "-1"].each do |value|
      bad = { "VBLANK_CACHE_DAYS" => value }
      error = assert_raises(KeptFolder::SettingError, value) { folder(env: bad) }
      assert_includes error.message, "VBLANK_CACHE_DAYS"
    end
    assert_raises(KeptFolder::SettingError) { folder(days: Float::INFINITY) }
    assert_raises(KeptFolder::SettingError) { folder(megabytes: Float::INFINITY) }
  end

  def test_nought_megabytes_means_no_cap_from_a_game_as_from_a_person
    assert_nil folder(megabytes: 0).limits.megabytes
    assert_nil folder(env: { "VBLANK_CACHE_THINGS_MB" => "0" }).limits.megabytes
  end

  # --- finding an entry holds the lock shared, so a prune leaves it ---

  def test_an_entry_that_is_being_found_is_not_removed_by_a_prune
    keep = folder(entries: :folders)
    path = keep.entry("busy") { |dir| File.write(File.join(dir, "core"), "x") }
    age(File.join(path, "core"), 30)
    age(path, 30)
    FileUtils.rm_f(File.join(default_path, FilePruner::MARKER))

    File.open(File.join(default_path, ".locks", "busy.lock"), File::RDWR | File::CREAT) do |finding|
      finding.flock(File::LOCK_SH)
      folder(entries: :folders).path
    end

    assert_equal ["busy"], names(default_path)
  end
end
