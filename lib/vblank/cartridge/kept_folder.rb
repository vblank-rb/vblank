# frozen_string_literal: true

require "fileutils"
require "json"

module VBlank
  module Cartridge
    # A cache folder a game asks for by name, kept tidy for free.
    #
    #   CORES = VBlank::Cartridge::KeptFolder.for("genesis_core", entries: :folders)
    #   CORES.entry(digest) { |into| build_the_core_into(into) }   # built once, found after
    #   VBlank::Cartridge::KeptFolder.for("levels", matching: "*.bin").path
    #
    # A game that names nothing else gets its own folder in the repository's cache (CacheFolder),
    # entries that nothing has used for 14 days removed, and the least recently used removed past
    # 256 MB. That happens on use, when the folder is asked for: no task to remember and nothing
    # running. Every kind VBlank keeps for itself goes through this too, so there is one way to
    # keep a cache.
    #
    # ### Settings, and which one wins
    #
    # A game may pass +days:+ (an entry unused this long is removed), +megabytes:+ (the cap; nil
    # for none) and +path:+ (another folder: relative to the game's repository). A person may set
    # the same by environment variable, and the person wins, because the person knows the disk.
    # From the first that is set:
    #
    # - `VBLANK_CACHE_<KIND>_PATH`, `_DAYS` and `_MB`: the kind in capitals, other characters
    #   as `_`.
    # - `VBLANK_CACHE_DAYS` and `VBLANK_CACHE_MB`, for every kind.
    # - What the game passed.
    # - The defaults, DEFAULT_DAYS and DEFAULT_MEGABYTES.
    #
    # A megabyte setting of 0, from a game or a person, means no cap, as nil does for a game. Any
    # other setting that is not a finite number above 0 is refused naming where it was set
    # (SettingError).
    #
    # ### What is never removed
    #
    # - Anything in a folder VBlank did not make. A folder is VBlank's once it holds MARKER. A path
    #   that exists, holds files and has no marker is refused (NotACache), and nothing in it is read
    #   as a cache. A path a person names (the environment) is never taken that way, whoever asks.
    #   The exceptions are on the game's side: the default place, `.cache/vblank/<kind>`, which is
    #   VBlank's by construction (a link there is not taken), and +adopt: true+, which VBlank's own
    #   kinds use for a folder they kept before the marker existed. +adopt:+ and +env:+ are for
    #   VBlank's own kinds and for tests: a game needs neither.
    # - An entry a reader is finding or a build is making. Both hold the entry's lock (shared to
    #   find, exclusive to build), the prune takes it exclusively without waiting, and it checks the
    #   entry was not used since it was measured. An entry is renamed aside before it is removed
    #   (FilePruner), so nothing half removed looks whole. Lock files are empty and never deleted:
    #   deleting one under a holder would let two builds in.
    # - A folder beside this one with no marker. A folder WITH a marker that nothing has used for
    #   its own days is a kind no game asks for any more (its game stopped, or was renamed) and is
    #   removed whole. That is how a kind a game named is told from one abandoned, with no list of
    #   games in VBlank: use rewrites the marker. A folder is only swept inside `.../vblank`, the
    #   place a default folder goes.
    #
    # ### An entry built once and shared (+entries: :folders+)
    #
    # #entry gives the folder of the entry +name+. Where it is not there the block builds it into
    # a hidden folder beside it, under a lock for that name, and the folder is renamed into place
    # whole, so a reader never sees half of one and processes that start together build it once. A
    # build that raises leaves nothing. Finding an entry counts as using it.
    class KeptFolder
      DEFAULT_DAYS = 14
      DEFAULT_MEGABYTES = 256
      MARKER = ".kept"
      LOCKS = ".locks"
      BUILDING_PREFIX = ".building-"
      SWEPT_MARKER = ".swept"
      # A cache can hold what the original's data is made of, so a folder made here is its owner's
      # alone.
      FOLDER_MODE = 0o700
      SECONDS_A_DAY = 86_400
      KIND_NAME = /\A[A-Za-z0-9][A-Za-z0-9_.-]*\z/
      ENTRY_NAME = /\A[A-Za-z0-9_][A-Za-z0-9_.-]*\z/
      UNSET = Object.new.freeze

      # How long an entry may go unused, and the most the folder may hold (nil: no cap).
      Limits = Data.define(:days, :megabytes)

      # Where a folder is, and who named it: :environment (a person), :game or :default.
      Place = Data.define(:path, :source)

      # A setting that is not a finite number above 0.
      class SettingError < ArgumentError; end

      # A folder that holds files VBlank did not put there.
      class NotACache < StandardError; end

      attr_reader :limits

      # The kept folder for +kind+ (a name). +entries+ is :files (one file for each entry, those
      # named by +matching+) or :folders (one folder for each entry). +from+ is a file of the
      # game's, to find its repository. +adopt+ and +env+ are for VBlank's own kinds and for
      # tests: +env+ is where the person's settings are read.
      def self.for(kind, entries: :files, matching: "*", days: nil, megabytes: UNSET, path: nil,
                   adopt: false, from: nil, env: ENV)
        name = kind.to_s
        unless KIND_NAME.match?(name)
          raise ArgumentError, "A cache kind is a plain name, such as \"films\". " \
                               "#{kind.inspect} is not."
        end
        unless %i[files folders].include?(entries)
          raise ArgumentError, "entries: is :files or :folders, not #{entries.inspect}."
        end
        refuse_pattern!(matching)

        new(name, entries, matching, adopt, resolve_limits!(name, days, megabytes, env),
            resolve_place!(name, path, from, env), variable_name(name, "PATH"))
      end

      # The environment variable a person names a kind's folder with.
      def self.path_variable(kind) = variable_name(kind.to_s, "PATH")

      # A pattern names files in the folder: never another folder, and never the hidden files this
      # keeps.
      def self.refuse_pattern!(matching)
        text = matching.to_s
        return unless text.include?("/") || text.include?("..") || text.start_with?(".")

        raise ArgumentError, "matching: names files in the cache folder, such as \"*.mp4\". " \
                             "#{matching.inspect} reaches further."
      end

      def self.variable_name(kind, setting)
        "VBLANK_CACHE_#{kind.upcase.gsub(/[^A-Z0-9]/, '_')}_#{setting}"
      end

      def self.resolve_limits!(kind, days, megabytes, env)
        chosen_days = environment_number!(env, variable_name(kind, "DAYS")) ||
                      environment_number!(env, "VBLANK_CACHE_DAYS") ||
                      (days.nil? ? nil : positive_number!(days, "days:")) || DEFAULT_DAYS
        Limits.new(days: chosen_days, megabytes: resolve_megabytes!(kind, megabytes, env))
      end

      # The cap: the person's setting, else the game's, else the default. Nought or nil is no cap.
      def self.resolve_megabytes!(kind, megabytes, env)
        from_person = environment_number!(env, variable_name(kind, "MB"), none_is_zero: true) ||
                      environment_number!(env, "VBLANK_CACHE_MB", none_is_zero: true)
        return (from_person == :none ? nil : from_person) if from_person
        return DEFAULT_MEGABYTES if megabytes.equal?(UNSET)
        return nil if megabytes.nil? || (megabytes.is_a?(Numeric) && megabytes.zero?)

        positive_number!(megabytes, "megabytes:")
      end

      # The number in the variable +name+, nil where it is not set. With +none_is_zero+ a 0 is
      # :none.
      def self.environment_number!(env, name, none_is_zero: false)
        raw = env[name].to_s.strip
        return nil if raw.empty?

        value = Float(raw, exception: false)
        return :none if none_is_zero && value&.zero?

        positive_number!(value, name, shown: raw)
      end

      def self.positive_number!(value, name, shown: value)
        return value if value.is_a?(Numeric) && value.finite? && value.positive?

        raise SettingError, "#{name} must be a finite number above 0. It is #{shown.inspect}."
      end

      def self.resolve_place!(kind, path, from, env)
        person = env[variable_name(kind, "PATH")].to_s
        return Place.new(path: File.expand_path(person), source: :environment) unless person.empty?
        if path
          base = CacheFolder.repository_root(from) || Dir.pwd
          return Place.new(path: File.expand_path(path, base), source: :game)
        end

        Place.new(path: CacheFolder.for(kind, from: from), source: :default)
      end

      private_class_method :refuse_pattern!, :variable_name, :resolve_limits!, :resolve_megabytes!,
                           :environment_number!, :positive_number!, :resolve_place!

      def initialize(kind, entries, matching, adopt, limits, place, path_variable)
        @kind = kind
        @entries = entries
        @matching = matching
        @adopt = adopt
        @limits = limits
        @place = place
        @path = place.path
        @path_variable = path_variable
      end

      # The folder, made if it is not there, marked as used, and pruned when its turn each day
      # comes.
      def path
        unrecorded do
          take_folder
          prune
        end
        @path
      end

      # The folder of the entry +name+, built by the block (given the folder to build into) where
      # it is not there yet. For +entries: :folders+.
      def entry(name)
        unless @entries == :folders
          raise ArgumentError, "entry is for a kept folder of entries: :folders. " \
                               "#{@kind} keeps files."
        end
        unless ENTRY_NAME.match?(name.to_s)
          raise ArgumentError, "An entry name is a plain name, such as a digest. " \
                               "#{name.inspect} is not."
        end

        target = File.join(path, name.to_s)
        FileUtils.mkdir_p(File.join(@path, LOCKS))
        File.open(lock_path(name.to_s), File::RDWR | File::CREAT) do |lock|
          # Finding holds the lock shared, so a prune cannot remove the entry between the check
          # and the touch. A build takes it exclusively, and checks again once it has it, since
          # another process may have built the entry while this one waited.
          lock.flock(File::LOCK_SH)
          next touch_entry(target) if File.directory?(target)

          FileLock.unlock_then_lock(lock, File::LOCK_EX)
          next touch_entry(target) if File.directory?(target)

          build_into_hidden_folder_and_rename(target, name.to_s) { |building| yield building }
        end
      end

      private

      # Runs the block, the work of keeping a folder, with none of it recorded as what a build read
      # (Live::BuildInputs), where one is recording.
      def unrecorded(&) = defined?(Live::BuildInputs) ? Live::BuildInputs.unrecorded(&) : yield

      def build_into_hidden_folder_and_rename(target, name)
        building = File.join(@path, "#{BUILDING_PREFIX}#{Process.pid}-#{name}")
        FileUtils.rm_rf(building)
        FileUtils.mkdir_p(building)
        yield building
        File.rename(building, target)
        target
      ensure
        FileUtils.rm_rf(building) if building
      end

      # Marks the entry as used now, so the prune counts its age from here.
      def touch_entry(target)
        File.utime(nil, nil, target)
        target
      rescue SystemCallError
        target # An entry this process cannot touch is still found
      end

      def lock_path(name) = File.join(@path, LOCKS, "#{name}.lock")

      # Makes the folder and its marker, or refuses a folder that holds what is not a cache.
      def take_folder
        refuse_other_files! unless File.exist?(File.join(@path, MARKER))
        FileUtils.mkdir_p(@path, mode: FOLDER_MODE)
        File.write(File.join(@path, MARKER), JSON.generate("kind" => @kind, "days" => @limits.days))
      end

      def refuse_other_files!
        return if !File.exist?(@path) || takeable_without_marker?

        raise NotACache, "#{@path} already holds files that are not a cache. A cache folder " \
                         "must be empty or new, because VBlank removes old files from it. " \
                         "Name another folder (path: or " \
                         "#{@path_variable})."
      end

      # Whether a folder that is there and has no marker may be taken as a cache: an empty one; or
      # the default place, or one the kind adopts that the game named (never a link, and never a
      # path a person named: a person's folder is theirs, whatever the game says).
      def takeable_without_marker?
        return false unless File.directory?(@path)
        return true if Dir.empty?(@path)
        return false if File.symlink?(@path) || @place.source == :environment

        @place.source == :default || @adopt
      end

      def prune
        now = Time.now
        if @entries == :files
          FilePruner.prune(@path, matching: @matching, days: @limits.days,
                                  megabytes: @limits.megabytes, now: now)
        else
          FilePruner.prune_folders(@path, days: @limits.days, megabytes: @limits.megabytes,
                                          now: now,
                                          lock_for: ->(entry) { lock_path(File.basename(entry)) })
          remove_old_hidden_builds(now)
        end
        sweep_abandoned_kinds(now)
      rescue SystemCallError
        nil
      end

      # A hidden build a crash left, over a day old: no build takes that long.
      def remove_old_hidden_builds(now)
        Dir.glob(File.join(@path, "#{BUILDING_PREFIX}*")).each do |left|
          FileUtils.rm_rf(left) if now - File.mtime(left) > SECONDS_A_DAY
        rescue Errno::ENOENT
          next
        end
      end

      # Removes the kinds beside this one that carry a marker and that nothing has used for their
      # own days. Only inside `.../vblank`, where a default folder is, and at most once a day.
      def sweep_abandoned_kinds(now)
        root = File.dirname(@path)
        return unless File.basename(root) == "vblank"
        return unless FilePruner.claim_turn!(root, SECONDS_A_DAY, now, marker: SWEPT_MARKER)

        CacheFolder.prune_retired_kinds(root) # What a version from before the marker left

        Dir.children(root).each do |name|
          other = File.join(root, name)
          next if name.start_with?(".") || other == @path || File.symlink?(other)
          next unless File.directory?(other)

          FilePruner.remove_folder(other) if abandoned?(other, now)
        end
      end

      def abandoned?(folder, now)
        mark = File.join(folder, MARKER)
        return false unless File.file?(mark) && !File.symlink?(mark)

        days = JSON.parse(File.read(mark)).fetch("days")
        return false unless days.is_a?(Numeric) && days.finite?

        # A day at the least: a marker never makes a sweep sooner than that
        now - File.mtime(mark) > [days, 1].max * SECONDS_A_DAY
      rescue SystemCallError, JSON::ParserError, KeyError, TypeError
        false # A marker that cannot be read is no proof the kind is abandoned
      end
    end
  end
end
