# frozen_string_literal: true

require "test_helper"
require "running_child"

# The computer builds and the other consoles' builds are loaded when first asked for
# (IR::Backends): a game for the Advance alone loads none of them, and whatever asks for one still
# finds it. Each case runs in a Ruby of its own, since this process has loaded every build, and a
# build that leans on a file another build had loaded shows only where it runs alone.
class TestBackendsLoadedWhenAsked < Minitest::Test
  include RunningChild

  # Long enough for one build on a busy machine; a child that hangs is stopped then.
  CHILD_SECONDS = 180

  OTHER_CONSOLES = %w[gbc snes genesis ps1 dos].freeze

  # Prints a line naming the builds the child has loaded, by their folder under ir/backends.
  PRINT_NOW = <<~RUBY
    builds = %r{/lib/vblank/ir/backends/(computer|native|js|ruby|gbc|snes|genesis|ps1|dos|runtime_features)[/.]}
    puts "BUILDS LOADED: " + $LOADED_FEATURES.filter_map { |file| file[builds, 1] }.uniq.sort.join(" ")
  RUBY

  # The same line, printed as the child ends.
  PRINT_LOADED = "at_exit do\n#{PRINT_NOW}end\n"

  EVERY_BUILD = %w[computer dos gbc genesis js native ps1 ruby runtime_features snes].freeze

  # Runs the command line as `vblank` does, on the words after the child's code.
  COMMAND = PRINT_LOADED + <<~RUBY
    require "vblank/cli"
    VBlank::CLI.start(ARGV)
  RUBY

  # The same, for a command that stops with an error.
  REFUSED_COMMAND = PRINT_LOADED + <<~RUBY
    require "vblank/cli"
    begin
      VBlank::CLI.start(ARGV)
    rescue SystemExit => e
      puts "STATUS \#{e.status}"
    end
  RUBY

  BUILDS = %w[Computer Native JS Ruby GBC SNES Genesis PS1 DOS RuntimeFeatures].freeze

  def test_a_game_for_the_advance_is_built_with_no_other_build_loaded
    in_game_folder(consoles: %i[gba]) do |folder, game|
      printed = run_command("build", game, "--output", File.join(folder, "loads.gba"))

      assert_equal "", builds_loaded(printed), printed
      assert_operator File.size(File.join(folder, "loads.gba")), :>, 0
    end
  end

  def test_a_new_project_is_written_with_no_build_loaded
    Dir.mktmpdir do |folder|
      printed = run_command("new", "pong", "--in", File.join(folder, "pong"))

      assert_equal "", builds_loaded(printed), printed
      assert_path_exists File.join(folder, "pong", "pong.rb")
    end
  end

  def test_each_console_is_built_in_a_ruby_that_loaded_no_other_first
    in_game_folder do |folder, game|
      OTHER_CONSOLES.each do |console|
        output = File.join(folder, "loads-#{console}")
        printed = run_command("build", game, "--console", console, "--output", output)

        assert_includes builds_loaded(printed).split, console, printed
        assert_operator File.size(output), :>, 0, printed
      end
    end
  end

  def test_each_computer_form_is_built_in_a_ruby_that_loaded_no_other_first
    in_game_folder(consoles: %i[gba]) do |folder, game|
      { "web" => "js", "ruby" => "ruby", "ir" => nil }.each do |format, build|
        output = File.join(folder, "loads-#{format}")
        printed = run_command("build", game, "--format", format, "--output", output)

        assert_includes builds_loaded(printed).split, build, printed if build
        assert_operator File.size(output), :>, 0, printed
      end
    end
  end

  def test_a_refusal_that_names_what_a_build_has_finds_it
    in_game_folder(consoles: %i[gba]) do |folder, game|
      printed = ruby_within(CHILD_SECONDS, REFUSED_COMMAND, "build", game, "--format", "native", "--target",
                            "toaster", "--output", File.join(folder, "loads"))

      assert_match(/^STATUS 1$/, printed)
      assert_match(/toaster/, printed)
      assert_match(/windows/, printed)
    end
  end

  def test_the_profile_of_a_console_finds_its_build
    in_game_folder do |_folder, game|
      printed = run_command("profile", game, "--console", "gbc", "--frames", "5")

      assert_includes builds_loaded(printed).split, "gbc", printed
      assert_match(/frame/i, printed)
    end
  end

  def test_each_build_is_loaded_with_no_require_going_round_in_a_circle
    BUILDS.each do |build|
      printed = ruby_within(CHILD_SECONDS, "$VERBOSE = true\nrequire \"vblank\"\nVBlank::IR::Backends::#{build}\n")

      refute_match(/circular require/, printed, "loading #{build} first")
    end
  end

  # Ractors: a console's build is never loaded from one, since loading from Ractors has crashed
  # Ruby now and then. A test run that plays its tests in Ractors loads every build before its
  # first test. Any other run loads each when it is first named, and a Ractor of the author's
  # own that asks for a console's build nobody named is told to name it first.

  def test_a_plain_run_of_tests_loads_no_build_as_the_testing_tools_load
    %w[gba gbc native].each do |lowering|
      printed = suite_loaded(lowering)

      assert_equal "", builds_loaded(printed), "#{lowering}: #{printed}"
    end
  end

  def test_a_run_in_ractors_loads_every_build_before_a_test_starts
    assert_equal EVERY_BUILD, builds_loaded(suite_loaded("gba", "--ractor")).split
    assert_equal EVERY_BUILD, builds_loaded(suite_loaded("gba", setting: "ENV['MT_RACTOR'] = '1'\n")).split
    assert_equal "", builds_loaded(suite_loaded("gba", "--ractor", "--no-ractor"))
  end

  # minitest reads the test options after the testing tools have loaded, and takes spellings of
  # them that cannot be read that early. Each of these is a run in Ractors all the same, and has
  # every build before its first test.

  def test_a_run_given_an_abbreviated_ractor_option_loads_every_build
    assert_match PASSED_IN_A_RACTOR, played_in_ractors("--rac")
  end

  def test_a_run_whose_last_ractor_option_asks_for_ractors_loads_every_build
    assert_match PASSED_IN_A_RACTOR, played_in_ractors("--no-ractor", "--ractor")
  end

  def test_a_run_given_mt_ractor_after_the_testing_tools_loaded_loads_every_build
    assert_match PASSED_IN_A_RACTOR, played_in_ractors(setting: "ENV['MT_RACTOR'] = '1'\n")
  end

  def test_in_a_run_in_ractors_a_ractor_declares_builds_and_plays_for_each_console
    asks = OTHER_CONSOLES.map do |console|
      <<~RUBY
        puts Ractor.new {
          game = VBlank.game("LOADS", consoles: %i[#{console}]) { game_loop {} }
          built = game.build_rom(console: :#{console}, out: StringIO.new, err: StringIO.new)
          VBlank::Testing::CartridgeCheckedPlayer.for(:#{console})
          "#{console} " + built.class.name
        }.value
      RUBY
    end
    printed = in_script(<<~RUBY, "--ractor")
      require "vblank/testing"
      ARGV.clear
      require "stringio"
      Warning[:experimental] = false
      #{asks.join}
    RUBY

    OTHER_CONSOLES.each { |console| assert_match(/^#{console} VBlank::Cartridge::/, printed) }
  end

  def test_a_ractor_declares_a_game_for_two_consoles_and_builds_it_as_the_advance
    printed = in_script(<<~RUBY)
      require "vblank"
      require "stringio"
      Warning[:experimental] = false
      puts Ractor.new {
        game = VBlank.game("LOADS", consoles: %i[gba snes]) { game_loop {} }
        game.build_rom(console: :gba, out: StringIO.new, err: StringIO.new, profile: false).class.name
      }.value
    RUBY

    assert_match(/^VBlank::Cartridge::ROM$/, printed)
    assert_equal "", builds_loaded(printed), printed
  end

  # Each road into a build that a game takes: its cartridge, its program, and VBlank.build.
  def test_a_ractor_that_asks_for_a_build_nobody_named_is_told_to_name_it_first
    printed = in_script(<<~RUBY)
      require "vblank"
      require "stringio"
      Warning[:experimental] = false
      asked = Ractor.new do
        game = VBlank.game("LOADS", consoles: %i[gbc snes]) { game_loop {} }
        io = StringIO.new
        roads = {
          "rom" => -> { game.build_rom(console: :gbc, profile: false, out: io, err: io) },
          "program" => -> { game.program(console: :snes) },
          "build" => -> { VBlank.build("LOADS", console: :snes, out: io, err: io) { game_loop {} } },
        }
        roads.map do |road, ask|
          ask.call && "\#{road}: built"
        rescue VBlank::BuildError => e
          "\#{road}: \#{e.message}"
        end
      end
      puts asked.value
    RUBY

    assert_match(/^rom: The Game Boy Color build is not loaded.* `VBlank::IR::Backends::GBC`/, printed)
    assert_match(/^program: The Super Nintendo build is not loaded.* `VBlank::IR::Backends::SNES`/, printed)
    assert_match(/^build: The Super Nintendo build is not loaded.* `VBlank::IR::Backends::SNES`/, printed)
    assert_equal "", builds_loaded(printed), "the Ractor loaded it: #{printed}"
  end

  def test_a_ractor_builds_for_a_console_named_once_before_it_starts
    printed = in_script(<<~RUBY)
      require "vblank"
      VBlank::IR::Backends::SNES
      #{declared("LOADS", %i[snes])}
      #{built_in_a_ractor("Declared::LOADS", :snes)}
    RUBY

    assert_match(/^snes VBlank::Cartridge::SNESROM$/, printed)
  end

  # A port's pack cache lists the files of every module it can reach (Original::RoutineFiles).
  def test_a_ractor_lists_the_ruby_files_of_the_process_with_no_build_loaded
    printed = in_script(<<~RUBY)
      require "vblank"
      Warning[:experimental] = false
      puts "files \#{Ractor.new { VBlank::Original::RoutineFiles.ruby_files.size }.value}"
    RUBY

    assert_match(/^files \d+$/, printed)
    assert_equal "", builds_loaded(printed), "the Ractor loaded it: #{printed}"
  end

  # Each Ractor of a run asks this before it shares a read of a game (Cartridge::SharedReads).
  def test_a_ractor_asks_what_a_read_is_made_under_with_no_build_loaded
    printed = in_script(<<~RUBY)
      require "vblank"
      Warning[:experimental] = false
      puts "in force \#{Ractor.new { VBlank::Cartridge::ReadOverrides.in_force? }.value}"
    RUBY

    assert_match(/^in force false$/, printed)
    assert_equal "", builds_loaded(printed), printed
  end

  def test_a_game_asked_for_its_program_loads_no_other_build
    printed = in_script(<<~RUBY)
      require "vblank"
      #{declared("LOADS", %i[gba])}
      puts Declared::LOADS.program.class.name
    RUBY

    assert_match(/^VBlank::IR::Nodes::Program$/, printed)
    assert_equal "", builds_loaded(printed), printed
  end

  private

  # A folder holding one small game's file, for the consoles named, given to the block with it.
  def in_game_folder(consoles: %i[gba gbc snes genesis ps1 dos])
    Dir.mktmpdir do |folder|
      game = File.join(folder, "loads.rb")
      File.write(game, <<~RUBY)
        require "vblank"

        LOADS = VBlank.game("LOADS", consoles: #{consoles.inspect}) do
          x = 40
          game_loop do
            x += 1 if held(:right)
            clear_screen :black
            fill_rect x, 40, 8, 8, :green
          end
        end
      RUBY
      yield folder, game
    end
  end

  # Lines that make a child the run of the lowering named. The child sets its own environment: on
  # Windows a spawn that is handed one changes this process's ENV while it lasts, under the other
  # Ractors.
  def run_named(lowering)
    "ENV.update(\"VBLANK_LOWERING\" => #{lowering.inspect}, \"VBLANK_CONSOLE\" => nil, " \
      "\"CONSOLE\" => nil, \"VARIANT\" => nil, \"MT_RACTOR\" => nil)\n"
  end

  # What a run of +lowering+ has loaded as its testing tools have loaded and no test has started,
  # given the test options +options+.
  def suite_loaded(lowering, *options, setting: "")
    code = run_named(lowering) + setting + "require \"vblank/testing\"\nARGV.clear\n" + PRINT_NOW
    ruby_within(CHILD_SECONDS, code, *options)
  end

  # What minitest prints as the one test of #played_in_ractors passes.
  PASSED_IN_A_RACTOR = /^1 runs, 2 assertions, 0 failures, 0 errors/

  # What a run prints whose one test builds a game for the Super Nintendo, given the test options
  # +options+. +setting+ runs once the testing tools have loaded and before the run starts. The test
  # asks that it is in a Ractor, since a build loaded by a test on a thread shows nothing.
  def played_in_ractors(*options, setting: "")
    start = "ENV.delete('MT_CPU')\n" + run_named("gba") + "require \"vblank/testing\"\n"
    code = start + setting + <<~RUBY
      require "minitest/ractor"
      require "stringio"
      class LoadsTest < Minitest::Test
        parallelize_me!

        def test_builds
          refute Ractor.main?
          game = VBlank.game("LOADS", consoles: %i[snes]) { game_loop {} }
          assert game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new)
        end
      end
    RUBY
    ruby_within(CHILD_SECONDS, code, *options)
  end

  # A game named +name+ for +consoles+, as a line of a script.
  def declared(name, consoles)
    "module Declared; #{name} = VBlank.game(#{name.inspect}, consoles: #{consoles.inspect}) { game_loop {} }; end"
  end

  # Lines that build the game in +name+ for +console+ inside a Ractor and print what came of it.
  def built_in_a_ractor(name, console)
    <<~RUBY
      require "stringio"
      Warning[:experimental] = false
      puts Ractor.new(#{name}) { |game|
        "#{console} " + game.build_rom(console: :#{console}, out: StringIO.new, err: StringIO.new).class.name
      }.value
    RUBY
  end

  # What a script of +body+ prints, run from its own file, since a game is read from one.
  def in_script(body, *options)
    Dir.mktmpdir do |folder|
      script = File.join(folder, "script.rb")
      File.write(script, body)
      ruby_within(CHILD_SECONDS, run_named("gba") + PRINT_LOADED + "load ARGV.fetch(0)", script, *options)
    end
  end

  def run_command(*words) = ruby_within(CHILD_SECONDS, COMMAND, *words)

  def builds_loaded(printed) = printed[/^BUILDS LOADED: (.*)$/, 1]
end
