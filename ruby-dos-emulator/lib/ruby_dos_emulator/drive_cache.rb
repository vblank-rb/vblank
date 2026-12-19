# frozen_string_literal: true

require "fileutils"
require "securerandom"
require "tmpdir"

module RubyDOSEmulator
  # A DRIVE C: THAT A PROGRAM MAY WRITE TO, made from a program's folder once and put back after each run.
  #
  # DOS runs a program from the folder it lives in, so a program that needs files beside it (a DOS
  # extender, its data) must find them there. But a program that saves must never change the folder on
  # disk. Copying the folder for every machine costs its size each time, and a folder can be hundreds of
  # megabytes, so the copy is kept:
  #
  # - The first lease on a folder copies it into a cache folder of the machine's temporary files, and
  #   records every file's size and modification time as it was.
  # - A later lease on the same folder in the same Ractor reuses that copy, if the folder still looks as it
  #   did. Which check: the folder's top-level entries (name, size, modification time), recorded at the copy.
  #   A change deeper down is not seen; ask for a fresh copy by clearing the cache (#clear).
  # - When a run ends, the copy is put back to how the original looked, working from the recorded list and
  #   the copy alone (the original is read only for the files that need restoring): a file whose size or
  #   modification time differs is copied again from the original, a file the program made or a folder it
  #   made is deleted, and a file it deleted is copied back.
  # - Two machines open on one folder at once never share a copy: the second finds the first's in use and
  #   gets a copy of its own.
  #
  # A symbolic link is copied as what it points to, when that is a file. One that points to a folder, or to
  # nothing, is left out, so a program can never write through a link into the original.
  #
  # The copies are in a folder named for the process and removed when it exits (and by #clear). The list
  # of copies is kept for each Ractor, since only the main one may change state the class keeps, and a
  # machine may be made in any Ractor.
  module DriveCache
    # What the original folder looked like when it was copied: each file's size and modification time,
    # the folders, and the top-level listing the next lease is checked against.
    Listing = Data.define(:files, :folders, :top_level)

    # One copy of a folder, and whether a machine is using it.
    class Slot
      attr_reader :original, :path, :listing
      attr_accessor :in_use

      def initialize(original, path, listing)
        @original = original
        @path = path
        @listing = listing
        @in_use = false
      end
    end

    # A machine's lease on a copy: the folder to mount as drive C:, and the way to give it back.
    class Lease
      def initialize(slot, cache)
        @slot = slot
        @cache = cache
      end

      def path = @slot.path

      # Puts the copy back as the original looked and frees it for the next machine. A copy that cannot be
      # put back is deleted instead, so the next lease makes a new one.
      def give_back
        return unless @slot.in_use

        DriveCache.restore(@slot)
        @slot.in_use = false
      rescue StandardError
        @cache.drop(@slot)
        raise
      end
    end

    Cache = Struct.new(:process, :slots)

    module_function

    # A lease on a copy of +folder+ that no other machine is using.
    def lease(folder)
      original = File.realpath(folder)
      cache = this_ractors_cache
      slot = cache.slots.find { |each| each.original == original && !each.in_use && fresh?(each) }
      slot ||= make_slot(original, cache)
      slot.in_use = true
      Lease.new(slot, CacheHandle.new(cache))
    end

    # Deletes every copy this Ractor made, for a process that is done with them or a folder known to have
    # changed. A copy a machine is using is deleted too, so call it with none open.
    def clear
      cache = this_ractors_cache
      cache.slots.dup.each { |slot| CacheHandle.new(cache).drop(slot) }
    end

    # What the leases give back to: drops a copy from its Ractor's list and the disk.
    class CacheHandle
      def initialize(cache)
        @cache = cache
      end

      def drop(slot)
        @cache.slots.delete(slot)
        FileUtils.rm_rf(slot.path)
      end
    end

    # The folder every copy of this process lives in, removed as the process exits.
    def root = File.join(Dir.tmpdir, "ruby-dos-emulator-drives-#{Process.pid}")

    def this_ractors_cache
      cache = Ractor.current[:ruby_dos_emulator_drive_cache]
      return cache if cache && cache.process == Process.pid

      # A forked child inherits its parent's list; the parent's copies are the parent's to delete.
      Ractor.current[:ruby_dos_emulator_drive_cache] = Cache.new(Process.pid, [])
    end

    def make_slot(original, cache)
      path = File.join(root, SecureRandom.hex(8))
      FileUtils.mkdir_p(path)
      listing = copy_folder(original, path)
      slot = Slot.new(original, path, listing)
      cache.slots << slot
      slot
    rescue StandardError
      FileUtils.rm_rf(path) if path
      raise
    end

    # Copies +original+'s files into +path+ and says what they were.
    def copy_folder(original, path)
      files = {}
      folders = []
      walk(original) do |relative, stat, source|
        target = File.join(path, relative)
        if stat.directory?
          FileUtils.mkdir_p(target)
          folders << relative
        else
          FileUtils.cp(source, target, preserve: true)
          made = File.stat(target) # the copy's own stat, so a disk that rounds times still compares equal
          files[relative] = [made.size, made.mtime]
        end
      end
      Listing.new(files: files.freeze, folders: folders.freeze, top_level: top_level_of(original))
    end

    # Yields each file and folder under +folder+ as [path relative to it, File::Stat, real path to read it
    # by]. A link is followed when it leads to a file and left out otherwise.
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
        stat = File.stat(File.join(folder, name))
        [name, [stat.size, stat.mtime]]
      rescue SystemCallError
        [name, nil]
      end
    end

    # Whether the folder still has the top-level entries it had when the slot was copied.
    def fresh?(slot)
      top_level_of(slot.original) == slot.listing.top_level
    rescue SystemCallError
      false
    end

    # Puts the copy back to the listing: the program's changes undone, its new files and folders gone.
    def restore(slot)
      listing = slot.listing
      present = {}
      found = []
      walk(slot.path) { |relative, stat, full| found << [relative, stat, full] } # listed first: the loop deletes
      found.each do |relative, stat, full|
        if stat.directory?
          FileUtils.rm_rf(full) unless listing.folders.include?(relative)
        elsif !listing.files.key?(relative)
          FileUtils.rm_f(full)
        elsif listing.files.fetch(relative) != [stat.size, stat.mtime]
          copy_back(slot, relative)
        else
          present[relative] = true
        end
      end
      listing.folders.each { |relative| FileUtils.mkdir_p(File.join(slot.path, relative)) }
      listing.files.each_key do |relative|
        copy_back(slot, relative) unless present[relative] || File.exist?(File.join(slot.path, relative))
      end
    end

    def copy_back(slot, relative)
      FileUtils.mkdir_p(File.dirname(File.join(slot.path, relative)))
      FileUtils.cp(File.join(slot.original, relative), File.join(slot.path, relative), preserve: true)
    end

    at_exit { FileUtils.rm_rf(root) }
  end
end
