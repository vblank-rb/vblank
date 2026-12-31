# frozen_string_literal: true

require "test_helper"

require "open3"
require "tmpdir"
require "rbconfig"
require "json"
require "stringio"
require "cli_playing"
require "all/vblank/cartridge/test_game_register"

# End-to-end tests for the `vblank` command. These are the only tests that touch
# Thor: they run bin/vblank in a subprocess, the way a user does, so the CLI (and
# its dependency) stays out of every other test. Everything else builds ROMs through
# the library (VBlank.game / VBlank.build) with no CLI involved.
class TestCLI < Minitest::Test
  # Which Ruby to launch, asked once here. Asking reads Ruby's own table of how it was
  # built, which is not something a worker may touch — and these tests run in a pool.
  RUBY = RbConfig.ruby.freeze

  include RoomsGameFile
  include CLIPlaying

  BIN = VBlank.root.join("bin/vblank").to_s
  LIB = VBlank.root.join("lib").to_s

  # Run the CLI in +dir+ and return [combined_output, Process::Status].
  private def cli(*args, dir:)
    Open3.capture2e(RUBY, BIN, *args, chdir: dir)
  end

  # Run an arbitrary Ruby file (e.g. something `build --format=ir` wrote) as its own
  # process, with the checkout's lib/ on its load path — the way a user who cloned
  # the repo, rather than installed the gem, would run it.
  private def run_ruby(path, dir:)
    Open3.capture2e(RUBY, "-I", LIB, path, chdir: dir)
  end

  # `vblank memory` lists what a game keeps in the console's memory, and compares two builds
  # through a listing saved as JSON: the array added in the second is the one thing that grew.
  def test_memory_lists_a_game_and_compares_it_with_a_saved_listing
    Dir.mktmpdir do |dir|
      game = <<~RUBY
        require "vblank"
        VBlank.game "MEMCLI", consoles: %i[gba] do
          screen :bitmap
          counted = 0
          game_loop { counted += 1 }
        end
      RUBY
      File.write(File.join(dir, "before.rb"), game)
      File.write(File.join(dir, "after.rb"), game.sub("counted = 0\n", "counted = 0\n  items = Array.new(capacity: 64, width: :half)\n").sub("counted += 1 }", "counted += 1; items.push(counted) if counted < 9 }"))

      listing, status = cli("memory", "before.rb", dir: dir)
      assert status.success?, listing
      assert_match(/Quick memory: .* used/, listing)
      assert_match(/counted/, listing)

      saved, err, saved_status = Open3.capture3(RUBY, BIN, "memory", "before.rb", "--format", "json", chdir: dir)
      assert saved_status.success?, err
      File.write(File.join(dir, "before.json"), saved)

      out, status = cli("memory", "after.rb", "--against", "before.json", dir: dir)
      assert status.success?, out
      assert_match(/new: the Array `items`/, out)

      # What `>` saves in Windows PowerShell is UTF-16 with a mark at the front, and in other
      # tools UTF-8 with one.
      ["\uFEFF#{saved}".encode("UTF-16LE"), "\uFEFF#{saved}"].each do |marked|
        File.binwrite(File.join(dir, "before.json"), marked)
        out, status = cli("memory", "after.rb", "--against", "before.json", dir: dir)
        assert status.success?, out
        assert_match(/new: the Array `items`/, out)
      end
    end
  end

  # A game the Color's build refuses for want of memory is still listed, with the overflow marked, and the command fails.
  # `var`: 1700 numbers, each kept on its own, which an Array of 1700 is not.
  def test_memory_lists_a_game_the_build_refuses_for_want_of_memory
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "full.rb"), <<~RUBY)
        require "vblank"
        VBlank.game "MEMFULL", consoles: %i[gbc] do
          screen :bitmap
          numbers = Array.new(1700) { |at| var(:"n\#{at}", 0) }
          game_loop { numbers.each_index { |at| numbers[at] += 1 } }
        end
      RUBY

      out, status = cli("memory", "full.rb", dir: dir)

      refute status.success?, out
      assert_match(/OVER BY/, out)
      assert_match(/1700 variables/, out)
    end
  end

  def test_new_scaffolds_a_game_that_builds_and_runs
    Dir.mktmpdir do |dir|
      out, status = cli("new", "demo", "--single-file", dir: dir)
      assert status.success?, out
      assert File.exist?(File.join(dir, "demo.rb")), "new should write demo.rb"

      assert_match(/consoles: %i\[gba gbc\]/, File.read(File.join(dir, "demo.rb")), "the starter is for both consoles")

      build_out, build_status = cli("build", "demo.rb", dir: dir)
      assert build_status.success?, build_out
      assert_match(/Built build\/demo\.gba \(\d+ bytes\)/, build_out)
      assert_match(/Built build\/demo\.gbc \(\d+ bytes\)/, build_out)
      refute_match(/warning/, build_out, "the starter builds with nothing to warn about")
      refute_match(/Build stopped/, build_out, "a build that worked does not say it stopped")
    end
  end

  # A game whose `while` tests a number with no comparison, which stops the build as it reads the game.
  LOOP_ON_A_NUMBER = <<~GAME
    require "vblank"
    VBlank.game("OOPS", consoles: %i[gba]) do
      screen :bitmap
      count = 0
      game_loop { count += 1 while count }
    end
  GAME

  # A game the guardrails stop: drawing on a tiled screen.
  DRAWS_ON_TILES = <<~GAME
    require "vblank"
    VBlank.game("TILED", consoles: %i[gba]) do
      screen :tiled
      game_loop { fill_rect 0, 0, 8, 8, :red }
    end
  GAME

  # What a command said once its build's phases ("  Reading game  0.1s") and its "Building ... -
  # Please wait." are taken out: the refusal, whose first line is what a person reads first.
  private def refusal_lines(out)
    out.lines.map(&:chomp).reject { |line| line.start_with?("  ", "Building ") }
  end

  # A build that stops says so in its first line, before the reason, so nobody reads the reason
  # and wonders whether the game will still play.
  def test_a_build_that_stops_says_so_before_the_reason
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "oops.rb"), LOOP_ON_A_NUMBER)
      out, status = cli("build", "oops.rb", dir: dir)

      refute status.success?, out
      lines = refusal_lines(out)
      assert_match(/\ABuild stopped: OOPS .*Nothing was built/, lines.first, out)
      assert_equal "", lines[1], "a blank line comes between the headline and the reason"
      assert_match(/with no comparison/, lines[2], out)
      refute File.exist?(File.join(dir, "build", "oops.gba"))
    end
  end

  # The build is the helper's, and the window shows the reason too (for one picture here, where a
  # person's window shows it until they close it).
  def test_run_says_its_build_stopped_before_the_reason
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "oops.rb"), LOOP_ON_A_NUMBER)
      out, status = run_in_dummy_window(dir, "oops.rb", "--pictures", "1")

      refute status.success?, out
      lines = refusal_lines(out)
      assert_match(/\ABuild stopped: OOPS .*nothing will play/, lines.first, out)
      assert_match(/with no comparison/, out)
    end
  end

  # A game file is Ruby, and can print as it loads, itself or through a program it starts. Where the
  # helper hands its messages to the window on its standard output, none of that may go among them.
  # Both the command and the helper load the file, so each line is seen twice.
  def test_run_plays_a_game_whose_file_prints
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "demo.rb"), <<~GAME)
        puts "printed by Ruby"
        system(#{RUBY.dump}, "-e", "puts 'printed by a child program'")
        VBlank.game("DEMO", consoles: %i[gba]) do
          game_loop { clear_screen :blue }
        end
      GAME
      out, status = run_in_dummy_window(dir, "demo.rb", "--pictures", "5")

      assert status.success?, out
      assert_match(/4 frames in [\d.]+ s/, out)
      assert_equal 2, out.scan("printed by Ruby").size, out
      assert_equal 2, out.scan("printed by a child program").size, out
    end
  end

  # The guardrails print their findings themselves: the headline goes above them, once.
  def test_a_build_the_guardrails_stop_says_so_once_above_the_findings
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "tiled.rb"), DRAWS_ON_TILES)
      out, status = cli("build", "tiled.rb", dir: dir)

      refute status.success?, out
      lines = refusal_lines(out)
      assert_match(/\ABuild stopped: TILED /, lines.first, out)
      assert_match(/1 problem about this game:/, lines[2], out)
      assert_equal 1, out.scan("Build stopped").size, out
      assert_match(/Fix the problem above/, out)
    end
  end

  # `ruby demo.rb` builds what `vblank build demo.rb` builds: a cartridge for each console.
  def test_running_the_starter_with_ruby_writes_a_cartridge_for_each_console
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = run_ruby("demo.rb", dir: dir)

      assert status.success?, out
      assert File.exist?(File.join(dir, "build", "demo.gba")), out
      assert File.exist?(File.join(dir, "build", "demo.gbc")), out
    end
  end

  # A build is plain Ruby at work for seconds or minutes, so the command turns on YJIT, Ruby's
  # compiler of hot methods, unless the person asks for none, by RUBY_YJIT_ENABLE=0 or in RUBYOPT.
  # The game's file prints whether it was on.
  def test_build_turns_on_yjit_unless_told_not_to
    skip_for_machine("this Ruby is built without YJIT") unless defined?(RubyVM::YJIT)

    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "demo.rb"), <<~RUBY)
        require "vblank"
        puts "yjit \#{RubyVM::YJIT.enabled?}"
        VBlank.game("DEMO", consoles: %i[gba]) do
          n = 0
          game_loop { n += 1 }
        end
      RUBY
      {
        {} => "true",
        { "RUBY_YJIT_ENABLE" => "0" } => "false",
        { "RUBYOPT" => "--disable-yjit" } => "false",
        { "RUBYOPT" => "-W0 --disable=did_you_mean,jit" } => "false"
      }.each do |asked, on|
        out, status = Open3.capture2e({ "RUBY_YJIT_ENABLE" => nil, **asked }, RUBY, BIN, "build", "demo.rb", chdir: dir)
        assert status.success?, out
        assert_includes out, "yjit #{on}", "with #{asked}"
      end
    end
  end

  # A game file run by itself is a build too, so `ruby demo.rb` has YJIT as `vblank build` has.
  def test_a_game_file_run_by_itself_builds_with_yjit_unless_told_not_to
    skip_for_machine("this Ruby is built without YJIT") unless defined?(RubyVM::YJIT)

    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "demo.rb"), <<~RUBY)
        require "vblank"
        VBlank.game("DEMO", consoles: %i[gba]) do
          n = 0
          game_loop { n += 1 }
        end.write_if_main
        puts "yjit \#{RubyVM::YJIT.enabled?}"
      RUBY
      { {} => true, { "RUBY_YJIT_ENABLE" => "0" } => false }.each do |asked, on|
        out, status = Open3.capture2e({ "RUBY_YJIT_ENABLE" => nil, **asked }, RUBY, "-I", VBlank.root.join("lib").to_s, "demo.rb", chdir: dir)
        assert status.success?, out
        assert_includes out, "yjit #{on}", "with #{asked}"
      end
    end
  end

  # A command that builds compiles only what runs very often (Cartridge::BuildYJIT): a method the
  # game's file calls a few hundred times is left alone, in a build and in a play with nobody at the
  # controls, which builds and then plays in a process of its own. A person's own
  # RUBY_YJIT_ENABLE=1, which starts Ruby with YJIT on at a low number of calls, does not change
  # that.
  def test_a_command_that_builds_compiles_only_what_runs_very_often
    skip_for_machine("this Ruby is built without YJIT") unless defined?(RubyVM::YJIT)

    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "idle.rb"), "VBlank.playthrough('idle') { wait frames: 2 }\n")
      File.write(File.join(dir, "demo.rb"), <<~RUBY)
        require "vblank"
        def called_a_few_hundred_times = 1
        before = RubyVM::YJIT.runtime_stats[:compiled_iseq_count]
        500.times { called_a_few_hundred_times }
        puts "compiled \#{RubyVM::YJIT.runtime_stats[:compiled_iseq_count] - before}"
        VBlank.game("DEMO", consoles: %i[gba]) do
          n = 0
          game_loop { n += 1 }
        end
      RUBY
      [%w[build demo.rb], %w[run demo.rb --no-window --script idle.rb]].each do |words|
        [{}, { "RUBY_YJIT_ENABLE" => "1" }, { "RUBYOPT" => "--yjit" }].each do |asked|
          out, status = Open3.capture2e({ "RUBY_YJIT_ENABLE" => nil, **asked }, RUBY, BIN, *words, chdir: dir)
          assert status.success?, out
          assert_includes out, "compiled 0", "#{words.join(' ')} with #{asked}"
        end
      end
    end
  end

  def test_build_honors_the_output_path
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "-o", "roms/custom.gba", "--console", "gba", dir: dir)
      # -o points at a subdir the CLI does not create, so this proves -o is read; a
      # bare build (no -o) writes beside the source, covered above.
      if status.success?
        assert File.exist?(File.join(dir, "roms/custom.gba"))
      else
        assert_match(/custom\.gba/, out)
      end
    end
  end

  def test_a_missing_game_file_is_a_friendly_error_not_a_backtrace
    Dir.mktmpdir do |dir|
      out, status = cli("build", "nope.rb", dir: dir)
      refute status.success?, "a missing file should fail"
      assert_match(/cannot find the game file/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  # --set tells the game a setting, as text that its own `setting` line reads. A game whose
  # setting has no default only builds when --set gives it, and one given under the wrong name
  # is a friendly error naming both. (With no default there is no kind of thing to read the
  # text as, so the game reads it itself.)
  NEEDS_A_SETTING = <<~RUBY
    require "vblank"
    VBlank.game "SETS", consoles: %i[gba] do
      screen :bitmap
      _floors = Integer(setting(:floors))
      game_loop { wait_vblank }
    end
  RUBY

  def test_set_tells_the_game_a_setting
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "sets.rb"), NEEDS_A_SETTING)

      out, status = cli("build", "sets.rb", "--set", "floors=1", dir: dir)
      assert status.success?, out

      out, status = cli("build", "sets.rb", "--set", "flors=1", dir: dir)
      refute status.success?
      assert_match(/:floors has no default, and this build did not give it\. This build gave :flors/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  # A game that needs two settings, neither with a default.
  NEEDS_TWO_SETTINGS = <<~RUBY
    require "vblank"
    VBlank.game "TWOSETS", consoles: %i[gba] do
      screen :bitmap
      _floors = Integer(setting(:floors))
      _ammo = Integer(setting(:ammo))
      game_loop { wait_vblank }
    end
  RUBY

  # --set written once for each setting gives the game every one of them, on every command that
  # takes it, as one --set with several does. The same name twice keeps the later value.
  def test_a_repeated_set_gives_every_setting
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "two.rb"), NEEDS_TWO_SETTINGS)
      File.write(File.join(dir, "idle.rb"), "VBlank.playthrough('idle') { wait frames: 2 }\n")

      out, status = cli("build", "two.rb", "--set", "floors=1", "--set", "ammo=90", dir: dir)
      assert status.success?, out

      out, status = cli("run", "two.rb", "--no-window", "--script", "idle.rb", "--set", "floors=1",
                        "--set", "ammo=90", dir: dir)
      assert status.success?, out

      out, status = cli("build", "two.rb", "--set", "floors=x", "ammo=90", "--set", "floors=1", dir: dir)
      assert status.success?, "the later floors=1 is the one kept: #{out}"
    end
  end

  # A game whose floors have no default, so it builds only where a slice gives them, and whose
  # slices name a floor each.
  SLICED_GAME = <<~RUBY
  require "vblank"
  VBlank.game "SLICED", consoles: %i[gba], features: { menu: [], hud: [] },
                        slices: { floor_one: { settings: { floors: "1" } },
                                  floor_two: { settings: { floors: "2" } },
                                  ammo: { settings: { ammo: "9" } },
                                  menu_only: { features: %i[menu], settings: { floors: "1" } } } do
    screen :bitmap
    _floors = Integer(setting(:floors))
    _ammo = Integer(setting(:ammo, "5"))
    game_loop { wait_vblank }
  end
  RUBY

  def test_slice_builds_the_slice_alone_and_the_whole_game_needs_what_the_slice_gives
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "sliced.rb"), SLICED_GAME)

      out, status = cli("build", "sliced.rb", "--slice", "floor_one", dir: dir)
      assert status.success?, out

      out, status = cli("build", "sliced.rb", dir: dir)
      refute status.success?, "with no --slice the whole game is built, and it has no floors"
      assert_match(/:floors has no default/, out)
    end
  end

  def test_slices_given_together_are_built_together
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "sliced.rb"), SLICED_GAME)

      out, status = cli("build", "sliced.rb", "--slice", "floor_one", "--slice", "ammo", dir: dir)
      assert status.success?, out

      out, status = cli("build", "sliced.rb", "--slice", "floor_one", "floor_two", dir: dir)
      refute status.success?
      assert_match(/floor_one.*floor_two|floor_two.*floor_one/, out)
      assert_match(/:floors/, out)
    end
  end

  def test_a_slice_the_game_does_not_name_is_refused_with_the_ones_it_names
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "sliced.rb"), SLICED_GAME)

      out, status = cli("build", "sliced.rb", "--slice", "floor_nine", dir: dir)

      refute status.success?
      assert_match(/:floor_nine/, out)
      assert_match(/floor_one/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  def test_set_goes_with_a_slice_and_a_setting_both_give_is_refused
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "sliced.rb"), SLICED_GAME)

      out, status = cli("build", "sliced.rb", "--slice", "floor_one", "--set", "ammo=3", dir: dir)
      assert status.success?, out

      out, status = cli("build", "sliced.rb", "--slice", "floor_one", "--set", "floors=1", dir: dir)
      assert status.success?, "--set with the slice's own value is the setting given once: #{out}"

      out, status = cli("build", "sliced.rb", "--slice", "floor_one", "--set", "floors=3", dir: dir)
      refute status.success?
      assert_match(/:floors/, out)
      assert_match(/floor_one/, out)
      assert_match(/--set/, out)
      refute_match(/with_settings/, out)
    end
  end

  def test_slices_lists_each_slice_and_what_it_builds
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "sliced.rb"), SLICED_GAME)

      out, status = cli("slices", "sliced.rb", dir: dir)

      assert status.success?, out
      assert_match(/floor_one .*floors=1/, out)
      assert_match(/menu_only .*features: menu/, out)
    end
  end

  def test_slices_lists_silent_in_every_game
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "sliced.rb"), SLICED_GAME)

      out, status = cli("slices", "sliced.rb", dir: dir)

      assert status.success?, out
      assert_match(/^silent .*no sound/, out)
    end
  end

  def test_silent_joins_a_slice_and_leaves_the_recording_out_of_the_cartridge
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "loud.rb"), <<~RUBY)
        require "vblank"
        VBlank.game "LOUD", consoles: %i[gba], slices: { floor_one: { settings: { floors: "1" } } } do
          screen :bitmap
          _floors = Integer(setting(:floors))
          sample :clip, pcm: [1, -1] * 4000, rate: 8000
          game_loop { wait_vblank }
        end
      RUBY

      out, status = cli("build", "loud.rb", "--slice", "silent", "floor_one", dir: dir)
      assert status.success?, out
      silent = File.size(File.join(dir, "build", "loud.gba"))

      out, status = cli("build", "loud.rb", "--slice", "floor_one", dir: dir)
      assert status.success?, out
      assert_operator silent, :<, File.size(File.join(dir, "build", "loud.gba")), "the recording is not in the silent cartridge"
    end
  end

  def test_slices_says_so_for_a_game_that_names_none
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "plain.rb"), NEEDS_TWO_SETTINGS)

      out, status = cli("slices", "plain.rb", dir: dir)

      assert status.success?, out
      assert_match(/names no slices/, out)
    end
  end

  def test_slice_is_refused_on_a_file_that_ends_with_a_smaller_build_of_its_own
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "cut.rb"), "#{SLICED_GAME.sub('VBlank.game', 'GAME = VBlank.game')}\nGAME.with_settings(floors: \"1\").register\n")

      out, status = cli("build", "cut.rb", dir: dir)
      assert status.success?, "the file's own smaller build builds without --slice: #{out}"

      out, status = cli("build", "cut.rb", "--slice", "ammo", dir: dir)
      refute status.success?
      assert_match(/smaller build of its own/, out)
    end
  end

  def test_run_takes_a_slice_on_a_script
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "sliced.rb"), SLICED_GAME)
      File.write(File.join(dir, "idle.rb"), "VBlank.playthrough('idle') { wait frames: 2 }\n")

      out, status = cli("run", "sliced.rb", "--no-window", "--script", "idle.rb", "--slice", "floor_two", dir: dir)

      assert status.success?, out
    end
  end

  def test_inspect_reports_the_header_of_a_built_rom
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      cli("build", "demo.rb", dir: dir)
      out, status = cli("inspect", "build/demo.gba", dir: dir)
      assert status.success?, out
      assert_match(/GBA ROM Header/, out)
      assert_match(/Checksum:.*OK/, out)
    end
  end

  # Every console whose cartridge the inspector cannot read is named as what it is.
  def test_inspect_refuses_a_cartridge_that_is_not_the_advances
    Dir.mktmpdir do |dir|
      VBlank::Console.kits.reject(&:inspector).each do |kit|
        rom = VBlank.build("OTHER", console: kit.name, out: StringIO.new, err: StringIO.new) { game_loop {} }
        file = "other#{kit.description.extension}"
        rom.write(File.join(dir, file))
        out, status = cli("inspect", file, dir: dir)

        refute status.success?, kit.name
        assert_match(/#{Regexp.escape(file)} is a #{kit.title} cartridge/, out)
        assert_match(/Game Boy Advance/, out)
        refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
      end
    end
  end

  # Every console is offered wherever a command asks which console: its name in the help of each
  # command that takes --console, and a flag named for it that says how to build for it.
  def test_every_console_is_named_where_a_command_takes_a_console
    Dir.mktmpdir do |dir|
      %w[build profile run].each do |command|
        out, = cli(command, "--help", dir: dir)
        line = out.lines.find { |said| said.include?("--console NAME") }

        refute_nil line, command
        VBlank::Console.kits.each { |kit| assert_match(/\b#{kit.name}\b/, line, "#{command} --help") }
      end
    end
  end

  def test_a_flag_named_for_each_console_says_how_to_build_for_it
    Dir.mktmpdir do |dir|
      VBlank::Console.kits.each do |kit|
        out, status = cli("build", "game.rb", "--#{kit.name}", dir: dir)

        refute status.success?
        assert_match(/--console=#{kit.name}/, out, kit.name)
        assert_match(/#{kit.title}'s cartridge alone/, out)
      end
    end
  end

  def test_profile_folds_in_what_the_build_made_and_what_it_cost
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--profile", dir: dir)
      assert status.success?, out
      assert_match(/kept in quick memory/, out, "what the build made")
      assert_match(/where your frames went/, out, "and what it cost when it ran")
    end
  end

  # A scened game with scene, so `build`'s content is the same across the scene tests.
  SCENED = <<~RUBY
    require "vblank"
    Scened = VBlank.game "SCENED", consoles: %i[gba], code: "BSCN", maker: "01" do
      screen :bitmap
      state = 0
      scene(:title) { clear_screen :blue }
      scene(:play)  { clear_screen :red }
      game_loop do
        wait_vblank
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :title, 1 => :play }, number: state)
      end
    end
  RUBY

  # A game whose expensive state needs a particular combination can say so, instead of
  # relying on the sweep that holds one button at a time. Naming the buttons also asks
  # for the report, so there is no --profile to remember.
  def test_keys_holds_the_named_buttons_and_says_so
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "held.rb"), HELD)
      out, status = cli("build", "held.rb", "--keys", "left", "a", dir: dir)
      assert status.success?, out
      assert_match(/holding LEFT \+ A/, out)
    end
  end

  # A typo in a button name is caught before the emulator runs, and reads as a sentence.
  def test_an_unknown_button_is_a_friendly_error
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "held.rb"), HELD)
      out, status = cli("build", "held.rb", "--keys", "triangle", dir: dir)
      refute status.success?, out
      assert_match(/triangle is not a button/, out)
      assert_match(/start/, out, "the message lists the buttons there are")
    end
  end

  # A game that reads a button, for the --keys tests.
  HELD = <<~RUBY
    require "vblank"
    Held = VBlank.game "HELD", consoles: %i[gba], code: "BHLD", maker: "01" do
      screen :bitmap
      x = 0
      game_loop do
        x += 1 if held(:left)
      end
    end
  RUBY

  def test_scene_narrows_to_one_and_an_unknown_scene_is_friendly
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "scened.rb"), SCENED)
      out, status = cli("build", "scened.rb", "--scene", "play", dir: dir)
      assert status.success?, out
      assert_match(/held in the :play scene/, out)

      bad, bad_status = cli("build", "scened.rb", "--scene", "nope", dir: dir)
      refute bad_status.success?, bad
      assert_match(/no scene called/, bad)
    end
  end

  def test_stats_reports_asset_packing_for_a_tiled_game
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "packy.rb"), <<~RUBY)
        require "vblank"
        Packy = VBlank.game "PACKY", consoles: %i[gba], code: "BPKY", maker: "01" do
          screen :tiled
          image(:red_t, "#" => :red) { (["########"] * 8).join("\\n") }
          tiles :set, "R" => :red_t
          background :bg, tiles: :set, map: Array.new(32) { "R" * 32 }
          game_loop { wait_vblank; halt }
        end
      RUBY
      out, status = cli("build", "packy.rb", "--stats", dir: dir)
      assert status.success?, out
      assert_match(/Packed \d+ assets? with (LZ77|RLE)/, out)
    end
  end

  # ...and the other half of --stats, which the packing game never reaches: that game keeps
  # nothing in quick memory, so the line about it is skipped. This one has a real loop, so
  # there is something to move and the line gets printed.
  def test_stats_reports_what_is_kept_in_quick_memory
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "loopy.rb"), <<~RUBY)
        require "vblank"
        Loopy = VBlank.game "LOOPY", consoles: %i[gba], code: "BLPY", maker: "01" do
          screen :bitmap
          clear_screen :black
          t = 0
          game_loop do
            repeat(50) { |i| t += i }
            fill_rect 0, 0, 40, 8, :green
          end
        end
      RUBY
      out, status = cli("build", "loopy.rb", "--stats", dir: dir)
      assert status.success?, out
      assert_match(/Quick memory: \d+ routines?, [\d.]+ KB; [\d.]+ KB of 32 KB free/, out)
    end
  end

  # `--dump-arm` lists the machine code the build made: every routine, or the one it is given.
  private def write_dumped_game(dir)
    File.write(File.join(dir, "dumpy.rb"), <<~RUBY)
      require "vblank"
      Dumpy = VBlank.game "DUMPY", consoles: %i[gba], code: "BDMP", maker: "01" do
        screen :bitmap
        t = 0
        func(:bump) { t += 3 }
        func(:other) { t += 5 }
        game_loop do
          call :bump
          call :other
        end
      end
    RUBY
  end

  def test_dump_arm_lists_every_routine
    Dir.mktmpdir do |dir|
      write_dumped_game(dir)
      out, status = cli("build", "dumpy.rb", "--dump-arm", dir: dir)
      assert status.success?, out
      assert_match(/=== func :bump /, out)
      assert_match(/=== func :other /, out)
      assert_match(/0x[0-9A-F]{4}: /, out)
      assert_match(/; from dumpy\.rb:\d+/, out, "each statement's instructions come under the line that wrote it")
    end
  end

  def test_dump_arm_with_a_name_lists_only_that_routine
    Dir.mktmpdir do |dir|
      write_dumped_game(dir)
      out, status = cli("build", "dumpy.rb", "--dump-arm=bump", dir: dir)
      assert status.success?, out
      assert_match(/=== func :bump /, out)
      refute_match(/=== func :other /, out)
    end
  end

  def test_dump_arm_with_an_unknown_name_says_so
    Dir.mktmpdir do |dir|
      write_dumped_game(dir)
      out, = cli("build", "dumpy.rb", "--dump-arm=nope", dir: dir)
      assert_match(/:nope not found/, out)
    end
  end

  def test_dump_arm_is_in_the_help
    out, status = cli("help", "build", dir: Dir.tmpdir)
    assert status.success?, out
    assert_match(/--dump-arm/, out)
  end

  # `profile` is `build --profile` without the cartridge: same report, no .gba on disk.
  def test_profile_appears_in_the_command_list
    out, status = cli("help", dir: Dir.tmpdir)
    assert status.success?, out
    assert_match(/vblank profile GAME_FILE/, out)
  end

  # ...and the command it replaced is gone rather than quietly still working, since the
  # report it printed made claims this framework no longer makes.
  def test_explain_is_no_longer_a_command
    out, status = cli("explain", "demo.rb", dir: Dir.tmpdir)
    refute status.success?
    assert_match(/There is no command "explain"/, out)
  end

  def test_profile_prints_the_report_without_building_a_cartridge
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("profile", "demo.rb", "--console", "gba", dir: dir)
      assert status.success?, out
      assert_match(/where your frames went/, out)
      refute_path_exists File.join(dir, "build"), "profile should not write a .gba"
    end
  end

  # `profile --format=json` prints the same facts as data, on stdout, as one document — the
  # guardrails' prose goes to stderr so it cannot land in the middle of it.
  def test_profile_format_json_prints_one_parseable_document
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, err, status = Open3.capture3(RUBY, BIN, "profile", "demo.rb", "--console", "gba", "--format=json", chdir: dir)
      assert status.success?, out + err
      data = JSON.parse(out)
      assert_operator data["frames"], :>, 0
      refute_nil data["quick_memory"], "what the build made rides along with what it cost"
      assert_kind_of Array, data["findings"]
    end
  end

  def test_profile_rejects_an_unknown_format
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("profile", "demo.rb", "--format", "bogus", dir: dir)
      refute status.success?
      assert_match(/"bogus" is not a profile format/, out)
    end
  end

  def test_profile_a_missing_game_file_is_a_friendly_error_not_a_backtrace
    Dir.mktmpdir do |dir|
      out, status = cli("profile", "nope.rb", dir: dir)
      refute status.success?, "a missing file should fail"
      assert_match(/cannot find the game file/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  def test_profile_scene_holds_the_game_there_and_an_unknown_scene_is_friendly
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "scened.rb"), SCENED)
      out, status = cli("profile", "scened.rb", "--scene", "play", dir: dir)
      assert status.success?, out
      assert_match(/held in the :play scene/, out)

      bad, bad_status = cli("profile", "scened.rb", "--scene", "nope", dir: dir)
      refute bad_status.success?, bad
      assert_match(/no scene called/, bad)
    end
  end

  def test_profile_keys_holds_the_named_buttons_and_says_so
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "held.rb"), HELD)
      out, status = cli("profile", "held.rb", "--keys", "left", "a", dir: dir)
      assert status.success?, out
      assert_match(/holding LEFT \+ A/, out)
    end
  end

  # A game whose one func spends its time in one line, the third of the file.
  SPUN = <<~RUBY
    VBlank.game "SPUN", consoles: %i[gba] do
      total = 0
      func(:spin) { repeat(200) { total += 3 } }
      game_loop { call :spin }
    end
  RUBY

  def test_profile_lines_shows_a_routine_line_by_line
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "spun.rb"), SPUN)
      out, status = cli("profile", "spun.rb", "--lines", "busiest", dir: dir)
      assert status.success?, out
      assert_match(/func :spin, by line: .*% of the frame's time/, out)
      assert_match(/spun\.rb:3 +\d+(\.\d)?% of its time/, out)

      bad, bad_status = cli("profile", "spun.rb", "--lines", "spun", dir: dir)
      refute bad_status.success?, bad
      assert_match(/no routine called :spun/, bad)
    end
  end

  # A game for the Color whose count jumps on the pass after A goes down.
  TAPED = <<~RUBY
    VBlank.game("TAPED", consoles: %i[gbc]) do
      total = 0
      func(:spin) { repeat(200) { total += 3 } }
      game_loop { call :spin if pressed(:a) }
    end
  RUBY

  # A down on frame 30 alone.
  TAPED_PRESSES = <<~TAPE
    vblank tape 1
    recorded on: TAPED 0x00000000
    starts from: power-on

    29 -
    1 a
    10 -
  TAPE

  def test_profile_tape_reads_each_frame_of_the_tape_by_itself
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "taped.rb"), TAPED)
      File.write(File.join(dir, "a.tape"), TAPED_PRESSES)
      out, status = cli("profile", "taped.rb", "--tape", "a.tape", "--frames", "29..32", dir: dir)

      assert status.success?, out
      assert_match(/Frame 30 \(holding A\): \d+ lines to spare, awake/, out)
      assert_match(/The busiest frame was 3\d/, out)
      assert_match(/yours: .*spin/, out)

      bad, bad_status = cli("profile", "taped.rb", "--tape", "a.tape", "--frames", "29-32", dir: dir)
      refute bad_status.success?, bad
      assert_match(/range of frames, such as 590\.\.610/, bad)
    end
  end

  def test_profile_of_a_range_of_frames_with_no_tape_is_refused_on_every_console
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "every.rb"), <<~GAME)
        VBlank.game("EVERY", consoles: %i[gba gbc snes genesis ps1 dos]) { screen :bitmap; game_loop { wait_vblank } }
      GAME
      %w[gba gbc snes genesis ps1 dos].each do |console|
        out, status = cli("profile", "every.rb", "--console", console, "--frames", "29..32", dir: dir)

        refute status.success?, out
        assert_match(/has no tape, so it cannot measure the frames 29\.\.32/, out, console)
      end
    end
  end

  # `build --format=ir` emits the game's IR as a standalone Ruby class instead of a
  # cartridge.
  def test_format_ir_prints_a_standalone_class_and_builds_no_cartridge
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--format=ir", dir: dir)
      assert status.success?, out
      assert_match(/class DemoIR/, out)
      assert_match(/VBlank::IR::Nodes\.build/, out)
      assert_match(/DemoIR\.new\.lower if \$PROGRAM_NAME == __FILE__/, out)
      refute_path_exists File.join(dir, "build"), "--format=ir should not build a cartridge"
    end
  end

  def test_format_ir_with_output_writes_a_file_that_runs_on_its_own
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--format=ir", "-o", "demo_ir.rb", dir: dir)
      assert status.success?, out
      assert_match(/Wrote demo_ir\.rb/, out)

      written = File.join(dir, "demo_ir.rb")
      assert_match(/class DemoIR/, File.read(written))

      run_out, run_status = run_ruby(written, dir: dir)
      assert run_status.success?, run_out
      refute_path_exists File.join(dir, "build"), "running the emitted class should not build a cartridge either"
    end
  end

  # The text files a build writes are the same bytes on every machine: lines end with a line feed
  # alone, on Windows too.
  def test_the_text_files_a_build_writes_end_their_lines_with_a_line_feed_alone
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "demo.rb"), <<~RUBY)
        require "vblank"
        VBlank.game "DEMO", consoles: %i[gba] do
          screen :bitmap
          steps = 0
          game_loop { steps += 1 }
        end
      RUBY
      cartridge, status = cli("build", "demo.rb", "--console", "gba", dir: dir)
      assert status.success?, cartridge
      dump, dumped = cli("build", "demo.rb", "--format=ir", "-o", "demo_ir.rb", dir: dir)
      assert dumped.success?, dump

      ["build/demo.routines", "demo_ir.rb"].each do |name|
        refute_includes File.binread(File.join(dir, name)), "\r", "#{name} has a carriage return"
      end
    end
  end

  def test_format_ir_rejects_an_unknown_format
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--format", "bogus", dir: dir)
      refute status.success?, "an unknown format should fail"
      assert_match(/"bogus" is not a build format/, out)
      assert_match(/game, ir/, out)
    end
  end

  # A game that does not say which consoles it is for does not build, and the command says
  # what to write.
  def test_build_refuses_a_game_that_names_no_console
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "silent.rb"), <<~GAME)
        require "vblank"
        VBlank.game("SILENT") do
          game_loop { clear_screen :blue }
        end
      GAME
      out, status = cli("build", "silent.rb", dir: dir)

      refute status.success?, out
      assert_match(/SILENT does not say which consoles it is for/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
      assert_empty Dir.children(dir) - ["silent.rb"], "no cartridge is written"
    end
  end

  BOTH = <<~GAME
    require "vblank"
    VBlank.game("BOTH", consoles: %i[gba gbc]) do
      x = screen_width / 2
      game_loop { x += 1 }
    end
  GAME

  ADVANCE_ONLY = <<~GAME
    require "vblank"
    VBlank.game("ADVANCE", consoles: %i[gba]) do
      game_loop { clear_screen :blue }
    end
  GAME

  private def assert_color_cartridge(path)
    cartridge = File.binread(path)
    assert_equal VBlank::Console::GBCHardware::CGB_ONLY, cartridge.getbyte(VBlank::Console::GBCHardware::CGB_FLAG_AT),
                 "the cartridge says it is for a Game Boy Color"
  end

  # A game for both consoles builds a cartridge for each, side by side, with nothing said.
  def test_build_writes_a_cartridge_for_each_console_the_game_names
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "both.rb"), BOTH)
      out, status = cli("build", "both.rb", dir: dir)

      assert status.success?, out
      assert_match(/Built build\/both\.gba \(\d+ bytes\)/, out)
      assert_match(/Built build\/both\.gbc \(\d+ bytes\)/, out)
      assert VBlank::Cartridge::ROM.header?(File.binread(File.join(dir, "build", "both.gba")))
      assert_color_cartridge(File.join(dir, "build", "both.gbc"))
    end
  end

  # --console builds one of them; a console the game is not for is refused, saying what to write.
  def test_build_console_builds_the_one_cartridge_it_names
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "both.rb"), BOTH)
      out, status = cli("build", "both.rb", "--console", "gbc", dir: dir)

      assert status.success?, out
      assert_color_cartridge(File.join(dir, "build", "both.gbc"))
      refute File.exist?(File.join(dir, "build", "both.gba")), "only the Color's is built"

      File.write(File.join(dir, "advance.rb"), ADVANCE_ONLY)
      refused, refused_status = cli("build", "advance.rb", "--console", "gbc", dir: dir)
      refute refused_status.success?
      assert_match(/consoles: %i\[gba gbc\]/, refused)
      refute_match(/\.rb:\d+:in/, refused, "should not leak a backtrace")
    end
  end

  COLOR_ONLY = <<~GAME
    require "vblank"
    VBlank.game("COLORONLY", consoles: %i[gbc]) do
      game_loop { clear_screen :blue }
    end
  GAME

  # A web page is made as the console the game is for, with that console's screen: a game for
  # the Color alone plays on a canvas the Color's size.
  def test_web_is_made_as_a_game_for_the_color_alone
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "coloronly.rb"), COLOR_ONLY)

      out, status = cli("build", "coloronly.rb", "--format", "web", dir: dir)
      assert status.success?, out
      page = File.read(Dir.glob(File.join(dir, "build", "*.html")).fetch(0))
      assert_match(/<canvas id="screen" width="160" height="144"/, page)
    end
  end

  # A game that asks a screen of its own gets it on a web page, and the build's help says so.
  def test_web_gives_a_game_the_screen_size_it_asks_for
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "sized.rb"), <<~GAME)
        require "vblank"
        VBlank.game("SIZED", consoles: %i[gba]) do
          screen :bitmap, size: [320, 200]
          game_loop { clear_screen :blue }
        end
      GAME

      out, status = cli("build", "sized.rb", "--format", "web", dir: dir)
      assert status.success?, out
      page = File.read(Dir.glob(File.join(dir, "build", "*.html")).fetch(0))
      assert_match(/<canvas id="screen" width="320" height="200"/, page)
      help, = cli("help", "build", dir: dir)
      assert_match(/size:/, help)
    end
  end

  # The IR dump is what the Advance's cartridge is made from, so a game for the Color alone has
  # none, and is refused saying so.
  def test_ir_refuses_a_game_for_the_color_alone
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "coloronly.rb"), COLOR_ONLY)
      out, status = cli("build", "coloronly.rb", "--format", "ir", "-o", "coloronly_ir.rb", dir: dir)

      refute status.success?, out
      assert_match(/Game Boy Advance/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  # The IR is written for the Advance alone, so asking for it as another console is refused rather
  # than answered with the Advance's.
  def test_ir_refuses_another_console
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--format", "ir", "--console", "gbc", "-o", "demo_ir.rb", dir: dir)

      refute status.success?, out
      assert_match(/remove --console gbc/, out)
      refute File.exist?(File.join(dir, "demo_ir.rb"))
    end
  end

  # --console picks the console a web page is made as, for a game of two.
  def test_web_takes_the_console_to_make_the_page_as
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--format", "web", "--console", "gbc", "-o", "demo.html", dir: dir)

      assert status.success?, out
      assert_match(/<canvas id="screen" width="160" height="144"/, File.read(File.join(dir, "demo.html")))
    end
  end

  # A console whose screen is wider than a background's grid is made as a web page like any other.
  def test_web_makes_the_page_as_the_genesis
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      game = File.join(dir, "demo.rb")
      File.write(game, File.read(game).sub("consoles: %i[gba gbc]", "consoles: %i[gba gbc genesis]"))
      out, status = cli("build", "demo.rb", "--format", "web", "--console", "genesis", "-o", "demo.html", dir: dir)

      assert status.success?, out
      assert_match(/<canvas id="screen" width="320" height="224"/, File.read(File.join(dir, "demo.html")))
    end
  end

  # `vblank run` plays the game as Ruby in a window: here SDL's dummy drivers, which make windows
  # nobody sees and sound nobody hears. It says which Ruby plays it, and when it stops, how fast
  # it went.
  def test_run_plays_the_game_in_a_window_and_says_how_fast
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = run_in_dummy_window(dir, "demo.rb", "--pictures", "5")

      assert status.success?, out
      assert_match(/DEMO for the Game Boy Advance in Ruby #{Regexp.escape(RUBY_VERSION)} with (YJIT|ZJIT|no JIT)\./o, out)
      assert_match(/DEMO is for the Game Boy Advance and the Game Boy Color\. This plays it as the Game Boy Advance\. To play it as the Game Boy Color, add --console gbc\./, out)
      assert_match(/4 frames in [\d.]+ s/, out)
      assert_match(/the console shows 59\.7\)/, out)
    end
  end

  # With no tape and no script, a person is at the controls: the window takes the keys, and the game
  # plays as Ruby with YJIT on, the same way a script plays it. A Ruby built without YJIT (as some
  # are on Windows) plays it with none, and says so.
  def test_run_with_no_tape_or_script_is_a_person_playing_as_ruby_with_yjit
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = run_in_dummy_window(dir, "demo.rb", "--pictures", "3", "--console", "gba")

      assert status.success?, out
      jit = defined?(RubyVM::YJIT) ? "YJIT" : "no JIT"
      assert_match(/in Ruby #{Regexp.escape(RUBY_VERSION)} with #{jit}\./, out)
      assert_match(/Press P to pause/, out)
      refute_match(/No window|Played \d+ frames/, out)
    end
  end

  # The build is another process's. The process vblank run is started as loads the game file, and a
  # helper it has started loads it again and builds it, ending once the game is written: each notes
  # its process, and what the window plays is the helper's build. (On macOS and Linux that first
  # process becomes the window; Windows cannot replace a process, so there it waits for the window,
  # its child.) The command says nothing of the build itself. The helper loads the game with the
  # environment the command was started with, settings the window itself is started without
  # included, since a project's own bundle is named there.
  def test_run_builds_the_game_in_a_helper_process_and_plays_it_in_the_window
    Dir.mktmpdir do |dir|
      pids = File.join(dir, "pids.txt")
      File.write(File.join(dir, "demo.rb"), <<~GAME)
        File.write(#{pids.dump}, "\#{Process.pid}\\t\#{ENV['RUBYOPT']}\\n", mode: "a")
        VBlank.game("DEMO", consoles: %i[gba]) { game_loop { clear_screen :blue } }
      GAME
      options = "#{ENV.fetch('RUBYOPT', nil)} -W0".strip
      drivers = { "SDL_VIDEODRIVER" => "dummy", "SDL_AUDIODRIVER" => "dummy", "RUBY_YJIT_ENABLE" => nil, "RUBYOPT" => options,
                  "VBLANK_CACHE_WRITTEN_GAMES_PATH" => File.join(dir, "written games") }
      out, status, window = Open3.popen2e(drivers, RUBY, BIN, "run", "demo.rb", "--pictures", "3", "--settings-file",
                                          File.join(dir, "settings.txt"), chdir: dir) do |stdin, output, waiter|
        stdin.close
        [output.read, waiter.value, waiter.pid]
      end
      flunk out.lines.first.chomp if out.include?("cannot find SDL3")

      assert status.success?, out
      assert_match(/2 frames in/, out)
      loads = File.readlines(pids, chomp: true).map { |line| line.split("\t", 2) }
      command, helper = loads.map { |pid, _| pid.to_i }
      assert_equal window, command
      refute_nil helper, "the game is loaded a second time, by the helper"
      refute_equal window, helper
      assert_equal [options, options], loads.map(&:last)
      refute_match(/Building|Please wait/, out)
    end
  end

  # Ending vblank run ends the play: on Windows, where the window is a second process the command
  # waits for, it does not go on playing by itself. Every process of the play holds the output pipe,
  # so the pipe's end says none is left. Left alone the window would play for twenty seconds.
  def test_ending_the_run_ends_its_window
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "demo.rb"), "VBlank.game('DEMO', consoles: %i[gba]) { game_loop { clear_screen :blue } }\n")
      drivers = { "SDL_VIDEODRIVER" => "dummy", "SDL_AUDIODRIVER" => "dummy", "RUBY_YJIT_ENABLE" => nil,
                  "VBLANK_CACHE_WRITTEN_GAMES_PATH" => File.join(dir, "written games") }
      command = [RUBY, BIN, "run", "demo.rb", "--pictures", "1200", "--settings-file", File.join(dir, "settings.txt")]
      IO.popen(drivers, [*command, { chdir: dir, err: %i[child out] }]) do |output|
        said = []
        said << output.gets until said.last.to_s.start_with?("Playing DEMO") || (said.any? && said.last.nil?)
        flunk said.join if said.last.nil?

        Process.kill(:KILL, output.pid)

        assert ended_within?(output, 8), "the window plays on after vblank run was ended"
      end
    end
  end

  # Whether +output+ reaches its end within +seconds+.
  private def ended_within?(output, seconds)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
      return true if output.wait_readable(0.1) && output.read_nonblock(4096, exception: false).nil?
    end
    false
  end

  # A game written out is played again while it is current. The second launch starts no helper; a
  # launch after anything the build read has changed builds again: the game file, a file it reads
  # as it is built, the console, a --set. (A change to VBlank itself is held to in
  # test_written_games.rb, since a test cannot change the library it runs.) Each process that loads
  # the game file notes it, so a launch that builds notes two lines and one that reuses notes one.
  def test_run_plays_a_current_written_game_again_and_builds_a_stale_one_again
    Dir.mktmpdir do |dir|
      pids = File.join(dir, "pids.txt")
      File.write(File.join(dir, "level.txt"), "1")
      game = File.join(dir, "demo.rb")
      File.write(game, <<~GAME)
        File.write(#{pids.dump}, "\#{Process.pid}\\n", mode: "a")
        level = File.read(File.join(__dir__, "level.txt")).to_i
        VBlank.game("DEMO", consoles: %i[gba gbc]) do
          shade = setting :shade, 1
          game_loop { clear_screen level + shade > 2 ? :blue : :red }
        end
      GAME
      launches = lambda do |*args|
        before = File.exist?(pids) ? File.readlines(pids).size : 0
        args = ["--console", "gba", *args] unless args.include?("--console")
        out, status = run_in_dummy_window(dir, "demo.rb", "--pictures", "2", *args)
        assert status.success?, out
        File.readlines(pids).size - before - 1 # the helpers that loaded the game: the builds
      end

      assert_equal 1, launches.call, "the first launch builds"
      assert_equal 0, launches.call, "a current written game is played again"
      File.write(File.join(dir, "level.txt"), "2")
      assert_equal 1, launches.call, "a file the build read changed"
      assert_equal 0, launches.call
      File.write(game, "#{File.read(game)}\n# a comment\n")
      assert_equal 1, launches.call, "the game file changed"
      assert_equal 1, launches.call("--set", "shade=2"), "a setting the build was not told before"
      assert_equal 0, launches.call("--set", "shade=2")
      assert_equal 1, launches.call("--console", "gbc"), "another console"
      assert_equal 0, launches.call, "each kept beside the others"
    end
  end

  # A game that reads a file by a path relative to the working folder is built again when launched
  # from another folder, where that path is another file; and each is kept for its own folder.
  def test_run_builds_a_game_launched_from_another_folder_again
    Dir.mktmpdir do |dir|
      pids = File.join(dir, "pids.txt")
      game = File.join(dir, "demo.rb")
      File.write(game, <<~GAME)
        File.write(#{pids.dump}, "\#{Process.pid}\\n", mode: "a")
        level = File.read("level.txt").to_i
        VBlank.game("DEMO", consoles: %i[gba]) { game_loop { clear_screen level > 1 ? :blue : :red } }
      GAME
      %w[one two].each_with_index do |folder, index|
        FileUtils.mkdir_p(File.join(dir, folder))
        File.write(File.join(dir, folder, "level.txt"), (index + 1).to_s)
      end
      drivers = { "SDL_VIDEODRIVER" => "dummy", "SDL_AUDIODRIVER" => "dummy", "RUBY_YJIT_ENABLE" => nil,
                  "VBLANK_CACHE_WRITTEN_GAMES_PATH" => File.join(dir, "written games") }
      launches = lambda do |folder|
        before = File.exist?(pids) ? File.readlines(pids).size : 0
        out, status = Open3.capture2e(drivers, RUBY, BIN, "run", game, "--pictures", "2", "--settings-file",
                                      File.join(dir, "settings.txt"), chdir: File.join(dir, folder))
        flunk out.lines.first.chomp if out.include?("cannot find SDL3")
        assert status.success?, out
        File.readlines(pids).size - before - 1
      end

      assert_equal 1, launches.call("one")
      assert_equal 1, launches.call("two"), "another working folder, where level.txt is another file"
      assert_equal 0, launches.call("one")
    end
  end

  # A game whose build stops is said in the window and on the terminal, and the command fails. The
  # private folder the helper was to write the game in is gone: such a folder can hold an original's data.
  def test_run_says_why_a_game_built_by_the_helper_cannot_play
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "broken.rb"), <<~GAME)
        VBlank.game("BROKEN", consoles: %i[gba]) { game_loop { clear_screen :blue if held(:z) } }
      GAME
      temporary = File.join(dir, "tmp")
      FileUtils.mkdir_p(temporary)
      drivers = { "SDL_VIDEODRIVER" => "dummy", "SDL_AUDIODRIVER" => "dummy", "RUBY_YJIT_ENABLE" => nil, "TMPDIR" => temporary,
                  "VBLANK_CACHE_WRITTEN_GAMES_PATH" => File.join(dir, "written games") }
      out, status = Open3.capture2e(drivers, RUBY, BIN, "run", "broken.rb", "--pictures", "3", "--settings-file",
                                    File.join(dir, "settings.txt"), chdir: dir)
      flunk out.lines.first.chomp if out.include?("cannot find SDL3")

      refute status.success?, out
      assert_equal 1, out.scan("z is not a known button").size, out
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
      # Nothing at all: exec runs no at_exit hook, so the command tidies what the library made too.
      assert_empty Dir.children(temporary)
    end
  end

  # A person plays in a window, as Ruby: no window, and another way of running, are for a tape or
  # a script, and each is refused saying what to do instead.
  def test_run_refuses_what_a_person_cannot_play
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "demo.rb"), "VBlank.game('DEMO', consoles: %i[gba]) { game_loop { clear_screen :blue } }\n")
      {
        ["--no-window"] => /window.*--tape or --script/,
        ["--on", "js"] => /--browser/,
        ["--on", "native"] => /--format=native/,
        ["--on", "logic"] => /--tape or --script/,
      }.each do |args, says|
        out, status = cli("run", "demo.rb", *args, dir: dir)

        refute_predicate status, :success?, args.inspect
        assert_match(says, out, args.inspect)
        refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
      end
    end
  end

  # A game that draws a picture and stops itself keeps it in the window, and the command says the
  # game stopped itself rather than how fast it went.
  def test_run_says_a_game_stopped_itself
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "still.rb"), <<~GAME)
        require "vblank"
        VBlank.game("STILL", consoles: %i[gba]) do
          clear_screen :blue
          halt
        end
      GAME
      out, status = run_in_dummy_window(dir, "still.rb", "--pictures", "3")

      assert status.success?, out
      assert_match(/STILL stopped itself after 0 frames\. Its last picture stayed in the window\./, out)
      refute_match(/a second\./, out)
    end
  end

  # --format=ruby writes the game as one Ruby file that plays in a window with Ruby alone: copied
  # to a folder with nothing of vblank's, run by a Ruby that cannot load the gem, it plays.
  def test_build_format_ruby_writes_a_game_that_plays_with_ruby_alone
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--format=ruby", "--console", "gba", dir: dir)
      assert status.success?, out
      assert_match(/Built build\/demo-ruby\.rb/, out)

      Dir.mktmpdir do |elsewhere|
        FileUtils.cp(File.join(dir, "build", "demo-ruby.rb"), elsewhere)
        alone = { "SDL_VIDEODRIVER" => "dummy", "SDL_AUDIODRIVER" => "dummy", "RUBYOPT" => nil, "RUBYLIB" => nil,
                  "BUNDLE_GEMFILE" => nil, "BUNDLER_SETUP" => nil, "BUNDLER_VERSION" => nil, "RUBY_YJIT_ENABLE" => nil }
        played, status = Open3.capture2e(alone, RUBY, "demo-ruby.rb", "--pictures", "3", chdir: elsewhere)
        skip played.lines.first.chomp if played.include?("cannot find SDL3")

        assert status.success?, played
        assert_match(/Playing DEMO/, played)
        assert_match(/2 frames in/, played)
      end
    end
  end

  # --record-sound keeps what the game handed the speaker, to listen to afterwards.
  def test_run_records_the_sound_to_a_wav
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = run_in_dummy_window(dir, "demo.rb", "--pictures", "10", "--console", "gba", "--record-sound", "heard.wav")

      assert status.success?, out
      wav = File.join(dir, "heard.wav")
      assert File.exist?(wav), out
      assert_equal "RIFF", File.binread(wav, 4)
      assert_match(/The sound the game made is in heard\.wav\./, out)
    end
  end

  # YJIT is on unless --no-yjit says not, so the speed can be measured both ways.
  def test_run_plays_without_yjit_when_told
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = run_in_dummy_window(dir, "demo.rb", "--pictures", "3", "--no-yjit", "--console", "gba")

      assert status.success?, out
      assert_match(/in Ruby #{Regexp.escape(RUBY_VERSION)} with no JIT\./o, out)
    end
  end

  # A game for the Color alone plays as the Color, on a window the size of its screen.
  def test_run_plays_a_game_for_the_color_alone_as_the_color
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "coloronly.rb"), COLOR_ONLY)
      out, status = run_in_dummy_window(dir, "coloronly.rb", "--pictures", "3")

      assert status.success?, out
      assert_match(/COLORONLY for the Game Boy Color/, out)
      assert_match(/2 frames in/, out)
    end
  end

  # A copy named and not there is the person's to correct: the command says so, with no backtrace.
  def test_build_says_what_is_wrong_with_the_copy_that_is_named_and_no_more
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "port.rb"), <<~RUBY)
        require "vblank"
        original = VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", settings_file: "copy.yml",
                                              probe: ->(_path) { "1.0" })
        VBlank.game "PORT", consoles: %i[gba] do
          screen :bitmap
          data_pack(from: original, version: "1") { |slots| slots.numbers :out, at: 0, count: 4, width: :byte, signed: false }
          game_loop { clear_screen :black }
        end
      RUBY
      copy = { "MADE_UP_ROM" => File.join(dir, "missing.gba") }
      out, status = Open3.capture2e(copy, RUBY, BIN, "build", "port.rb", chdir: dir)

      refute status.success?, out
      assert_match(/names .*missing\.gba\. Nothing is there\./, out)
      refute_match(/\.rb:\d+:in /, out, "a backtrace is printed")
    end
  end

  # A game for both consoles plays as the one --console names.
  def test_run_plays_the_console_said
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = run_in_dummy_window(dir, "demo.rb", "--console", "gbc", "--pictures", "3")

      assert status.success?, out
      assert_match(/DEMO for the Game Boy Color/, out)
      refute_match(/This plays it as/, out, "the console was said, so there is nothing to tell")
    end
  end

  # A port with a data pack builds under `vblank run` with no --console: its unpacking is built for
  # the console the game names. Played in a process of its own, as a person runs it, so the test
  # kit's way of laying out a program that names no console is not there to hide a missing one.
  def test_run_builds_a_port_whose_unpacking_names_no_console
    Dir.mktmpdir do |dir|
      fixture = VBlank.root.join("test/fixtures/pacman_port")
      File.write(File.join(dir, "port.rb"), "require #{fixture.join('pacman_port').to_s.dump}\nPacmanPort.game\n")
      File.write(File.join(dir, "idle.rb"), "VBlank.playthrough('idle') { wait frames: 2 }\n")
      copy = { "PACMAN_ROM" => fixture.join("pacman.gba").to_s }
      out, status = Open3.capture2e(copy, RUBY, BIN, "run", "port.rb", "--no-window", "--script", "idle.rb", chdir: dir)

      assert status.success?, out
      refute_match(/names no console/, out)
    end
  end

  # `vblank run --shell` with no pack kept plays the shell's menu, and --pictures stops it there as
  # it stops a game: the menu waits for a player who is not there.
  def test_run_shell_with_no_pack_stops_its_menu_after_the_pictures_asked_for
    Dir.mktmpdir do |dir|
      fixture = VBlank.root.join("test/fixtures/pacman_port")
      File.write(File.join(dir, "port.rb"), "require #{fixture.join('pacman_port').to_s.dump}\nPacmanPort.game\n")
      out, status = run_in_dummy_window(dir, "port.rb", "--shell", "--pack-folder", File.join(dir, "kept"), "--pictures", "3")

      assert status.success?, out
      assert_match(/as a shell\. Its data pack is kept in #{Regexp.escape(File.join(dir, 'kept'))}/, out)
    end
  end

  # A console the game does not name is refused in words, before any window opens.
  def test_run_refuses_a_console_the_game_is_not_for
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "coloronly.rb"), COLOR_ONLY)
      out, status = cli("run", "coloronly.rb", "--console", "gba", dir: dir)

      refute status.success?, out
      assert_match(/COLORONLY/, out)
      assert_match(/Game Boy Advance/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  # What only a window has is refused with --browser, and what only a page has without it, before
  # anything is built or served, so a flag is never quietly dropped.
  def test_run_refuses_options_of_the_other_way_to_play
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "demo.rb"), "VBlank.game('DEMO', consoles: %i[gba]) { game_loop { clear_screen :blue } }\n")
      window_only, in_browser = cli("run", "demo.rb", "--browser", "--scale", "2", dir: dir)
      page_only, in_window = cli("run", "demo.rb", "--port", "9000", dir: dir)

      refute_predicate in_browser, :success?, window_only
      assert_match(/--scale.*window/, window_only)
      refute_predicate in_window, :success?, page_only
      assert_match(/--port.*--browser/, page_only)
    end
  end

  # The help shows the line as a game writes it: a game that has it names the slice.
  def test_the_help_for_slices_shows_a_line_of_slices_a_game_can_write
    Dir.mktmpdir do |dir|
      out, status = cli("slices", "--help", dir: dir)
      assert_predicate status, :success?, out
      lines = out.lines.map(&:strip).grep(/\Aslices: \{.*\}\z/)
      assert_equal 1, lines.size, out

      File.write(File.join(dir, "cave.rb"), "VBlank.game 'CAVE', consoles: %i[gba], #{lines.first} do\n  screen :bitmap\nend\n")
      listed, status = cli("slices", "cave.rb", dir: dir)

      assert_predicate status, :success?, listed
      assert_match(/^cellar  settings: first_room=2; starts: hero_x=40$/, listed)
    end
  end

  # Every help page fits a terminal of 80 columns.
  def test_every_help_page_fits_in_80_columns
    %w[help build profile run compare preview inspect new slices].each do |command|
      out, status = cli("help", *([command] unless command == "help"), dir: Dir.pwd)

      assert_predicate status, :success?, out
      assert_empty out.lines.map(&:chomp).select { |line| line.length > 80 }, "vblank help #{command}"
    end
  end

  def test_the_help_for_run_names_the_heading_of_the_keys
    out, status = cli("help", "run", dir: Dir.pwd)

    assert_predicate status, :success?, out
    words = out.split.join(" ")
    assert_includes words, "under #{VBlank::Live::WindowMenu::CONTROLS_HEADING}, player 1"
    assert_includes words, "The menu's #{VBlank::Live::WindowMenu::CONTROLS_HEADING} shows every key"
  end

  def test_the_help_for_run_says_how_to_play_in_a_browser
    out, status = cli("help", "run", dir: Dir.pwd)

    assert_predicate status, :success?, out
    assert_includes out, "--browser"
  end

  # A settings file is read for the window, and a line it cannot use is said, naming the file.
  def test_run_says_what_its_settings_file_cannot_use
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "demo.rb"), "VBlank.game('DEMO', consoles: %i[gba]) { game_loop { clear_screen :blue } }\n")
      File.write(File.join(dir, "mine.txt"), "scale = 2\nvolume = loud\n")
      out, status = run_in_dummy_window(dir, "demo.rb", "--pictures", "2", "--settings-file", "mine.txt")

      assert status.success?, out
      assert_match(/cannot use some of the settings file/, out)
      assert_match(/mine\.txt/, out)
      assert_match(/Line 2: volume/, out)
    end
  end

  # `vblank run` on SDL's dummy drivers, failing where SDL3 is not installed, with a settings file
  # of its own, so it plays the same whatever the person running the tests has chosen. Written
  # games are kept in a folder of the test's own (VBLANK_CACHE_WRITTEN_GAMES_PATH), never the
  # person's.
  private def run_in_dummy_window(dir, *args)
    drivers = { "SDL_VIDEODRIVER" => "dummy", "SDL_AUDIODRIVER" => "dummy", "RUBY_YJIT_ENABLE" => nil,
                "VBLANK_CACHE_WRITTEN_GAMES_PATH" => File.join(dir, "written games") }
    args += ["--settings-file", File.join(dir, "settings.txt")] unless args.include?("--settings-file")
    out, status = Open3.capture2e(drivers, RUBY, BIN, "run", *args, chdir: dir)
    flunk out.lines.first.chomp if out.include?("cannot find SDL3")
    [out, status]
  end

  # When every console's build fails for one reason, it is said once, with no advice about
  # leaving a console out: the game itself is what needs changing.
  def test_build_says_a_reason_every_console_shares_once
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "broken.rb"), <<~GAME)
        require "vblank"
        VBlank.game("BROKEN", consoles: %i[gba gbc]) do
          _floors = Integer(setting(:floors))
          game_loop { clear_screen :blue }
        end
      GAME
      out, status = cli("build", "broken.rb", "--set", "flors=1", dir: dir)

      refute status.success?
      assert_equal 1, out.scan(/flors/).size, out
      refute_match(/take :/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  # A measuring the command refuses comes after every cartridge is written, so a bad --scene
  # costs the profile and never a cartridge.
  def test_build_writes_every_cartridge_before_a_refused_profile
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "both.rb"), BOTH)
      out, status = cli("build", "both.rb", "--scene", "nope", dir: dir)

      refute status.success?
      assert File.exist?(File.join(dir, "build", "both.gba")), out
      assert File.exist?(File.join(dir, "build", "both.gbc")), out
    end
  end

  # A profile runs one cartridge, so a game for two consoles is asked which.
  def test_profile_asks_which_console_for_a_game_of_two
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "both.rb"), BOTH)
      out, status = cli("profile", "both.rb", dir: dir)

      refute status.success?
      assert_match(/BOTH is for the Game Boy Advance and the Game Boy Color/, out)
      assert_match(/--console gba or --console gbc/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  # More than two consoles are listed with commas, "DOS" with no "the", and the names --console
  # takes come in one sentence.
  def test_a_game_of_many_consoles_lists_them_in_one_sentence_each_way
    listed = "MANY is for the Game Boy Advance, the Game Boy Color, the Super Nintendo and DOS. "
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "many.rb"), BOTH.sub('"BOTH"', '"MANY"').sub("%i[gba gbc]", "%i[gba gbc snes dos]"))

      asked, = cli("profile", "many.rb", dir: dir)
      chosen, status = cli("build", "many.rb", "--format", "ruby", dir: dir)

      assert_includes asked, "#{listed}Say which cartridge to profile: add --console and one of these names: " \
                             "gba, gbc, snes or dos."
      assert status.success?, chosen
      assert_includes chosen, "#{listed}This plays it as the Game Boy Advance. To play it as another one, add " \
                              "--console and one of these names: gbc, snes or dos."
    end
  end

  # --format=gbc was how a Color cartridge was asked for before --console; it says what to write now.
  def test_format_gbc_is_refused_naming_console
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "both.rb"), BOTH)
      out, status = cli("build", "both.rb", "--format", "gbc", dir: dir)

      refute status.success?
      assert_match(/--console gbc/, out)
    end
  end

  # A person who wants a cartridge reaches for the console's name, since native, web and ruby
  # each name where the game runs. Every console's name is answered with the way forward: a
  # cartridge needs no --format, and --console picks the console.
  def test_format_naming_a_console_says_to_leave_it_out_or_use_console
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "both.rb"), BOTH)
      out, status = cli("build", "both.rb", "--format", "gba", dir: dir)

      refute status.success?
      assert_match(/gba is a console, not a build format/, out)
      assert_match(/leave out --format/, out)
      assert_match(/--console gba/, out)
      refute_path_exists File.join(dir, "build"), "a refused build writes nothing"

      out, = cli("build", "both.rb", "--format", "SNES", dir: dir)
      assert_match(/SNES is a console.*--console snes/m, out, "any console, written in capitals too")
    end
  end

  # A format that is no console's name still says how to get a cartridge.
  def test_an_unknown_format_says_a_cartridge_needs_no_format
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "both.rb"), BOTH)
      out, status = cli("build", "both.rb", "--format", "rom", dir: dir)

      refute status.success?
      assert_match(/"rom" is not a build format/, out)
      assert_match(/To build a cartridge, leave out --format/, out)
    end
  end

  # --output names one file, so a game for two consoles needs --console beside it.
  def test_build_output_for_a_game_of_two_consoles_needs_console
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "both.rb"), BOTH)
      out, status = cli("build", "both.rb", "-o", "game.gba", dir: dir)

      refute status.success?
      assert_match(/2 consoles \(gba, gbc\)\. Add --console to pick one/, out)
      refute_path_exists File.join(dir, "game.gba")

      built, built_status = cli("build", "both.rb", "-o", "game.gba", "--console", "gba", dir: dir)
      assert built_status.success?, built
      assert File.exist?(File.join(dir, "game.gba"))
    end
  end

  # A game for both consoles that the Color cannot play still gets its Advance cartridge. The
  # command then ends as a failure, in the build's own words and with the two ways to stop
  # asking for the Color's: no backtrace under the words, and no Color cartridge written.
  def test_build_writes_the_advance_cartridge_when_the_color_refuses_and_says_how_to_leave_it_out
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "shoulders.rb"), <<~GAME)
        require "vblank"
        VBlank.game("SHOULDERS", consoles: %i[gba gbc]) do
          count = 0
          game_loop { count += 1 if held(:l) }
        end
      GAME
      out, status = cli("build", "shoulders.rb", dir: dir)

      refute status.success?, out
      assert_match(/Built build\/shoulders\.gba/, out)
      assert_match(/no shoulder buttons/, out)
      assert_match(/SHOULDERS was not built for the Game Boy Color/, out)
      assert_match(/take :gbc out of consoles:/, out)
      assert_match(/--console gba/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
      assert File.exist?(File.join(dir, "build", "shoulders.gba"))
      refute File.exist?(File.join(dir, "build", "shoulders.gbc"))
    end
  end

  # The same when it is the Color's lowering that refuses, after the checks have passed. Asked
  # for the Color's alone, it does not suggest asking for the other.
  def test_build_console_gbc_refuses_what_the_color_lowering_cannot_make_without_a_backtrace
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "again.rb"), <<~GAME)
        require "vblank"
        VBlank.game("AGAIN", consoles: %i[gba gbc]) do
          seconds = 0
          game_loop do
            rumble frames: 4
            seconds = clock.hour
          end
        end
      GAME
      out, status = cli("build", "again.rb", "--console", "gbc", dir: dir)

      refute status.success?, out
      assert_match(/has no rumble motor/, out)
      assert_match(/take :gbc out of consoles:/, out)
      refute_match(/--console gba/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  # And when it is the Advance's lowering: three timers whose ticks are read take six of the
  # Advance's four hardware timers, which only the lowering counts.
  def test_build_refuses_what_the_advance_lowering_cannot_make_without_a_backtrace
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "timers.rb"), <<~GAME)
        require "vblank"
        VBlank.game("TIMERS", consoles: %i[gba]) do
          screen :bitmap
          timers = %i[a b c].map { |name| timer name, per_second: 60 }
          snap = 0
          game_loop do
            timers.each { |t| snap = t.ticks }
            halt
          end
        end
      GAME
      out, status = cli("build", "timers.rb", dir: dir)

      refute status.success?, out
      assert_match(/more hardware timers than the GBA has/, out)
      refute File.exist?(File.join(dir, "build", "timers.gba")), "no cartridge is written"
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  # And when the game keeps more than the Color has memory for.
  def test_build_refuses_a_game_too_big_for_the_colors_memory_without_a_backtrace
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "hoard.rb"), <<~GAME)
        require "vblank"
        VBlank.game("HOARD", consoles: %i[gba gbc]) do
          trail = list :trail, capacity: 6000
          game_loop { trail.push 1 }
        end
      GAME
      out, status = cli("build", "hoard.rb", "--console", "gbc", dir: dir)

      refute status.success?, out
      assert_match(/:trail/, out)
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  # And when the game's tables are more than the part of the Color's cartridge always in view
  # holds: the refusal names the tables, not the linker's sections. A table of any size worth
  # moving goes to a bank when the game does not fit, so it takes a great many of the shortest
  # tables, each too short to move, to fill that part. Each starts with its own number, so no
  # two are the same table.
  def test_build_refuses_a_game_too_big_for_the_colors_cartridge_without_a_backtrace
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "atlas.rb"), <<~GAME)
        require "vblank"
        VBlank.game("ATLAS", consoles: %i[gba gbc]) do
          at = 0
          height = 0
          heights = Array.new(1200) { |n| table :"heights_\#{n}", [n % 100, n / 100, *Array.new(13) { |i| i }], width: :byte }
          game_loop do
            heights.each { |t| height = t[at] }
            at += 1
          end
        end
      GAME
      out, status = cli("build", "atlas.rb", "--console", "gbc", dir: dir)

      refute status.success?, out
      assert_match(/does not fit in a Game Boy Color cartridge/, out)
      assert_match(/tables/, out)
      refute_match(/section/, out, "the linker's own words stay inside")
      refute_match(/\.rb:\d+:in/, out, "should not leak a backtrace")
    end
  end

  # A game built for the web is one page beside it, holding the game and what plays it, with
  # nothing to fetch.
  def test_format_web_writes_one_page_that_plays_the_game
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--format", "web", dir: dir)
      assert status.success?, out

      page = File.read(File.join(dir, "build", "demo.html"), encoding: Encoding::UTF_8)
      assert_match(/<canvas id="screen"/, page)
      assert_match(/<script>/, page, "the game is in the page")
      refute_match(/<script src=/, page, "nothing is fetched")
    end
  end

  # --template writes the page from a template of the author's own, and a template that leaves the
  # game out stops the build in plain words.
  def test_format_web_writes_the_page_from_the_template_given
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      File.write(File.join(dir, "mine.html.erb"), "<!doctype html>\n<h1>My <%= title %></h1>\n<%= game %>\n")
      out, status = cli("build", "demo.rb", "--format", "web", "--template", "mine.html.erb", dir: dir)
      assert status.success?, out
      assert_match(/<h1>My /, File.read(File.join(dir, "build", "demo.html"), encoding: Encoding::UTF_8))

      File.write(File.join(dir, "empty.html.erb"), "<p>nothing</p>\n")
      out, status = cli("build", "demo.rb", "--format", "web", "--template", "empty.html.erb", dir: dir)
      refute status.success?, "a template without the game should fail"
      assert_match(/does not write the game/, out)
    end
  end

  # --js module writes the game as an ES module beside it in place of the page; a kind of
  # JavaScript there is none of is refused in the command's own words for the ones there are.
  def test_format_web_writes_the_kind_of_javascript_asked_for
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--format", "web", "--js", "module", dir: dir)
      assert status.success?, out
      assert File.exist?(File.join(dir, "build", "demo.mjs")), "the module is written in the build folder"
      refute File.exist?(File.join(dir, "build", "demo.html")), "the module is written in place of the page"

      out, status = cli("build", "demo.rb", "--format", "web", "--js", "script", dir: dir)
      assert status.success?, out
      assert File.exist?(File.join(dir, "build", "demo.js")), "the classic script is written in the build folder"
      out, status = cli("build", "demo.rb", "--format", "web", "--js", "script", "--global", "starter", dir: dir)
      assert status.success?, out
      assert_includes File.read(File.join(dir, "build", "demo.js"), encoding: Encoding::UTF_8), '"starter"', "the name --global gave"

      out, status = cli("build", "demo.rb", "--format", "web", "--js", "wasm", dir: dir)
      refute status.success?, "an unknown kind of JavaScript should fail"
      assert_match(/page, module/, out)
    end
  end

  # An option that does nothing where it is given is refused in plain words, rather than left to
  # look as if it did something.
  def test_web_options_given_where_they_do_nothing_are_refused
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      File.write(File.join(dir, "mine.html.erb"), "<%= game %>\n")
      {
        ["--format", "web", "--global", "demo"] => /--global works only with --js=script/,
        ["--format", "web", "--js", "module", "--template", "mine.html.erb"] => /--template works only with the page/,
        ["--js", "module"] => /works only with --format=web/,
        ["--data", "separate"] => /works only with --format=web/
      }.each do |options, said|
        out, status = cli("build", "demo.rb", *options, dir: dir)
        refute status.success?, "#{options.join(' ')} should fail"
        assert_match said, out
      end
    end
  end

  # --data separate writes a game's big tables to a data file beside what it builds; left alone,
  # they stay in the one file.
  def test_format_web_writes_big_tables_to_a_data_file_when_asked
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "tabled.rb"), <<~RUBY)
        VBlank.game "TABLED", consoles: %i[gba] do
          screen :bitmap
          places = table :places, (0...300).map { |i| i % 200 }, width: :half
          n = 0
          game_loop do
            n += 1
            draw_rect_at places[n], 20, 4, 4, :green
          end
        end
      RUBY
      out, status = cli("build", "tabled.rb", "--format", "web", dir: dir)
      assert status.success?, out
      refute File.exist?(File.join(dir, "build", "tabled.data")), "the data stays in the page unless asked"

      out, status = cli("build", "tabled.rb", "--format", "web", "--js", "module", "--data", "separate", dir: dir)
      assert status.success?, out
      assert File.exist?(File.join(dir, "build", "tabled.data")), "the big table goes beside the module"
    end
  end

  # --strip does something only to a program for a computer, so anywhere else it is refused.
  def test_strip_works_only_with_format_native
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--strip", dir: dir)
      refute status.success?, "--strip on a cartridge should fail"
      assert_match(/--strip works only with --format=native/, out)
    end
  end

  # A cartridge holds its own data, so leaving the data pack out is for a computer's builds alone.
  def test_pack_at_start_is_refused_for_a_cartridge
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--pack-at-start", dir: dir)
      refute status.success?, "--pack-at-start on a cartridge should fail"
      assert_match(/--pack-at-start works only with --format native, web or ruby/, out)
      assert_match(/cartridge holds its own/, out)
    end
  end

  # A cartridge holds its own data, so a shell is only a Ruby file, a web page or a desktop program.
  def test_shell_is_refused_for_a_cartridge
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--shell", dir: dir)
      refute status.success?, "--shell on a cartridge should fail"
      assert_match(/--shell works only with --format/, out)
    end
  end

  def test_shell_of_a_web_page_with_no_data_pack_is_refused
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--shell", "--format", "web", dir: dir)
      refute status.success?, "--shell on a game with no data pack should fail"
      assert_match(/has no data_pack/, out)
    end
  end

  # A game with no data pack holds no original's data, so there is no shell to make of it.
  def test_shell_of_a_game_with_no_data_pack_is_refused
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("build", "demo.rb", "--shell", "--format", "ruby", dir: dir)
      refute status.success?, "--shell on a game with no data pack should fail"
      assert_match(/has no data_pack/, out)
    end
  end

  # --pack-folder is where a shell keeps its pack, so it means nothing without --shell.
  def test_pack_folder_without_shell_is_refused
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      out, status = cli("run", "demo.rb", "--pack-folder", dir, dir: dir)
      refute status.success?, "--pack-folder without --shell should fail"
      assert_match(/Add --shell/, out)
    end
  end

  # A computer there is no build for is refused before anything is built, in the command's own
  # words for the ones there are.
  def test_format_native_rejects_an_unknown_target
    Dir.mktmpdir do |dir|
      cli("new", "demo", "--single-file", dir: dir)
      # With no program on the search path: a wrong --target is told before zig is asked for.
      env, *ruby = ruby_with_search_path(File.join(dir, "empty"))
      out, status = Open3.capture2e(env, *ruby, BIN, "build", "demo.rb", "--format", "native", "--target", "amiga",
                                    chdir: dir)
      refute status.success?, "an unknown computer should fail"
      assert_match(/no build for amiga/, out)
      assert_match(/windows, linux, linux-arm/, out)
      refute_match(/Building/, out, "nothing is built")
    end
  end

  # A game split across files the way examples/hero.rb's "scene as a class in its
  # own file" pattern does — the dumped IR has to be one self-contained class
  # regardless of how many source files built the tree it holds.
  def test_format_ir_works_for_a_game_declared_across_multiple_files
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "extra_state.rb"), <<~RUBY)
        module ExtraState
          def self.bumped(score) = score + 1
        end
      RUBY
      File.write(File.join(dir, "multi.rb"), <<~RUBY)
        require "vblank"
        require_relative "extra_state"

        Multi = VBlank.game "MULTI", consoles: %i[gba], code: "BMLT", maker: "01" do
          screen :bitmap
          score = 0
          game_loop { score = ExtraState.bumped(score) }
        end
      RUBY

      out, status = cli("build", "multi.rb", "--format=ir", dir: dir)
      assert status.success?, out
      assert_match(/class MultiIR/, out)
      assert_match(/var: :score/, out)
    end
  end

  # A game file names the build its commands take by registering a handle; the whole game, which
  # refuses to build here, is built only when the file names none.
  def test_build_takes_the_handle_the_game_file_registers
    Dir.mktmpdir do |dir|
      rooms_file(dir, "game.with_features(:rooms).with_settings(rooms: 3).register")

      out, status = cli("build", "rooms.rb", "--format=ir", dir: dir)
      assert status.success?, out
      assert_match(/\b4323\b/, out)
    end
  end

  def test_build_takes_the_handle_write_if_main_was_called_on
    Dir.mktmpdir do |dir|
      rooms_file(dir, "game.with_features(:rooms).with_settings(rooms: 2).write_if_main(settings: { other: 1 })")

      out, status = cli("build", "rooms.rb", "--console", "gba", dir: dir)
      assert status.success?, out
      assert File.exist?(File.join(dir, "build", "rooms.gba")), out
    end
  end

  def test_build_of_a_file_that_names_no_handle_builds_the_whole_game
    Dir.mktmpdir do |dir|
      rooms_file(dir, "")

      out, status = cli("build", "rooms.rb", "--format=ir", dir: dir)
      refute status.success?
      assert_match REFUSAL, out
    end
  end

  # A custom font (`font :name do ... end`) registers into VBlank::Graphics::Fonts as a side
  # effect, rather than living in the IR tree draw_text's `font:` operand just names
  # by symbol — so the emitted class has to carry the font's own definition too, or
  # lowering it in a fresh process fails looking the name up. This is the regression
  # test for exactly that gap.
  def test_format_ir_carries_a_custom_registered_font_along_with_the_tree
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "lettered.rb"), <<~RUBY)
        require "vblank"
        Lettered = VBlank.game "LETTERED", consoles: %i[gba], code: "BLET", maker: "01" do
          screen :bitmap
          font :blocky do
            glyph "A", <<~ART
              ###
              #.#
              ###
            ART
          end
          draw_text "A", 0, 0, :white, font: :blocky
          halt
        end
      RUBY

      out, status = cli("build", "lettered.rb", "--format=ir", "-o", "lettered_ir.rb", dir: dir)
      assert status.success?, out
      assert_match(/:font, name: :blocky, font: VBlank::Graphics::Font\.new/,
                   File.read(File.join(dir, "lettered_ir.rb")),
                   "the game's own font comes back inside the tree, not as a separate registration")

      run_out, run_status = run_ruby(File.join(dir, "lettered_ir.rb"), dir: dir)
      assert run_status.success?, run_out
    end
  end
end
