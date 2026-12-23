# frozen_string_literal: true

require "test_helper"
require "digest"
require "windows_files"

# The drive a program is played on: a copy of its folder, kept in a cache folder between runs and between
# processes, put back after each run, and cleaned up by age and size. Every test keeps its cache in a folder
# of its own, never the user's.
class TestDriveCache < Minitest::Test
  DriveCache = RubyDOSEmulator::DriveCache

  FILLER_BYTES = 200 * 1024 * 1024
  DAY = 86_400

  def setup
    @base = Dir.mktmpdir("drive-cache-folder")
    @kept = ENV.slice(DriveCache::DIRECTORY_SETTING, DriveCache::AGE_SETTING, DriveCache::CAP_SETTING)
    ENV[DriveCache::DIRECTORY_SETTING] = @base
    @cache = DriveCache.directory
    FileUtils.mkdir_p(@cache)
    ENV.delete(DriveCache::AGE_SETTING)
    ENV.delete(DriveCache::CAP_SETTING)
  end

  def teardown
    DriveCache.clear
    [DriveCache::DIRECTORY_SETTING, DriveCache::AGE_SETTING, DriveCache::CAP_SETTING].each { |name| ENV.delete(name) }
    ENV.update(@kept)
    FileUtils.rm_rf(@base)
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

  private def folder_of_size(bytes)
    dir = Dir.mktmpdir("drive-cache-sized")
    File.binwrite(File.join(dir, "FILLER.DAT"), "x" * bytes)
    dir
  end

  private def entry_of(folder) = File.join(@cache, Digest::SHA256.hexdigest(File.realpath(folder))[0, 24])

  private def entries = Dir.children(@cache).grep(/\A[0-9a-f]{24}\z/)

  # Runs the block in a process of its own and returns what it wrote to its pipe; the process leaves with
  # exit! when +crash+, so nothing it holds is given back.
  private def in_child(crash: false)
    skip "fork is not available on this machine" unless Process.respond_to?(:fork)

    reader, writer = IO.pipe
    pid = fork do
      reader.close
      writer.write(Marshal.dump(yield))
      writer.close
      crash ? exit!(1) : exit!(0)
    end
    writer.close
    result = Marshal.load(reader.read) # rubocop:disable Security/MarshalLoad -- our own child's answer
    Process.wait(pid)
    result
  end

  def test_the_copy_has_the_files_of_the_folder_and_its_subfolders
    in_folder do |dir|
      lease = DriveCache.lease(dir)

      assert_equal "data", File.binread(File.join(lease.path, "DATA.BIN"))
      assert_equal "deep", File.binread(File.join(lease.path, "SUB", "DEEP.BIN"))
      assert lease.path.start_with?(@cache), "the copy is in the cache folder the setting names"
    ensure
      lease&.release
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
      path = lease.path
      lease.release

      assert_equal %w[DATA.BIN PROGRAM.EXE SUB], Dir.children(path).sort
      assert_equal "data", File.binread(File.join(path, "DATA.BIN"))
      assert_equal "deep", File.binread(File.join(path, "SUB", "DEEP.BIN"))
      assert_equal %w[DATA.BIN PROGRAM.EXE SUB], Dir.children(dir).sort, "nothing was made in the original"
    end
  end

  # A program can put a modification time back (DOS keeps two-second steps, a zip whole seconds), but not the
  # disk's change time.
  def test_a_write_of_the_same_size_with_the_modification_time_put_back_is_put_back
    in_folder do |dir|
      lease = DriveCache.lease(dir)
      path = File.join(lease.path, "DATA.BIN")
      time = File.mtime(path)
      File.binwrite(path, "DATA")
      File.utime(time, time, path)

      assert_equal [4, time.to_i, time.nsec], [File.size(path), File.mtime(path).to_i, File.mtime(path).nsec]
      lease.release

      assert_equal "data", File.binread(path)
    end
  end

  def test_a_file_put_back_is_put_back_again_by_the_next_run
    in_folder do |dir|
      3.times do
        lease = DriveCache.lease(dir)
        path = File.join(lease.path, "DATA.BIN")

        assert_equal "data", File.binread(path), "each run starts from the original"
        File.binwrite(path, "DATA")
        lease.release
      end
    end
  end

  def test_a_file_changed_in_place_deep_in_the_original_gives_a_new_copy_with_no_old_files_mixed_in
    in_folder do |dir|
      DriveCache.lease(dir).release
      File.binwrite(File.join(dir, "SUB", "DEEP.BIN"), "DEEP")

      lease = DriveCache.lease(dir)

      assert_equal "DEEP", File.binread(File.join(lease.path, "SUB", "DEEP.BIN"))
      assert_equal "data", File.binread(File.join(lease.path, "DATA.BIN"))
    ensure
      lease&.release
    end
  end

  def test_a_file_deleted_from_the_original_is_gone_from_the_new_copy_and_putting_back_does_not_raise
    in_folder do |dir|
      first = DriveCache.lease(dir)
      File.delete(File.join(dir, "SUB", "DEEP.BIN")) # the original changes while a machine runs
      File.binwrite(File.join(first.path, "SUB", "DEEP.BIN"), "scribbled")

      first.release # copying back finds the original gone: the entry goes, nothing is raised
      refute_path_exists entry_of(dir)
      lease = DriveCache.lease(dir)

      refute_path_exists File.join(lease.path, "SUB", "DEEP.BIN")
    ensure
      lease&.release
    end
  end

  def test_a_file_written_to_the_same_size_is_put_back_too
    in_folder do |dir|
      lease = DriveCache.lease(dir)
      path = lease.path
      File.binwrite(File.join(path, "DATA.BIN"), "DATA")
      File.utime(Time.now + 5, Time.now + 5, File.join(path, "DATA.BIN"))
      lease.release

      assert_equal "data", File.binread(File.join(path, "DATA.BIN"))
    end
  end

  def test_the_next_run_on_the_same_folder_gets_the_same_copy_with_nothing_copied
    in_folder do |dir|
      first = DriveCache.lease(dir)
      path = first.path
      first.release
      manifest = File.join(entry_of(dir), "manifest.json")
      made_at = File.mtime(manifest)

      again = DriveCache.lease(dir)

      assert_equal path, again.path
      assert_equal made_at, File.mtime(manifest), "the manifest was not written again"
      again.release
    end
  end

  def test_another_process_reuses_the_copy_the_first_made
    in_folder do |dir|
      first = DriveCache.lease(dir)
      path = first.path
      first.release
      manifest = File.join(entry_of(dir), "manifest.json")
      made_at = File.mtime(manifest)

      in_other_process = in_child do
        lease = DriveCache.lease(dir)
        lease.path.tap { lease.release }
      end

      assert_equal path, in_other_process
      assert_equal made_at, File.mtime(manifest)
      assert_equal 1, entries.size
    end
  end

  def test_an_entry_a_crashed_run_left_dirty_is_put_back_before_it_is_used
    in_folder do |dir|
      path = in_child(crash: true) do
        lease = DriveCache.lease(dir)
        File.binwrite(File.join(lease.path, "DATA.BIN"), "half done")
        File.binwrite(File.join(lease.path, "JUNK.BIN"), "junk")
        lease.path
      end
      assert_path_exists File.join(entry_of(dir), "dirty")

      lease = DriveCache.lease(dir)

      assert_equal path, lease.path
      assert_equal "data", File.binread(File.join(lease.path, "DATA.BIN"))
      refute_path_exists File.join(lease.path, "JUNK.BIN")
    ensure
      lease&.release
    end
  end

  def test_an_entry_with_no_usable_manifest_is_copied_again
    in_folder do |dir|
      DriveCache.lease(dir).release
      File.write(File.join(entry_of(dir), "manifest.json"), "{ not json")
      File.binwrite(File.join(entry_of(dir), "drive", "DATA.BIN"), "scribbled")

      lease = DriveCache.lease(dir)

      assert_equal "data", File.binread(File.join(lease.path, "DATA.BIN"))
    ensure
      lease&.release
    end
  end

  def test_two_runs_open_at_once_do_not_share_a_drive
    in_folder do |dir|
      first = DriveCache.lease(dir)
      second = DriveCache.lease(dir)
      File.binwrite(File.join(first.path, "ONLY_FIRST"), "x")

      refute_equal first.path, second.path
      refute second.path.start_with?(@cache), "the second has a temporary copy of its own"
      refute_path_exists File.join(second.path, "ONLY_FIRST")
      temporary = second.path
      second.release

      refute_path_exists temporary
    ensure
      first&.release
      second&.release
    end
  end

  def test_a_run_in_another_process_does_not_wait_for_the_entry_this_one_holds
    in_folder do |dir|
      first = DriveCache.lease(dir)
      other = in_child do
        lease = DriveCache.lease(dir)
        lease.path.tap { lease.release }
      end

      refute_equal first.path, other
    ensure
      first&.release
    end
  end

  def test_a_folder_that_changed_since_it_was_copied_is_copied_again
    in_folder do |dir|
      DriveCache.lease(dir).release
      File.binwrite(File.join(dir, "DATA.BIN"), "newer data")
      File.binwrite(File.join(dir, "ADDED.BIN"), "added")

      again = DriveCache.lease(dir)

      assert_equal "newer data", File.binread(File.join(again.path, "DATA.BIN"))
      assert_path_exists File.join(again.path, "ADDED.BIN")
      assert_empty Dir.children(@cache).grep(/\.new-|\Atrash-/), "nothing is left of the copy it replaced"
    ensure
      again&.release
    end
  end

  # A link to a file is copied as that file's bytes, so a write goes to the copy.
  def test_a_write_cannot_reach_the_original_through_a_linked_file
    in_folder do |dir|
      begin
        File.symlink(File.join(dir, "DATA.BIN"), File.join(dir, "LINK.BIN"))
      rescue NotImplementedError, Errno::EACCES
        raise unless Gem.win_platform?

        skip "Windows lets only some accounts link a file"
      end
      lease = DriveCache.lease(dir)

      refute File.symlink?(File.join(lease.path, "LINK.BIN"))
      assert_equal "data", File.binread(File.join(lease.path, "LINK.BIN"))
      File.binwrite(File.join(lease.path, "LINK.BIN"), "overwritten")

      assert_equal "data", File.binread(File.join(dir, "DATA.BIN"))
    ensure
      lease&.release
    end
  end

  # A link to a folder is left out, so a program has nothing to write through.
  def test_a_linked_folder_is_left_out_of_the_copy
    in_folder do |dir|
      link_folder(File.join(dir, "SUB"), File.join(dir, "LINKDIR"))
      assert_path_exists File.join(dir, "LINKDIR", "DEEP.BIN")
      lease = DriveCache.lease(dir)

      assert_path_exists File.join(lease.path, "SUB", "DEEP.BIN")
      refute_path_exists File.join(lease.path, "LINKDIR")
    ensure
      lease&.release
    end
  end

  # A symbolic link, or on Windows a junction, which every account can make.
  private def link_folder(target, link)
    return File.symlink(target, link) unless Gem.win_platform?

    made = system("cmd", "/c", "mklink", "/J", link.tr("/", "\\"), target.tr("/", "\\"), out: File::NULL)
    assert made, "mklink made no junction"
  end

  # Makes the file at +path+ one that cannot be read, and returns what undoes it: on Windows, where a
  # file's mode cannot take reading away, by holding it open and sharing it with nobody.
  private def make_unreadable(path)
    return WindowsFiles.hold_unshared(path) if Gem.win_platform?

    skip "a file nobody can read is readable by root" if Process.uid.zero?

    File.chmod(0, path)
    -> { File.chmod(0o644, path) }
  end

  # A copy that fails halfway (a file the copier cannot read) leaves no entry anyone uses.
  def test_a_copy_that_fails_halfway_leaves_no_entry
    in_folder do |dir|
      File.binwrite(File.join(dir, "Z_UNREADABLE.BIN"), "secret")
      readable_again = make_unreadable(File.join(dir, "Z_UNREADABLE.BIN"))

      assert_raises(SystemCallError) { DriveCache.lease(dir) }
      refute_path_exists entry_of(dir)
      assert_empty Dir.children(@cache).grep(/\.new-/)

      readable_again.call
      readable_again = nil
      lease = DriveCache.lease(dir)

      assert_equal "secret", File.binread(File.join(lease.path, "Z_UNREADABLE.BIN"))
    ensure
      readable_again&.call
      lease&.release
    end
  end

  # What a crash while copying leaves is a folder no lease uses; the next cleanup deletes it.
  def test_a_half_built_copy_a_crash_left_is_never_used_and_is_deleted
    in_folder do |dir|
      stray = "#{entry_of(dir)}.new-abc123def456"
      FileUtils.mkdir_p(File.join(stray, "drive"))
      File.binwrite(File.join(stray, "drive", "DATA.BIN"), "half")
      FileUtils.mkdir_p(File.join(@cache, "trash-abc123abc123"))

      lease = DriveCache.lease(dir)

      assert_equal "data", File.binread(File.join(lease.path, "DATA.BIN"))
      refute_path_exists stray
      refute_path_exists File.join(@cache, "trash-abc123abc123")
    ensure
      lease&.release
    end
  end

  def test_an_entry_unused_for_longer_than_the_age_is_deleted_and_a_newer_one_is_kept
    in_folder do |old|
      in_folder do |recent|
        in_folder do |third|
          DriveCache.lease(old).release
          DriveCache.lease(recent).release
          File.utime(Time.now - (30 * DAY), Time.now - (30 * DAY), File.join(entry_of(old), "last_used"))

          DriveCache.lease(third).release

          refute_path_exists entry_of(old)
          refute_path_exists "#{entry_of(old)}.lock", "an evicted entry leaves no lock file"
          assert_path_exists entry_of(recent)
          assert_path_exists "#{entry_of(recent)}.lock"
        end
      end
    end
  end

  def test_the_age_is_a_setting
    ENV[DriveCache::AGE_SETTING] = "1"
    in_folder do |old|
      in_folder do |other|
        DriveCache.lease(old).release
        File.utime(Time.now - (2 * DAY), Time.now - (2 * DAY), File.join(entry_of(old), "last_used"))
        DriveCache.lease(other).release

        refute_path_exists entry_of(old)
      end
    end
  end

  def test_an_entry_whose_original_folder_is_gone_is_deleted
    gone = Dir.mktmpdir("drive-cache-gone")
    File.binwrite(File.join(gone, "A.BIN"), "a")
    DriveCache.lease(gone).release
    entry = entry_of(gone)
    FileUtils.rm_rf(gone)

    in_folder { |dir| DriveCache.lease(dir).release }

    refute_path_exists entry
  end

  def test_an_old_entry_that_is_locked_is_not_deleted
    in_folder do |old|
      in_folder do |other|
        held = DriveCache.lease(old)
        File.utime(Time.now - (30 * DAY), Time.now - (30 * DAY), File.join(entry_of(old), "last_used"))

        DriveCache.lease(other).release

        assert_path_exists entry_of(old)
        assert_path_exists held.path
        held.release
      end
    end
  end

  def test_over_the_cap_the_least_recently_used_unlocked_entries_go_first
    ENV[DriveCache::CAP_SETTING] = "1" # a megabyte; each folder here holds 400,000 bytes
    folders = Array.new(4) { folder_of_size(400_000) }
    folders.first(3).each_with_index do |dir, age|
      DriveCache.lease(dir).release
      time = Time.now - ((3 - age) * 3600)
      File.utime(time, time, File.join(entry_of(dir), "last_used"))
    end

    DriveCache.lease(folders.last).release

    refute_path_exists entry_of(folders[0]), "the oldest goes first"
    refute_path_exists entry_of(folders[1]), "then the next"
    assert_path_exists entry_of(folders[2])
    assert_path_exists entry_of(folders[3])
  ensure
    folders&.each { |dir| FileUtils.rm_rf(dir) }
  end

  def test_over_the_cap_an_entry_in_use_is_skipped
    ENV[DriveCache::CAP_SETTING] = "1"
    folders = Array.new(4) { folder_of_size(400_000) }
    held = DriveCache.lease(folders[0])
    old = Time.now - (10 * 3600)
    File.utime(old, old, File.join(entry_of(folders[0]), "last_used"))
    folders[1..2].each_with_index do |dir, age|
      DriveCache.lease(dir).release
      time = Time.now - ((3 - age) * 3600)
      File.utime(time, time, File.join(entry_of(dir), "last_used"))
    end

    DriveCache.lease(folders[3]).release

    assert_path_exists entry_of(folders[0]), "the oldest is in use, so it stays"
    refute_path_exists entry_of(folders[1])
    held.release
  ensure
    folders&.each { |dir| FileUtils.rm_rf(dir) }
  end

  # Cleanup deletes only names it made. A user's folder beside the cache, or one in it that is only like one
  # of its names, stays.
  def test_cleanup_and_clear_leave_alone_what_is_not_the_caches
    in_folder do |dir|
      users = [File.join(@base, "trash-notes"), File.join(@base, "0123456789abcdef01234567"),
               File.join(@cache, "trash-notes"), File.join(@cache, "trash-0123456789abcdef"),
               File.join(@cache, "0123456789abcdef01234567.new-notes")]
      users.each do |path|
        FileUtils.mkdir_p(path)
        File.write(File.join(path, "KEEP"), "mine")
      end
      DriveCache.lease(dir).release
      ENV[DriveCache::AGE_SETTING] = "0.00000001"
      in_folder { |other| DriveCache.lease(other).release }
      DriveCache.clear

      assert(users.all? { |path| File.exist?(File.join(path, "KEEP")) })
    end
  end

  def test_clear_leaves_a_temporary_copy_that_is_in_use
    in_folder do |dir|
      first = DriveCache.lease(dir)
      second = DriveCache.lease(dir)
      DriveCache.clear

      assert_path_exists File.join(second.path, "DATA.BIN")
      second.release
      first.release
    end
  end

  # A disk that cannot lock files gives the machine a copy of its own; one with no file numbers cannot check
  # the lock file, and takes the lock as it is.
  def test_a_disk_that_cannot_lock_files_is_not_a_failure
    cannot_lock = Object.new
    def cannot_lock.flock(_) = raise(Errno::ENOLCK)

    refute DriveCache.locked_without_waiting?(cannot_lock)
  end

  def test_a_disk_with_no_file_numbers_skips_the_lock_file_check
    numberless = Struct.new(:ino).new(0)
    file = Struct.new(:stat).new(numberless)

    assert DriveCache.path_names_file?("/no/such/lock/file", file)
  end

  def test_clear_deletes_every_entry_nothing_is_using_and_its_lock_file
    in_folder do |dir|
      DriveCache.lease(dir).release
      DriveCache.clear

      assert_empty entries
      assert_empty Dir.children(@cache).grep(/\.lock\z/) - ["cache.lock"]
    end
  end

  # An opener that had the lock file open when the entry was deleted gets a lock on a file no path names. It
  # must not take that for the entry's lock.
  def test_an_opener_racing_the_removal_of_a_lock_file_never_holds_a_stale_lock
    skip "Windows deletes no file that is open, so no opener holds a file no path names" if Gem.win_platform?

    in_folder do |dir|
      DriveCache.lease(dir).release
      lock_path = "#{entry_of(dir)}.lock"
      racer = File.open(lock_path) # opened before the entry goes
      DriveCache.clear
      refute_path_exists lock_path
      assert racer.flock(File::LOCK_EX | File::LOCK_NB), "the stale file can be locked"

      refute DriveCache.path_names_file?(lock_path, racer), "but the path does not name it"
      racer.close
      again = DriveCache.take_lock(lock_path)

      assert again, "a fresh lock file is made and locked"
      assert DriveCache.path_names_file?(lock_path, again)
      again.close
    end
  end

  # Where an open file cannot be deleted, the opener keeps the entry's lock file and there is one still.
  def test_windows_keeps_a_lock_file_that_someone_has_open
    skip "a system that deletes open files takes the file away" unless Gem.win_platform?

    in_folder do |dir|
      DriveCache.lease(dir).release
      lock_path = "#{entry_of(dir)}.lock"
      File.open(lock_path) do
        DriveCache.clear

        assert_empty entries
        assert_path_exists lock_path
      end
      DriveCache.clear

      refute_path_exists lock_path
    end
  end

  # A cleanup in another process is deleting the lock file as this one comes to open it.
  def test_windows_waits_for_a_lock_file_that_is_being_deleted
    skip "only Windows refuses to open a file that is being deleted" unless Gem.win_platform?

    in_folder do |dir|
      let_go = WindowsFiles.mark_delete_pending("#{entry_of(dir)}.lock")
      waits = []
      sleeper = Object.new # lets the file go when the lease first waits for it, so no timing decides
      sleeper.define_singleton_method(:sleep) do |seconds|
        waits << seconds
        let_go.call
      end
      lease = DriveCache.lease(dir, sleeper: sleeper)

      assert_equal [DriveCache::LOCK_OPEN_RETRY_SECONDS], waits
      assert_equal File.join(entry_of(dir), "drive"), lease.path
    ensure
      let_go&.call if waits && waits.empty?
      lease&.release
    end
  end

  def test_windows_gives_a_copy_of_its_own_when_a_lock_file_stays_undeletable
    skip "only Windows refuses to open a file that is being deleted" unless Gem.win_platform?

    in_folder do |dir|
      let_go = WindowsFiles.mark_delete_pending("#{entry_of(dir)}.lock")
      lease = DriveCache.lease(dir)

      refute_equal File.join(entry_of(dir), "drive"), lease.path
      assert_equal "data", File.binread(File.join(lease.path, "DATA.BIN"))
    ensure
      lease&.release
      let_go&.call
    end
  end

  # Another program's handle (a viewer, a scanner) keeps an old entry from being renamed away, and that
  # must not stop the run that came to clean it up.
  def test_windows_leaves_an_entry_with_a_file_open_for_a_later_cleanup
    skip "a system that renames a folder with an open file in it deletes the entry" unless Gem.win_platform?

    in_folder do |old|
      DriveCache.lease(old).release
      ENV[DriveCache::AGE_SETTING] = "0"
      File.open(File.join(entry_of(old), "drive", "DATA.BIN")) do
        in_folder { |dir| DriveCache.lease(dir).release }
        DriveCache.clear

        assert_path_exists File.join(entry_of(old), "drive", "DATA.BIN")
      end
      DriveCache.clear

      refute_path_exists entry_of(old)
    end
  end

  # Windows deletes no file that something has open, and says nothing when asked to.
  def test_a_file_that_could_not_be_deleted_is_not_in_the_next_runs_drive
    in_folder do |dir|
      first = DriveCache.lease(dir)
      made = File.join(first.path, "OUT.BIN")
      File.binwrite(made, "made")
      File.open(made) { first.release }
      lease = DriveCache.lease(dir)

      refute_path_exists File.join(lease.path, "OUT.BIN")
    ensure
      lease&.release
    end
  end

  def test_a_changed_folder_with_a_file_of_its_copy_open_gets_a_copy_of_its_own
    in_folder do |dir|
      DriveCache.lease(dir).release
      File.open(File.join(entry_of(dir), "drive", "PROGRAM.EXE")) do
        File.binwrite(File.join(dir, "DATA.BIN"), "changed")
        lease = DriveCache.lease(dir)

        assert_equal "changed", File.binread(File.join(lease.path, "DATA.BIN"))
      ensure
        lease&.release
      end
    end
  end

  def test_a_copy_that_cannot_be_deleted_does_not_replace_the_error_of_putting_it_back
    in_folder do |dir|
      lease = DriveCache.lease(dir)
      File.binwrite(File.join(lease.path, "DATA.BIN"), "changed!!")
      readable_again = make_unreadable(File.join(dir, "DATA.BIN"))
      File.open(File.join(lease.path, "PROGRAM.EXE")) do
        assert_raises(Errno::EACCES) { lease.release }
      end
    ensure
      readable_again&.call
    end
  end

  def test_the_lock_file_of_a_copy_that_failed_is_swept_by_the_next_cleanup
    in_folder do |broken|
      File.binwrite(File.join(broken, "Z_UNREADABLE.BIN"), "secret")
      readable_again = make_unreadable(File.join(broken, "Z_UNREADABLE.BIN"))
      assert_raises(SystemCallError) { DriveCache.lease(broken) }
      assert_path_exists "#{entry_of(broken)}.lock"

      in_folder { |dir| DriveCache.lease(dir).release }

      refute_path_exists "#{entry_of(broken)}.lock"
    ensure
      readable_again&.call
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
      first.first.release
      later = timed { DriveCache.lease(dir) }
      later_path = later.first.path
      later.first.release
      puts format("\n  drive cache, %d MB folder: first open %.3f s, later open %.3f s", FILLER_BYTES >> 20, first.last, later.last)

      assert_equal path, later_path
    end
  end

  private def timed
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = yield
    [result, Process.clock_gettime(Process::CLOCK_MONOTONIC) - start]
  end
end
