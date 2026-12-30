# frozen_string_literal: true

# Coverage measurement is opt-in (COVERAGE=1 rake test) — a plain run pays nothing for it.
# A run in several processes (Testing::Processes) has each start SimpleCov under a name of its own, and the parent's
# report merges what they stored.
if ENV["COVERAGE"] == "1"
  require "simplecov"
  require_relative "support/coverage"

  SimpleCov.start(&Coverage::FILTERS)
  # A child process of a run stores its result and leaves the report to the parent, which merges them at its exit.
  SimpleCov.at_exit { SimpleCov.result } if defined?(VBlank::Testing::Processes) && VBlank::Testing::Processes::CHILD_PROCESS
end

# The library's test helper, the one a game's own suite requires: minitest, the library, and
# which lowering this run tests. This suite uses it as a game does, so the two cannot drift.
require_relative "../lib/vblank/testing"
require_relative "../lib/vblank/testing/in_ractors"
require "support/suites"
require "support/shareable_constants"
require "tmpdir"
require "fileutils"

# Every constant a file here declares from now on is frozen all the way down as it is declared:
# in a module of fixtures several test files share, a class of helpers or at the top of a file, as
# well as in a test class (Minitest::Test below).
VBlank::Testing::InRactors.share_constants_declared_in(__dir__)
# VBlank's own tests build each game from nothing, with no kept reading (RubyCompiler::KnownSeed)
# and no child process for each console (Cartridge::ForkedBuilds), so a test that counts the rounds
# of a build counts them all and none writes to the user's cache folder. The tests of those two turn
# them on for the one build they check.
ENV["VBLANK_PARALLEL"] ||= "0"

# A person's cache settings (Cartridge::KeptFolder) never change what a test finds, or send
# a test to the person's own folders. The one kept for written games is set just below.
ENV.keys.grep(/\AVBLANK_CACHE_/).each { |name| ENV.delete(name) }

# A fault inside the printer of a refusal's fix is re-raised in VBlank's own tests so it is seen;
# in a game's build it gives way to the refusal (RubyCompiler::RefusalRewrite.safe_fix_words).
ENV["VBLANK_RAISE_REFUSAL_FIXES"] ||= "1"

# A DOS drive is kept in a cache folder between runs (RubyDOSEmulator::DriveCache). The tests
# keep theirs in a folder of their own, shared by the processes of a run and removed by the one
# that made it, never in the user's cache.
unless ENV.key?("RUBY_DOS_EMULATOR_CACHE")
  ENV["RUBY_DOS_EMULATOR_CACHE"] = Dir.mktmpdir("vblank-dos-drives")
  tests_cache_made_by = Process.pid
  at_exit { FileUtils.rm_rf(ENV.fetch("RUBY_DOS_EMULATOR_CACHE")) if Process.pid == tests_cache_made_by }
end

# Several of VBlank's own tests watch an unpacking routine run, so none keeps packs unless the game names a folder
# (Original::PackCache.default_folder).
ENV["VBLANK_PACK_CACHE"] ||= "0"

# Every `vblank run` a test starts keeps the games it writes out in a folder of the run's own
# (Live::WrittenGames), never the person's, and the folder goes when the run ends. A test that
# needs a folder of its own names one in the command's environment.
#
# Must be taken away by a finalizer, not an at_exit hook: minitest runs the tests from an at_exit
# hook, and a hook registered after it runs first (Diagnostics::Verifier::SAVE_DIR says more).
unless ENV.key?("VBLANK_CACHE_WRITTEN_GAMES_PATH")
  WRITTEN_GAMES_OF_THE_RUN = Dir.mktmpdir("vblank-written-games-").freeze
  ENV["VBLANK_CACHE_WRITTEN_GAMES_PATH"] = WRITTEN_GAMES_OF_THE_RUN
  WRITTEN_GAMES_KEEPER = Object.new.tap do |keeper|
    ObjectSpace.define_finalizer(keeper, ->(_) { FileUtils.remove_entry(WRITTEN_GAMES_OF_THE_RUN, true) })
  end.freeze
end

# The one require a test file needs. It pulls in minitest and the library, and
# hands every test the names and helpers that nearly all of them want, so a test
# file can open with the thing it is actually testing.
#
# The short names below. A test says `Builder.new` and `Color.resolve(:red)`
# rather than spelling out VBlank::… every time. They used to be re-declared at
# the top of all 93 test files, which meant renaming one of them touched every
# file; now they live here.
#
# A file that wants a name for something else of its own just declares it — a
# constant in the file wins over one from here (test_cost_printer.rb points
# `Color` at the printer's palette that way).
module SharedConstants
  Reference = VBlank::IR::Backends::Reference # the oracle: runs a program in-process
  SaveImage = VBlank::IR::SaveImage           # a cartridge's save memory, which outlives a run
  GBA = VBlank::IR::Backends::GBA             # the lowering: turns a program into a ROM
  Builder = VBlank::Builder                   # the DSL surface
  Color = VBlank::Graphics::Color
  ROM = VBlank::Cartridge::ROM

  # A solid 8x8 tile of one color — the piece of art a tiled test needs before it can say
  # anything about scrolling, layers, collision or sprites. Twenty-six files had written it
  # out for themselves, under five different names and in two spellings that differed by a
  # trailing newline, so a test reading two of them was comparing things that were not quite
  # the same. It is here once now.
  #
  # Shareable, like everything else here: a test may run in a Ractor, and a worker can read a
  # constant only when nothing in it can change. See test/all/vblank/test_ractor_safety.rb.
  SOLID_TILE = Ractor.make_shareable((["########"] * 8).join("\n"))
end

# Every IR node class by its bare name, so a test that builds a tree by hand says
# `Case.new(clauses: ...)` rather than spelling out the namespace each time.
#
# OPT-IN, like the other narrower helpers: there are eighty-odd of these and some of the
# names are ones a test may want for something else (Table, Sample, Screen). A file that
# builds nodes directly includes it; everything else never sees them.
module NodeTypes
  VBlank::IR::Nodes.constants.each do |name|
    const_set(name, VBlank::IR::Nodes.const_get(name))
  end
end

# Two IR trees of the same shape. A node is equal only to itself, so a test that builds the
# tree it expects compares contents by asking for it; the diff on failure is the two trees
# as nested hashes.
module TreeAssertions
  def assert_same_shape(expected, actual, message = nil)
    assert_equal expected.to_h, actual.to_h, message
  end
end

# Shared helpers for tests that exercise the emulator in-process. The emulator backend
# (ruby-gba-emulator, a headless libmgba probe) is reached through VBlank::Diagnostics::Emulator — the one
# seam — so nothing here names it directly.
#
# Include this in a test class instead of copy-pasting begin/require/rescue
# blocks or per-test availability guards.
module EmulatorSupport
  # Whether the in-process emulator core can be loaded — for the standalone
  # debug scripts that degrade gracefully. Suite tests use #require_emulator!,
  # which fails loud, since the emulator is required, not optional.
  def self.gem_available?
    VBlank::Diagnostics::Emulator.available?
  end

  # Ensure the emulator is available, failing loudly if it isn't. It is required to verify
  # ROMs, so a missing build is a real error, not a reason to silently skip and pass with the
  # coverage gutted. `rake test` builds it first; run `rake test:emulator` to build it by hand.
  #
  # A test that reaches for the emulator this way reads the Game Boy Advance's cartridge, which is
  # the GBA lowering's output, so it lives in test/lowering/gba/ and no other run loads it.
  # Reached on another run, it is a test in the wrong folder, and it fails saying so. (A native
  # run does use the emulator for one thing — as the answer key for the desktop build's sound —
  # and asks it directly, not through here: see test/sound_comparison.rb.)
  def require_emulator!
    if VBlank::Testing.checked?
      flunk "this test reads the Game Boy Advance's cartridge on the #{VBlank::Testing::RUN.title} run. To fix " \
            "this, move it to test/lowering/gba/, which only the GBA lowering's run loads."
    end

    VBlank::Diagnostics::Emulator.load!
  end

  # Lower an IR program to a finished ROM, the way the emulator tests need it — a
  # convenience over repeating ROM.assemble(GBA.new.lower(prog), title:, code:,
  # maker:) in every test. The header fields don't affect rendering, so they
  # default; pass +name+ just to label the ROM.
  #
  # The ROM carries its build record, so a test can ask the running cartridge about what the
  # build decided — what it is playing (Verifier#voices), where its variables are — without
  # holding on to the backend that lowered it.
  def assemble_rom(program, name: "TEST")
    VBlank::Cartridge::AdvanceBuild.cartridge_for(program, title: name)
  end

  # The processor cycles one frame of +rom+ takes, once the game is under way.
  def frame_cycles(rom)
    require_emulator!
    Dir.mktmpdir do |dir|
      path = File.join(dir, "frame_cycles.gba")
      rom.write(path)
      probe = VBlank::Diagnostics::Emulator.probe(path)
      begin
        cost = probe.frame_cost(settle: 10, keys: nil)
        [cost.busy_cycles, cost.active_cycles].max
      ensure
        probe.close
      end
    end
  end

  # Load +rom+ into the emulator and run it headless for +frames+ frames,
  # asserting it loads and runs without raising. Fails loudly if the emulator isn't
  # built (it's required). Returns a VBlank::Diagnostics::Verifier so callers can make pixel
  # assertions on the rendered frame:
  #
  #   v = assert_emulator_loads_rom(rom, frames: 30)
  #   assert v.red?(120, 80)
  def assert_emulator_loads_rom(rom, frames: 10, **opts)
    require_emulator!
    verifier = VBlank::Diagnostics::Verifier.new(rom, frames: frames, **opts)
    verifier.pixel(0, 0) # force the emulator to load the ROM and run the frames
    verifier
  rescue StandardError => e
    flunk "the emulator failed to load/run ROM after #{frames} frames: #{e.class}: #{e.message}"
  end
end

# Hand the above to every test, without each one asking.
#
# Reopening Minitest::Test is how a Minitest suite does what RSpec spells
# `config.include` — every test class already inherits from it, so a module
# included here reaches all of them. Ruby looks a constant up through the
# ancestors of the class it is used in, so `Reference` and `Color` resolve inside
# any test with nothing declared in the file.
#
# It is a monkey-patch of somebody else's class, which is worth knowing. The
# alternatives are a base class every test has to remember to inherit from, or
# the per-file boilerplate this replaces. RSpec effectively does this too.
#
# Deliberately only the two that nearly every file wants. Narrower helpers stay
# opt-in — a file that needs `Differential` or `CostArith` includes it — so those
# names appear only where they are used and cannot collide across the suite.
# Each test starts with no game on its thread: a builder an earlier test made by hand (`Builder.new`)
# stays the thread's game after that test, and a worker plays many tests on one thread, so a part
# the next test makes would be taken for one of that game's.
module NoStandingBuilder
  def before_setup
    VBlank::Builder::Session.end_standing
    super
  end
end

class Minitest::Test # rubocop:disable Style/ClassAndModuleChildren
  include NoStandingBuilder
  include SharedConstants
  include EmulatorSupport
  include TreeAssertions
  include VBlank::Testing # game_player, skip_on_native and CheckedPlayer, as a game's suite has them

  # Every test in the pool and every fixture in a constant frozen all the way down: the same line a
  # game's test helper has (Testing::InRactors says why each is what it is). A file whose tests
  # change the whole process on purpose says minitest-ractor's `runs_on_the_main_ractor!`. Anything
  # that refuses to freeze is named by test/all/vblank/test_ractor_safety.rb rather than passing
  # quietly.
  include VBlank::Testing::InRactors
end
