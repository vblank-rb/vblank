# frozen_string_literal: true

require "digest"
require "fileutils"
require "securerandom"
require "stringio"
require "tmpdir"

module VBlank
  module Cartridge
    # One read of a game, shared by the Ractors of a test run. Reading a game is the slow part of a
    # test that plays it, seconds for a big one, and every Ractor that plays it would read it again.
    # So the first Ractor to ask reads the game and stores the bytes of that read in a file of the
    # run's own, and every other loads a copy of its own from them. No two Ractors ever hold one
    # object of it: what a game reads as is written into as it plays.
    #
    # A copy is the read it was made from in every way the run can see: the same objects held in the
    # same places, and the same ones frozen.
    #
    # ### What the first read decides for all
    #
    # A read is stored under the game's handle, everything the handle and the call say of the build,
    # the environment (ENV) and the folder the tests run in, so a test that changes one of those
    # gets a read of its own. What else a game's block reads as it runs, a constant or a file, is
    # not looked at: the Ractor that reads first decides it for every other. A test that builds a
    # different game that way passes what differs as a setting.
    #
    # ### No Ractor waits for ever
    #
    # One Ractor reads and the others wait on its lock. Where its read raises, or the Ractor is
    # gone without storing one, or the wait passes +longest_wait+ seconds, each reads for itself,
    # with nobody waiting on anybody. A file that cannot be written or read costs the sharing and
    # nothing else.
    #
    # ### Folders that were left
    #
    # A run stopped from the keyboard or killed does not remove its folder, which can hold what a
    # port read from the player's copy. So each run removes, as it starts, the folders of runs that
    # are gone (::remove_stale_folders).
    class SharedReads
      # The name of a run's folder: its process's number, then sixteen hex digits of its own.
      FOLDER_NAME = /\Avblank-reads-(\d+)-\h{16}\z/

      # A folder older than this is removed although a process has its number: no run lasts a day,
      # so the number was given to another process since.
      STALE_AFTER_SECONDS = 24 * 60 * 60

      # How long a Ractor waits for another's read before it reads for itself.
      LONGEST_WAIT_SECONDS = 300

      # Set on a thread while it reads for the others.
      READING = :vblank_reading_for_others

      # How long the folder's removal tries again, where a file in it is still open.
      REMOVAL_TRIES = 100
      REMOVAL_PAUSE_SECONDS = 0.02

      # What a value is made of that is never frozen or shared: nothing to keep note of.
      IMMEDIATE = [Integer, Symbol, Float, NilClass, TrueClass, FalseClass, Module].freeze

      # Removes from +parent+ the folders that runs that are gone left there: never this process's
      # own, another user's, or through a link. What cannot be looked at or removed is left.
      # +names+ are the names in +parent+ to look at, all of them unless given.
      def self.remove_stale_folders(parent = Dir.tmpdir, now: Time.now, names: nil)
        (names || Dir.children(parent)).each do |name|
          next unless name.valid_encoding? # a name that is no text is no run's, and cannot be matched

          pid = name[FOLDER_NAME, 1]&.to_i
          remove_folder_if_left(File.join(parent, name), pid, now) if pid && pid != Process.pid
        end
      rescue SystemCallError, IOError
        nil
      end

      def self.remove_folder_if_left(path, pid, now)
        found = File.lstat(path)
        return unless found.directory? && found.owned? # a link reads as a link, not as what it names
        return if pid_running?(pid) && now - found.mtime <= STALE_AFTER_SECONDS

        FileUtils.rm_rf(path)
      rescue SystemCallError, IOError
        nil
      end

      def self.pid_running?(pid)
        Process.kill(0, pid) # signal 0 sends nothing and only asks
        true
      rescue Errno::ESRCH
        false
      rescue SystemCallError, RangeError
        true # it cannot be told, so it is taken to run
      end
      private_class_method :remove_folder_if_left, :pid_running?

      attr_reader :folder

      def initialize(folder = File.join(Dir.tmpdir, "vblank-reads-#{Process.pid}-#{SecureRandom.hex(8)}"),
                     longest_wait: LONGEST_WAIT_SECONDS)
        @folder = File.expand_path(folder).freeze
        @longest_wait = longest_wait
        @owner = Process.pid
        freeze
      end

      # What +read+ gives, or a copy of what another Ractor's gave for +key+, a String. A nil key
      # is shared with nobody.
      def fetch(key, &read)
        # A game that reads another as it is read reads it for itself: two waiting on each
        # other's reads would wait for each other.
        return read.call if key.nil? || Thread.current.thread_variable_get(READING)

        path = File.join(@folder, Digest::SHA256.hexdigest(key))
        lock = take_lock(path) or return read.call

        bytes = nil
        begin
          bytes = stored_bytes(path)
          return read_and_store(path, &read) if !bytes && claim_read(path)
        ensure
          lock.close
        end
        (bytes && load_copy(bytes)) || read.call
      end

      # Removes the folder and everything in it: called as the run ends, by the process that made
      # it.
      def remove
        return unless Process.pid == @owner

        REMOVAL_TRIES.times do
          FileUtils.rm_rf(@folder)
          break unless File.exist?(@folder)

          sleep REMOVAL_PAUSE_SECONDS # a file still open: on Windows it cannot be removed yet
        end
      end

      private

      def take_lock(path)
        make_folder
        lock_file("#{path}.lock")
      end

      def make_folder
        Dir.mkdir(@folder, 0o700)
      rescue SystemCallError
        nil # there already, or it cannot be made, and then neither can the lock's file
      end

      def lock_file(path)
        file = File.open(path, File::RDWR | File::CREAT)
        deadline = clock + @longest_wait
        until file.flock(File::LOCK_EX | File::LOCK_NB)
          return file.close if clock > deadline # nil: nothing was taken

          sleep 0.005
        end
        file
      rescue SystemCallError, IOError
        file&.close
        nil
      end

      def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      def stored_bytes(path)
        File.binread("#{path}.read") if File.file?("#{path}.read")
      rescue SystemCallError, IOError
        nil
      end

      # Marks +path+ as being read, and gives whether nobody had: a mark with no read beside it is
      # of a read that raised or was never stored.
      def claim_read(path)
        File.open("#{path}.claimed", File::WRONLY | File::CREAT | File::EXCL, &:close)
        true
      rescue SystemCallError, IOError
        false
      end

      def read_and_store(path)
        Thread.current.thread_variable_set(READING, true)
        value = yield
        store(path, value)
        value
      ensure
        Thread.current.thread_variable_set(READING, nil)
      end

      # Stored before the reader plays it, so what the others load is what was read. A value that
      # cannot be written as bytes is not stored, and each of the others reads for itself.
      def store(path, value)
        bytes = Marshal.dump([value, frozen_parts(value)])
        File.binwrite("#{path}.part", bytes)
        File.rename("#{path}.part", "#{path}.read")
      rescue StandardError, SystemStackError
        nil
      end

      def load_copy(bytes)
        value, frozen = Marshal.load(bytes) # rubocop:disable Security/MarshalLoad -- written by this class
        frozen.each(&:freeze)
        value
      rescue StandardError, SystemStackError
        nil
      end

      # Every frozen object +value+ is made of. Marshal does not keep what is frozen, so the list is
      # written beside the value, holding the same objects, and they are frozen again where loaded.
      #
      # Reaching around an object is the point here, as it is for Marshal: what it holds is what it
      # writes.
      # rubocop:disable VBlank/ReachAround
      def frozen_parts(value)
        seen = {}.compare_by_identity
        frozen = []
        pending = [value]
        until pending.empty?
          one = pending.pop
          next if IMMEDIATE.any? { one.is_a?(_1) } || seen.key?(one)

          seen[one] = true
          frozen << one if one.frozen?
          case one
          when Hash then one.each_pair { |key, item| pending << key << item }
          when Array, Set then pending.concat(one.to_a)
          when Struct, Data then pending.concat(one.to_h.values)
          when Range then pending << one.begin << one.end
          end
          if one.is_a?(IR::Node) then pending.concat(one.marshal_dump.values)
          else one.instance_variables.each { pending << one.instance_variable_get(_1) }
          end
        end
        frozen
      end
      # rubocop:enable VBlank/ReachAround
    end
  end
end
