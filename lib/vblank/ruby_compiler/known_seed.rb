# frozen_string_literal: true

require "digest"
require "fileutils"

module VBlank
  module RubyCompiler
    # The last reading of a game's build, kept so that the next build of the same game unchanged
    # needs one reading.
    #
    # A game on the compiler is read again from the start until a reading finds nothing new
    # (RubyCompiler.next_build), and a big game takes ten. What the last one started with is a fixed
    # point: a reading of the same game that starts with it finds nothing new, and is the build.
    #
    # ### Only an unchanged game starts from it
    #
    # A game is unchanged where everything the build that kept the reading read is as it was
    # (#unchanged?, Live::BuildInputs), with the same library, options and settings. The reading is
    # taken only once it has found nothing new, written all that the kept one wrote, and made the
    # same program (EvaluatedGame#kept_round_settles?). Where any of that fails, the game is built
    # from nothing.
    #
    # An edited game is always built from nothing. What an earlier build found can hold itself up
    # once an edit has taken its reason away: under `if lit`, a line that sets `lit` is read only
    # because `lit` is known to change, and is then what shows that it does. The game would go on
    # being told of a mistake its author has mended, or go on stopping for it.
    #
    # A reading is kept only where the build's reads were recorded, as `vblank build` and `vblank
    # run` record theirs, and where the readings it saves took clearly longer than keeping it
    # (SAVING_OVER_COST_TO_KEEP).
    #
    # ### An edit the record does not see
    #
    # The record holds what a build is known to read. It does not see the time, a random number, a
    # file that was not there, or a file read in a way it does not watch, and it takes down a file
    # loaded before it looked as that file is then. So a reading is kept with a digest of the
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
    # A build says at the info level (VBLANK_LOG=info) whether it used what was kept, and why not.
    #
    # ### Where it is kept
    #
    # What a reading knew is the same from one process to another (Places), so it is a Marshal file
    # in the game's cache folder (Cartridge::CacheFolder), as the compiled programs of the native
    # lowering are, and a file that cannot be read is as none. Keeping one prunes the folder
    # (Cartridge::FilePruner, at most once a day): one that nothing has read or written for two
    # weeks goes, and so does the least recently used where the folder is over its size.
    #
    # Setting VBLANK_PARALLEL to 0 turns this off, as it turns off the builds for each console side
    # by side.
    #
    # Method: our own. The fixed point one build settled on is where the next starts, and what it
    # makes of it is checked.
    class KnownSeed
      # What one round of a build started with (GameBlock#rebuilt_with).
      RoundStart = Data.define(:known, :room_classes, :watched_locals)

      # The last round of a build, kept for the build of the same game unchanged. +stops_kept+ is
      # the start of the round before reads were tried as nil, or nil where none were, and +tried+
      # the reads tried (GameBlock#trying). +unneeded+ is what +start+ knew and the round did not
      # write (::unfound_in): found in an early round, it stays known for good. +library+ is the
      # VBlank that built it (#library_state) and +inputs+ what the build read (Live::BuildInputs,
      # as plain values), and +program_digest+ the digest of the program the round made.
      Settled = Data.define(:start, :stops_kept, :tried, :unneeded, :library, :inputs, :program_digest)

      # A last round is kept where the readings it saves the next build took more than this many
      # times as long as keeping it. The next build spends about as long again checking it, so twice
      # would only break even, and a small game saves little. Both are CPU time of this build.
      SAVING_OVER_COST_TO_KEEP = 3

      # +block+ is the game's GameBlock, built with +options+ and told +settings+.
      def initialize(block, options, settings = {})
        @block = block
        @options = options
        @settings = settings
      end

      # Is every input of the build that kept the last round +settled+ (#read_last_round) as it was?
      # Where not, or where none is kept, says so at the info level.
      def unchanged?(settled)
        return say_missed(:kept_reading_none, "no build of this game is kept") unless settled && defined?(Live::BuildInputs)
        return say_missed(:kept_reading_vblank_changed, "VBlank changed") unless settled.library == library_state

        change = Live::BuildInputs.from_plain(settled.inputs).first_change
        change ? say_missed(:kept_reading_input_changed, change) : true
      end

      # Is a last round used and kept at all? (A game whose onces are made as it plays, or whose
      # objects change after they are made, has more to settle than its places, and keeps none.)
      def self.enabled? = Ractor.current[:vblank_known_seed_forced] || Cartridge::ForkedBuilds.enabled?

      # Whether this Ractor's builds keep their last round where a block says (::with).
      def self.given?
        !Ractor.current[:vblank_known_seed_folder].nil? || Ractor.current[:vblank_known_seed_forced] == true
      end

      # Runs the block in this Ractor with last rounds kept in +folder+ and, where +forced+, used
      # whatever VBLANK_PARALLEL says and kept whatever they save, so that no test turns on how long
      # a reading took. For the tests of this, which must not write to the user's own folder or to
      # another test's.
      def self.with(folder:, forced: true)
        saved = [Ractor.current[:vblank_known_seed_folder], Ractor.current[:vblank_known_seed_forced]]
        Ractor.current[:vblank_known_seed_folder] = folder
        Ractor.current[:vblank_known_seed_forced] = forced
        yield
      ensure
        Ractor.current[:vblank_known_seed_folder], Ractor.current[:vblank_known_seed_forced] = saved
      end

      # The last round kept of this game as it is built now, or nil.
      def read_last_round = load_kept(path)

      # Did the round that made +program+ make what the kept last round +settled+ did?
      def same_program?(settled, program) = settled.program_digest == program_digest(program)

      # Keeps +block+, the last round of a build from nothing, which made +program+, where what the
      # build read is being recorded, the file of the game's block among it, and where the
      # +saved_seconds+ its earlier readings took are worth it (#worth_keeping?). +unneeded+ is as
      # Settled's.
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
        keep(path, settled) if worth
        if VBlank.logger.info? || Messages::BuildStats.current
          times = format("the readings it saves took %d ms, keeping it %d ms", saved_seconds * 1000, cost_seconds * 1000)
        end
        Messages::BuildStats.report_outcome(worth ? :reading_kept : :reading_not_kept, times) do
          "last round #{worth ? 'kept' : 'not kept'}: #{times}"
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

      # What +known+ holds and the round on +builder+ did not write.
      def self.unfound_in(builder, known) = known - builder.compiled_places.written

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

      # Says, at the info level, why the game is built from nothing. Gives false.
      def say_missed(outcome, why)
        Messages::BuildStats.report_outcome(outcome) { "miss: #{why}" }
        false
      end

      # A read is a use: pruning removes what nothing has used for a while. A file that cannot
      # be touched (another owner's, a read-only cache) was read all the same, and is used.
      def mark_used(file)
        File.utime(nil, nil, file)
      rescue SystemCallError
        nil
      end

      # What is kept in +file+, or nil where there is nothing or it cannot be read. (The path is
      # made before this: an error in the key is a fault of the compiler's, never a missing file.)
      def load_kept(file)
        unrecorded { Marshal.load(File.binread(file)).tap { mark_used(file) } if File.file?(file) }
      rescue SystemCallError, EOFError, TypeError, ArgumentError
        nil # a file that cannot be read back whole (Marshal says which) is as none
      end

      def keep(file, kept)
        unrecorded do
          FileUtils.mkdir_p(File.dirname(file))
          keeping = "#{file}.#{Process.pid}.#{rand(1 << 30)}"
          File.binwrite(keeping, Marshal.dump(kept))
          File.rename(keeping, file)
        end
      rescue SystemCallError, TypeError
        nil # a place that cannot be dumped (Marshal says TypeError), or a folder that cannot be written, keeps nothing
      end

      def path = @path ||= File.join(folder, "#{key}.known")

      # Kept tidy (Cartridge::KeptFolder): a last round, or a leftover of a build that stopped,
      # unused for two weeks, goes. (The folder a test names is kept the same way, taken as it
      # stands, and no setting of the person's changes it.)
      def folder
        named = Ractor.current[:vblank_known_seed_folder]
        Cartridge::KeptFolder.for("known", matching: "*.known{,.*}", adopt: true,
                                                  from: @block.setup.source_location&.first,
                                                  path: named, env: named ? {} : ENV).path
      end

      # The block, run with nothing it reads recorded as the build's input: what is kept changes no
      # cartridge, so it is no input of the game written out, nor of a data pack's routine.
      def unrecorded(&) = Original::FilesRead.unrecorded_by_either_record(&)

      # Named for the game (where its block is written) and how it is built: `vblank build` and
      # `vblank run` build one game with other options, so each keeps a reading of its own. What the
      # game's files hold and which VBlank built it are asked of what is kept (#unchanged?), so a
      # change to either keeps the new reading in the old one's place.
      def key
        file, line = @block.setup.source_location
        parts = [RUBY_VERSION, File.expand_path(file), line, [@options, @settings].inspect,
                 @block.settings.shortcuts.key, captured_numbers_and_names]
        Digest::SHA256.hexdigest(parts.join("\0"))
      end

      # What the game's block captured from the method that made it, where that is a number, a name,
      # a flag or a block (by where it is written): a method that makes several games from one
      # block, each with another count, makes games with other places.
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
    end
  end
end
