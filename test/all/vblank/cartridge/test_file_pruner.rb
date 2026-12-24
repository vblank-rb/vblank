# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"

# A folder of cache files, one file for each entry, stays small: a file nothing used for the age
# goes, then the least recently used go while the folder is over its size. Only files of the named
# kind are touched.
class TestFilePruner < Minitest::Test
  FilePruner = VBlank::Cartridge::FilePruner
  DAY = 86_400

  def setup
    @folder = Dir.mktmpdir("file-pruner-test")
    @now = Time.now
  end

  def teardown
    FileUtils.rm_rf(@folder)
  end

  private

  def entry(name, bytes: 10, days_ago: 0)
    path = File.join(@folder, name)
    File.binwrite(path, "x" * bytes)
    File.utime(@now - (days_ago * DAY), @now - (days_ago * DAY), path)
    path
  end

  def prune(**options)
    FilePruner.prune(@folder, matching: "*.known", now: @now, **options)
  end

  def names = Dir.children(@folder).sort - [FilePruner::MARKER]

  public

  # A link at +path+ to +target+, or a skip on a machine that does not let this user make one.
  private def link!(target, path)
    File.symlink(target, path)
  rescue NotImplementedError, Errno::EACCES, Errno::EPERM
    skip_for_machine "this machine does not let a test make a link"
  end

  def test_a_file_unused_for_longer_than_the_age_is_removed_and_a_newer_one_stays
    entry("old.known", days_ago: 20)
    entry("new.known", days_ago: 2)

    prune(days: 14)

    assert_equal ["new.known"], names
  end

  def test_the_default_age_is_two_weeks
    entry("old.known", days_ago: 15)
    entry("new.known", days_ago: 13)

    prune

    assert_equal ["new.known"], names
  end

  def test_files_past_the_size_cap_go_oldest_first_until_the_folder_fits
    entry("a.known", bytes: 400_000, days_ago: 3)
    entry("b.known", bytes: 400_000, days_ago: 2)
    entry("c.known", bytes: 400_000, days_ago: 1)

    prune(megabytes: 1)

    assert_equal %w[b.known c.known], names
  end

  def test_the_default_cap_is_big_enough_for_a_few_thousand_small_entries
    5000.times { |i| entry("#{i}.known", bytes: 4096, days_ago: 1) }

    prune

    assert_equal 5000, names.size
  end

  def test_a_file_of_another_kind_is_never_removed
    entry("notes.txt", days_ago: 100)
    entry("old.known", days_ago: 100)

    prune(days: 1)

    assert_equal ["notes.txt"], names
  end

  def test_a_second_prune_inside_the_interval_does_nothing
    prune
    entry("old.known", days_ago: 20)

    assert_nil prune(days: 14)
    assert_equal ["old.known"], names
  end

  def test_a_prune_after_the_interval_runs_again
    prune
    entry("old.known", days_ago: 20)
    File.utime(@now - (2 * DAY), @now - (2 * DAY), File.join(@folder, FilePruner::MARKER))

    assert_equal 1, prune(days: 14)
    assert_equal [], names
  end

  def test_a_folder_that_is_not_there_is_left_alone
    FileUtils.rm_rf(@folder)

    assert_nil prune
    refute File.exist?(@folder)
  end

  def test_a_reader_with_the_file_open_still_reads_it_after_it_is_pruned
    path = entry("old.known", bytes: 5, days_ago: 20)
    File.open(path, "rb") do |reader|
      prune(days: 14)

      assert_equal "xxxxx", reader.read
    end
  end

  # --- whole entry folders ---

  private def entry_folder(name, bytes: 10, days_ago: 0)
    folder = File.join(@folder, name)
    FileUtils.mkdir_p(File.join(folder, "inner"))
    File.binwrite(File.join(folder, "inner", "file"), "x" * bytes)
    stamp = @now - (days_ago * DAY)
    File.utime(stamp, stamp, File.join(folder, "inner", "file"), File.join(folder, "inner"), folder)
    folder
  end

  private def prune_folders(**options)
    FilePruner.prune_folders(@folder, now: @now, **options)
  end

  public

  def test_a_folder_nothing_inside_was_used_for_longer_than_the_age_is_removed
    entry_folder("old", days_ago: 20)
    entry_folder("new", days_ago: 2)

    prune_folders(days: 14)

    assert_equal ["new"], names
  end

  def test_one_fresh_file_deep_inside_keeps_the_whole_folder
    old = entry_folder("busy", days_ago: 40)
    File.utime(@now, @now, File.join(old, "inner", "file"))
    File.utime(@now - (40 * DAY), @now - (40 * DAY), File.join(old, "inner"), old)

    prune_folders(days: 14)

    assert_equal ["busy"], names
  end

  def test_folders_past_the_size_cap_go_least_recently_used_first
    entry_folder("a", bytes: 400_000, days_ago: 3)
    entry_folder("b", bytes: 400_000, days_ago: 2)
    entry_folder("c", bytes: 400_000, days_ago: 1)

    prune_folders(megabytes: 1)

    assert_equal %w[b c], names
  end

  def test_a_folder_the_skip_names_stays_however_old
    entry_folder("kept", days_ago: 100)
    entry_folder("other", days_ago: 100)

    prune_folders(days: 14, skip: ->(path) { File.basename(path) == "kept" })

    assert_equal ["kept"], names
  end

  def test_files_and_hidden_folders_beside_the_entries_are_not_entries
    entry("loose.lock", days_ago: 100)
    entry_folder(".hidden", days_ago: 100)

    prune_folders(days: 14)

    assert_equal %w[.hidden loose.lock], names
  end

  def test_folders_are_pruned_once_a_day_by_the_marker
    prune_folders
    entry_folder("old", days_ago: 20)

    assert_nil prune_folders(days: 14)
    assert_equal ["old"], names
  end

  def test_a_folder_a_crash_left_half_removed_is_swept_by_the_next_prune
    leftover = File.join(@folder, "#{FilePruner::TRASH_PREFIX}123-old")
    FileUtils.mkdir_p(File.join(leftover, "inner"))
    File.write(File.join(leftover, "inner", "file"), "half")

    prune_folders

    refute_path_exists leftover
  end

  def test_a_removed_folder_leaves_nothing_behind
    entry_folder("old", days_ago: 20)

    assert_equal 1, prune_folders(days: 14)
    assert_empty Dir.children(@folder).reject { it == FilePruner::MARKER }
  end

  def test_a_symlink_entry_removes_only_the_link
    outside = Dir.mktmpdir("file-pruner-outside")
    File.write(File.join(outside, "precious"), "keep")
    link = File.join(@folder, "link")
    link!(outside, link)
    long_ago = @now - (20 * DAY)
    File.lutime(long_ago, long_ago, link)

    prune_folders(days: 14)

    refute File.symlink?(link)
    assert_path_exists File.join(outside, "precious")
  ensure
    FileUtils.rm_rf(outside)
  end

  def test_a_marker_dated_in_the_future_does_not_stop_pruning
    marker = File.join(@folder, FilePruner::MARKER)
    FileUtils.touch(marker, mtime: @now + (30 * DAY))
    entry("old.known", days_ago: 20)

    assert_equal 1, prune(days: 14)
  end

  def test_a_folder_prune_with_a_future_marker_runs_too
    FileUtils.touch(File.join(@folder, FilePruner::MARKER), mtime: @now + (30 * DAY))
    entry_folder("old", days_ago: 20)

    assert_equal 1, prune_folders(days: 14)
  end

  def test_a_file_exactly_as_old_as_the_age_stays_and_one_second_older_goes
    entry("edge.known", days_ago: 14)
    entry("past.known", days_ago: 14 + (1.0 / DAY))

    prune(days: 14)

    assert_equal ["edge.known"], names
  end

  def test_files_that_add_up_to_exactly_the_cap_all_stay
    entry("a.known", bytes: 512 * 1024, days_ago: 2)
    entry("b.known", bytes: 512 * 1024, days_ago: 1)

    prune(megabytes: 1)

    assert_equal %w[a.known b.known], names
  end

  def test_one_byte_over_the_cap_removes_the_oldest
    entry("a.known", bytes: (512 * 1024) + 1, days_ago: 2)
    entry("b.known", bytes: 512 * 1024, days_ago: 1)

    prune(megabytes: 1)

    assert_equal ["b.known"], names
  end

  def test_folders_that_add_up_to_exactly_the_cap_all_stay
    entry_folder("a", bytes: 512 * 1024, days_ago: 2)
    entry_folder("b", bytes: 512 * 1024, days_ago: 1)

    prune_folders(megabytes: 1)

    assert_equal %w[a b], names
  end

  # An entry a reader finds and touches between the prune's measuring and its removal is kept.
  def test_a_folder_used_after_it_was_measured_is_not_removed
    path = entry_folder("old", days_ago: 30)
    reader = lambda do |entry_path|
      FileUtils.touch(entry_path) # The reader finds it and uses it, after the measure
      File.join(@folder, ".locks", "#{File.basename(entry_path)}.lock")
    end

    assert_equal 0, prune_folders(days: 14, lock_for: reader)
    assert_path_exists path
  end

  def test_a_folder_whose_lock_is_held_is_not_removed
    path = entry_folder("busy", days_ago: 30)
    lock_path = File.join(@folder, ".locks", "busy.lock")
    FileUtils.mkdir_p(File.dirname(lock_path))

    File.open(lock_path, File::RDWR | File::CREAT) do |reader|
      reader.flock(File::LOCK_SH)

      assert_equal 0, prune_folders(days: 14, lock_for: ->(_entry) { lock_path })
    end
    assert_path_exists path
  end

  def test_a_folder_nobody_holds_or_uses_is_removed_under_its_lock
    entry_folder("old", days_ago: 30)
    lock_path = File.join(@folder, ".locks", "old.lock")

    assert_equal 1, prune_folders(days: 14, lock_for: ->(_entry) { lock_path })
  end
end
