# frozen_string_literal: true

require "digest"
require "fileutils"
require "stringio"

module VBlank
  module RubyCompiler
    # What a game's build settled on, kept between builds so the next build of the same game needs
    # one round.
    #
    # A game on the compiler is built again from the start until a round finds no place it did not
    # know was played (RubyCompiler.next_build), and a big game takes three rounds. The last round's
    # set of known places is a fixed point: a build that starts with it finds nothing new. So after
    # a build settles, the set is written under a key of the game's source file, how it is built and
    # the library; the next build with the same key can take one round.
    #
    # ### Which builds may start from an entry
    #
    # A round that finds nothing new and writes every place kept is not proof that a build from
    # nothing settles on the same places. An edit can leave a place or a read's nil handling that
    # the game no longer needs and that its round still writes, and that build makes a different
    # cartridge. So there are two cases:
    #
    # - **An unchanged game** (#unchanged?): everything the build that kept a last round read is as
    #   it was (Live::BuildInputs), with the same library. That round is this build's, so one round
    #   builds it, with the reads that stop the game past an Array's end and those that give nil.
    #   A last round is kept only where the build's reads were recorded, as `vblank build` and
    #   `vblank run` record theirs, and where the readings one round saves took clearly longer than
    #   keeping it (SAVING_OVER_COST_TO_KEEP). Builds with other options or settings each keep
    #   their own.
    # - **An edited game** is built from nothing, so that the same source gives the same cartridge
    #   whatever was built before. `vblank run` alone plays one from the kept places
    #   (::starting_from_kept_places), since it makes no cartridge and a person is waiting.
    #
    # ### An edit the record does not see
    #
    # The record holds what a build is known to read. It does not see the time, a random number, a
    # file that was not there, or a file read in a way it does not watch, and it takes down a file
    # loaded before it looked as that file is then. So a last round is kept with a digest of the
    # program it made, and one that makes another program is thrown away: the game is built as an
    # edited one.
    #
    # What the digest does not cover is such an input that only takes away the reason a read stops
    # the game. A read past an Array's end stops the game where a line refuses nil from it. Where
    # that line is built only under something unseen (`range = 0...u if debug`, debug being
    # what a command printed) and builds no statement, the next build finds the same program with
    # the read still stopping the game, and a build from nothing gives nil there. The game then
    # stops, saying so, where it need not. No value is wrong: a read that stops the game gives
    # none. Seeing this would take following each read's value through a round that does not try it.
    #
    # The warnings need no digest: they are worked out from the reading just made.
    #
    # Reads tried as nil before the build settled (Places::NilTriedEarly) are kept with the rest. A
    # line added by an edit that takes no nil from one refuses the seeded round, and the game is
    # built from nothing, where its early tries are dropped as in any build
    # (GameBlock#without_early_tries). No read that stops the game after a try is ever among what is
    # kept.
    #
    # A kept set is still checked. A seeded round is accepted only when both hold: it finds nothing
    # outside the seed (RubyCompiler.next_build settles on it), and it writes every place the seed
    # holds (#unfound_in). The first says the seed lacks nothing, the second that it holds nothing
    # the build did not need, which would turn a constant into a variable. Where either fails, or
    # the round raises, the round is thrown away and the game is built from no known places, as
    # without a seed, and the seed is written again. A build says at the info level
    # (VBLANK_LOG=info) whether it used an entry, and why not.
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

      # What one round of a build started with (GameBlock#rebuilt_with).
      RoundStart = Data.define(:known, :room_classes, :watched_locals)

      # The last round of a build, kept for the build of the same game unchanged. +stops_kept+ is
      # the start of the round before reads were tried as nil, or nil where none were, and +tried+
      # the reads tried (GameBlock#trying). +unneeded+ is as Entry's. +library+ is the VBlank that
      # built it (#library_state) and +inputs+ what the build read (Live::BuildInputs, as plain
      # values), and +program_digest+ the digest of the program the round made.
      Settled = Data.define(:start, :stops_kept, :tried, :unneeded, :library, :inputs, :program_digest)

      # A last round is kept where the readings it saves the next build took more than this many
      # times as long as keeping it. The next build spends about as long again checking it, so twice
      # would only break even, and a small game saves little. Both are CPU time of this build.
      SAVING_OVER_COST_TO_KEEP = 3

      STRIKES_TO_LEAVE_ALONE = 2
      STRIKES_TO_TRY_AGAIN = 8

      # Where each Ractor notes the builds that started from the places of a game since edited,
      # while one that may do so runs (::starting_from_kept_places).
      EDITED_STARTS = :vblank_known_seed_edited_starts

      # Runs the block, a build that plays the game and makes no cartridge, letting it start from
      # the places kept for the game before it was edited. The block is handed the IO its words go
      # to, which are written to +err+ once it ends. Where the build started so and then stopped,
      # its words are dropped and the block is run again, to start from nothing: a place the game no
      # longer needs can refuse a line that is right.
      def self.starting_from_kept_places(err: $stderr)
        saved = Ractor.current[EDITED_STARTS]
        starts = Ractor.current[EDITED_STARTS] = []
        said = StringIO.new
        again = false
        begin
          yield(said)
        rescue StandardError => e
          raise if starts.empty?

          again = true
          VBlank.logger.info("known seed") do
            "#{e.class} after a start from kept places: built again from nothing"
          end
          Ractor.current[EDITED_STARTS] = nil
          yield(err)
        ensure
          err.write(said.string) unless again
          Ractor.current[EDITED_STARTS] = saved
        end
      end

      # Has a build, in a block of ::starting_from_kept_places, started from the places kept for
      # the game before it was edited?
      def self.started_from_kept_places? = !Ractor.current[EDITED_STARTS].to_a.empty?

      # +block+ is the game's GameBlock, built with +options+ and told +settings+.
      def initialize(block, options, settings = {})
        @block = block
        @options = options
        @settings = settings
      end

      # Is every input of the build that kept the last round +settled+ (#read_last_round) as it was?
      # Where not, or where none is kept, says so at the info level.
      def unchanged?(settled)
        unless settled && defined?(Live::BuildInputs)
          return say_not_unchanged("no record of what its build read is kept")
        end
        return say_not_unchanged("VBlank changed") unless settled.library == library_state

        change = Live::BuildInputs.from_plain(settled.inputs).first_change
        change ? say_not_unchanged(change) : true
      end

      # May this build start from the places of a game since edited? (#note_edited_start)
      def edited_start_allowed? = !Ractor.current[EDITED_STARTS].nil?

      # This build started from places that another state of the game settled on.
      def note_edited_start = Ractor.current[EDITED_STARTS] << true

      # Is a seed used and kept at all? (A game whose onces are made as it plays, or whose objects change after they
      # are made, has more to settle than its places: no seed is kept for it.)
      def self.enabled? = Ractor.current[:vblank_known_seed_forced] || Cartridge::ForkedBuilds.enabled?

      # Whether this Ractor builds with a seed set for a block (::with).
      def self.given?
        !Ractor.current[:vblank_known_seed_folder].nil? || Ractor.current[:vblank_known_seed_forced] == true
      end

      # Runs the block in this Ractor with the seed kept in +folder+ and, where +forced+, used
      # whatever VBLANK_PARALLEL says, and a last round kept whatever it saves, so that no test
      # turns on how long a reading took. For the tests of the seed, which must not write to the
      # user's own folder or to another test's.
      def self.with(folder:, forced: true)
        saved = [Ractor.current[:vblank_known_seed_folder], Ractor.current[:vblank_known_seed_forced]]
        Ractor.current[:vblank_known_seed_folder] = folder
        Ractor.current[:vblank_known_seed_forced] = forced
        yield
      ensure
        Ractor.current[:vblank_known_seed_folder], Ractor.current[:vblank_known_seed_forced] = saved
      end

      # The kept entry for this game, or nil where there is none or it cannot be read.
      def read = load_kept(path)

      # The last round kept of this game as it is built now, or nil.
      def read_last_round = load_kept(last_round_path)

      # Did the round that made +program+ make what the kept last round +settled+ did?
      def same_program?(settled, program) = settled.program_digest == program_digest(program)

      # Keeps what the settled +block+ knew after a build that, given the entry +kept+ (or none), ended as +outcome+
      # says: :none (no entry), :left_alone (an entry not worth trying, see Entry) or :rejected (tried and thrown away).
      def write(block, kept, outcome, unneeded:)
        return unless seedable?(block)

        strikes = strikes_after(kept, outcome)
        same = kept && kept.known.to_set == block.known && kept.room_classes.to_set == block.room_classes.to_set &&
               kept.unneeded.to_set == unneeded.to_set && kept.watched_locals.to_set == block.watched_locals
        return if same && strikes == kept.strikes

        keep(path, Entry.new(**round_start(block).to_h, strikes: strikes, unneeded: unneeded.to_a))
      end

      # Keeps +block+, the last round of a build from nothing, which made +program+, where what the
      # build read is being recorded, the file of the game's block among it, and where the
      # +saved_seconds+ its earlier readings took are worth it (#worth_keeping?). +unneeded+ is as
      # #write's.
      def write_last_round(block, program, unneeded:, saved_seconds:)
        recorder = Live::BuildInputs.recorder_here if defined?(Live::BuildInputs)
        return unless recorder && seedable?(block) && saved_seconds.positive?

        began = KnownSeed.cpu_seconds
        recorder.note_loaded_features
        return unless recorder.paths.key?(File.expand_path(@block.setup.source_location.first))

        stops = block.stops_kept
        settled = Settled.new(start: round_start(block), stops_kept: stops && round_start(stops),
                              tried: block.tried&.to_a, unneeded: unneeded.to_a, library: library_state,
                              inputs: recorder.to_plain, program_digest: program_digest(program))
        cost_seconds = KnownSeed.cpu_seconds - began
        worth = Ractor.current[:vblank_known_seed_forced] || KnownSeed.worth_keeping?(saved_seconds, cost_seconds)
        keep(last_round_path, settled) if worth
        VBlank.logger.info("known seed") do
          format("last round %s: the readings it saves took %d ms, keeping it %d ms", worth ? "kept" : "not kept",
                 saved_seconds * 1000, cost_seconds * 1000)
        end
      end

      # Did the readings a kept last round saves take clearly longer than keeping it did?
      def self.worth_keeping?(saved_seconds, cost_seconds) = saved_seconds > cost_seconds * SAVING_OVER_COST_TO_KEEP

      # The files under +root+ as they are now, as one digest of each one's place, size and time.
      # The contents are not read, as that takes longer than a small game's readings do.
      def self.files_state(root)
        files = Dir.glob("**/*", base: root).sort.filter_map do |name|
          stat = File.stat(File.join(root, name))
          "#{name} #{stat.size} #{stat.mtime.to_r}" if stat.file?
        end
        Digest::SHA256.hexdigest(files.join("\0"))
      end

      # The CPU time this thread has spent.
      def self.cpu_seconds = Process.clock_gettime(Process::CLOCK_THREAD_CPUTIME_ID)

      # An entry that built the game in one round has no strikes against it any more.
      def note_accepted(kept)
        keep(path, kept.with(strikes: 0)) if kept.strikes.positive?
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

      def seedable?(block) = block.played_onces.empty? && block.changing_sites.empty?

      def round_start(block)
        RoundStart.new(known: block.known.to_a, room_classes: block.room_classes.to_a,
                       watched_locals: block.watched_locals.to_a)
      end

      def program_digest(program) = Digest::SHA256.hexdigest(IR::Dump.source(program))

      # VBlank as it is now: its files (::files_state) and the gems loaded.
      def library_state
        gems = Gem.loaded_specs.values.map { |spec| "#{spec.name} #{spec.version}" }.sort
        { "files" => KnownSeed.files_state(VBlank.root.join("lib").to_s), "gems" => gems }
      end

      # Says, at the info level, why the game is not taken for unchanged. Gives false.
      def say_not_unchanged(why)
        VBlank.logger.info("known seed") { "not taken for unchanged: #{why}" }
        false
      end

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

      # What is kept in +file+, or nil where there is nothing or it cannot be read. (The path is
      # made before this: an error in the key is a fault of the compiler's, never a missing file.)
      def load_kept(file)
        unrecorded { Marshal.load(File.binread(file)).tap { mark_used(file) } if File.file?(file) }
      rescue SystemCallError, EOFError, TypeError, ArgumentError
        nil # a file that cannot be read back whole (Marshal says which) is no seed
      end

      def keep(file, kept)
        unrecorded do
          FileUtils.mkdir_p(File.dirname(file))
          keeping = "#{file}.#{Process.pid}.#{rand(1 << 30)}"
          File.binwrite(keeping, Marshal.dump(kept))
          File.rename(keeping, file)
        end
      rescue SystemCallError, TypeError
        nil # a place that cannot be dumped (Marshal says TypeError), or a folder that cannot be written, is no seed
      end

      def path = @path ||= File.join(folder, "#{key}.known")

      # A last round is one build's answer, so builds with other options or settings (`vblank build`
      # and `vblank run` of one game) keep one each. The places are shared: they are checked.
      def last_round_path
        @last_round_path ||= File.join(folder, "#{key}.#{Digest::SHA256.hexdigest([@options, @settings].inspect)[0, 16]}.known")
      end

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

      # Where the compiler's own files were last changed. Only a hint that drops seeds a change of
      # the compiler may have made wrong: a seed is checked each time, and a last round is used only
      # by the very library that kept it. Cheap, since the key is made in every build and in every
      # test that builds a game.
      def library_stamp
        files = Dir.glob(File.join(VBlank.root.to_s, "lib", "vblank", "{ruby_compiler,builder}", "**", "*.rb"))
        files.sum { |file| File.mtime(file).to_i } + files.size
      end
    end
  end
end
