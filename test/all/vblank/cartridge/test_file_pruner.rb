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
end
