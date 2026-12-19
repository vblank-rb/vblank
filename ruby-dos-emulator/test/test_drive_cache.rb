# frozen_string_literal: true

require "test_helper"

# The drive a program is played on: a copy of its folder, made once and put back after each run.
class TestDriveCache < Minitest::Test
  DriveCache = RubyDOSEmulator::DriveCache

  FILLER_BYTES = 200 * 1024 * 1024

  def teardown
    DriveCache.clear
  end

  # A folder with a program, a data file and a file in a subfolder.
  private def in_folder
    Dir.mktmpdir("drive-cache") do |dir|
      File.binwrite(File.join(dir, "PROGRAM.EXE"), "exe")
      File.binwrite(File.join(dir, "DATA.BIN"), "data")
      FileUtils.mkdir_p(File.join(dir, "SUB"))
      File.binwrite(File.join(dir, "SUB", "DEEP.BIN"), "deep")
      yield dir
    end
  end

  def test_the_copy_has_the_files_of_the_folder_and_its_subfolders
    in_folder do |dir|
      lease = DriveCache.lease(dir)

      assert_equal "data", File.binread(File.join(lease.path, "DATA.BIN"))
      assert_equal "deep", File.binread(File.join(lease.path, "SUB", "DEEP.BIN"))
    ensure
      lease&.give_back
    end
  end

  def test_what_a_program_changed_made_and_deleted_is_put_back_and_the_original_is_never_touched
    in_folder do |dir|
      lease = DriveCache.lease(dir)
      File.binwrite(File.join(lease.path, "DATA.BIN"), "changed!!")
      File.binwrite(File.join(lease.path, "NEW.BIN"), "made")
      File.delete(File.join(lease.path, "SUB", "DEEP.BIN"))
      FileUtils.mkdir_p(File.join(lease.path, "MADE"))
      File.binwrite(File.join(lease.path, "MADE", "IN.BIN"), "in a new folder")
      assert_equal "data", File.binread(File.join(dir, "DATA.BIN")), "the original while the program ran"
      lease.give_back

      assert_equal %w[DATA.BIN PROGRAM.EXE SUB], Dir.children(lease.path).sort
      assert_equal "data", File.binread(File.join(lease.path, "DATA.BIN"))
      assert_equal "deep", File.binread(File.join(lease.path, "SUB", "DEEP.BIN"))
      assert_equal %w[DATA.BIN PROGRAM.EXE SUB], Dir.children(dir).sort, "nothing was made in the original"
    end
  end

  def test_a_file_written_to_the_same_size_is_put_back_too
    in_folder do |dir|
      lease = DriveCache.lease(dir)
      File.binwrite(File.join(lease.path, "DATA.BIN"), "DATA")
      File.utime(Time.now + 5, Time.now + 5, File.join(lease.path, "DATA.BIN"))
      lease.give_back

      assert_equal "data", File.binread(File.join(lease.path, "DATA.BIN"))
    end
  end

  def test_the_next_run_on_the_same_folder_gets_the_same_copy_with_nothing_copied
    in_folder do |dir|
      first = DriveCache.lease(dir)
      path = first.path
      first.give_back

      assert_equal path, DriveCache.lease(dir).path
    end
  end

  def test_two_runs_open_at_once_do_not_share_a_drive
    in_folder do |dir|
      first = DriveCache.lease(dir)
      second = DriveCache.lease(dir)
      File.binwrite(File.join(first.path, "ONLY_FIRST"), "x")

      refute_equal first.path, second.path
      refute_path_exists File.join(second.path, "ONLY_FIRST")
    ensure
      first&.give_back
      second&.give_back
    end
  end

  def test_a_folder_that_changed_since_it_was_copied_is_copied_again
    in_folder do |dir|
      first = DriveCache.lease(dir)
      path = first.path
      first.give_back
      File.binwrite(File.join(dir, "DATA.BIN"), "newer data")
      File.binwrite(File.join(dir, "ADDED.BIN"), "added")

      again = DriveCache.lease(dir)

      refute_equal path, again.path
      assert_equal "newer data", File.binread(File.join(again.path, "DATA.BIN"))
      assert_path_exists File.join(again.path, "ADDED.BIN")
    ensure
      again&.give_back
    end
  end

  # A link to a file is copied as that file's bytes, so a write goes to the copy. A link to a folder is left out.
  def test_a_write_cannot_reach_the_original_through_a_link
    in_folder do |dir|
      File.symlink(File.join(dir, "DATA.BIN"), File.join(dir, "LINK.BIN"))
      File.symlink(File.join(dir, "SUB"), File.join(dir, "LINKDIR"))
      lease = DriveCache.lease(dir)

      refute File.symlink?(File.join(lease.path, "LINK.BIN"))
      assert_equal "data", File.binread(File.join(lease.path, "LINK.BIN"))
      refute_path_exists File.join(lease.path, "LINKDIR")
      File.binwrite(File.join(lease.path, "LINK.BIN"), "overwritten")

      assert_equal "data", File.binread(File.join(dir, "DATA.BIN"))
    ensure
      lease&.give_back
    end
  end

  def test_clear_deletes_every_copy
    in_folder do |dir|
      lease = DriveCache.lease(dir)
      lease.give_back
      DriveCache.clear

      refute_path_exists lease.path
    end
  end

  # A large folder is copied by the first run and by no later one. The sizes and times are printed for the
  # record; what is asserted is that the later run gets the first's copy, which is what costs nothing.
  def test_a_large_folder_is_copied_once
    Dir.mktmpdir("drive-cache-large") do |dir|
      File.binwrite(File.join(dir, "PROGRAM.EXE"), "exe")
      File.open(File.join(dir, "FILLER.DAT"), "wb") { |file| file.truncate(FILLER_BYTES) }
      first = timed { DriveCache.lease(dir) }
      path = first.first.path
      first.first.give_back
      later = timed { DriveCache.lease(dir) }
      later.first.give_back
      puts format("\n  drive cache, %d MB folder: first open %.3f s, later open %.3f s", FILLER_BYTES >> 20, first.last, later.last)

      assert_equal path, later.first.path
    end
  end

  private def timed
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = yield
    [result, Process.clock_gettime(Process::CLOCK_MONOTONIC) - start]
  end
end
