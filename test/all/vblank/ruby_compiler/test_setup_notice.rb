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
      # The helper reads no setting for the time between notices, so the game's file sets one.
      # Setup only declares the funcs: the time goes into reading them, when no line of the game is
      # on the stack. There are enough of them that the build takes several of Ruby's thread turns
      # (a tenth of a second each): the thread that gives the notice needs two, one to start and
      # one when its sleep ends.
      funcs = Array.new(400) { |i| "  func(:step_#{i}) { 12.times { |n| x += #{i} + n if x > n } }\n" }.join
      calls = Array.new(400) { |i| "    call :step_#{i}\n" }.join
      game = written(folder, "dots.rb", <<~GAME)
        Ractor.current[:vblank_setup_notice_seconds] = 0.02
        VBlank.game("DOTS", consoles: %i[gba]) do
          x = 0
        #{funcs}
          game_loop do
        #{calls}
            clear_screen :blue
          end
        end
      GAME
      said = helper_stderr(game, folder)

      assert_match(/Still building after \d+ s/, said)
      refute_match(/ENOENT|terminated with exception/, said)
    end
  end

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
