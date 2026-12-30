# frozen_string_literal: true

# A game's own tests, played on either lowering. The one require a game's test suite needs:
#
#   require "vblank/testing"
#
#   class WalkerTest < Minitest::Test
#     include VBlank::Testing
#
#     def test_holding_right_walks
#       assert_equal 6, game_player.hold(:right).run(game.program, frames: 6)[:x]
#     end
#   end
#
# `game_player` is the interpreter on the GBA lowering's run, the game built as C, checked
# against the interpreter on every frame, on the native lowering's, and the game built as
# JavaScript, checked the same way, on the JavaScript lowering's — the same calls every way, so a
# test is written once and plays on all three. Which run it is comes from one setting
# (Lowering::SETTING), which the rake tasks set (vblank/testing/rake_tasks); a plain run is the
# GBA lowering's.
#
# A test that asks whether the cartridge draws what the interpreter draws includes Pictures as
# well (`include VBlank::Testing::Pictures`, for `assert_backends_agree`). That one plays the
# cartridge in the emulator, so it needs the ruby-gba-emulator gem in the game's test group.
#
# It is not part of `require "vblank"`, because it loads minitest, which a game needs only for
# its tests: a game's Gemfile names minitest in its test group. The native lowering's run needs
# zig as well, as every native build does, and the JavaScript lowering's needs node.
require "minitest/autorun"
require_relative "../vblank"
require_relative "testing/ractor_run"
require_relative "testing/lowering"
require_relative "testing/checked_player"
require_relative "testing/picture_mismatch"
require_relative "testing/pictures"
require_relative "testing/compiled_blocks"
require_relative "testing/cartridge_cache"
require_relative "testing/plays_alike"
require_relative "testing/heard_alike"
require_relative "testing/pack_parity"
require_relative "testing/sliced_tests"
require_relative "testing/play"

# No build a suite makes leaves a record of where its time went (Messages::BuildStats): it builds
# thousands of small games. The programs a test starts take this from the environment, and a
# person who named a file for it is not overruled.
ENV[VBlank::Messages::BuildStats::SETTING] ||= VBlank::Messages::BuildStats::OFF

module VBlank
  module Testing
    # The lowering this run tests, read once when the suite loads, and its record (Lowering::Run).
    LOWERING = Lowering.from(ENV)
    RUN = Lowering.run_named(LOWERING)

    def self.lowering = LOWERING
    def self.native? = LOWERING == :native
    def self.javascript? = LOWERING == :js
    def self.gbc? = LOWERING == :gbc

    # The console this run plays a game built for (Lowering::Run#console): the Game Boy Color on
    # its run, the Advance on the native, JavaScript and Ruby ones unless their task names another
    # (Lowering.console_from). A game for both builds its tree for the run's
    # (`game.program(console: game_console)`), so its tests play on the Color too.
    CONSOLE = Lowering.console_from(ENV, RUN)

    def self.console = CONSOLE
    def game_console = Testing.console

    # The variant of its console this run builds games as (Lowering::VARIANT_SETTING), or nil for the
    # plain console, which is every run not told one.
    VARIANT = Lowering.variant_from(ENV, CONSOLE)

    def self.variant = VARIANT

    # What a test's game can tell about the console it plays on: the run's console as the run's variant
    # describes it (Console::Kit#described_as). A variant can change the screen (DOS's mode_x is 320 by 240
    # where the plain screen is 320 by 200), so a test that sizes the screen asks this, never
    # `Console.described(game_console)`, which is the plain console's.
    def self.described_console = Console.described(CONSOLE, variant: VARIANT)
    def described_game_console = Testing.described_console

    # A game that names no variant for the run's console is built as the run's, so a test written once is
    # played as each variant a run is started for. One that names its own keeps it, and so does a build
    # told one outright (`game.program(variant: :none)`).
    module BuiltAsRunVariant
      def variant_for(console) = super || (Testing.variant if console.to_sym == Testing.console)
    end
    Cartridge::Game.prepend(BuiltAsRunVariant)

    # One read of each game for all the Ractors of the run (Cartridge::SharedReads), its folder
    # removed as the run ends.
    Cartridge::SharedReads.remove_stale_folders
    Cartridge::Game.shared_reads = Cartridge::SharedReads.new
    ::Minitest.after_run { Cartridge::Game.shared_reads.remove }

    include SlicedTests # sliced_game and whole_game

    # A test class that includes Testing is given the declarations that name its slice
    # (SlicedTests).
    def self.included(test_class) = test_class.extend(SlicedTests::ClassMethods)

    # A test's program that names no console is laid out as the Advance while its block runs, which
    # is the screen those tests were written for, and is played as its run's console
    # (PlaysRunConsole). The library assumes none, so a game's build that names none stops and says
    # so; only a test suite has this. Laying such a test out as its run's console is the better
    # answer, and fails every test that names a place on the Advance's screen.
    module LaidOutForTheAdvance
      def console_description = console ? super : Console::ADVANCE
    end
    IR::Nodes::Program.prepend(LaidOutForTheAdvance)

    # The colour +color+ (a name, a hex string or a 15-bit number) looks like on this run's console,
    # which keeps fewer bits of each channel than a game names a colour in on some (the Genesis keeps
    # three of five): what a test compares a pixel of the picture to.
    def self.shown(color) = Console.described(CONSOLE).shown(Graphics::Color.resolve(color))
    def shown(color) = Testing.shown(color)

    # How many passes behind the game's numbers what the framework draws for it is — its sprites,
    # its tiled text, its scroll — read at a frame boundary on this run's console. One on the
    # Advance, which places them in the gap after the boundary from the pass before; none on the
    # Color, which places them before it from the pass just ended
    # (Console::Description#sprites_placed_before_wait). What the game draws itself is never behind.
    def framework_drawing_lag = Console.described(game_console).sprites_placed_before_wait ? 0 : 1

    # The emulator, if the game has it, loaded now rather than by the first test that wants it.
    # A suite may play its tests in Ractors, and loading it writes globals only the main Ractor
    # may touch (see Diagnostics::Emulator.load!). A game without it in its test group loses
    # only the tests that play the cartridge, which say so when they run. A check of one console
    # (ConsoleTally) loads it itself, to say in words why it cannot.
    Diagnostics::Emulator.available? unless ENV[Lowering::CHECKED_CONSOLE_SETTING]

    # The Super Nintendo's emulator as well, on the run that plays its cartridges, which plays its
    # tests in Ractors. Loaded by the first tests that want it, two starting together could find its
    # core's class made but its methods not yet given it (Diagnostics::Emulator.snes_loaded? asks
    # only for the class), and the second test's core then failed to open.
    Diagnostics::Emulator.load_snes! if Console::KITS[RUN.console].is_a?(Console::SNESKit)

    # DOS's emulator as well, on the run that plays its programs and on the Advance's run, whose
    # tests of the reader (test_verifier_on_each_console.rb) open every console's emulator. When
    # the gem's built extension is not where bundler finds it, loading falls back to adding the
    # checkout's lib to $LOAD_PATH, which Ruby 4.1 refuses a worker Ractor to touch. Loaded here, on
    # the main Ractor, a test only finds it loaded. A DOS emulator that cannot be built or loaded
    # is left for the tests that want it to report, so the rest of the suite still plays.
    if Console::KITS[RUN.console].is_a?(Console::DOSKit) || Console::KITS[RUN.console].is_a?(Console::AdvanceKit)
      begin
        Diagnostics::Emulator.load_dos!
      rescue LoadError
        nil
      end
    end

    # Standard output unbuffered, so a test in a Ractor can start a program. In Ruby 4.0, before
    # it starts one it flushes the process's standard output, and if words are waiting it takes the
    # lock of an object the main Ractor owns. When the main Ractor is writing the run's progress
    # at that moment, the test waits on a lock no thread of its own can release, and Ruby stops
    # it as a deadlock (or, now and then, the whole process crashes). With nothing ever left
    # waiting in the buffer, the flush has nothing to do and takes no lock. Building a game whose
    # art is read from a file starts ImageMagick, so this reaches far more tests than it sounds.
    $stdout.sync = true

    # Whether this run plays the game built for another machine (as C, as JavaScript, or as a Game
    # Boy Color cartridge) and checks it against the interpreter, rather than playing the
    # interpreter alone. Such a run has no Advance cartridge to check.
    def self.checked? = RUN.checked?

    # Whether this run plays the game as a computer builds it (as C, JavaScript or Ruby), where a
    # game is given the screen size it asks for (`screen :bitmap, size:`). A test builds the tree
    # such a build plays with `game.program(console: game_console, for_computer: computer_run?)`;
    # on the interpreter's run and a cartridge's it is the console's tree.
    def self.computer_run? = RUN.plays_any_console?
    def computer_run? = Testing.computer_run?

    # What plays a game in this run: the interpreter on the GBA lowering's run; on the native
    # lowering's the game built as C, driven through the same calls and checked against the
    # interpreter frame by frame (CheckedPlayer); and on the JavaScript lowering's the game built
    # as JavaScript, checked the same way (JSCheckedPlayer). +save+ is the save memory the game
    # starts with, as the interpreter takes it.
    def game_player(save: nil)
      player = Testing.player_class
      save ? player.new(save: save) : player.new
    end

    # +program+ as game_player plays it on this run: the same program, except on the Game Boy
    # Color's run, where a program that names no console is played as a Color program. A test
    # that asks a build check about the program it played asks it of this.
    def program_played(program)
      player = Testing.player_class
      player.respond_to?(:program_played) ? player.program_played(program) : program
    end

    # The class game_player makes one of, for this run (Lowering::Run#player).
    def self.player_class = RUN.player_class

    # Every cartridge the run builds is unmeasured, unless a test asks: a game's test helper calls
    # this once, before the tests start, so a helper calling `game.build_rom` skips the measuring
    # build (Cartridge::Game.unmeasured_builds). Given the run's +cache+ (a CartridgeCache), such a
    # build is read from it and kept there between runs. A call passing `profile: true` measures.
    #
    #   BUILDS = VBlank::Testing::CartridgeCache.new(".cache/builds")
    #   VBlank::Testing.build_unmeasured(cache: BUILDS)
    #
    # A game whose tests play slices names a cache of its own for the whole game's builds, so the
    # many small builds never push the few large ones out (CartridgeCache.whole):
    #
    #   VBlank::Testing.build_unmeasured(cache: BUILDS, whole_cache: VBlank::Testing::CartridgeCache.whole)
    def self.build_unmeasured(cache: nil, whole_cache: nil)
      Cartridge::Game.unmeasured_builds = Cartridge::Game::UnmeasuredBuilds.new(cache: cache, whole_cache: whole_cache)
    end

    # A test the native lowering cannot play yet skips itself on a native run, saying +why+
    # (skip_on_native) — and a checked run ends by counting its skips by reason, so these cannot
    # pile up unseen. On the GBA lowering's run it does nothing. There is one for every checked
    # run in Lowering::RUNS, by its name: skip_on_native, skip_on_js, skip_on_ruby, skip_on_gbc,
    # skip_on_snes. Each is written out as a plain method, not made from a block, so a test in a
    # Ractor can call it.
    Lowering::RUNS.select(&:checked?).each do |run|
      module_eval("def skip_on_#{run.name}(why) = skip_on_lowering(:#{run.name}, why)", __FILE__, __LINE__)
    end

    # The same, for the run of the lowering named +lowering+.
    # A name no lowering has is refused on every run, so a misspelt one cannot quietly never skip.
    def skip_on_lowering(lowering, why)
      run = Lowering.run_named(lowering)
      raise MissingFeature, "#{run.title} cannot play this yet: #{why}" if Testing.lowering == lowering
    end

    # A test of a game every console's cartridge build refuses until +part+ is made skips itself on every
    # run whose player is a cartridge, naming the part, while the work to make it is tracked. The
    # interpreter's run plays it, and so do the C, JavaScript and Ruby runs, whose builds play any
    # console. A test of one build's own output skips on that build's run alone (skip_on_lowering).
    def skip_on_cartridge_builds(part)
      run = Lowering.run_named(Testing.lowering)
      raise MissingFeature, "#{run.title} cannot play this yet: #{part}" if run.checked? && !run.plays_any_console?
    end

    # A test whose answers were written for the frame-counted sound the sound program replaced, and that
    # the Super Nintendo's own slice writes again from the program's clock, skips on every run whose
    # player is a build, naming +part+; the interpreter stays the answer key.
    def skip_on_every_build(part)
      raise MissingFeature, "#{Lowering.run_named(Testing.lowering).title} cannot play this yet: #{part}" if Testing.checked?
    end

    # A test of something a console's hardware cannot do has no skip: it lives in the folders of the
    # consoles that can (test/console/<console>/), and every run playing as a console refuses a game
    # that console's build refuses, before playing it (BuildChecks), so a game it cannot play never
    # passes there unseen.

    # This test cannot play on the machine running the suite, saying +why+: something that is not
    # installed, another operating system, a copy of a game's data it cannot ship. It says nothing
    # about a lowering, so it is no test in the wrong place (see SkipsByReason).
    def skip_for_machine(why) = raise(MachineSkip, why)

    # This test holds what the compiler builds with the shortcut +name+ on (RubyCompiler::Shortcuts): the variables a call keeps,
    # the width of a table, the rows of a pool. Where that shortcut is off (`rake test:compiler PLAIN=1`) it builds something else
    # by design, so the test is left out, saying +why+. A run with every shortcut on plays it.
    def skip_when_shortcut_is_off(name, why)
      skip_for_machine("the shortcut #{name} is off: #{why}") unless RubyCompiler::Shortcuts.default.enabled?(name)
    end

    # The player's copy of the original +game+ (an Original::Game) is made from, for a test that reads
    # it. A machine where nothing sets where one is stops the test (Original::NotSet), saying what to
    # set, and a copy that is named and wrong stops it too (Original::WrongCopy). Nothing skips: the
    # games' shared rule is that a suite without the copy stops, because a suite that skipped would
    # pass having checked nothing of the game.
    #
    # It is the one choice for every game, so no game makes its own.
    def original_copy(game) = game.copy

    # Every file of +facts+ (an Original::Facts) kept to its three rules: it is laid out as its tool
    # writes it, so nobody edited a value by hand; every key has a comment written above it; and
    # every measured fact has a value, a source and a test, a file under +root+ (the folder the
    # game's tests are named from) that is there.
    #
    # Facts a person writes (`Original::Facts.new(folder, written_by: :hand)`) are held to the rules
    # that fit them, told in full on Original::Facts: no layout, a comment directly above every
    # top-level key but `measured:`, and the same of every measured fact. Every mistake in every
    # file is named in the one failure, since a person mends them by hand.
    def assert_facts_kept(facts, root:)
      if facts.written_by_hand?
        mistakes = hand_written_facts_mistakes(facts, root)
        return assert mistakes.empty?, mistakes.join("\n")
      end

      facts.files.each do |file|
        name = File.basename(facts.path(file))
        assert facts.kept?(file), "#{name} is not laid out as its tool writes it. Run the tool again to write its values."
        assert_empty facts.uncommented(file), "#{name} has keys with no comment directly above them. Write a comment above each."
        facts.measured_entries(file).each do |path, entry|
          assert_equal %w[source test value], entry.is_a?(Hash) ? entry.keys.sort : [],
                       "#{name}'s measured #{path} must have a value, a source and a test."
          assert_path_exists File.join(root, entry.fetch("test")), "#{name}'s measured #{path} names a test that is not there."
        end
      end
    end

    # Each mistake in +facts+, files a person writes, as a sentence for that person: the file and
    # the key, what is wrong, then what to write. +root+ is the folder its tests are named from.
    def hand_written_facts_mistakes(facts, root)
      facts.files.flat_map do |file|
        name = File.basename(facts.path(file))
        uncommented = facts.uncommented(file).map do |key|
          "#{name}: #{key} has no comment directly above it. Write one there. Say what #{key} is and where in the original you read it."
        end
        uncommented + facts.measured_entries(file).filter_map do |path, entry|
          mistake = measured_entry_mistake(entry, root)
          "#{name}: measured #{path} #{mistake}" if mistake
        end
      end
    end

    # What is wrong with the measured +entry+, as the end of a sentence about it, or nil for an
    # entry that is a value, a source and a test under +root+ that is there. A source with nothing
    # written in it is no source.
    def measured_entry_mistake(entry, root)
      return "is not an entry. Give it a value, a source and a test." unless entry.is_a?(Hash)

      missing = Original::FactsFile::ENTRY_KEYS - entry.keys
      missing |= ["source"] if entry["source"].to_s.strip.empty?
      unknown = entry.keys - Original::FactsFile::ENTRY_KEYS
      return "has no #{missing.join(' and no ')}. Give it a value, a source and a test." if missing.any?
      return "has #{unknown.join(' and ')}, which an entry cannot have. Keep only its value, its source and its test." if unknown.any?
      return if File.exist?(File.join(root, entry.fetch("test").to_s))

      "names the test #{entry.fetch('test')}, and that file is not there. Write the path of the test that holds this fact, from #{root}."
    end

    # A test of an example +game+ (a VBlank.game) skips on a console the game does not name yet: it is
    # laid out for its own consoles, so there is nothing to play.
    def skip_unless_written_for(game)
      return if game.consoles.include?(Testing.console)

      raise MissingFeature, "#{Console.for(Testing.console).title} cannot play this yet: #{game.title} is not written for it"
    end

    # The two kinds of skip a run takes. The first: its lowering lacks the feature the test plays —
    # its build does not make it yet, or its hardware cannot. A checked player raises it for what
    # its lowering does not make or answer, and skip_on_<run> for what a test declares it cannot play.
    # The second is MachineSkip, below. Any other skip is a test in the wrong place, and fails
    # the run (SkipsByReason).
    #
    # It is a plain Minitest::Skip with a mark on it, not a kind of its own: minitest counts a
    # run's skips by the exact class of each, so one of its own would go uncounted. The mark is the
    # skip's own +skip_mark+, an instance variable, which Marshal carries from the process that
    # played the test to the one that reports it (Testing::Processes) and a Ractor's copy keeps.
    # A module extending the skip would not do: Ruby 4.1's copy between Ractors drops it.
    # `raise MissingFeature, "why"` raises one.
    module MissingFeature
      def self.exception(message) = Minitest::Skip.new(message).tap { |skip| skip.skip_mark = MissingFeature }

      # Whether +failure+ is one.
      def self.===(failure) = failure.is_a?(Minitest::Skip) && failure.skip_mark.equal?(MissingFeature)
    end

    # A test that `rake test:consoles` cannot check on the console it asks for (ConsolePlay), marked
    # as MissingFeature is. It is never counted as passed there.
    module NotCheckedOnConsole
      def self.exception(message) = Minitest::Skip.new(message).tap { |skip| skip.skip_mark = NotCheckedOnConsole }

      # Whether +failure+ is one.
      def self.===(failure) = failure.is_a?(Minitest::Skip) && failure.skip_mark.equal?(NotCheckedOnConsole)
    end

    # A test with a picture that no person has approved yet (PlayPictures), marked as
    # MissingFeature is. Such a skip does not fail a run, and the run ends by reporting the
    # pictures that wait (PicturesWaiting).
    module WaitingForPerson
      def self.exception(message) = Minitest::Skip.new(message).tap { |skip| skip.skip_mark = WaitingForPerson }

      # Whether +failure+ is one.
      def self.===(failure) = failure.is_a?(Minitest::Skip) && failure.skip_mark.equal?(WaitingForPerson)
    end

    # What this machine lacks, marked as MissingFeature is. `skip_for_machine "why"` raises one.
    module MachineSkip
      def self.exception(message) = Minitest::Skip.new(message).tap { |skip| skip.skip_mark = MachineSkip }

      # Whether +failure+ is one.
      def self.===(failure) = failure.is_a?(Minitest::Skip) && failure.skip_mark.equal?(MachineSkip)
    end
  end
end

require_relative "testing/skips_by_reason"
require_relative "testing/pictures_waiting"

# On a CI machine, whose log shows a line only once it ends, a line every hundred tests.
require_relative "testing/progress_lines"
if ENV["CI"]
  module Minitest
    def self.plugin_progress_lines_init(options) = reporter << VBlank::Testing::ProgressLines.for_run(options)
  end
  Minitest.extensions << "progress_lines"
end

# FAIL_FAST=1 and RESUME=1: a run keeps a record of what passed, and leaves that out when it picks up.
# Ahead of the stop below, since FailFast can end the process and the failure must be in the record.
require_relative "testing/run_progress"
if (run_record = ENV.delete(VBlank::Testing::Lowering::RECORD_SETTING))
  VBlank::Testing::RunProgress.leave_out_passed_tests(run_record)
  module Minitest
    def self.plugin_run_record_init(options)
      reporter << VBlank::Testing::RunProgress::Recorder.new(VBlank::Testing::RunProgress.record, options[:seed])
    end
  end
  Minitest.extensions << "run_record"
end

# `rake test:consoles`: every `play` is checked on one console's cartridge, and counted.
require_relative "testing/console_tally" if ENV[VBlank::Testing::Lowering::CHECKED_CONSOLE_SETTING]

# FAIL_FAST=1: stop at the first failing test.
require_relative "testing/fail_fast"
# Taken out of the environment as it is read: it is for this process, and a test that starts a run
# of its own, to watch that run fail, must not stop at the failure it is there to see.
if ENV.delete(VBlank::Testing::Lowering::STOPS_AT_FAILURE_SETTING)
  module Minitest
    def self.plugin_fail_fast_init(options)
      children = defined?(VBlank::Testing::Processes) ? VBlank::Testing::Processes.running : nil
      stop = children ? -> { children.stop_handing_out } : -> { exit!(1) }
      reporter << VBlank::Testing::FailFast.new(options[:io], stop: stop)
    end
  end
  Minitest.extensions << "fail_fast"
end

module Minitest
  class Skip
    # Which kind of skip this is, Testing::MissingFeature, Testing::MachineSkip or
    # Testing::WaitingForPerson; nil for any other. An instance variable, because it must
    # outlive the copy a Ractor makes.
    attr_accessor :skip_mark

    # The pictures a Testing::WaitingForPerson skip waits for, as "gba/title".
    attr_accessor :waiting_pictures

    # The project's folder that such a skip's pictures are approved in, where the command run
    # from the tests' folder would not find it; else nil.
    attr_accessor :approve_folder
  end
end

module VBlank
  module Testing
    # Loads every console's and computer's build, with each console's test player. A run in Ractors
    # wants them all on the main Ractor before a test starts, since a Ractor cannot load one.
    def self.load_every_build
      VBlank::IR::Autoloads.load_all
      VBlank::Console.kits.each { CartridgeCheckedPlayer.for(_1.name) }
    end
  end
end

module Minitest
  # minitest reads the test options after this file has loaded, so it can run in Ractors where
  # RACTOR_RUN is false: with an abbreviated --rac, a --ractor after a --no-ractor, or MT_RACTOR
  # set since. It runs each extension's init after the options are read and before the first test,
  # on the main Ractor, so minitest-ractor's plugin is asked there whether it takes the run.
  def self.plugin_vblank_builds_init(options)
    return unless defined?(::Minitest::Ractor::Plugin)

    plugin = ::Minitest::Ractor::Plugin
    taken = !plugin.declined?(options) && plugin.asked_for?(options, ENV)
    VBlank::Testing.load_every_build if taken
  end
end
Minitest.extensions << "vblank_builds"

# A run known to be in Ractors as this file loads has every build from here, for a test file that
# starts a Ractor as it loads. Any other run loads each build when it is first named.
VBlank::Testing.load_every_build if VBlank::Testing::RACTOR_RUN

# Must run after the files above, which define constants of their own, and before any Ractor starts: see RUBY_BEFORE_4_1's file.
VBlank.share_frozen_constants_before_4_1
