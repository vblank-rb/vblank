# frozen_string_literal: true

module VBlank
  module Messages
    # A build's record of where its time went, left in a small hidden file, so a slow build can be
    # read about afterwards and not measured again: `build/.build-stats-gba.txt` beside the game
    # file. The record of the build before is kept beside it as `.build-stats-gba.previous.txt`,
    # so a quick build does not take the place of the slow one it is to be compared with.
    #
    # `vblank build`, `vblank run` and `ruby game.rb` write one unless they are told not to. A
    # library call writes one only where VBLANK_BUILD_STATS names a file.
    #
    #     vblank build game.rb                               # writes it in the game's build folder
    #     VBLANK_BUILD_STATS=off vblank build game.rb        # writes none
    #     VBLANK_BUILD_STATS=one.txt vblank build game.rb    # writes one-gba.txt
    #     VBLANK_BUILD_STATS=on vblank build game.rb         # as where it is not set
    #
    # A path is for any build, a script that calls the library among them, and gets the console
    # before its ending. A test run has `off` (vblank/testing), since it builds thousands of small
    # games. A build gets a memory figure only once it has run a while (MEMORY_AFTER_SECONDS):
    # loading what reads it on macOS costs a small build more than all the rest of its record.
    #
    # One is open for a thread at a time (.recording), and the parts of a build tell it what they
    # did (the class methods, each of which does nothing where none is open). What the log also
    # says is reported once, to both (.report_outcome, .report_reading).
    #
    #--
    # ### It holds no words of the game
    #
    # A person can send this file on. So each line is words written here, numbers, and at most the
    # name of a game's file and a line. Where the log's reason carries a name, a path or an error's
    # message, the file says which kind of reason it is (OUTCOMES, GIVE_UP_KINDS) and no more.
    #
    # ### It is written as the build goes
    #
    # Each line is appended as it happens, with the step or reading under way after it, which the
    # next write takes the place of. So a build that is stopped leaves a file that reads, and ends
    # with what it died in. What is known only at the end is written at the end. Each build makes a
    # file of its own and holds it open, so two builds at once never write into one file. A file
    # that cannot be written is given up on, and the build goes on. What it writes is no input of
    # the build (Original::FilesRead), or an unchanged game would be built again from nothing.
    class BuildStats
      SETTING = "VBLANK_BUILD_STATS"
      ON = "on"   # What VBLANK_BUILD_STATS holds for each command to record its build, as unset does
      OFF = "off" # What VBLANK_BUILD_STATS holds for no build to be recorded
      ON_WORDS = [ON, "1", "true", ""].freeze # Read in any case; an empty setting is as unset
      OFF_WORDS = [OFF, "0", "false"].freeze # Read in any case
      MEMORY_AFTER_SECONDS = 2 # A build's peak memory is read once it has run this long
      CURRENT = :vblank_build_stats # Thread variable: the BuildStats that is open
      # A game's file and a line of it, as the compiler names a place: the file's name, no folder.
      GAME_LINE = /\A[^\/\\\n]+:\d+\z/

      # What a build did about one of its shortcuts: the part of the build it belongs to, which the
      # log names too, and the file's words for it.
      Outcome = Data.define(:part, :words)

      OUTCOMES = Ractor.make_shareable({
        kept_reading_used: Outcome.new("known seed", "used: the game is unchanged, one reading"),
        kept_reading_none: Outcome.new("known seed", "not used: no build of this game is kept"),
        kept_reading_vblank_changed: Outcome.new("known seed", "not used: VBlank changed"),
        kept_reading_input_changed: Outcome.new("known seed", "not used: something the kept build read is not as it was"),
        kept_reading_needs_rounds: Outcome.new("known seed", "rejected: a `||=` or a changing object needed another reading"),
        kept_reading_places_differ: Outcome.new("known seed", "rejected: the game no longer writes the places kept"),
        kept_reading_other_program: Outcome.new("known seed", "rejected: it made another program than the one kept"),
        kept_reading_stopped: Outcome.new("known seed", "rejected: the reading stopped with an error"),
        reading_kept: Outcome.new("known seed", "last reading kept for the next build"),
        reading_not_kept: Outcome.new("known seed", "last reading not kept: it saves too little"),
        pack_kept: Outcome.new("data pack cache", "hit: the pack was kept"),
        pack_same_program: Outcome.new("data pack cache", "hit: the routine compiled to the program a kept pack is from"),
        pack_parts_missed: Outcome.new("data pack cache", "miss: parts of the pack were not kept"),
        pack_missed: Outcome.new("data pack cache", "miss: no pack was kept"),
        pack_plain_kept: Outcome.new("data pack cache", "hit: the pack of the plain Ruby run was kept"),
        pack_plain_gave_up_before: Outcome.new("data pack cache", "compiled: the plain Ruby run gave up before"),
        pack_plain_missed: Outcome.new("data pack cache", "miss: no pack of a plain Ruby run was kept"),
        unpacking_plain_ran: Outcome.new("data pack unpacking", "ran as plain Ruby"),
        unpacking_no_fork: Outcome.new("data pack unpacking", "compiled: no process can be forked here"),
        unpacking_gave_up: Outcome.new("data pack unpacking", "compiled, as the plain Ruby run gave up"),
        machine_reads_traced: Outcome.new("machine reads", "a trace was set, which slows what runs after it"),
        built_without_handle_tests: Outcome.new("build", "built a second time, with nil tests of sprites answered"),
        built_smaller: Outcome.new("build", "built a second time, to keep less in work memory")
      })

      # Which kind of reason a plain Ruby run gave up for, from the words it gave up in
      # (Original::PlainUnpacking). The words can name the game's own methods and hold an error's
      # message, so the file gets the kind.
      GIVE_UP_KINDS = Ractor.make_shareable([
        [/\Ait ran for more than /, "it took too long"],
        [/\Ait raises /, "it raised an error"],
        [/\Ait changes /, "it changes something made outside it"],
        [/\Aa loop has stop_when:/, "a loop has stop_when:"],
        [/\Aa slot or a part has pieces:/, "a slot or a part has pieces:"],
        [/only the compiled way|\Ait calls /, "it uses what only the compiled way offers"],
        [/past 32 bits|not a whole number|shift count|divides a number/, "a number the compiled way works out another way"],
        [/\Ano process could be made|\Aits process ended/, "its process failed"]
      ])
      OTHER_GIVE_UP = "another reason (VBLANK_LOG=info gives it)"

      # How often one of a program's stored answers (IR::Node#cached) was wanted and worked out:
      # +again+ counts one worked out a second time for one node, +unfinished+ one worked out for
      # a program not yet finished, which keeps none.
      AnswerCount = Struct.new(:asked, :worked_out, :again, :unfinished, :dropped, :dropped_at)

      def self.current = Thread.current.thread_variable_get(CURRENT)

      # The file of +console+'s builds in the build folder of +game_folder+.
      def self.path_in(game_folder, console)
        File.join(Cartridge::BuildFolder.path(game_folder), ".build-stats-#{console}.txt")
      end

      # Runs the block as one build recorded in the build folder of +game_folder+, in the file
      # of +name+: a console's, or the format of a build that makes no cartridge.
      def self.recording_in(game_folder, name, made_by:, console: name, setting: nil, &)
        recording(path_in(game_folder, name), console: console, made_by: made_by, setting: setting, &)
      end

      # Runs the block as one build recorded in the file +path+, or the one VBLANK_BUILD_STATS
      # names (.path_asked). +made_by+ is the command that builds. +setting+ is what
      # VBLANK_BUILD_STATS holds, for a caller that does not take it from the environment, and
      # +clock+ gives the seconds where a caller does not take the system's (a test).
      def self.recording(path, console:, made_by:, setting: nil, clock: nil)
        record = start(path, console: console, made_by: made_by, setting: setting, clock: clock)
        yield
      ensure
        record&.finish
      end

      # Opens a record and gives it, to be finished (#finish). Nil where records are off or there
      # is no file to write, or a record is open already, which the build is then part of.
      def self.start(path, console:, made_by:, setting: nil, clock: nil)
        return if current

        asked = setting || Original::FilesRead.unrecorded_by_either_record { ENV.fetch(SETTING, "") }
        return if OFF_WORDS.include?(asked.downcase)

        path = path_asked(asked, console) unless ON_WORDS.include?(asked.downcase)
        return unless path

        new(path, console: console, made_by: made_by, clock: clock).tap do |record|
          Thread.current.thread_variable_set(CURRENT, record)
          record.start_file
        end
      end

      # The file for a build for +console+ where VBLANK_BUILD_STATS holds +asked+: the console goes
      # before its ending, so each console of one command has a file of its own. Nil where +asked+
      # names a folder, or no file at all (`~` and a user who is not there).
      def self.path_asked(asked, console)
        Original::FilesRead.unrecorded_by_either_record do
          full = File.expand_path(asked)
          next if asked.end_with?("/") || File.directory?(full)

          ending = File.extname(full)
          "#{full.delete_suffix(ending)}#{"-#{console}" if console}#{ending}"
        end
      rescue ArgumentError, SystemCallError
        nil
      end
      private_class_method :path_asked

      # Reports to the log and the record what a build did: +outcome+ (a key of OUTCOMES), with
      # +detail+, numbers to go beside it in the file, and +gave_up+, the words a plain Ruby run
      # gave up in. The block gives the log's words, which can name what the file does not.
      def self.report_outcome(outcome, detail = nil, gave_up: nil, &words)
        said = OUTCOMES.fetch(outcome)
        VBlank.logger.info(said.part, &words)
        current&.add_outcome(said, detail, gave_up)
      end

      # Reports to the log and the record one reading of the game: its +number+, the CPU +seconds+
      # it took and +reasons+ (RubyCompiler::ReadingReason::Reason) for reading it again, empty
      # where it found nothing new, nil for the reading of an unchanged game. The block gives the
      # log's words for them.
      def self.report_reading(number, seconds, reasons)
        VBlank.logger.info("reading") { "#{number}: #{format('%.1f', seconds)} s CPU. #{yield}" }
        current&.add_reading(number, seconds, reasons)
      end

      def self.peak_memory_mb
        # Must be unrecorded: what the system says of the process is no input of the build.
        Original::FilesRead.unrecorded_by_either_record do
          if File.readable?("/proc/self/status")
            File.read("/proc/self/status")[/^VmHWM:\s+(\d+)/, 1]&.then { |kb| kb.to_i / 1024 }
          elsif RUBY_PLATFORM.include?("darwin") && Ractor.current.equal?(Ractor.main)
            peak_memory_mb_by_getrusage
          end
        end
      rescue StandardError, LoadError
        nil # the figure is left out where the system gives none
      end

      # macOS gives a process's peak memory, in bytes, only through getrusage, which Ruby does not
      # call. It is a `long` after two times of 16 bytes each.
      def self.peak_memory_mb_by_getrusage
        require_fiddle
        getrusage = Fiddle::Function.new(Fiddle::Handle::DEFAULT["getrusage"], [Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT)
        usage = Fiddle::Pointer.malloc(256, Fiddle::RUBY_FREE)
        return unless getrusage.call(0, usage).zero? # 0 asks for this process

        usage[32, 8].unpack1("q") / (1024 * 1024)
      end
      private_class_method :peak_memory_mb_by_getrusage

      # Loads fiddle. Ruby installs it as a gem, so its files are not left out of a build's inputs
      # with Ruby's own (Live::BuildInputs): they are left out here, since the record loads them.
      def self.require_fiddle
        loaded = $LOADED_FEATURES.size
        require "fiddle"
        return unless defined?(Live::BuildInputs)

        $LOADED_FEATURES.drop(loaded).each { |file| Live::BuildInputs.leave_out(file) }
      end
      private_class_method :require_fiddle

      # The CPU seconds this process and the children it has waited for have taken.
      def self.cpu_seconds_with_children
        times = Process.times
        Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) + times.cutime + times.cstime
      end

      # The commit VBlank runs from, where it runs from a git checkout, else nil.
      def self.commit(root = VBlank.root.to_s)
        git = File.join(root, ".git")
        git = File.expand_path(File.read(git).delete_prefix("gitdir:").strip, root) if File.file?(git)
        head = File.read(File.join(git, "HEAD")).strip
        return head[0, 10] unless head.start_with?("ref: ")

        ref = head.delete_prefix("ref: ")
        shared = File.join(git, "commondir")
        git = File.expand_path(File.read(shared).strip, git) if File.file?(shared)
        loose = File.join(git, ref)
        return File.read(loose)[0, 10] if File.file?(loose)

        File.foreach(File.join(git, "packed-refs")).find { |line| line.split[1] == ref }&.[](0, 10)
      rescue SystemCallError, IOError
        nil
      end

      def initialize(path, console:, made_by:, clock: nil)
        @clock = clock
        @path = path
        @console = console
        @made_by = made_by
        @pid = Process.pid # a child process forked from this build writes nothing here
        @file = nil
        @tail = 0 # bytes of the file that stay: what is under way is written after them
        @began = now
        @began_cpu = BuildStats.cpu_seconds_with_children
        @step = @reading = nil
        @answers = {}
        @worked_out = {}
        @given_at = {}
        @copied_at = {}
        @keeps_both = {}
        @unwritable = false
      end

      # Keeps the record of the build before beside this one, makes this build's file, and writes
      # the lines known as the build starts.
      def start_file
        Original::FilesRead.unrecorded_by_either_record do
          Cartridge::BuildFolder.mkdir_p(File.dirname(@path))
          if File.file?(@path)
            ending = File.extname(@path)
            File.rename(@path, "#{@path.delete_suffix(ending)}.previous#{ending}")
          end
          # Only a file this build makes: one another build made a moment ago is that build's.
          # In binary, as #write counts bytes: Windows would make two of each line ending.
          @file = File.open(@path, File::WRONLY | File::CREAT | File::EXCL | File::BINARY)
          @file.sync = true
        end
        write(*head_lines)
      rescue ArgumentError, SystemCallError, IOError
        @unwritable = true # a file that cannot be written costs no build
      end

      def reading_started(number)
        @reading = number
        write
      end

      def add_reading(number, seconds, reasons)
        @reading = nil
        found = if reasons.nil? then "from the kept reading"
                elsif reasons.empty? then "found nothing new"
                else "read again: #{reasons.map { |reason| "#{reason.words}: #{reason.count}" }.join('; ')}"
                end
        write("reading #{number}: #{format('%.1f', seconds)} s CPU; #{found}#{memory_words}")
      end

      def step_started(name)
        @step = name
        write
      end

      # A step of the build, or a part of one (Messages::PhaseLog), and the time it took.
      def add_step(name, seconds, cpu_seconds)
        @step = nil if @step == name
        write(format("step %s: %.2f s, %.2f s CPU", name, seconds, cpu_seconds))
      end

      def add_outcome(outcome, detail, gave_up)
        kind = gave_up && (GIVE_UP_KINDS.find { |words, _| words.match?(gave_up) }&.last || OTHER_GIVE_UP)
        write("#{outcome.part}: #{[outcome.words, kind, detail].compact.join(': ')}")
      end

      # +question+ (IR::Node#cached's) was asked of +node+: +answered+ is :stored where the node
      # held the answer, :worked_out where it was worked out and held, and :unfinished where the
      # program is not finished, so it was worked out and not held.
      def count_answer(node, question, answered)
        counts = answers_to(question)
        counts.asked += 1
        return if answered == :stored

        counts.worked_out += 1
        if answered == :unfinished
          counts.unfinished += 1
        elsif @worked_out.key?(asked = [node.object_id, question.hash])
          counts.again += 1
        else
          @worked_out[asked] = true
        end
      end

      # The answers a node held to +questions+ were dropped, as the node changed.
      def count_dropped(questions)
        library = "#{VBlank.root}/"
        changed_at = caller_locations(1, 12).find do |at|
          at.path.start_with?(library) && !at.path.end_with?("lib/vblank/ir/node.rb")
        end
        questions.each do |question|
          counts = answers_to(question)
          counts.dropped += 1
          counts.dropped_at |= ["#{changed_at.path.delete_prefix(library)}:#{changed_at.lineno}"] if changed_at
        end
      end

      # The line at +place+ gives the place of the game +key+ names a number of the other kind from
      # the one it started as: a fraction to a place of whole numbers, or a whole number to one of
      # fractions. +copied+ is for a line that gives it another place's number of either kind, which
      # is named only where no line gives one outright. It is reported where the place turns out to
      # keep both (#note_keeps_both).
      def note_number_given(key, place, copied: false)
        (copied ? @copied_at : @given_at)[key] ||= place.to_s if GAME_LINE.match?(place.to_s)
      end

      # The place +key+ names keeps a whole number and a fraction, each as it was given, in a
      # number with a byte beside it that says which.
      def note_keeps_both(key) = @keeps_both[key] = true

      # Closes the record, with what the whole build took.
      def finish
        Thread.current.thread_variable_set(CURRENT, nil)
        @step = @reading = nil
        ended = format("end of build: %.2f s, %.2f s CPU%s", now - @began, BuildStats.cpu_seconds_with_children - @began_cpu,
                       memory_words)
        write(*answer_lines, *both_kinds_lines, ended)
        @file&.close
      end

      # Appends +lines+, which stay, and after them the reading or step under way, which the next
      # write takes the place of.
      private def write(*lines)
        return if @unwritable || Process.pid != @pid

        running = if @reading then "now: reading #{@reading}\n"
                  elsif @step then "now: #{@step}\n"
                  end
        added = lines.map { |line| "#{line}\n" }.join
        @file.seek(@tail)
        @file.write(added, running.to_s)
        @file.truncate(@file.pos)
        @tail += added.bytesize
      rescue SystemCallError, IOError
        @unwritable = true
      end

      private def head_lines
        commit = BuildStats.commit
        ["VBlank build stats: where this build's time went. Read it before you profile a slow build.",
         "vblank: #{VERSION}#{", commit #{commit}" if commit}",
         "ruby: #{RUBY_VERSION}, YJIT #{defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled? ? 'on' : 'off'}",
         ("console: #{@console}" if @console),
         "made by: #{@made_by}",
         ""].compact
      end

      private def answers_to(question)
        name = question.is_a?(Array) ? question.first : question
        @answers[name] ||= AnswerCount.new(0, 0, 0, 0, 0, [])
      end

      private def answer_lines
        return [] if @answers.empty?

        lines = @answers.map do |name, counts|
          dropped_at = " (by #{counts.dropped_at.join(', ')})" unless counts.dropped_at.empty?
          "  #{name}: asked #{counts.asked}, worked out #{counts.worked_out}, of them again #{counts.again}, " \
            "on a program not finished #{counts.unfinished}, dropped #{counts.dropped}#{dropped_at}"
        end
        ["", "stored answers about the program:", *lines]
      end

      private def both_kinds_lines
        places = @keeps_both.keys.filter_map { |key| @given_at[key] || @copied_at[key] }.uniq
        return [] if places.empty?

        lines = places.map do |place|
          "  #{place}: This place is given whole numbers and fractions. To drop the byte and the extra code, " \
            "write every number you give it with a decimal point (0.0, 3.0), the first one too. " \
            "A division then gives a fraction."
        end
        ["", "places that keep whole numbers and fractions both:", *lines]
      end

      # The words for the most memory held so far, none for a build that has not run long.
      private def memory_words
        return if now - @began < MEMORY_AFTER_SECONDS

        BuildStats.peak_memory_mb&.then { |mb| ", peak memory #{mb} MB" }
      end

      private def now = @clock ? @clock.call : Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
