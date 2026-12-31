# frozen_string_literal: true

require "test_helper"
require "vblank/cli"
require "vblank/cli/approve"

require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"

# The projects `vblank new` writes, built and run as their author runs them: the project of each
# console builds and passes its own test, and the commands of README.md and AGENTS.md run as
# they are written. It starts a Ruby for each step, so it plays once, on the interpreter's run,
# and not once for every lowering.
class TestNewProjectBuilds < Minitest::Test
  RUBY = RbConfig.ruby.freeze
  ROOT = VBlank.root.to_s.freeze
  BIN = VBlank.root.join("bin/vblank").to_s
  RAKE = Gem.bin_path("rake", "rake").freeze
  BUNDLE = Gem.bin_path("bundler", "bundle").freeze

  # A child process is a stranger's: it takes none of this run's settings. Every variable of
  # bundler's goes, whatever its name. BUNDLE_LOCKFILE, which this run's own bundler sets, would
  # have `bundle install` in a made project write over this checkout's Gemfile.lock.
  CLEAN_ENV = (ENV.keys.grep(/\ABUNDLER?_/) +
               ["RUBYOPT", "RUBYLIB", "VBLANK_LOWERING", "VBLANK_CONSOLE", "TESTOPTS", "TEST", "MT_CPU", "MT_RACTOR",
                "MT_RACTOR_WORKERS", "TEST_PROCESSES", "TEST_PROCESS_CHILD", VBlank::Testing::Lowering::RECORD_SETTING,
                VBlank::Testing::Lowering::STOPS_AT_FAILURE_SETTING]).to_h { |name| [name, nil] }.freeze

  # This checkout's libraries, for the steps that do not go through the project's Gemfile.
  CHECKOUT_ENV = CLEAN_ENV.merge(
    "RUBYLIB" => "#{ROOT}/lib#{File::PATH_SEPARATOR}#{ROOT}/ruby-gba-emulator/lib"
  ).freeze

  # The project's Gemfile takes VBlank from GitHub. These local settings of bundler take both gems
  # from this checkout, so the commands run against the code under test with the Gemfile as written.
  BUNDLE_ENV = CLEAN_ENV.merge(
    "BUNDLE_LOCAL__VBLANK" => ROOT,
    "BUNDLE_LOCAL__RUBY___GBA___EMULATOR" => ROOT,
    "BUNDLE_DISABLE_LOCAL_BRANCH_CHECK" => "true"
  ).freeze

  private def run!(folder, *command, env: CHECKOUT_ENV)
    out, status = Open3.capture2e(env, *command, chdir: folder)
    assert status.success?, "#{command.join(' ')}\n#{out}"
    out
  end

  private def in_project(*options)
    Dir.mktmpdir do |dir|
      run!(dir, RUBY, BIN, "new", "checkers", *options)
      yield File.join(dir, "checkers"), dir
    end
  end

  # The game written beeps and has no line that asks for its sound: the build switches it on.
  def test_the_game_written_has_its_sound_on
    in_project do |folder, _dir|
      kinds = run!(folder, RUBY, "-e", 'require "./checkers"; Checkers.program.walk { |node| puts node.kind }')
      assert_includes kinds.split, "enable_sound"
    end
  end

  [*VBlank::Console.kits.map { |kit| kit.name.to_s }, "all"].each do |consoles|
    define_method(:"test_the_project_for_#{consoles}_builds_and_passes_its_test") do
      in_project("--consoles", consoles) do |folder, _dir|
        out = run!(folder, RUBY, BIN, "build", "checkers.rb")
        built = out.scan(/^Built (\S+)/).flatten

        refute_match(/warning/i, out)
        assert_equal consoles == "all" ? VBlank::Console.kits.size : 1, built.uniq.size, out
        built.each { |file| assert_path_exists File.join(folder, file) }
        assert_match(/3 runs, \d+ assertions, 0 failures, 0 errors/, run!(folder, RUBY, "test/test_checkers.rb"))
      end
    end
  end

  # Every command README.md and AGENTS.md give, as written: README's indented lines and AGENTS's
  # code spans.
  private def commands_given(folder)
    readme = File.read(File.join(folder, "README.md")).scan(/^    ((?:bundle|cp) [^#\n]*)/).flatten
    agents = File.read(File.join(folder, "AGENTS.md")).scan(/`(bundle [^`]*)`/).flatten
    (readme + agents).map(&:strip).uniq - ["bundle install"]
  end

  # AGENTS.md names this command to say that only a person runs it, so it is not run with the
  # others: run by a program, as here, it must refuse.
  APPROVE = "bundle exec vblank approve"

  def test_the_approve_command_of_agents_md_refuses_a_program
    in_project do |folder, _dir|
      assert_includes commands_given(folder), APPROVE

      no_ai_shell = VBlank::CLI::Approve::AI_SHELL_MARKS.to_h { |mark| [mark, nil] }
      out, status = Open3.capture2e(CHECKOUT_ENV.merge(no_ai_shell), RUBY, BIN, "approve", stdin_data: "y\n", chdir: folder)

      refute status.success?, out
      assert_includes out, "needs a terminal"
    end
  end

  # A command as the shell runs it, in the project.
  private def run_command(folder, dir, command)
    words = Shellwords.split(command)
    return FileUtils.cp(File.join(folder, words[1]), File.join(folder, words[2])) if words.first == "cp"

    env = BUNDLE_ENV
    # A window stays open until a person closes it, so this one shows a few pictures and stops.
    if words == %w[bundle exec vblank run checkers.rb]
      words += ["--pictures", "5", "--settings-file", File.join(dir, "settings.txt")]
      env = env.merge("SDL_VIDEODRIVER" => "dummy", "SDL_AUDIODRIVER" => "dummy",
                      "VBLANK_CACHE_WRITTEN_GAMES_PATH" => File.join(dir, "written games"))
    end
    run!(folder, RUBY, BUNDLE, *words.drop(1), env: env)
  end

  # A project with its gems installed and, as build/old.gba, the build from before a change.
  private def in_installed_project
    in_project do |folder, dir|
      written = Dir.children(folder)
      run!(folder, RUBY, BUNDLE, "install", "--local", env: BUNDLE_ENV)
      run_command(folder, dir, "bundle exec vblank build checkers.rb")
      FileUtils.cp(File.join(folder, "build", "checkers.gba"), File.join(folder, "build", "old.gba"))
      yield folder, dir
      added = Dir.children(folder) - written - ["Gemfile.lock"]
      assert_empty added - %w[build .cache], "a command leaves nothing beside the game but build/"
    end
  end

  def test_the_commands_of_the_readme_and_agents_md_run_as_written
    in_installed_project do |folder, dir|
      commands = commands_given(folder).grep_v(/ film /) - [APPROVE]

      %w[rake build run profile memory compare show].each do |word|
        assert(commands.any? { |command| command.include?(word) }, "a command with #{word}: #{commands}")
      end
      commands.each do |command|
        out = run_command(folder, dir, command)
        assert_includes out, ROOT if command == "bundle show vblank"
      end
      assert_equal 2, Dir.glob("build/shots/*.png", base: folder).size, "a picture for each moment of play.rb"
    end
  end

  # A person used to other Ruby projects types `rake` with no `bundle exec` in front.
  def test_a_plain_rake_lists_the_projects_tasks
    in_installed_project do |folder, _dir|
      out = run!(folder, RUBY, RAKE, "-T", env: BUNDLE_ENV)

      assert_includes out, "rake test "
      assert_includes out, "rake test:consoles"
    end
  end

  def test_the_film_commands_run_as_written
    begin
      VBlank::Diagnostics::Film.find_commands!
    rescue VBlank::Diagnostics::Film::MissingTool => e
      skip_for_machine e.message
    end

    in_installed_project do |folder, dir|
      films = commands_given(folder).grep(/ film /)

      assert_operator films.size, :>=, 2, "a film of the game, and one beside an old build"
      films.each do |command|
        FileUtils.rm_f(File.join(folder, "build", "checkers.mp4"))
        run_command(folder, dir, command)
        assert_path_exists File.join(folder, "build", "checkers.mp4"), command
      end
    end
  end
end
