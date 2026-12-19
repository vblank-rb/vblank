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
    # Other kept folders: Original::PackCache prunes through this. Testing::CartridgeCache keeps a
    # folder for each library build and removes the others by name, and Live::WrittenGames keeps a
    # folder for each game, so a file's age does not say whether an entry is in use; they keep their
    # own rules.
    module FilePruner
      DEFAULT_DAYS = 14
      DEFAULT_MEGABYTES = 256
      SECONDS_A_DAY = 86_400
      # The file in the folder whose modification time is when a prune last ran.
      MARKER = ".pruned"

      module_function

      # Prunes +folder+ unless it ran inside the last +every+ seconds. Returns how many files it
      # removed, or nil where it did not run (the folder is not there, or the last prune is too
      # near). A folder that cannot be read or written is left as it is.
      def prune(folder, matching:, days: DEFAULT_DAYS, megabytes: DEFAULT_MEGABYTES,
                every: SECONDS_A_DAY, now: Time.now)
        return nil unless File.directory?(folder)

        unless every.zero? # no marker where it runs every time
          marker = File.join(folder, MARKER)
          return nil if File.exist?(marker) && now - File.mtime(marker) < every

          FileUtils.touch(marker)
        end
        remove_expired_and_over_cap(folder, matching, days, megabytes, now)
      rescue SystemCallError
        nil
      end

      def remove_expired_and_over_cap(folder, matching, days, megabytes, now)
        files = Dir.glob(File.join(folder, matching)).filter_map do |path|
          stat = File.stat(path)
          [path, stat.mtime, stat.size] if stat.file?
        rescue Errno::ENOENT
          nil
        end
        expired, kept = files.partition { |_path, mtime, _size| now - mtime > days * SECONDS_A_DAY }
        over_cap = oldest_beyond_cap(kept, megabytes * 1024 * 1024)
        (expired + over_cap).count { |path, _mtime, _size| remove(path) }
      end

      # The least recently used of +files+ whose removal brings the rest to +cap+ bytes.
      def oldest_beyond_cap(files, cap)
        total = files.sum { |_path, _mtime, size| size }
        files.sort_by { |_path, mtime, _size| mtime }.take_while do |_path, _mtime, size|
          (total > cap).tap { total -= size }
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
