# frozen_string_literal: true

require "digest"
require "fileutils"

module VBlank
  module RubyCompiler
    # The places a game's build settled on, kept between builds so the next build of the same game needs one round.
    #
    # A game on the compiler is built again from the start until a round finds no place it did not know was played
    # (RubyCompiler.next_build), and a big game takes three rounds. The last round's set of known places is a fixed
    # point: a build that starts with it finds nothing new. So after a build settles, the set is written under a key
    # of the game's source file, how it is built and the library; the next build with the same key starts with it and
    # takes one round.
    #
    # A kept set is never trusted. A seeded round is accepted only when both hold: it finds nothing outside the seed
    # (RubyCompiler.next_build settles on it), and it writes every place the seed holds (#unfound_in). The first
    # says the seed lacks nothing, the second that it holds nothing the build did not need, which would turn a
    # constant into a variable. Where either fails, or the round raises, the round is thrown away and the game is
    # built from no known places, as without a seed, and the seed is written again. So a stale or doctored seed
    # costs one round and never changes the cartridge.
    #
    # A seed is tried even where the game changed since it was kept, so a build that rejects one says so at the info
    # level (VBLANK_LOG=info) with how many places the build added and how many the seed held that it did not need.
    # How often that happens after an edit tells whether finding them again is worth doing differently.
    #
    # The keys are the same from one build to the next, in one process or another (Places), so a seed read in another
    # process names the same places. It is a Marshal file in the game's cache folder (Cartridge::CacheFolder), as the compiled programs of the
    # native lowering are, and an entry that cannot be read is no seed.
    #
    # ### The folder stays small
    #
    # The key holds the compiler's own files' modification times (#library_stamp), so each change
    # to the compiler makes new entries for every game and leaves the old ones, named by keys
    # nothing asks for again. They were never removed. Keeping an entry now prunes the folder
    # (Cartridge::FilePruner, at most once a day): an entry nothing has read or written for two
    # weeks goes, and so does the least recently used where the folder is over its size. Reading
    # an entry touches it, so one in use stays. Reading never lists the folder, so a big folder
    # was never what slowed a build; it was only disk.
    #
    # Setting VBLANK_PARALLEL to 0 turns this off, as it turns off the builds for each console side by side.
    #
    # Method: our own. The places one build settled on start the next, which takes them only after
    # checking them.
    class KnownSeed
      # What a settled build knew: its places (Places::Key and the rest) and the names of the classes whose objects
      # have a room. +strikes+ counts builds that found this entry rejected, or left it alone, since one accepted it. Two
      # in a row mean the entry does not fit the game that asks for it: two games made from one block share an entry, or
      # the places it holds are ones only an earlier round needed. Trying it again would add a round each time, so it is
      # left alone for a while (#worth_trying?).
      #
      # +unneeded+ are the places of +known+ the settled build did not write. A place found in an early round stays
      # known for good, and some are never written again: a made Array's place holds the numbers it was made with,
      # which another round makes differently. The unseeded build ends with them known, so a seeded round that leaves
      # exactly those unwritten is the same round, and one that leaves another place unwritten is not (see
      # EvaluatedGame#seeded_round_settles?).
      #
      # +watched_locals+ are the locals whose lines the settled build watched, so a seeded round watches
      # them too (SetupParts#unwatched_locals_asked). One it need not have costs time and changes
      # nothing.
      Entry = Data.define(:known, :room_classes, :strikes, :unneeded, :watched_locals) do
        def worth_trying? = strikes < STRIKES_TO_LEAVE_ALONE || strikes >= STRIKES_TO_TRY_AGAIN
      end

      STRIKES_TO_LEAVE_ALONE = 2
      STRIKES_TO_TRY_AGAIN = 8

      # +block+ is the game's GameBlock, built with +options+.
      def initialize(block, options)
        @block = block
        @options = options
      end

      # Is a seed used and kept at all? (A game whose onces are made as it plays, or whose objects change after they
      # are made, has more to settle than its places: no seed is kept for it.)
      def self.enabled? = Ractor.current[:vblank_known_seed_forced] || Cartridge::ForkedBuilds.enabled?

      # Whether this Ractor builds with a seed set for a block (::with).
      def self.given?
        !Ractor.current[:vblank_known_seed_folder].nil? || Ractor.current[:vblank_known_seed_forced] == true
      end

      # Runs the block in this Ractor with the seed kept in +folder+ and, where +forced+, used whatever VBLANK_PARALLEL
      # says. For the tests of the seed, which must not write to the user's own folder or to another test's.
      def self.with(folder:, forced: true)
        saved = [Ractor.current[:vblank_known_seed_folder], Ractor.current[:vblank_known_seed_forced]]
        Ractor.current[:vblank_known_seed_folder] = folder
        Ractor.current[:vblank_known_seed_forced] = forced
        yield
      ensure
        Ractor.current[:vblank_known_seed_folder], Ractor.current[:vblank_known_seed_forced] = saved
      end

      # The kept entry for this game, or nil where there is none or it cannot be read.
      def read
        file = path # outside the rescue: an error in the key is a fault of the compiler's, never an entry that is missing
        begin
          unrecorded { Marshal.load(File.binread(file)).tap { mark_used(file) } if File.file?(file) }
        rescue SystemCallError, EOFError, TypeError, ArgumentError
          nil # a file that cannot be read back whole (Marshal says which) is no seed
        end
      end

      # Keeps what the settled +block+ knew after a build that, given the entry +kept+ (or none), ended as +outcome+
      # says: :none (no entry), :left_alone (an entry not worth trying, see Entry) or :rejected (tried and thrown away).
      def write(block, kept, outcome, unneeded:)
        return unless block.played_onces.empty? && block.changing_sites.empty?

        strikes = strikes_after(kept, outcome)
        same = kept && kept.known.to_set == block.known && kept.room_classes.to_set == block.room_classes.to_set &&
               kept.unneeded.to_set == unneeded.to_set && kept.watched_locals.to_set == block.watched_locals
        return if same && strikes == kept.strikes

        keep(Entry.new(known: block.known.to_a, room_classes: block.room_classes.to_a, strikes: strikes,
                         unneeded: unneeded.to_a, watched_locals: block.watched_locals.to_a))
      end

      # An entry that built the game in one round has no strikes against it any more.
      def note_accepted(kept)
        keep(kept.with(strikes: 0)) if kept.strikes.positive?
      end

      # The places of +known+ that the build on +builder+ did not write, which a seed must not hold.
      # (Used for the check and for the line a rejection says.)
      def self.unfound_in(builder, known)
        found = builder.compiled_places.written | builder.room_fields_learnt(known)
        # A write line is only words for a refusal, and a build that knows one does not note it
        # again: the seed holds it, and is not rejected for it.
        known.reject { |key| found.include?(key) || key.is_a?(Places::WriteLineKey) }
      end

      private

      # A read is a use: pruning removes what nothing has used for a while. A seed that cannot be
      # touched (another owner's, a read-only cache) was read all the same, and stays a seed.
      def mark_used(file)
        File.utime(nil, nil, file)
      rescue SystemCallError
        nil
      end

      def strikes_after(kept, outcome)
        case outcome
        when :left_alone then kept.strikes + 1
        when :rejected then kept.strikes >= STRIKES_TO_TRY_AGAIN ? STRIKES_TO_LEAVE_ALONE : [kept.strikes + 1, STRIKES_TO_LEAVE_ALONE].min
        else 0
        end
      end

      def keep(entry)
        file = path # outside the rescue, as in #read
        begin
          unrecorded do
            FileUtils.mkdir_p(File.dirname(file))
            keeping = "#{file}.#{Process.pid}.#{rand(1 << 30)}"
            File.binwrite(keeping, Marshal.dump(entry))
            File.rename(keeping, file)
          end
        rescue SystemCallError, TypeError
          nil # a place that cannot be dumped (Marshal says TypeError), or a folder that cannot be written, is no seed
        end
      end

      def path = @path ||= File.join(folder, "#{key}.known")

      # Kept tidy (Cartridge::KeptFolder): a seed or a leftover of a build that stopped, unused
      # for two weeks, goes. (The folder a test names is kept the same way, taken as it stands,
      # and no setting of the person's changes it.)
      def folder
        named = Ractor.current[:vblank_known_seed_folder]
        Cartridge::KeptFolder.for("known", matching: "*.known{,.*}", adopt: true,
                                                  from: @block.setup.source_location&.first,
                                                  path: named, env: named ? {} : ENV).path
      end

      # The block, run with nothing it reads recorded as the build's input (Live::BuildInputs): a
      # seed changes no cartridge, so it is no input of the game written out.
      def unrecorded(&) = defined?(Live::BuildInputs) ? Live::BuildInputs.unrecorded(&) : yield

      # Named for the game (where its block is written) and the console and variant it is built for, not for what the file holds:
      # an author edits the game before nearly every build, and the seed is checked each time it is used anyway.
      # A change of the compiler's files drops it (#library_stamp).
      def key
        file, line = @block.setup.source_location
        parts = [library_stamp, RUBY_VERSION, File.expand_path(file), line, @options.console, @options.variant, @block.settings.shortcuts.key, captured_numbers_and_names]
        Digest::SHA256.hexdigest(parts.join("\0"))
      end

      # What the game's block captured from the method that made it, where that is a number, a name, a flag or a block (by where it is written): a method
      # that makes several games from one block, each with another count, makes games with other places.
      def captured_numbers_and_names
        # A block cut loose from its scope (Ractor.make_shareable) captures nothing, and Ruby will
        # not make a Binding from it.
        return "" if Ractor.shareable?(@block.setup)

        scope = @block.setup.binding
        scope.local_variables.filter_map do |name|
          held = scope.local_variable_get(name)
          if held.is_a?(Proc)
            "#{name}@#{held.source_location&.join(':')}"
          elsif [Integer, Float, Symbol, String, TrueClass, FalseClass].any? { |kind| held.is_a?(kind) }
            "#{name}=#{held.inspect}"
          end
        end.join(",")
      end

      # Where the compiler's own files were last changed. Only a hint that drops seeds a change of the compiler may have
      # made wrong: a seed is checked each time, so one that outlives a change costs a round, never a wrong cartridge.
      # Cheap, since the key is made in every build and in every test that builds a game.
      def library_stamp
        files = Dir.glob(File.join(VBlank.root.to_s, "lib", "vblank", "{ruby_compiler,builder}", "**", "*.rb"))
        files.sum { |file| File.mtime(file).to_i } + files.size
      end
    end
  end
end
