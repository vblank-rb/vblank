# frozen_string_literal: true

require "json"
require "rbconfig"

module VBlank
  module Live
    # The process vblank run becomes to play a game a helper builds (runtime/rg_window_main.rb). The
    # command replaces itself with a fresh Ruby (exec), so its own heap, the library and the game
    # file it loaded, is gone, and the helper it started stays this process's child. The fresh Ruby
    # loads only what a game written out as one Ruby file carries, from the library's own files, and
    # the window's wait for the build (BuildWatch).
    #
    # ### On Windows
    #
    # Windows cannot replace a process. There Ruby's exec starts the fresh Ruby as a child, waits
    # for it and ends with its exit status, so the command stays in memory, idle, and the window's
    # process still holds nothing of the build. Nor can the command hand its child the pipe of a
    # helper it started, so there the window starts the helper itself. And ending the command (Task
    # Manager, an editor's stop button) would leave the window playing, so the command holds one end
    # of a pipe the window reads as standard input: when it ends, the window stops too.
    module WindowProcess
      # Whether this Ruby can become the window's process. JRuby has no exec that keeps a child.
      def self.available? = RUBY_ENGINE == "ruby"

      # Whether the command starts the helper and hands its pipe on to the window's process, which
      # needs a descriptor kept open across exec. Where it cannot, #become is given the helper's
      # command line, and the window starts it.
      def self.hands_on_pipe? = !Gem.win_platform?

      # What the window loads besides what a script carries for a match over a network (Live::MatchPlay):
      # the network module, the tape of a match it writes when two machines stop agreeing, the device
      # a match with no window plays on, and the library's logger, which the network writes to. A
      # written-out script carries none of it, and a window that plays no match loads none of it.
      MATCH_PARTS = %w[vblank/logger.rb vblank/playthroughs/tape.rb vblank/network.rb vblank/live/headless.rb
                       vblank/live/match_play.rb].freeze

      # What the window loads besides so its menu can list recordings and make their videos
      # (RecordingsScreen, VideoJob). A written-out script carries none of it: a video is made by a
      # process that loads the library, which a script has not got.
      RECORDINGS_PARTS = %w[vblank/messages/outside_program.rb vblank/live/video_work_folder.rb
                            vblank/live/recording_video.rb vblank/live/video_job.rb vblank/live/recording_list.rb vblank/live/kept_games.rb
                            vblank/live/video_maker.rb vblank/live/recordings_screen.rb vblank/live/recordings_window.rb].freeze

      # MATCH_PARTS as the paths of the library's files, for a window that loads them only once its menu
      # starts a match (rg_window_main.rb's match_from_menu).
      def self.match_part_paths = MATCH_PARTS.map { |part| VBlank.root.join("lib", part).to_s }

      # Becomes the window's process: +launch+ is what rg_window_main.rb reads (its comment lists
      # it), and +helper_pipe+ the end of the pipe the helper says what it is doing on, kept open
      # across, or nil when no helper was started here. +helper_command+ is its command line
      # where the window starts it (#hands_on_pipe? false); both are nil when the game is written
      # already. +zjit+ starts the new Ruby with ZJIT, as the command's was. +match+ loads
      # MATCH_PARTS too, and +shell+ what a shell's script carries besides (Ruby::SHELL_PARTS).
      # Never returns.
      def self.become(launch, helper_pipe:, helper_command: nil, zjit: false, match: false, shell: false)
        runtime = IR::Backends::Ruby::RUNTIME_DIR
        parts = IR::Backends::Ruby::SCRIPT_PARTS + RECORDINGS_PARTS + (match ? MATCH_PARTS : []) + (shell ? IR::Backends::Ruby::SHELL_PARTS : [])
        loaded = parts.map { |part| VBlank.root.join("lib", part).to_s } +
                 [File.join(runtime, "rg_script_main.rb"), File.join(__dir__, "build_watch.rb")]
        if Gem.win_platform?
          # +alive+ must stay open for as long as this process waits: its end says this process is gone.
          parent_gone, alive = IO.pipe
          kept_open = { in: parent_gone }
        else
          kept_open = helper_pipe ? { helper_pipe => helper_pipe } : {}
        end
        # Ruby's exec on Windows drops what was printed and is still buffered, as a game file's
        # puts is where the output is a pipe or a file.
        $stdout.flush
        # Must come just before exec, which runs no at_exit hook and finishes no object.
        Diagnostics::Verifier.remove_save_dir
        told = launch.merge(build_fd: helper_pipe&.fileno, build_helper: helper_to_start(helper_command), stop_with_parent: !alive.nil?)
        Kernel.exec(IR::Backends::Ruby::PROGRAM_ENVIRONMENT, IR::Backends::Ruby::RUBY_PROGRAM, *("--zjit" if zjit),
                    *loaded.flat_map { |path| ["-r", path] }, File.join(runtime, "rg_window_main.rb"), JSON.generate(told), **kept_open)
      end

      # The helper the window's process is to start, or nil: its command line, and the settings of
      # this process's environment that the window's process is started without
      # (Ruby::PROGRAM_ENVIRONMENT), which the build needs back to load what the command loaded.
      private_class_method def self.helper_to_start(command)
        return nil unless command

        { command: command, env: IR::Backends::Ruby::PROGRAM_ENVIRONMENT.keys.to_h { |name| [name, ENV[name]] } }
      end
    end
  end
end
