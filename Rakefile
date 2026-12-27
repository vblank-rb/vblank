# frozen_string_literal: true

# So a bare `rake` sees what the Gemfile declares, the way `bundle exec rake` does. Without
# it the test runner — declared there, not in the gemspec — is not on the load path.
require "bundler/setup"

require "rake/testtask"
require "rbconfig"

require_relative "ruby-gba-emulator/lib/ruby_gba_emulator/built_for"
require_relative "ruby-gba-emulator/lib/ruby_gba_emulator/msys2"

# ON WINDOWS, the compiler, make, pkg-config and the libraries RubyInstaller's build tools (MSYS2)
# installed are outside PATH unless a shell was set up for them. RubyInstaller puts them on PATH
# itself while it installs a gem; this does the same for the emulators every test task builds, and
# for everything those builds start. A Ruby built with MSYS2 by hand has the compiler on PATH
# already, and the tools beside it are added in front, behind the compiler's folder: added at the end,
# Windows' own tar would be found first, and it refuses what the emulator builds ask of tar. Nothing
# elsewhere.
if defined?(RubyInstaller::Runtime)
  RubyInstaller::Runtime.enable_msys_apps
elsif Gem.win_platform? && (msys2 = RubyGBAEmulator::MSYS2.find)
  ENV["PATH"] = msys2.search_path(ENV.fetch("PATH"))
end

# The emulator's built extension and the sources it comes from. The emulator-backed tests run
# on ruby-gba-emulator (the headless libmgba probe, a gem of its own in this repository), which
# is required, not optional — so a failed build stops the suite loudly rather than letting it
# pass with its coverage gutted.
#
# The built binary is a cached artifact: as a Rake file task it's rebuilt only when it's
# missing or a source is newer, so a plain `rake test:all` doesn't re-run extconf + make every time
# (that compile takes longer than the suite itself). It's gitignored, so it persists between
# runs locally and builds once on a fresh checkout.
#
# A CHANGE OF RUBY COUNTS AS MISSING, and that is what makes caching this safe. An extension
# is tied to the Ruby that built it, and a change of Ruby makes no source newer, so one shared
# path would stay "up to date" while holding a binary that cannot be loaded. The build goes
# under a directory naming its Ruby instead, so a Ruby that has not built it finds nothing there
# and compiles its own. A CONSUMER of this library never meets it — they take the emulator
# through bundler, which installs extensions per Ruby ABI.
EMULATOR_DIR = "ruby-gba-emulator"
EMULATOR_EXT = "#{EMULATOR_DIR}/ext/ruby_gba_emulator_ext"
EMULATOR_BINARY =
  "#{EMULATOR_DIR}/lib/#{RubyGBAEmulator::BUILT_FOR}/ruby_gba_emulator/" \
  "ruby_gba_emulator_ext.#{RbConfig::CONFIG['DLEXT']}"
EMULATOR_SOURCES = FileList["#{EMULATOR_EXT}/*.{c,h}", "#{EMULATOR_EXT}/extconf.rb"]

file EMULATOR_BINARY => EMULATOR_SOURCES do
  Dir.chdir(EMULATOR_DIR) { sh "rake", "compile" }
end

desc "Build the emulator's C extension if its sources changed (required for the tests)"
task compile_emulator: EMULATOR_BINARY

# THE SUPER NINTENDO'S EMULATOR: bsnes, built with ruby-snes-emulator's probe patch, and the small C
# extension it is played through (that gem's Rakefile says how). Each is built only when it is
# missing or out of date; the Super Nintendo run is the only one that plays its cartridges.
desc "Build the bsnes core the Super Nintendo run plays its cartridges in, and its C extension, if not built"
task :compile_snes_core do
  Dir.chdir("ruby-snes-emulator") { sh "rake", "compile", "compile_core" }
end

# THE SEGA GENESIS'S EMULATOR: Genesis Plus GX, built with ruby-genesis-emulator's probe patch, and the
# small C extension it is played through (that gem's Rakefile says how). Each is built only when it is
# missing or out of date; the Genesis run is the only one that plays its cartridges.
desc "Build the Genesis Plus GX core the Sega Genesis run plays its cartridges in, and its C extension, if not built"
task :compile_genesis_core do
  Dir.chdir("ruby-genesis-emulator") { sh "rake", "compile", "compile_core" }
end

# THE PLAYSTATION'S EMULATOR: Beetle PSX, built with ruby-ps1-emulator's probe patch, and the small C
# extension it is played through (that gem's Rakefile says how). Each is built only when it is missing
# or out of date; the PlayStation run is the only one that plays its programs.
desc "Build the Beetle PSX core the PlayStation run plays its programs in, and its C extension, if not built"
task :compile_ps1_core do
  Dir.chdir("ruby-ps1-emulator") { sh "rake", "compile", "compile_core" }
end

# DOS'S EMULATOR: DOSBox, built with ruby-dos-emulator's probe patch, and the small C extension it is
# played through (that gem's Rakefile says how). Each is built only when it is missing or out of date;
# the DOS run is the only one that plays its programs.
desc "Build the DOSBox core the DOS run plays its programs in, and its C extension, if not built"
task :compile_dos_core do
  Dir.chdir("ruby-dos-emulator") { sh "rake", "compile", "compile_core" }
end

# SimpleCov merges every result it finds in coverage/.resultset.json that is younger
# than its merge timeout, and each run files its slice under a name of its
# own — so without this a second run within a few minutes reports the UNION of both
# runs, and a line that stopped being covered still reads as covered. Every slice this
# run produces is written after this point, so clearing here loses nothing and keeps
# the report about the run that produced it.
task :clear_coverage do
  rm_f "coverage/.resultset.json" if ENV["COVERAGE"] == "1"
end

GIVEN_TESTOPTS = ENV.fetch("TESTOPTS", "") # as the caller wrote them, for a suite that is not run on Ractors

# EVERY TEST IN A RACTOR OF ITS OWN, however the suite is started, on half the cores: the same
# settings a game's Rakefile asks for, and RactorSettings says why each is what it is.
require_relative "lib/vblank/testing/ractor_settings"
VBlank::Testing::RactorSettings.apply(ENV)

require_relative "lib/vblank/testing/rake_tasks"
require_relative "test/support/suites"
require_relative "tools/suite_lock"

# A whole run of either suite waits for any other on the machine (tools/suite_lock.rb), or with
# VBLANK_SUITE_LOCK=checkout for any other in this checkout; a run of one file goes ahead. The
# lock is held until rake ends, by keeping the file open: it is kept in a variable so nothing
# closes it sooner.
task :suite_lock do
  next if ENV["TEST"]

  path = SuiteLock.chosen_path(ENV["VBLANK_SUITE_LOCK"], checkout: __dir__)
  @suite_lock = SuiteLock.hold("rake #{Rake.application.top_level_tasks.join(' ')}", path: path)
end

# EVERY LOWERING, ONE AFTER THE OTHER, by the library's own rake tasks — the ones a game's suite
# defines the same way (VBlank::Testing::RakeTasks says what each does). `rake test:all` plays the
# GBA lowering's run (the interpreter, with the cartridge checked in the emulator), then the
# native lowering's (the game built as C, checked against the interpreter, in several processes),
# then the JavaScript lowering's (the game built as JavaScript and played by node, checked the same
# way), then the Ruby lowering's (the game built as Ruby and played by a Ruby of its own, checked
# the same way), then the Game Boy Color's (the game built as a Color cartridge, checked the same
# way), and ends with a line for each. The native, JavaScript and Ruby lowerings play the suite
# once for each console. `rake test:lowering:gba`, `rake test:lowering:native`,
# `rake test:lowering:js`, `rake test:lowering:ruby` and `rake test:lowering:gbc` play one, and
# `rake test:lowering:native:gbc` one console of one; CONSOLE=gbc keeps only the runs playing as
# that console. TEST= names one file, played by each run that loads it (a file in one lowering's
# own folder, or one console's, is played by those runs alone; see TestSuites::LOWERING_FOLDERS
# and TestSuites::CONSOLE_FOLDERS).
VBlank::Testing::RakeTasks.new do |t|
  # SDL=1 also builds and runs the desktop program, with its window (TestSuites::DESKTOP_TESTS).
  t.test_files = TestSuites.all_files(desktop: ENV["SDL"] == "1")
  t.lowering_folders = TestSuites::LOWERING_FOLDERS
  t.console_folders = TestSuites::CONSOLE_FOLDERS
  # The library builds for every console it has a kit for, so its suite plays every run there is.
  t.consoles = VBlank::Console::KITS.keys
  # `rake test:consoles` is a game's: here it would play the whole suite's files on every console.
  t.consoles_task = false
end

# What this repository's runs need besides: a whole run waits for any other on the machine, and a
# run with COVERAGE=1 starts its report afresh.
task "test:all" => :suite_lock
VBlank::Testing::Lowering::NAMES.each { |lowering| task "test:lowering:#{lowering}" => :suite_lock }
task "test:lowering:gba" => :clear_coverage

# EACH RUN BUILDS THE EMULATOR IT PLAYS A CARTRIDGE IN, AND NO OTHER. Which one follows the console
# a run plays games as, not its lowering:
#
# - the GBA run reads the Advance's cartridge back in libmgba (test/lowering/gba/), and its tests of
#   the reader and of playthroughs read a Super Nintendo cartridge in bsnes, a Genesis cartridge in
#   Genesis Plus GX, a PlayStation program in Beetle PSX and a DOS program in DOSBox too;
# - the Game Boy Color run plays the Color's cartridges in libmgba too;
# - the Super Nintendo, Genesis and PlayStation runs play theirs in bsnes, Genesis Plus GX and
#   Beetle PSX;
# - the C build's run as the Advance takes the Advance cartridge's sound as the answer key for the
#   desktop build's speaker (test/sound_comparison.rb). Its runs as the other consoles take none
#   yet; each names its console's emulator here when it gains a sound test of its own.
#
# The JavaScript and Ruby runs build none: their sound is held sample for sample to the C build's
# (test/runtime_sounds.rb), so they run on a machine with no emulator and no C compiler for one.
task "test:lowering:gba" => %i[compile_emulator compile_snes_core compile_genesis_core compile_ps1_core compile_dos_core]
task "test:lowering:gbc" => :compile_emulator
task "test:lowering:native:gba" => :compile_emulator
task "test:lowering:snes" => :compile_snes_core
task "test:lowering:genesis" => :compile_genesis_core
task "test:lowering:ps1" => :compile_ps1_core
task "test:lowering:dos" => :compile_dos_core

namespace :release do
  # Not one of the test tasks and not run by CI: it needs Docker and takes minutes, and it asks of
  # a built gem what no test of a checkout can (tools/gem_install_check.rb).
  desc "Install the gem in clean Linux containers and play its cartridges there"
  task :install_check do
    ruby "tools/gem_install_check.rb"
  end
end

namespace :test do
  # The emulator gem has its OWN test suite (its C extension + probe, tested in isolation) —
  # kept out of the main `test` glob above. Delegate to its Rakefile, which compiles first.
  #
  # It is handed the test options as the caller wrote them, not with the `--ractor` added
  # above: that flag belongs to this suite's runner, and the gem's is plain minitest, which
  # refused it and ran nothing — so this task failed before a single test of the emulator ran.
  desc "Compile and test the emulator itself (the headless libmgba verification core)"
  task :emulator do
    Dir.chdir(EMULATOR_DIR) { sh({ "TESTOPTS" => GIVEN_TESTOPTS }, "rake", "test") }
  end

  # The tests of playing a game with nobody at the controls, which are every test in one
  # folder: the folder that mirrors lib/vblank/playthroughs. They are in the suite as
  # well; this is for working on that one module without waiting for the rest.
  Rake::TestTask.new(playthroughs: %i[compile_emulator compile_snes_core clear_coverage]) do |t|
    t.libs << "test" << "lib"
    t.test_files = FileList["test/lowering/gba/vblank/playthroughs/**/test_*.rb"]
    t.description = "Run the tests of playthroughs, tapes and comparisons"
  end

  # The plain Ruby compiler's tests, on the interpreter: every test in the folders that mirror
  # lib/vblank/ruby_compiler. They are in the suite as well; this is for working on the compiler.
  #
  # Played in processes, one per core, not in Ractors: many of these files watch setup with TracePoint or
  # set constants in Object, which a worker Ractor refuses, so in Ractors they would run on one core.
  # The GBA run still plays them in Ractors, which is what finds the state they share.
  #
  # PLAIN=1 builds every game with the compiler's shortcuts off (RubyCompiler::Shortcuts), and PLAIN=place_checks,row_reuse turns
  # off those two. It is run by hand and is in no suite: a game then builds the plain way, which is slower, and the tests of what
  # a shortcut builds (the costs in test/lowering/gba) are left out, since they hold the shortcuts to their cost.
  plain = ENV["PLAIN"].to_s.empty? ? nil : ENV["PLAIN"]
  ENV["VBLANK_PLAIN"] = plain if plain
  # A shortcut that skips a search also runs it, and raises where they differ (Places#read_library_field).
  ENV["VBLANK_CHECK_SHORTCUTS"] = "1" if Rake.application.top_level_tasks.include?("test:compiler")
  VBlank::Testing::TestTask.new(compiler: %i[compile_emulator clear_coverage]) do |t|
    t.libs = %w[lib test]
    t.spread_over_processes = true
    folders = plain ? "{all,interpreter}" : "{all,interpreter,lowering/gba}"
    t.test_files = FileList["test/#{folders}/vblank/ruby_compiler/test_*.rb"]
    t.heading = "the plain Ruby compiler, on the interpreter#{plain ? ", shortcuts off (#{plain})" : ''}"
    t.description = "Run the plain Ruby compiler's tests, on the interpreter (PLAIN=1: with its shortcuts off)"
  end

  namespace :compiler do
    # Not a test and in no run: a tool for while a piece of the compiler is built. What it finds becomes a test.
    desc "Play programs made at random on the plain Ruby compiler (SECONDS=60, SEED=, KIND=objects)"
    task :random do
      ruby "tools/compiler_random.rb"
    end
  end

end

desc "Did a compiler change alter what it emits? Build every example twice (rake emitted REF=HEAD~3 ONLY=pong)"
task :emitted do
  require_relative "tools/emitted"
  Emitted.run(ref: ENV["REF"] || "HEAD", only: ENV["ONLY"])
end

namespace :emitted do
  desc "Record what every example emits, as the baseline nothing may grow past"
  task :record do
    require_relative "tools/emitted_baseline"
    abort "Nothing recorded." unless Emitted::Baseline.record
  end

  desc "Fail if any example emits more than the recorded baseline"
  task :check do
    require_relative "tools/emitted_baseline"
    abort unless Emitted::Baseline.check
  end
end

namespace :games do
  desc "Fail if a change to VBlank made a game in games/ bigger, slower to build, hungrier or broken"
  task check: %i[compile_emulator compile_snes_core compile_genesis_core compile_ps1_core] do
    require_relative "tools/games_record"
    abort unless GamesRecord.check
  end

  desc "Take the record of what each game in games/ costs to build again (games/record.json)"
  task :record do
    require_relative "tools/games_record"
    abort unless GamesRecord.record
  end
end

namespace :test do
  desc "Tests kept out of test/all that pass, playing a game, on runs that do not load them " \
       "(rake test:misplaced ONLY=test/console/gba RUNS=gbc,snes,genesis)"
  # It plays each folder's tests on the runs that do not load them, so a test there can open any
  # console's emulator, whichever runs RUNS names.
  task misplaced: %i[compile_emulator compile_snes_core compile_genesis_core compile_ps1_core compile_dos_core] do
    ruby "tools/misplaced_tests.rb"
  end
end

# Each console's answers (Console::Answers) proved on its own build: the cases of
# test/all/vblank/console/answers/, played by the six runs that make a console's own cartridge or
# program. The C, JavaScript and Ruby runs are not among them, since their builds are not a
# console's.
namespace :test do
  desc "Prove the console answers that have a case, on each console's own build"
  task :answers do
    ENV["TEST"] = FileList["test/all/vblank/console/answers/test_*.rb"].join(",")
    clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
    runs = VBlank::Console::KITS.keys.map do |console|
      started = clock.call
      begin
        Rake::Task["test:lowering:#{console}"].invoke
        [console, "passed", clock.call - started]
      rescue RuntimeError => e
        warn e.message
        [console, "FAILED", clock.call - started]
      end
    end

    puts "", "Console answers:"
    runs.each { |console, result, seconds| puts format("  %-8s %-6s %4d s", console, result, seconds.round) }
    abort "Some console answers are not proved." if runs.any? { |_, result, _| result == "FAILED" }
  end
end

namespace :speed do
  desc "How fast each example plays as Ruby, with no JIT, YJIT and ZJIT (rake speed:ruby ONLY=pong PICTURES=600; " \
       "GAMES=path.rb GAME_SETTINGS=name=value)"
  task :ruby do
    ruby "tools/ruby_speed.rb"
  end
end

desc "Render examples/EXAMPLE.rb to a watchable HTML page (rake preview EXAMPLE=parallax KEYS=right FRAMES=64)"
task :preview do
  example = ENV["EXAMPLE"] || abort("set EXAMPLE, e.g. rake preview EXAMPLE=parallax KEYS=right")
  cmd = ["ruby", "tools/preview.rb", example]
  cmd += ["--keys", ENV["KEYS"]] if ENV["KEYS"]
  cmd += ["--frames", ENV["FRAMES"]] if ENV["FRAMES"]
  sh(*cmd)
end

desc "Check nothing a build PRINTS calls the quick memory anything else (comments are exempt)"
task :plain_words do
  require_relative "tools/plain_words_scan"
  abort unless PlainWordsScan.run
end

desc "How big the code and the tests are: files, lines, classes and methods for each part"
task :stats do
  require_relative "tools/code_stats"
  CodeStats.run
end

desc "Lint with RuboCop (performance cops only)"
task :rubocop do
  sh "rubocop"
end

namespace :lint do
  desc "Mend whitespace, blank lines and long comments in the files changed against main (FILES=a.rb,b.rb to name them)"
  task :fix do
    require_relative "tools/lint"
    Lint.fix(ENV.fetch("FILES", "").split(","))
  end
end

desc "Count the mechanical style offenses in the whole tree, per cop"
task :lint do
  require_relative "tools/lint"
  Lint.report
end

task default: :test
