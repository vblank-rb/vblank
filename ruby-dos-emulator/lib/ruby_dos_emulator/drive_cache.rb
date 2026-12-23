# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "securerandom"
require "tmpdir"

module RubyDOSEmulator
  # The drive C: a program may write to, made from a program's folder once and cached between runs, in
  # this process and in later ones.
  #
  # DOS runs a program from the folder it lives in, so a program that needs files beside it (a DOS
  # extender, its data) must find them there. But a program that saves must never change the folder on
  # disk. Copying the folder for every machine costs its size each time, and a folder can be hundreds of
  # megabytes, so the copy is cached in a folder of the user's own, and put back after each run.
  #
  # ### What the cache holds
  #
  # Everything is in one folder of its own (#directory), so nothing outside it is ever touched. One entry
  # for each original folder, named by a digest of the folder's real path:
  #
  #   <cache>/<digest>/drive/          the copy, which is drive C:
  #   <cache>/<digest>/manifest.json   the original's path, then for each file its size, modification time
  #                                    and change time, in the original and in the copy, the folders, and
  #                                    a format version
  #   <cache>/<digest>/info.json       the original's path, the number of files and their size, which
  #                                    cleanup reads without loading the whole manifest
  #   <cache>/<digest>/last_used       an empty file whose modification time is when the entry was last used,
  #                                    so using it does not rewrite the manifest
  #   <cache>/<digest>/dirty           present while a machine runs on the copy
  #   <cache>/<digest>.lock            the entry's lock (File#flock); one machine at a time holds it
  #
  # The change time is the disk's own record of the last change to a file, which a program cannot set
  # back. Ruby's File::Stat#ctime is that record, except on Windows, where it is when the file was made,
  # so there the gem's C extension asks Windows for it.
  #
  # ### A run
  #
  # A lease takes the entry's lock, makes sure the copy is clean, marks the entry dirty and hands out the
  # copy. When the run ends the copy is put back to how the original looked: a file whose size, modification
  # time or change time differs from the manifest is copied again from the original (a program can put a
  # modification time back, but not the change time), a file or folder the program made is deleted, a file
  # it deleted is copied back. Then the dirty mark goes. An entry found dirty at the next lease (the run
  # crashed, or the process was killed) is put back against its manifest first, and copied again if that
  # fails, so a half-restored drive is never used.
  #
  # A machine that cannot get the entry's lock at once (another process, or another machine of this one,
  # is running on the same folder), or on a disk that cannot lock files, gets a copy of its own in the
  # system's temporary files, deleted when it is done. Nothing waits.
  #
  # ### Changed originals and broken entries
  #
  # At each lease the whole original tree is read (name, size, modification and change time of each file)
  # and compared with the manifest, which costs far less than a copy. Any difference, or a manifest that
  # cannot be used, builds the entry again in a folder next to it and renames it into place, so the drive is
  # never a mix of old and new files and nobody sees a partial copy. A crash while copying leaves a stray
  # folder that no lease uses and the next cleanup deletes.
  #
  # ### Cleanup
  #
  # At each lease, under a lock for the whole cache that is never waited for, entries unused for longer than
  # the age (AGE_SETTING, 14 days) or whose original folder is gone are deleted; then, if the cache is over
  # its cap (CAP_SETTING, 4096 MB), the least recently used are deleted until it is under. A locked entry is
  # never deleted. A delete renames the entry to a trash name, then removes it, so a crash halfway leaves
  # nothing that looks valid. An entry's lock file is deleted with the entry, while its lock is held, and
  # whoever opens a lock file checks, once it has the lock, that the path still names the file it locked.
  # The cap holds a handful of games' folders, hundreds of megabytes each, and the age lets a folder nobody
  # has used for a fortnight go.
  #
  # A symbolic link is copied as what it points to, when that is a file. One that points to a folder, or to
  # nothing, is left out, so a program can never write through a link into the original.
  #
  # ### A copy something else has open
  #
  # Windows deletes no file that is open, nor renames a folder that holds one. A copy such a file keeps from
  # being put back stays marked dirty, and one that cannot be replaced is left where it is while the machine
  # gets a temporary copy of its own.
  module DriveCache
    FORMAT_VERSION = 2

    # Where the cache is, when it is not the user's own cache folder.
    DIRECTORY_SETTING = "RUBY_DOS_EMULATOR_CACHE"
    # Days an entry may go unused before it is deleted, and megabytes the cache may hold.
    AGE_SETTING = "RUBY_DOS_EMULATOR_CACHE_DAYS"
    CAP_SETTING = "RUBY_DOS_EMULATOR_CACHE_MB"
    DEFAULT_DAYS = 14
    DEFAULT_MEGABYTES = 4096

    # How often, and how far apart, Windows is asked again for a lock file it refuses to open.
    LOCK_OPEN_ATTEMPTS = 10
    LOCK_OPEN_RETRY_SECONDS = 0.01

    # The names cleanup is allowed to delete, matched whole. Anything else in the folder is not the cache's.
    ENTRY_NAME = /\A[0-9a-f]{24}\z/
    LOCK_NAME = /\A([0-9a-f]{24})\.lock\z/
    NEW_NAME = /\A([0-9a-f]{24})\.new-[0-9a-f]{12}\z/
    TRASH_NAME = /\Atrash-[0-9a-f]{12}\z/

    # What the original folder looked like when it was copied. +sources+ and +files+ give each file's
    # [size, seconds and nanoseconds of modification time, seconds and nanoseconds of change time], in the
    # original and in the copy; +folders+ are the folders. +files+ is changed as files are copied back.
    Listing = Data.define(:original, :sources, :files, :folders, :file_count, :total_size)

    # The original changed under a copy that was being put back.
    class OriginalChanged < StandardError; end

    # Something has a file of a copy open, so the file cannot be deleted or its folder renamed.
    class CopyHeld < StandardError; end

    # A machine's lease on a copy: the folder to mount as drive C:, and the way to give it up.
    class Lease
      def initialize(path:, listing:, entry: nil, lock: nil, temporary: nil)
        @path = path
        @listing = listing
        @entry = entry
        @lock = lock
        @temporary = temporary
      end

      attr_reader :path

      # Puts a cached copy back as the original looked and frees it; deletes a temporary one. A copy that
      # cannot be put back is deleted, so the next lease builds a new one, and one with a file held open
      # stays dirty, so the next lease puts it back again.
      def release
        return unless @path

        @path = nil
        return FileUtils.rm_rf(@temporary) if @temporary

        reset_cached_copy
      ensure
        @lock&.close
        @lock = nil
      end

      private

      def reset_cached_copy
        refreshed = DriveCache.restore(File.join(@entry, "drive"), @listing)
        DriveCache.write_manifest(@entry, @listing) if refreshed
        FileUtils.rm_f(File.join(@entry, "dirty"))
        FileUtils.touch(File.join(@entry, "last_used"))
      rescue CopyHeld
        nil # `dirty` is still there
      rescue OriginalChanged
        DriveCache.delete_entry_unless_held(@entry) # the next lease builds it again from the changed original
      rescue StandardError
        DriveCache.delete_entry_unless_held(@entry)
        raise
      end
    end

    module_function

    # A lease on a copy of +folder+ no other machine is using. +sleeper+ sleeps between the tries for a lock
    # file Windows refuses to open.
    def lease(folder, sleeper: Kernel)
      original = File.realpath(folder)
      root = directory
      FileUtils.mkdir_p(root)
      digest = Digest::SHA256.hexdigest(original)[0, 24]
      lock = take_lock(File.join(root, "#{digest}.lock"), sleeper: sleeper)
      return temporary_lease(original) unless lock

      begin
        cached_lease(root, digest, original, lock)
      rescue CopyHeld
        lock.close
        temporary_lease(original)
      rescue Exception # rubocop:disable Lint/RescueException -- the lock is let go whatever stops this
        lock.close
        raise
      end
    end

    # Deletes every entry nothing is using, and the temporary copies nothing is using. For tests and a person.
    def clear
      root = directory
      clear_temporary_copies
      return unless File.directory?(root)

      cache_lock = take_lock(File.join(root, "cache.lock"))
      Dir.children(root).each do |name|
        delete_if_unlocked(root, name, cache_locked: !cache_lock.nil?) if ENTRY_NAME.match?(name)
      end
      sweep_leftovers(root)
      sweep_lock_files(root) if cache_lock
    ensure
      cache_lock&.close
    end

    # The folder the cache is in: a folder of its own under the setting, or under the user's cache folder.
    def directory
      configured = ENV.fetch(DIRECTORY_SETTING, nil)
      base = configured && !configured.empty? ? File.expand_path(configured) : user_cache_folder
      File.join(base, "ruby-dos-emulator", "drives")
    end

    def user_cache_folder
      base = if RUBY_PLATFORM.match?(/mswin|mingw|cygwin/)
               ENV.fetch("LOCALAPPDATA", nil) || File.join(Dir.home, "AppData", "Local")
             elsif RUBY_PLATFORM.include?("darwin")
               File.join(Dir.home, "Library", "Caches")
             else
               ENV.fetch("XDG_CACHE_HOME", nil).then { |dir| dir && !dir.empty? ? dir : File.join(Dir.home, ".cache") }
             end
      FileUtils.mkdir_p(base)
      File.writable?(base) ? base : fallback_cache_folder
    rescue StandardError
      fallback_cache_folder
    end

    def fallback_cache_folder = File.join(Dir.tmpdir, "ruby-dos-emulator-#{Process.uid}")

    # Where machines that could not get an entry's lock keep their copies: one folder for the process.
    def temporary_root = File.join(Dir.tmpdir, "ruby-dos-emulator-drives-#{Process.pid}")

    # --- a cached entry ---

    def cached_lease(root, digest, original, lock)
      entry = File.join(root, digest)
      listing = reusable_listing(entry, original) || build_entry(root, digest, original)
      FileUtils.touch(File.join(entry, "dirty"))
      FileUtils.touch(File.join(entry, "last_used"))
      clean_up(root)
      Lease.new(path: File.join(entry, "drive"), listing: listing, entry: entry, lock: lock)
    end

    # The entry's listing when its copy can be used: a manifest of this version for this folder, the whole
    # original unchanged, and a copy put back to the manifest if a run left it dirty.
    def reusable_listing(entry, original)
      listing = read_manifest(entry, original)
      return nil unless listing && File.directory?(File.join(entry, "drive")) && original_unchanged?(listing)

      if File.exist?(File.join(entry, "dirty"))
        write_manifest(entry, listing) if restore(File.join(entry, "drive"), listing)
        FileUtils.rm_f(File.join(entry, "dirty"))
      end
      listing
    rescue StandardError
      nil
    end

    def original_unchanged?(listing)
      sources = {}
      folders = []
      walk(listing.original) do |relative, stat, full|
        stat.directory? ? folders << relative : sources[relative] = signature(stat, full)
      end
      sources == listing.sources && folders == listing.folders
    end

    # Deletes the entry that could not be used, copies +original+ into a folder beside it and renames that
    # into place.
    def build_entry(root, digest, original)
      entry = File.join(root, digest)
      delete_entry(entry) if File.exist?(entry)
      FileUtils.rm_rf(Dir.glob("#{entry}.new-*").select { |path| NEW_NAME.match?(File.basename(path)) })
      fresh = "#{entry}.new-#{SecureRandom.hex(6)}"
      FileUtils.mkdir_p(fresh)
      listing = copy_folder(original, File.join(fresh, "drive"))
      write_manifest(fresh, listing)
      FileUtils.touch(File.join(fresh, "last_used"))
      File.rename(fresh, entry)
      listing
    rescue StandardError
      FileUtils.rm_rf(fresh) if fresh
      raise
    end

    def write_manifest(entry, listing)
      write_atomically(File.join(entry, "info.json"),
                       JSON.generate(version: FORMAT_VERSION, original: listing.original,
                                     file_count: listing.file_count, total_size: listing.total_size))
      write_atomically(File.join(entry, "manifest.json"),
                       JSON.generate(version: FORMAT_VERSION, original: listing.original, sources: listing.sources,
                                     files: listing.files, folders: listing.folders,
                                     file_count: listing.file_count, total_size: listing.total_size))
    end

    def write_atomically(path, text)
      temporary = "#{path}.#{SecureRandom.hex(4)}"
      File.write(temporary, text)
      File.rename(temporary, path)
    end

    def read_manifest(entry, original)
      data = JSON.parse(File.read(File.join(entry, "manifest.json")))
      return nil unless data["version"] == FORMAT_VERSION && data["original"] == original

      Listing.new(original: original, sources: data.fetch("sources"), files: data.fetch("files"),
                  folders: data.fetch("folders"), file_count: data.fetch("file_count"),
                  total_size: data.fetch("total_size"))
    rescue SystemCallError, JSON::ParserError, KeyError
      nil
    end

    # --- a temporary copy ---

    # A copy for a machine that did not get the entry's lock, which is deleted when it is done. It holds a
    # lock of its own, so #clear leaves it while it is in use.
    def temporary_lease(original)
      FileUtils.mkdir_p(temporary_root)
      name = SecureRandom.hex(8)
      folder = File.join(temporary_root, name)
      lock = take_lock(File.join(temporary_root, "#{name}.lock"))
      listing = copy_folder(original, File.join(folder, "drive"))
      Lease.new(path: File.join(folder, "drive"), listing: listing, temporary: folder, lock: lock)
    rescue StandardError
      lock&.close
      FileUtils.rm_rf(folder) if folder
      raise
    end

    # Deletes the process's temporary copies that no lease holds.
    def clear_temporary_copies
      return unless File.directory?(temporary_root)

      Dir.children(temporary_root).each do |name|
        next unless name.match?(/\A[0-9a-f]{16}\z/)

        lock = take_lock(File.join(temporary_root, "#{name}.lock"))
        next unless lock

        FileUtils.rm_rf(File.join(temporary_root, name))
        delete_locked_file(File.join(temporary_root, "#{name}.lock"), lock)
        lock.close
      end
    end

    # --- copying and putting back ---

    # Copies +original+'s files into +path+ and says what they were.
    def copy_folder(original, path)
      FileUtils.mkdir_p(path)
      sources = {}
      files = {}
      folders = []
      total = 0
      walk(original) do |relative, stat, source|
        target = File.join(path, relative)
        if stat.directory?
          FileUtils.mkdir_p(target)
          folders << relative
        else
          FileUtils.cp(source, target, preserve: true)
          made = File.stat(target) # the copy's own stat, so a disk that rounds times still compares equal
          sources[relative] = signature(stat, source)
          files[relative] = signature(made, target)
          total += made.size
        end
      end
      Listing.new(original: original, sources: sources, files: files, folders: folders,
                  file_count: files.size, total_size: total)
    end

    # A file's size, modification time and change time. The change time is the disk's own: a program can
    # set a modification time back, but not this one.
    def signature(stat, path) = [stat.size, stat.mtime.to_i, stat.mtime.nsec, *change_time(stat, path)]

    # The change time as [seconds, nanoseconds]. Ruby's ctime is when a file was made on Windows.
    def change_time(stat, path)
      return RubyDOSEmulator.windows_change_time(path) if ON_WINDOWS

      [stat.ctime.to_i, stat.ctime.nsec]
    end

    # Yields each file and folder under +folder+ as [path relative to it, File::Stat, path to read it by].
    # A link is followed when it leads to a file and left out otherwise.
    def walk(folder, relative = nil, &block)
      Dir.children(File.join(*[folder, relative].compact)).sort.each do |name|
        child = relative ? File.join(relative, name) : name
        full = File.join(folder, child)
        stat = File.lstat(full)
        stat = File.stat(full) if stat.symlink? && File.file?(full)
        next if stat.symlink? || !(stat.file? || stat.directory?)

        yield child, stat, full
        walk(folder, child, &block) if stat.directory?
      end
    end

    # Puts the copy at +drive+ back to +listing+: the program's changes undone, its new files and folders
    # gone, a file it deleted copied back. It reads the copy and the list; the original only for a file that
    # needs copying again, and then the list is changed to the new copy's stat. Returns whether it was.
    # Raises OriginalChanged when a file to copy again is gone from the original, and CopyHeld when one to
    # delete is open elsewhere.
    def restore(drive, listing)
      found = []
      walk(drive) { |relative, stat, full| found << [relative, stat, full] } # listed first: the loop deletes
      present = {}
      refreshed = false
      found.each do |relative, stat, full|
        if stat.directory?
          delete_from_copy(full) unless listing.folders.include?(relative)
        elsif !listing.files.key?(relative)
          delete_from_copy(full)
        elsif listing.files.fetch(relative) != signature(stat, full)
          copy_back(drive, listing, relative)
          refreshed = true
        else
          present[relative] = true
        end
      end
      listing.folders.each { |relative| FileUtils.mkdir_p(File.join(drive, relative)) }
      listing.files.each_key do |relative|
        next if present[relative] || File.exist?(File.join(drive, relative))

        copy_back(drive, listing, relative)
        refreshed = true
      end
      refreshed
    end

    # Windows says nothing when it keeps an open file, so the name is looked for again.
    def delete_from_copy(path)
      FileUtils.rm_rf(path)
      raise CopyHeld, "#{path} is open elsewhere" if File.exist?(path)
    end

    def copy_back(drive, listing, relative)
      target = File.join(drive, relative)
      FileUtils.mkdir_p(File.dirname(target))
      FileUtils.cp(File.join(listing.original, relative), target, preserve: true)
      listing.files[relative] = signature(File.stat(target), target)
    rescue Errno::ENOENT
      raise OriginalChanged, "#{relative} is gone from #{listing.original}"
    end

    # --- locks and cleanup ---

    # The lock file opened and locked exclusively, or nil when something else holds it, or when the disk
    # cannot lock files. Never waits.
    #
    # A lock file is deleted while its lock is held (see #delete_if_unlocked), so a process that opened the
    # file just before may get a lock on a file no path names any more. After the lock is taken, the path
    # must still name the file that was locked; if it does not, the file is let go and the path opened again.
    def take_lock(path, sleeper: Kernel)
      loop do
        file = open_lock_file(path, sleeper)
        return nil unless file

        unless locked_without_waiting?(file)
          file.close
          return nil
        end
        return file if path_names_file?(path, file)

        file.close
      end
    end

    # The lock file opened, made if it is not there. Windows refuses to open a file that is being deleted,
    # until whoever holds it lets go, so there the open is tried again, and the answer is nil if the file
    # stays refused.
    def open_lock_file(path, sleeper)
      attempts = 0
      begin
        File.open(path, File::RDWR | File::CREAT, 0o600)
      rescue Errno::EACCES
        raise unless ON_WINDOWS

        attempts += 1
        return nil if attempts == LOCK_OPEN_ATTEMPTS

        sleeper.sleep(LOCK_OPEN_RETRY_SECONDS)
        retry
      end
    end

    def locked_without_waiting?(file)
      file.flock(File::LOCK_EX | File::LOCK_NB) ? true : false
    rescue Errno::ENOLCK, Errno::EOPNOTSUPP, Errno::ENOSYS, Errno::EINVAL
      false # a disk that cannot lock files: the machine gets a copy of its own
    end

    # Whether +path+ names +file+. Where the disk gives no file numbers (they read as 0, as on Windows) it
    # cannot be checked, and a lock file is then deleted only under the lock for the whole cache.
    def path_names_file?(path, file)
      return true if file.stat.ino.zero?

      File.stat(path).ino == file.stat.ino
    rescue Errno::ENOENT
      false
    end

    # Deletes the entry named +name+ if no machine holds its lock. Returns the bytes it held, or nil when it
    # was locked, or on Windows when something has a file of it open.
    #
    # With +cache_locked+ (the caller holds the lock for the whole cache) the entry's lock file goes too,
    # while the entry's lock is held, so no lock file outlives its entry. A process that opened that file
    # before it went finds, once it has the lock, that the path no longer names it (#take_lock) and opens again.
    def delete_if_unlocked(root, name, cache_locked: false)
      lock_path = File.join(root, "#{name}.lock")
      lock = take_lock(lock_path)
      return nil unless lock

      size = entry_size(File.join(root, name))
      delete_entry(File.join(root, name))
      delete_locked_file(lock_path, lock) if cache_locked
      size
    rescue CopyHeld
      nil
    ensure
      lock&.close
    end

    # Deletes a lock file whose lock +lock+ this process holds. Windows deletes no file that is open, so
    # there the lock is let go first: the delete then fails, and the file stays, while anyone else has it
    # open, and no opener is left holding a file that no path names.
    def delete_locked_file(path, lock)
      lock.close if ON_WINDOWS
      FileUtils.rm_f(path)
    end

    def entry_size(entry)
      JSON.parse(File.read(File.join(entry, "info.json"))).fetch("total_size")
    rescue SystemCallError, JSON::ParserError, KeyError
      0
    end

    # Renames the entry to a trash name, then removes it, so a crash halfway leaves nothing that looks valid.
    def delete_entry(entry)
      trash = File.join(File.dirname(entry), "trash-#{SecureRandom.hex(6)}")
      File.rename(entry, trash)
      FileUtils.rm_rf(trash)
    rescue Errno::ENOENT
      nil
    rescue Errno::EXDEV, Errno::EACCES # Windows renames no folder that holds an open file
      raise unless ON_WINDOWS

      raise CopyHeld, "a file in #{entry} is open elsewhere"
    end

    def delete_entry_unless_held(entry)
      delete_entry(entry)
    rescue CopyHeld
      nil
    end

    # Deletes what a crash left (half-built entries, half-deleted entries), then entries that are too old or
    # whose original is gone, then the least recently used while the cache is over its cap. Under a lock for
    # the whole cache that nothing waits for.
    def clean_up(root)
      cache_lock = take_lock(File.join(root, "cache.lock"))
      return unless cache_lock

      sweep_leftovers(root)
      sweep_lock_files(root)
      names = Dir.children(root).select { |name| ENTRY_NAME.match?(name) && File.directory?(File.join(root, name)) }
      cached = names.reject { |name| delete_if_too_old_or_orphaned(root, name) }
      delete_over_cap(root, cached)
    ensure
      cache_lock&.close
    end

    # Deletes the lock files of entries that are not there (a copy that failed, an entry deleted by an older
    # version), each while its own lock is held. The caller holds the lock for the whole cache.
    def sweep_lock_files(root)
      Dir.children(root).each do |name|
        digest = LOCK_NAME.match(name)&.captures&.first
        next unless digest && !File.exist?(File.join(root, digest))

        lock = take_lock(File.join(root, name))
        delete_locked_file(File.join(root, name), lock) if lock && !File.exist?(File.join(root, digest))
        lock&.close
      end
    end

    def sweep_leftovers(root)
      Dir.children(root).each do |name|
        path = File.join(root, name)
        if TRASH_NAME.match?(name)
          FileUtils.rm_rf(path)
        elsif (digest = NEW_NAME.match(name)&.captures&.first)
          lock = take_lock(File.join(root, "#{digest}.lock"))
          FileUtils.rm_rf(path) if lock
          lock&.close
        end
      end
    end

    def delete_if_too_old_or_orphaned(root, name)
      entry = File.join(root, name)
      unused_for = Time.now - File.mtime(File.join(entry, "last_used"))
      original = JSON.parse(File.read(File.join(entry, "info.json")))["original"]
      return false unless unused_for > maximum_age_seconds || !File.exist?(original.to_s)

      !delete_if_unlocked(root, name, cache_locked: true).nil?
    rescue SystemCallError, JSON::ParserError
      !delete_if_unlocked(root, name, cache_locked: true).nil? # an entry with nothing to read is no use
    end

    def delete_over_cap(root, names)
      sizes = names.to_h { |name| [name, entry_size(File.join(root, name))] }
      total = sizes.values.sum
      names.sort_by { |name| last_used_at(File.join(root, name)) }.each do |name|
        break if total <= maximum_bytes

        removed = delete_if_unlocked(root, name, cache_locked: true)
        total -= removed if removed
      end
    end

    def last_used_at(entry)
      File.mtime(File.join(entry, "last_used"))
    rescue SystemCallError
      Time.at(0)
    end

    def maximum_age_seconds = Float(ENV.fetch(AGE_SETTING, DEFAULT_DAYS)) * 86_400

    def maximum_bytes = Float(ENV.fetch(CAP_SETTING, DEFAULT_MEGABYTES)) * 1024 * 1024

    at_exit { FileUtils.rm_rf(temporary_root) }
  end
end
