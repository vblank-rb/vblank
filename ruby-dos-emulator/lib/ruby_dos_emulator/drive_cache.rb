# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "securerandom"
require "tmpdir"

module RubyDOSEmulator
  # A DRIVE C: THAT A PROGRAM MAY WRITE TO, made from a program's folder once and kept between runs, in this
  # process and in later ones.
  #
  # DOS runs a program from the folder it lives in, so a program that needs files beside it (a DOS extender,
  # its data) must find them there. But a program that saves must never change the folder on disk. Copying
  # the folder for every machine costs its size each time, and a folder can be hundreds of megabytes, so the
  # copy is kept in a cache folder of the user's own, and put back after each run.
  #
  # ### What the cache holds
  #
  # One entry for each original folder, named by a digest of the folder's real path:
  #
  #   <cache>/<digest>/drive/          the copy, which is drive C:
  #   <cache>/<digest>/manifest.json   the original's path, each file's size and modification time as
  #                                    copied, the folders, the original's top-level entries, a format version
  #   <cache>/<digest>/info.json       the original's path, the number of files and their size, which
  #                                    eviction reads without loading the whole manifest
  #   <cache>/<digest>/last_used       an empty file whose modification time is when the entry was last used,
  #                                    so using it does not rewrite the manifest
  #   <cache>/<digest>/dirty           present while a machine runs on the copy
  #   <cache>/<digest>.lock            the entry's lock (File#flock); one machine at a time holds it
  #
  # ### A run
  #
  # A lease takes the entry's lock, makes sure the copy is clean, marks the entry dirty and hands out the
  # copy. When the run ends the copy is put back to how the original looked: a file whose size or
  # modification time differs from the manifest is copied again from the original, a file or folder the
  # program made is deleted, a file it deleted is copied back. Then the dirty mark goes. An entry found
  # dirty at the next lease (the run crashed, or the process was killed) is put back against its manifest
  # first, and copied again if that fails, so a half-restored drive is never used.
  #
  # A machine that cannot get the entry's lock at once (another process, or another machine of this one,
  # is running on the same folder) gets a copy of its own in the system's temporary files, deleted when it
  # is done. Nothing waits.
  #
  # ### Stale and broken entries
  #
  # The original is checked against the manifest by its top-level entries (name, size, modification time).
  # A change deeper down is not seen. A stale entry, or one with no usable manifest, is built again in a
  # folder next to it and renamed into place, so nobody sees a partial copy; a crash while copying leaves a
  # stray folder that no lease uses and the next cleanup deletes.
  #
  # ### Cleanup
  #
  # At each lease, under a lock for the whole cache that is never waited for, entries unused for longer than
  # the age (AGE_SETTING, 14 days) or whose original folder is gone are deleted; then, if the cache is over
  # its cap (CAP_SETTING, 4096 MB), the least recently used are deleted until it is under. A locked entry is
  # never deleted. A delete renames the entry to a name that is not an entry's first, then removes it, so a
  # crash halfway leaves nothing that looks valid. The cap holds a handful of games' folders, hundreds of
  # megabytes each, and the age lets a folder nobody has used for a fortnight go.
  #
  # A symbolic link is copied as what it points to, when that is a file. One that points to a folder, or to
  # nothing, is left out, so a program can never write through a link into the original.
  module DriveCache
    FORMAT_VERSION = 1

    # Where the cache is, when it is not the user's own cache folder.
    DIRECTORY_SETTING = "RUBY_DOS_EMULATOR_CACHE"
    # Days an entry may go unused before it is deleted, and megabytes the cache may hold.
    AGE_SETTING = "RUBY_DOS_EMULATOR_CACHE_DAYS"
    CAP_SETTING = "RUBY_DOS_EMULATOR_CACHE_MB"
    DEFAULT_DAYS = 14
    DEFAULT_MEGABYTES = 4096

    # What the original folder looked like when it was copied: each file's [size, seconds, nanoseconds]
    # of modification time, the folders, and the top-level listing the next lease is checked against.
    Listing = Data.define(:original, :files, :folders, :top_level, :file_count, :total_size)

    # A machine's lease on a copy: the folder to mount as drive C:, and the way to give it back.
    class Lease
      def initialize(path:, listing:, entry: nil, lock: nil, temporary: nil)
        @path = path
        @listing = listing
        @entry = entry
        @lock = lock
        @temporary = temporary
      end

      attr_reader :path

      # Puts a kept copy back as the original looked and frees it; deletes a temporary one. A kept copy that
      # cannot be put back is deleted, so the next lease builds a new one.
      def give_back
        return unless @path

        @path = nil
        return FileUtils.rm_rf(@temporary) if @temporary

        finish_kept_copy
      ensure
        @lock&.close
        @lock = nil
      end

      private

      def finish_kept_copy
        DriveCache.restore(File.join(@entry, "drive"), @listing)
        FileUtils.rm_f(File.join(@entry, "dirty"))
        FileUtils.touch(File.join(@entry, "last_used"))
      rescue StandardError
        DriveCache.delete_entry(@entry)
        raise
      end
    end

    module_function

    # A lease on a copy of +folder+ no other machine is using.
    def lease(folder)
      original = File.realpath(folder)
      root = directory
      FileUtils.mkdir_p(root)
      digest = Digest::SHA256.hexdigest(original)[0, 24]
      lock = take_lock(File.join(root, "#{digest}.lock"))
      return temporary_lease(original) unless lock

      begin
        kept_lease(root, digest, original, lock)
      rescue Exception # rubocop:disable Lint/RescueException -- the lock is let go whatever stops this
        lock.close
        raise
      end
    end

    # Deletes every entry nothing is using, and this process's temporary copies. For tests and a person.
    def clear
      root = directory
      FileUtils.rm_rf(temporary_root)
      return unless File.directory?(root)

      cache_lock = take_lock(File.join(root, "cache.lock"))
      Dir.children(root).each do |name|
        delete_if_unlocked(root, name, cache_locked: !cache_lock.nil?) if entry_name?(name)
      end
      sweep_leftovers(root)
      sweep_lock_files(root) if cache_lock
    ensure
      cache_lock&.close
    end

    # The folder the cache is kept in.
    def directory
      configured = ENV.fetch(DIRECTORY_SETTING, nil)
      return File.expand_path(configured) if configured && !configured.empty?

      File.join(user_cache_folder, "ruby-dos-emulator", "drives")
    end

    def user_cache_folder
      home = Dir.home
      base = if RUBY_PLATFORM.include?("darwin")
               File.join(home, "Library", "Caches")
             else
               ENV.fetch("XDG_CACHE_HOME", nil).then { |dir| dir && !dir.empty? ? dir : File.join(home, ".cache") }
             end
      FileUtils.mkdir_p(base)
      File.writable?(base) ? base : fallback_cache_folder
    rescue StandardError
      fallback_cache_folder
    end

    def fallback_cache_folder = File.join(Dir.tmpdir, "ruby-dos-emulator-#{Process.uid}")

    # Where machines that could not get an entry's lock keep their copies: one folder for the process.
    def temporary_root = File.join(Dir.tmpdir, "ruby-dos-emulator-drives-#{Process.pid}")

    # --- a kept entry ---

    def kept_lease(root, digest, original, lock)
      entry = File.join(root, digest)
      listing = clean_listing(entry, original) || build_entry(root, digest, original)
      FileUtils.touch(File.join(entry, "dirty"))
      FileUtils.touch(File.join(entry, "last_used"))
      clean_up(root)
      Lease.new(path: File.join(entry, "drive"), listing: listing, entry: entry, lock: lock)
    end

    # The entry's listing when its copy can be used: a manifest of this version for this folder, the folder
    # unchanged at its top level, and a copy put back to the manifest if a run left it dirty.
    def clean_listing(entry, original)
      listing = read_manifest(entry, original)
      return nil unless listing && File.directory?(File.join(entry, "drive")) && top_level_of(original) == listing.top_level

      if File.exist?(File.join(entry, "dirty"))
        restore(File.join(entry, "drive"), listing)
        FileUtils.rm_f(File.join(entry, "dirty"))
      end
      listing
    rescue StandardError
      nil
    end

    # Copies +original+ into a folder beside the entry and renames it into place.
    def build_entry(root, digest, original)
      entry = File.join(root, digest)
      FileUtils.rm_rf(Dir.glob("#{entry}.new-*"))
      fresh = "#{entry}.new-#{SecureRandom.hex(6)}"
      FileUtils.mkdir_p(fresh)
      listing = copy_folder(original, File.join(fresh, "drive"))
      write_manifest(fresh, listing)
      FileUtils.touch(File.join(fresh, "last_used"))
      delete_entry(entry) if File.exist?(entry)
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
                       JSON.generate(version: FORMAT_VERSION, original: listing.original, files: listing.files,
                                     folders: listing.folders, top_level: listing.top_level,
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

      Listing.new(original: original, files: data.fetch("files"), folders: data.fetch("folders"),
                  top_level: data.fetch("top_level"), file_count: data.fetch("file_count"),
                  total_size: data.fetch("total_size"))
    rescue SystemCallError, JSON::ParserError, KeyError
      nil
    end

    # A copy of the folder for a machine that did not get the entry's lock, which is deleted when it is done.
    def temporary_lease(original)
      folder = File.join(temporary_root, SecureRandom.hex(8))
      listing = copy_folder(original, File.join(folder, "drive"))
      Lease.new(path: File.join(folder, "drive"), listing: listing, temporary: folder)
    rescue StandardError
      FileUtils.rm_rf(folder) if folder
      raise
    end

    # --- copying and putting back ---

    # Copies +original+'s files into +path+ and says what they were.
    def copy_folder(original, path)
      FileUtils.mkdir_p(path)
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
          files[relative] = signature(made)
          total += made.size
        end
      end
      Listing.new(original: original, files: files, folders: folders, top_level: top_level_of(original),
                  file_count: files.size, total_size: total)
    end

    def signature(stat) = [stat.size, stat.mtime.to_i, stat.mtime.nsec]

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

    def top_level_of(folder)
      Dir.children(folder).sort.to_h do |name|
        [name, signature(File.stat(File.join(folder, name)))]
      rescue SystemCallError
        [name, nil]
      end
    end

    # Puts the copy at +drive+ back to +listing+: the program's changes undone, its new files and folders
    # gone, a file it deleted copied back. It reads the copy and the list; the original only for a file that
    # needs copying again.
    def restore(drive, listing)
      found = []
      walk(drive) { |relative, stat, full| found << [relative, stat, full] } # listed first: the loop deletes
      present = {}
      found.each do |relative, stat, full|
        if stat.directory?
          FileUtils.rm_rf(full) unless listing.folders.include?(relative)
        elsif !listing.files.key?(relative)
          FileUtils.rm_f(full)
        elsif listing.files.fetch(relative) != signature(stat)
          copy_back(drive, listing, relative)
        else
          present[relative] = true
        end
      end
      listing.folders.each { |relative| FileUtils.mkdir_p(File.join(drive, relative)) }
      listing.files.each_key do |relative|
        copy_back(drive, listing, relative) unless present[relative] || File.exist?(File.join(drive, relative))
      end
    end

    def copy_back(drive, listing, relative)
      FileUtils.mkdir_p(File.dirname(File.join(drive, relative)))
      FileUtils.cp(File.join(listing.original, relative), File.join(drive, relative), preserve: true)
    end

    # --- locks and cleanup ---

    # The lock file opened and locked exclusively, or nil when something else holds it. Never waits.
    #
    # A lock file is deleted while its lock is held (see #delete_if_unlocked), so a process that opened the
    # file just before may get a lock on a file no path names any more. After the lock is taken, the path
    # must still name the file that was locked; if it does not, the file is let go and the path opened again.
    def take_lock(path)
      loop do
        file = File.open(path, File::RDWR | File::CREAT, 0o600)
        unless file.flock(File::LOCK_EX | File::LOCK_NB)
          file.close
          return nil
        end
        return file if names_this_file?(path, file)

        file.close
      end
    end

    def names_this_file?(path, file)
      File.stat(path).ino == file.stat.ino
    rescue Errno::ENOENT
      false
    end

    ENTRY_NAME = /\A[0-9a-f]{24}\z/

    def entry_name?(name) = ENTRY_NAME.match?(name)

    # Deletes the entry named +name+ if no machine holds its lock. Returns the bytes it held, or nil when it
    # was locked.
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
      FileUtils.rm_f(lock_path) if cache_locked
      size
    ensure
      lock&.close
    end

    def entry_size(entry)
      JSON.parse(File.read(File.join(entry, "info.json"))).fetch("total_size")
    rescue SystemCallError, JSON::ParserError, KeyError
      0
    end

    # Renames the entry to a name no lease looks at, then removes it, so a crash halfway leaves nothing that
    # looks valid.
    def delete_entry(entry)
      trash = File.join(File.dirname(entry), "trash-#{SecureRandom.hex(6)}")
      File.rename(entry, trash)
      FileUtils.rm_rf(trash)
    rescue Errno::ENOENT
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
      names = Dir.children(root).select { |name| entry_name?(name) && File.directory?(File.join(root, name)) }
      kept = names.reject { |name| delete_if_too_old_or_orphaned(root, name) }
      delete_over_cap(root, kept)
    ensure
      cache_lock&.close
    end

    # Deletes the lock files of entries that are not there (a copy that failed, an entry deleted by an older
    # version), each while its own lock is held. The caller holds the lock for the whole cache.
    def sweep_lock_files(root)
      Dir.children(root).each do |name|
        digest = name[/\A([0-9a-f]{24})\.lock\z/, 1]
        next unless digest && !File.exist?(File.join(root, digest))

        lock = take_lock(File.join(root, name))
        FileUtils.rm_f(File.join(root, name)) if lock && !File.exist?(File.join(root, digest))
        lock&.close
      end
    end

    def sweep_leftovers(root)
      Dir.children(root).each do |name|
        path = File.join(root, name)
        if name.start_with?("trash-")
          FileUtils.rm_rf(path)
        elsif (digest = name[/\A([0-9a-f]{24})\.new-/, 1])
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
