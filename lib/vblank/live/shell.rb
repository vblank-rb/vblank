# frozen_string_literal: true

require "digest"
require "fileutils"

module VBlank
  module Live
    # A shell played as Ruby: what Original::Shell has a runtime do, done in this process on a
    # device (a window, or Headless in a test). vblank run --shell makes one from the build
    # (Shell.from); a game written out as one Ruby file with --shell carries the same, its parts
    # written out as text (Backends::Ruby#script), and needs nothing of the library but what it
    # carries: Session, LiveGame, IR::StartFile, Original::Releases and Original::ShellFacts.
    #
    # #play goes: the pack kept in the game's folder, if it passes the check, is handed to the game
    # and the game plays. Otherwise the menu plays until the player picks a line. LOAD ROM asks
    # +choose_copy+ for a file, or a folder for an original whose releases are several files
    # (#pack_from_folder); one that is not a release the game reads is refused in words handed
    # to +refused+, and the menu plays again. A release the game reads is unpacked by its unpacking,
    # played as fast as the machine goes in a thread of its own (BackgroundUnpacking), which draws
    # its own progress bar while the window shows it; the pack is written to
    # the folder and handed to the game. Settings calls +open_settings+ (the window opens its menu),
    # and the menu plays again.
    class Shell
      # A file a player picked that is not a copy the game reads, or one whose unpacking went wrong.
      class Refused < StandardError; end

      # What the menu was left with: +choice+, :load_rom or :settings (nil for a number this shell
      # does not know), and +line+, the line under the cursor, from 0.
      MenuChoice = Data.define(:choice, :line)

      # +facts+ are the Original::ShellFacts every runtime is made from. +game+, +menu+ and each of
      # +unpackings+ (in the order of their numbers) are the programs as Ruby
      # (Backends::Ruby#live_source), each made a LiveGame afresh every time it plays.
      #
      # +workers+ is how many Ractors an unpacking split in pieces plays on (ShellFacts#pieces);
      # one plays the split's programs one after another. +worker_programs+ are the splits'
      # programs as Ruby, in the order ShellFacts#pieces numbers them, and an unpacking that has a
      # split is nil in +unpackings+. A shell given no worker programs (a Ruby script's) plays
      # every unpacking whole.
      def initialize(facts:, game:, menu:, unpackings:, workers: 1, worker_programs: [])
        @facts = facts
        @releases = facts.original_releases
        @game = game
        @menu = menu
        @unpackings = unpackings
        @workers = workers
        @worker_programs = worker_programs
      end

      # The name of the folder the pack is kept in (Original::Shell.folder_name).
      def folder = @facts.folder

      # Whether LOAD ROM asks for a folder: a release the game reads is several files.
      def copy_is_folder? = @releases.readable.any?(&:several_files?)

      # The +choose_copy+ of #play for a +window+ (an SDL): its picker of a folder or of a file.
      def copy_chooser(window) = copy_is_folder? ? -> { window.choose_folder } : -> { window.choose_file }

      # The Live::Shell for +shell+, an Original::Shell, its programs written as Ruby here. A big
      # game's game and unpacking each take a while to write, so +progress+ (a Messages::Progress)
      # is told each as a phase; the menu is small and is written inside the first. +workers+ is
      # how many an unpacking in pieces plays on (Original::PiecedUnpacking.worker_count: one a
      # processor where it is nil).
      def self.from(shell, progress: Messages::Progress.silent, workers: nil)
        ruby = IR::Backends::Ruby.new
        workers = Original::PiecedUnpacking.worker_count(workers)
        progress.step("Writing game as Ruby")
        game = ruby.live_source(shell.game)
        menu = ruby.live_source(shell.menu)
        progress.step("Writing unpacking as Ruby")
        # An unpacking split in pieces is played as its split however many workers there are, so
        # its whole routine is not written: each part's code is written once.
        whole = shell.unpackings.each_with_index.map { |unpacking, number| unpacking.program unless shell.facts.split?(number) }
        programs = whole.compact + shell.worker_programs.map(&:program)
        written = programs.each_with_index.map do |program, number|
          progress.report_count(number, programs.size)
          ruby.live_source(program)
        end
        progress.report_count(programs.size, programs.size)
        whole_written = written.first(whole.compact.size)
        new(facts: shell.facts, game: game, menu: menu, unpackings: whole.map { |program| whole_written.shift if program },
            workers: workers, worker_programs: written.drop(whole.compact.size))
      end

      # Plays the shell on +device+ until the player stops it: the game, once there is a pack in
      # +folder_path+ (made here if it is not there yet). +choose_copy+ is called with no arguments
      # when LOAD ROM is chosen and gives back the path of the file picked, or nil when none was;
      # +refused+ is handed the words for a file refused, or a pack that cannot be written;
      # +open_settings+ is called when settings is chosen. +play_game+ is handed the game, as a
      # LiveGame holding its pack, and plays it (a Session's #play); its answer is #play's.
      #
      # A pack kept by an older build is not a refusal. It is what a player who takes a new build
      # of a port always has, so +refused+ never hears of it: the menu says that the data must be
      # read again (Original::Shell.menu_program), and LOAD ROM does what it does on a first
      # start, the new pack written over the old. +kept_pack_refused+ is handed why the kept pack
      # was not read, a path and sizes among it, for whoever made the build and for a check that
      # a pack it expects to be read is read (ShellCheck).
      #
      # +stop_after_passes+ stops the menu after that many passes (vblank run --pictures), as it stops
      # a game, rather than waiting on a player who is not there; nil waits for as long as it takes.
      def play(device, folder_path:, choose_copy:, refused:, open_settings: -> {}, play_game: nil, kept_pack_refused: ->(_words) {},
               stop_after_passes: nil)
        play_game ||=->(game) { Session.new(game: game).play(device) }
        pack = kept_pack(folder_path, kept_pack_refused)
        read_again = pack.nil? && File.file?(File.join(folder_path, @facts.pack_file))
        line = 0
        until pack
          chosen = play_menu(device, line, read_again, stop_after_passes) or return nil
          line = chosen.line
          case chosen.choice
          when :load_rom then pack = load_copy(device, folder_path, choose_copy, refused)
          when :settings then open_settings.call
          else return nil
          end
        end
        play_game.call(IR::Backends::Ruby::LiveGame.new(@game, game_class: compile_game).hand_file(pack))
      end

      # The game's Ruby compiled, once, ahead of #play where a caller asks. Ruby compiles code a
      # call inside a call for each level of it, so a film, which plays the shell in a Fiber with
      # its small stack, compiles the game before it gets there (Diagnostics::FilmShell).
      def compile_game = @game_class ||= IR::Backends::Ruby::LiveGame.compiled_class(@game)

      # The pack this shell would make from the copy +bytes+, a file called +named+, unpacked on
      # +device+; Refused, in the words a player is told, when it is not a release the game reads.
      # Nil when the device stopped the unpacking before its end.
      def pack_from_copy(named, bytes, device)
        bytes = bytes.b
        refusal = @releases.one_file_refusal(named) and raise Refused, refusal
        refusal = @releases.size_refusal(named, bytes.bytesize) and raise Refused, refusal
        sha1 = Digest::SHA1.hexdigest(bytes)
        refusal = @releases.digest_refusal(named, sha1) and raise Refused, refusal

        unpack(named, sha1, bytes, device)
      end

      # The same for a copy that is a folder, at +path+, of a release that is several files: each
      # file the release names is found in it without regard to case and checked, and the files are
      # joined in the release's order. Nothing else in the folder is read.
      def pack_from_folder(path, device)
        names = Dir.children(path).select { |name| File.file?(File.join(path, name)) }
        contents = {} # the bytes of each file read, by the name the folder spells it with
        match = @releases.match_folder(path, names) do |name|
          bytes = contents[name] = read_picked(File.join(path, name))
          Original::FileMeasure.new(size: bytes.bytesize, sha1: Digest::SHA1.hexdigest(bytes))
        end
        raise Refused, match.refusal if match.refusal

        release = match.release
        unpack(path, release.sha1, release.files.map { |file| contents.fetch(match.spelled.fetch(file.name)) }.join.b, device)
      end

      private

      # The pack the unpacking of the release whose SHA-1 is +sha1+ makes from +bytes+, a copy
      # checked already and called +named+; nil when the device stopped it before its end.
      #
      # The unpacking plays in a thread of its own (BackgroundUnpacking), so the window keeps
      # showing frames however long the routine works between them.
      #
      # An unpacking split in pieces plays as its split instead (WorkerUnpacking), on as many
      # workers as this shell has.
      def unpack(named, sha1, bytes, device)
        number = @facts.release_with_sha1(sha1).unpacking
        plan = @facts.pieces&.fetch(number)
        unpacking = if plan && !@worker_programs.empty?
                      WorkerUnpacking.new(@worker_programs, bytes, @facts.unpacking, plan: plan, bar: @facts.bar, workers: @workers)
                    else
                      BackgroundUnpacking.new(@unpackings.fetch(number), bytes, @facts.unpacking)
                    end
        rate = Session.new(game: unpacking, uncapped: true, keep_last_picture: false).play(device)
        return nil unless rate.stopped_itself?

        outcome = unpacking.outcome
        unless outcome.finished == 1 && outcome.fault_kind.zero?
          raise Refused, Original::ShellFacts.unpacking_stopped_message(named, outcome.fault_kind)
        end

        @facts.pack_for(sha1, outcome.bytes)
      end

      # The pack kept in +folder_path+ when it passes the check, else nil; why a file there does
      # not is handed to +kept_pack_refused+ (the menu then asks for the copy again).
      def kept_pack(folder_path, kept_pack_refused)
        path = File.join(folder_path, @facts.pack_file)
        return nil unless File.file?(path)

        bytes = File.binread(path)
        refusal = @facts.pack_rules.refusal(bytes)
        return bytes unless refusal

        kept_pack_refused.call(Original::ShellFacts.kept_pack_refused_message(@facts.releases_title, path, refusal))
        nil
      end

      # What the player chose on the menu, played with its cursor starting on +line+, saying that
      # the data must be read again when +read_again+: a MenuChoice, or nil when the device
      # stopped it or +stop_after_passes+ passes went by (#play). The menu's last picture, the line shown as chosen, stays on the device until
      # the next thing is shown.
      def play_menu(device, line, read_again, stop_after_passes)
        start = Original::ShellFacts.menu_start_file(line, read_again: read_again)
        menu = IR::Backends::Ruby::LiveGame.new(@menu).hand_file(start)
        rate = Session.new(game: menu, keep_last_picture: false, stop_after_passes: stop_after_passes).play(device)
        return nil unless rate.stopped_itself?

        vars = menu.state.vars
        choice = { @facts.menu.load_rom => :load_rom, @facts.menu.settings => :settings }[vars.fetch(@facts.menu.choice_variable)]
        MenuChoice.new(choice: choice, line: vars.fetch(@facts.menu.line_variable))
      end

      # The pack made from the file +choose_copy+ picks and written to +folder_path+, or nil when
      # nothing was picked, the file was refused, or the device stopped the unpacking.
      def load_copy(device, folder_path, choose_copy, refused)
        path = choose_copy.call or return nil
        pack = (File.directory?(path) ? pack_from_folder(path, device) : pack_from_copy(path, read_picked(path), device)) or return nil
        write_pack(folder_path, pack)
        pack
      rescue Refused, SystemCallError => e # SystemCallError: the pack cannot be written
        refused.call(e.message)
        nil
      end

      # The bytes of the file at +path+, which a player picked; Refused when it cannot be read.
      def read_picked(path)
        File.binread(path)
      rescue SystemCallError => e
        raise Refused, Original::ShellFacts.unreadable_message(path, e.message)
      end

      # Written to a file beside it and then moved into place, so a pack is never left half written.
      def write_pack(folder_path, pack)
        FileUtils.mkdir_p(folder_path)
        path = File.join(folder_path, @facts.pack_file)
        File.binwrite("#{path}.writing", pack)
        File.rename("#{path}.writing", path)
      end
    end
  end
end
