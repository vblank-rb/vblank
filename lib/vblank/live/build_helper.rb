# frozen_string_literal: true

require "json"
require "rbconfig"

module VBlank
  module Live
    # The hidden process that builds a game for a window that waits (BuildWatch). vblank run starts
    # it (BuildHelper.start), and it builds the game, writes it out as one Ruby file
    # (IR::Backends::Ruby#build_script), says where, and ends: everything the build made goes with
    # it, and the window plays the written game with none of it. Where the command cannot hand the
    # window a pipe (Windows), the window starts it instead, from the same command line.
    #
    # As it builds it says what it is doing in the lines BuildWatch reads, on a pipe
    # (BuildWatch::PIPE_FD), and whatever a game file prints, and the build's warnings, still go to
    # the terminal as they always have.
    module BuildHelper
      # Where the helper's process starts: this file's main, with the library on its load path.
      STARTER = "require 'vblank/live'; VBlank::Live::BuildHelper.main(ARGV)"

      # A helper started by this process (BuildWatch.start_helper), building what +asked+ says
      # (#command_line). Gives back its pid and the end of the pipe it says what it is doing on,
      # which BuildWatch reads.
      def self.start(**asked) = BuildWatch.start_helper(command_line(**asked))

      # The argument list of a helper building the game in +game_file+ for +console+ (a Symbol),
      # told +settings+ (--set's, names to text), keeping it in +slot+ (a WrittenGames::Slot) under
      # +library+ (the command's WrittenGames::LibraryKey, worked out once for the launch). +match+
      # writes in what a match needs to know of the game, and +shell+ builds the game as a shell
      # (Ruby#build_script takes both). +exact+ builds the game with no start from the places kept
      # before it was edited, as a match given to the command does. +yjit+ false builds with no
      # YJIT, as `vblank run --no-yjit` asks. Either way its Ruby starts with YJIT off, so that a
      # RUBY_YJIT_ENABLE=1 in the shell does not turn it on at another number of calls than a
      # build's (Cartridge::BuildYJIT).
      def self.command_line(game_file:, console:, settings:, slot:, library:, slices: [], match: false, shell: false,
                            yjit: true, exact: false)
        [IR::Backends::Ruby::RUBY_PROGRAM, *Cartridge::BuildYJIT.off_at_start_switches, "-I", VBlank.root.join("lib").to_s, "-e", STARTER, "--",
         File.expand_path(game_file), console.to_s, slot.folder, JSON.generate(settings),
         JSON.generate(library.to_plain),
         JSON.generate({ "match" => match, "shell" => shell, "slices" => slices.map(&:to_s), "yjit" => yjit, "exact" => exact })]
      end

      # The helper's work, in its own process: the game built, written and kept with what the build
      # read (WrittenGames, BuildInputs), and the window told where, or told in plain words why it
      # cannot play. Ends the process.
      #
      # A window that has gone (closed, or killed) leaves the pipe with no reader, and Ctrl-C at the
      # terminal reaches this process too: either ends it quietly, with nothing more to say.
      def self.main(arguments)
        game_file, console, folder, settings, library, built_as = arguments
        match, shell, slices, yjit, exact = JSON.parse(built_as).values_at("match", "shell", "slices", "yjit", "exact")
        slices = slices.to_a.map(&:to_sym)
        settings = JSON.parse(settings).transform_keys(&:to_sym)
        library = WrittenGames::LibraryKey.new(**JSON.parse(library).transform_keys(&:to_sym))
        slot = WrittenGames::Slot.new(folder)
        said = take_pipe
        said.sync = true
        # Must not pass to anything the build starts: a process that kept the pipe open would leave
        # the window believing the build goes on.
        said.close_on_exec = true
        sender = Sender.new(said)
        title = File.basename(game_file)
        Cartridge::BuildYJIT.enable if yjit
        begin
          slot.prepare
          rebuilds = ->(path) { sender.say("rebuilds", path) }
          from_kept_places = false
          inputs = BuildInputs.recording(game_folder: File.dirname(game_file), on_temporary_read: rebuilds) do
            # The command loaded this file already, for the title and console it opens the window
            # with; loading it again here is cheap (VBlank.game only records the game) and keeps
            # nothing of the command's in this process. Loaded inside the recording, as is all the
            # game reads while it is built.
            BuildInputs.under_way.note_path(game_file)
            game = load_game(game_file).slice(*slices)
            title = game.title
            # Two computers in a match must build one program from one source, which a match
            # compares (Network::Fingerprint), so a match's build takes no start from kept places.
            from_kept_places = write_script(exact ? nil : $stderr) do |err|
              progress = Messages::PhaseLog.around(sender)
              IR::Backends::Ruby.new.build_script(game, slot.writing_path, console: console.to_sym, progress: progress, match: match,
                                                                           shell: shell, settings: settings, err: err)
              progress.done
            end
          end
          slot.keep(inputs, console: console, settings: settings, slices: slices, library: library, match: match,
                            from_kept_places: from_kept_places)
          sender.say("written", slot.script_path)
          exit 0
        rescue IR::Backends::Ruby::RuntimeGap => e
          sender.say("refused", runtime_gap_message(title, e.part))
        rescue BuildError, ArgumentError => e
          sender.say("refused", refusal_message(title, e))
        rescue NameError => e
          # A misspelled name on a line of the game shows when the game is built.
          mistake = Messages::SourceError.of_name_error(e) or raise
          sender.say("refused", refusal_message(title, mistake))
        end
        exit 1
      rescue Errno::EPIPE, Interrupt
        exit 1 # the window is gone: no backtrace
      end

      # Runs the block, which writes the game out, handing it the IO its words go to. With +err+, an
      # edited game may start from the places kept for it before
      # (RubyCompiler::KnownSeed.starting_from_kept_places). Gives whether the game written did.
      def self.write_script(err)
        unless err
          yield($stderr)
          return false
        end

        from_kept_places = false
        RubyCompiler::KnownSeed.starting_from_kept_places(err: err) do |said|
          yield(said)
          from_kept_places = RubyCompiler::KnownSeed.started_from_kept_places?
        end
        from_kept_places
      end

      # The pipe the helper says what it is doing on. Where that is standard output, a copy of it is
      # kept and standard output is pointed at standard error, so a game file that prints cannot put
      # a line of its own among what the window reads.
      def self.take_pipe
        return IO.for_fd(BuildWatch::PIPE_FD) unless BuildWatch::PIPE_FD == $stdout.fileno

        pipe = $stdout.dup
        $stdout.reopen($stderr)
        pipe
      end

      # The game +game_file+ declares, as vblank run loads it (the file only records it).
      def self.load_game(game_file)
        VBlank.forget_registered_games!
        load game_file
        VBlank.registered_games.last or raise ArgumentError, "#{File.basename(game_file)} does not declare a game."
      end

      # The words vblank run says for a game the Ruby runtime cannot play yet.
      def self.runtime_gap_message(title, part)
        "VBlank cannot play #{title} in a window yet. The game needs a part of VBlank that does not work in Ruby yet: " \
          "#{part}. Build a cartridge, or use vblank preview."
      end

      # The words vblank run says for a build that stopped: its first line says nothing was made
      # (Messages::BuildStopped), except where the guardrails said that already, above their findings.
      def self.refusal_message(title, error)
        return error.message if !error.is_a?(BuildError) || error.is_a?(StoppedByChecks)

        Messages::BuildStopped.with_headline(error.message, title)
      end

      # A build's progress, said to the window: each phase and where it has got to, as lines
      # BuildWatch reads. A tick is counted, and its label asked for only a few times a second.
      class Sender < Messages::Progress
        TICK_SECONDS = 0.1 # How often a phase with no count says it is still going

        def initialize(io)
          super()
          @io = io
          @said_at = 0
        end

        # One line of what the helper says: +kind+ and +value+ (BuildWatch lists them).
        def say(kind, value) = @io.write(BuildWatch.message_line(kind, value))

        def step(name) = say("step", name)

        def report_count(done, total, name = nil)
          name ? say("detail", "#{done}/#{total}  #{name}") : say("count", [done, total])
          nil
        end

        def tick
          now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          return nil if now - @said_at < TICK_SECONDS

          @said_at = now
          say("detail", yield.to_s) if block_given?
          nil
        end

        def show_detail(text) = say("detail", text.to_s)

        def as_one_line(name)
          step(name)
          Messages::Progress::Folded.new(self)
        end
      end
    end
  end
end
