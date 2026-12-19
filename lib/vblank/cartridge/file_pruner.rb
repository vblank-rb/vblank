# frozen_string_literal: true

require "fileutils"

module VBlank
  module Cartridge
    # Keeps a folder of cache files, one file for each entry, from growing without end.
    #
    #   FilePruner.prune(folder, matching: "*.known")
    #
    # A file nothing has used for +days+ is removed. Then, while the files left hold more than
    # +megabytes+, the least recently used are removed. "Used" is the file's modification time, so a
    # cache that wants an entry it reads to stay touches it (File.utime) when it reads. Only files
    # that match +matching+ are ever removed, so whatever else is in the folder is not the cache's
    # and is left alone.
    #
    # ### Design decision
    #
    # The interface is one method and two defaults, and a game that names none gets a folder that
    # stays small. No setting is read from the environment: the defaults hold what these caches keep
    # (a few kilobytes an entry), and a cache that needs other numbers passes them.
    #
    # Listing a folder of thousands of files costs a stat for each, so the work is done at most once
    # an +every+ (a day): a marker file in the folder says when it last ran. A build that writes an
    # entry asks every time and nearly always returns at once.
    #
    # Removing is safe while another process reads. On a Unix disk a file removed while a reader has
    # it open stays readable until the reader lets go, and a reader that opens a file just removed
    # finds none, which every cache here already takes as a miss. Two prunes at once remove the same
    # file at most once each, and the one that finds it gone goes on. So no lock and no trash folder
    # is needed, as it is for RubyDOSEmulator::DriveCache, whose entries are folders that a machine
    # is running on for a long time and which must be locked and put back. That gem keeps its own
    # pruning: it is a gem of its own that must not depend on VBlank, and its entries (whole drives,
    # with a lock for each) are another shape.
    #
    # ### Who uses it
    #
    # - Files, one for an entry (#prune): RubyCompiler::KnownSeed (its temporaries too, which a
    #   build that stopped half way leaves) and Original::PackCache.
    # - Folders, one for an entry (#prune_folders): Live::WrittenGames, and
    #   Cartridge::CacheFolder.prune_retired_kinds for kinds of cache VBlank wrote once and
    #   no longer writes.
    # - Not Testing::CartridgeCache's size: a cartridge there is several files, and it removes them
    #   by name together. Not Native::Zig's folders, which are bounded by locks of their own (see
    #   Cartridge::CacheFolder::KINDS).
    module FilePruner
      DEFAULT_DAYS = 14
      DEFAULT_MEGABYTES = 256
      SECONDS_A_DAY = 86_400
      # The file in the folder whose modification time is when a prune last ran.
      MARKER = ".pruned"
      # What a removed entry folder is renamed to before it is removed.
      TRASH_PREFIX = ".removing-"

      module_function

      # Prunes +folder+ unless it ran inside the last +every+ seconds. Returns how many files it
      # removed, or nil where it did not run (the folder is not there, or the last prune is too
      # near). A folder that cannot be read or written is left as it is.
      def prune(folder, matching:, days: DEFAULT_DAYS, megabytes: DEFAULT_MEGABYTES,
                every: SECONDS_A_DAY, now: Time.now)
        return nil unless File.directory?(folder)
        return nil unless claim_turn!(folder, every, now)

        remove_expired_and_over_cap(folder, matching, days, megabytes, now)
      rescue SystemCallError
        nil
      end

      # Prunes the entry folders of +root+ (its folders whose names do not start with a dot) the
      # same way, for a cache whose entry is a folder and not a file. A folder was last used when
      # the newest file or folder inside it, or itself, was last changed, so a cache that wants an
      # entry to stay touches something in it when it uses it. The size of an entry is what its
      # files add up to. +skip+ is called with an entry's path and keeps the entry when it returns
      # true (an entry a running build holds). +megabytes+ may be nil, for no cap. An entry is
      # renamed to a name that starts with a dot and then removed, so a crash halfway never leaves
      # a folder that looks whole, and a leftover of one is removed by the next prune. A link is an
      # entry of its own and only the link is removed, never what it points to.
      #
      # +lock_for+ is called with an entry's path and gives the path of a lock file, for a cache
      # whose readers hold it (shared) while they find and use an entry. Just before it removes an
      # entry the prune takes that lock exclusively without waiting, and leaves the entry where it
      # is when it cannot, or when the entry was used since it was measured.
      def prune_folders(root, days: DEFAULT_DAYS, megabytes: DEFAULT_MEGABYTES,
                        every: SECONDS_A_DAY, now: Time.now, skip: ->(_path) { false },
                        lock_for: nil)
        return nil unless File.directory?(root)
        return nil unless claim_turn!(root, every, now)

        FileUtils.rm_rf(Dir.glob(File.join(root, "#{TRASH_PREFIX}*")))
        entries = Dir.children(root).filter_map do |name|
          path = File.join(root, name)
          next if name.start_with?(".") || !File.directory?(path) || skip.call(path)

          measure(path)
        end
        expired, kept = entries.partition { |entry| now - entry.used > days * SECONDS_A_DAY }
        over_cap = megabytes ? oldest_beyond_cap(kept, megabytes * 1024 * 1024) : []
        (expired + over_cap).count { |entry| remove_folder_unless_used(entry, lock_for) }
      rescue SystemCallError
        nil
      end

      # A cache file or folder: where it is, when it was last used and how many bytes it holds.
      Entry = Data.define(:path, :used, :bytes)

      # Takes this prune's turn: true, with the marker written, when none ran inside the last
      # +every+ seconds, and false otherwise. A marker dated in the future (a clock that was wrong
      # once) is no reason to wait: one further ahead than +every+ is due, while one a little
      # ahead is a prune that just ran, by another process's clock. With +every+ of nought it is
      # always due and no marker is written. +marker+ names the file, so two kinds of turn in one
      # folder do not share one.
      def claim_turn!(folder, every, now, marker: MARKER)
        return true if every.zero?

        marker = File.join(folder, marker)
        age = File.exist?(marker) ? now - File.mtime(marker) : nil
        return false if age && age >= -every && age < every

        FileUtils.touch(marker)
        true
      end

      # The Entry of the folder at +path+. A link is measured as the link itself.
      def measure(path)
        return Entry.new(path: path, used: File.lstat(path).mtime, bytes: 0) if File.symlink?(path)

        used = File.mtime(path)
        bytes = 0
        Dir.glob(File.join(path, "**", "*"), File::FNM_DOTMATCH).each do |inside|
          stat = File.lstat(inside)
          used = stat.mtime if stat.mtime > used
          bytes += stat.size if stat.file?
        rescue Errno::ENOENT
          next
        end
        Entry.new(path: path, used: used, bytes: bytes)
      end

      # Removes the entry folder, but not one that a reader holds the lock of, or has used since it
      # was measured. True when it removed it.
      def remove_folder_unless_used(entry, lock_for)
        lock_path = lock_for&.call(entry.path)
        return remove_folder(entry.path) unless lock_path

        FileUtils.mkdir_p(File.dirname(lock_path))
        File.open(lock_path, File::RDWR | File::CREAT) do |lock|
          next false unless lock.flock(File::LOCK_EX | File::LOCK_NB)
          next false if measure(entry.path).used > entry.used

          remove_folder(entry.path)
        end
      rescue Errno::ENOENT
        false
      end

      def remove_folder(path)
        name = "#{TRASH_PREFIX}#{Process.pid}-#{File.basename(path)}"
        trash = File.join(File.dirname(path), name)
        File.rename(path, trash)
        FileUtils.rm_rf(trash)
        true
      rescue Errno::ENOENT
        false
      end

      def remove_expired_and_over_cap(folder, matching, days, megabytes, now)
        files = Dir.glob(File.join(folder, matching)).filter_map do |path|
          stat = File.stat(path)
          Entry.new(path: path, used: stat.mtime, bytes: stat.size) if stat.file?
        rescue Errno::ENOENT
          nil
        end
        expired, kept = files.partition { |entry| now - entry.used > days * SECONDS_A_DAY }
        over_cap = megabytes ? oldest_beyond_cap(kept, megabytes * 1024 * 1024) : []
        (expired + over_cap).count { |entry| remove(entry.path) }
      end

      # The least recently used of +entries+ whose removal brings the rest to +cap+ bytes.
      def oldest_beyond_cap(entries, cap)
        total = entries.sum(&:bytes)
        entries.sort_by(&:used).take_while do |entry|
          (total > cap).tap { total -= entry.bytes }
        end
      end

      # Whether this call removed the file: another process may have, first.
      def remove(path)
        File.delete(path)
        true
      rescue Errno::ENOENT
        false
      end
    end
  end
end
