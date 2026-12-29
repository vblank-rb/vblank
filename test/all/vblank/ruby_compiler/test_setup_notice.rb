# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "stringio"
require "vblank/live"

# The notice a long build prints (RubyCompiler::SetupNotice) names a line of the game, and only a
# line of the game: not the program that runs the build, nor a file that is no file.
class TestSetupNotice < Minitest::Test
  # One test swaps the logger, and one starts a process.
  runs_on_the_main_ractor!

  Frame = Data.define(:path, :absolute_path, :lineno)
  Stack = Data.define(:backtrace_locations)

  LIBRARY_FILE = File.join(VBlank::LIBRARY_FOLDER, "vblank", "builder.rb")

  def test_a_stack_of_no_file_and_the_librarys_still_says_it_is_building
    frames = [Frame.new(path: LIBRARY_FILE, absolute_path: LIBRARY_FILE, lineno: 3),
              Frame.new(path: "-e", absolute_path: "-e", lineno: 1),
              Frame.new(path: "(eval at x)", absolute_path: nil, lineno: 1)]

    Dir.mktmpdir do |folder|
      assert_equal "Still building after 10 s", notice(frames, folder)
    end
  end

  def test_a_file_outside_the_game_is_not_named
    Dir.mktmpdir do |folder|
      program = written(folder, "program.rb", "build_it\n")
      game_folder = File.join(folder, "game")
      Dir.mkdir(game_folder)
      frames = [frame(program, 1)]

      assert_equal "Still building after 10 s", notice(frames, game_folder)
    end
  end

  def test_the_line_of_a_file_beside_the_game_is_named
    Dir.mktmpdir do |folder|
      program = written(folder, "program.rb", "build_it\n")
      game_folder = File.join(folder, "game")
      Dir.mkdir(game_folder)
      part = written(game_folder, "part.rb", "def go\n  n -= 1 while n\nend\n")
      frames = [frame(LIBRARY_FILE, 3), frame(part, 2), frame(program, 1)]

      assert_match(/\AStill building after 10 s, at part\.rb:2 \(n -= 1 while n\)\. In Ruby, /, notice(frames, game_folder))
    end
  end

  # `vblank run` builds in a helper process whose Ruby starts with `-e`, so the stack of a build
  # that is busy in the library ends in frames of no file.
  def test_the_build_helper_says_it_is_building
    Dir.mktmpdir do |folder|
      written(folder, "wait_for_notice.rb", WAIT_FOR_NOTICE)
      game_folder = File.join(folder, "game")
      Dir.mkdir(game_folder)
      # The helper reads no setting for the time between notices, so the game's file sets one.
      game = written(game_folder, "dots.rb", <<~GAME)
        require_relative "../wait_for_notice"
        Ractor.current[:vblank_setup_notice_seconds] = 0.02
        VBlank.game("DOTS", consoles: %i[gba]) do
          x = 0
          func(:step) { x += 1 }
          game_loop do
            call :step
            clear_screen :blue
          end
        end
      GAME
      said = helper_stderr(game, folder)

      refute_match(/ENOENT|terminated with exception/, said)
      refute_match(/no notice came/, said)
      assert_match(/Still building after \d+ s$/, said) # and names no line
    end
  end

  # Holds the helper's build, once setup is over and the library works on the game's code, until a
  # notice that began after that is over, however quick the build is. The time limit only catches a
  # hang: a passing run never reaches it. The code is run by `eval` under a name in brackets, so
  # its frames are of no file, and the stack is that of a build busy in the library.
  WAIT_FOR_NOTICE = <<~'RUBY'
    eval(<<~'HELD', TOPLEVEL_BINDING, "(wait for notice)", 1)
      module WaitForNotice
        @state = :building

        class << self
          attr_accessor :state
        end

        module HeldBuild
          def finalize_program
            if WaitForNotice.state == :building
              WaitForNotice.state = :waiting
              limit = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60
              until WaitForNotice.state == :noticed
                break warn("no notice came") if Process.clock_gettime(Process::CLOCK_MONOTONIC) > limit

                sleep 0.005
              end
            end
            super
          end
        end

        module TellsWhenSaid
          def say(...)
            waiting = WaitForNotice.state == :waiting
            super
          ensure
            WaitForNotice.state = :noticed if waiting
          end
        end
      end

      VBlank::Builder.prepend(WaitForNotice::HeldBuild)
      VBlank::RubyCompiler::SetupNotice.singleton_class.prepend(WaitForNotice::TellsWhenSaid)
    HELD
  RUBY

  private def notice(frames, game_folder)
    said = StringIO.new
    logger = VBlank.logger
    VBlank.logger = VBlank::Logger.new(said, level: :warn)
    VBlank::RubyCompiler::SetupNotice.say(Stack.new(backtrace_locations: frames), 10, game_folder)
    said.string[/Still building.*/]
  ensure
    VBlank.logger = logger
  end

  private def frame(path, lineno) = Frame.new(path: path, absolute_path: path, lineno: lineno)

  private def written(folder, name, text)
    File.join(folder, name).tap { |path| File.write(path, text) }
  end

  # What the build helper of the game in +file+ writes to standard error.
  private def helper_stderr(file, folder)
    slot = VBlank::Live::WrittenGames::Slot.new(File.join(folder, "slot"))
    library = VBlank::Live::WrittenGames::LibraryKey.new(digest: "one", gems: [])
    command = VBlank::Live::BuildHelper.command_line(game_file: file, console: :gba, settings: {}, slot: slot, library: library)
    errors = File.join(folder, "errors.txt")
    heard, telling = IO.pipe
    pid = Process.spawn(*command, VBlank::Live::BuildWatch::PIPE_FD => telling, in: File::NULL, err: errors)
    telling.close
    said = heard.read
    Process.wait(pid)
    assert_match(/written/, said, File.read(errors))
    File.read(errors)
  end
end
