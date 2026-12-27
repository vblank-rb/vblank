# frozen_string_literal: true

require "test_helper"
require "ractor_workers"
require "support/shareable_constants"
require "fixtures/compiled_split_game"
require "fixtures/compiled_relative_game"
require "fixtures/compiled_front_door_game"
require "tmpdir"
require "fileutils"

# Games split into files that load each other, written to a folder outside the library's tests,
# whose own files are not read as a game's.
module SplitGameFiles
  FOLDER = File.realpath(Dir.mktmpdir("split_game"))
  OWNER = Process.pid
  Minitest.after_run { FileUtils.rm_rf(FOLDER) if Process.pid == OWNER }

  def self.write(name, text)
    path = File.join(FOLDER, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, text)
    path
  end

  # The text of a file whose module +mod+ has a game in it: +body+ runs in setup and +pass+ on each
  # pass, with `m` for what it works out. +above+ is the top of the file.
  def self.game(mod, above: "", body: "", pass: "wait_vblank")
    <<~RUBY
      #{above}
      module #{mod}
        def self.game
          VBlank.game("SPLIT", consoles: %i[gba gbc snes genesis ps1 dos]) do
            m = 0
            #{body}
            game_loop { #{pass} }
          end
        end
      end
    RUBY
  end

  def self.seeder(mod, call: "Random.srand(5)") = "module #{mod}\n  def self.seed = #{call}\nend\n"
end

SplitGameFiles.write("seeded/parts/seeder.rb", SplitGameFiles.seeder("SplitSeeder"))
require SplitGameFiles.write("seeded/game.rb", SplitGameFiles.game("SplitSeededGame", above: "require_relative 'parts/seeder'",
                                                                                      body: "SplitSeeder.seed"))

# A front door two folders above the files of the game.
SplitGameFiles.write("up/lib/shooter/seeder.rb", SplitGameFiles.seeder("SplitUpSeeder", call: "Kernel.srand(5)"))
SplitGameFiles.write("up/lib/shooter/declared.rb", SplitGameFiles.game("SplitUpGame", body: "SplitUpSeeder.seed"))
require SplitGameFiles.write("up/main.rb", "require_relative 'lib/shooter/seeder'\nrequire_relative 'lib/shooter/declared'\n")

# A front door that works out the names of the parts it loads.
SplitGameFiles.write("named/parts/seeder.rb", SplitGameFiles.seeder("SplitNamedSeeder"))
SplitGameFiles.write("named/declared.rb", SplitGameFiles.game("SplitNamedGame", body: "SplitNamedSeeder.seed"))
require SplitGameFiles.write("named/main.rb", "Dir[File.join(__dir__, 'parts', '*.rb')].sort.each { |part| require part }\n" \
                                              "require_relative 'declared'\n")

# Parts in a folder beside the game's, loaded by their worked-out names.
SplitGameFiles.write("shared/parts/seeder.rb", SplitGameFiles.seeder("SplitSharedSeeder"))
SplitGameFiles.write("shared/all.rb", "Dir[File.join(__dir__, 'parts', '*.rb')].each { |part| require part }\n")
require SplitGameFiles.write("shared_port/game.rb", SplitGameFiles.game("SplitSharedGame", above: "require_relative '../shared/all'",
                                                                                           body: "SplitSharedSeeder.seed"))

# Parts Ruby loads without listing them, or only when setup asks for them.
SplitGameFiles.write("loaded/seeder.rb", SplitGameFiles.seeder("SplitLoadedSeeder"))
require SplitGameFiles.write("loaded/game.rb", SplitGameFiles.game("SplitLoadedGame", above: "load File.join(__dir__, 'seeder.rb')",
                                                                                      body: "SplitLoadedSeeder.seed"))
SplitGameFiles.write("autoloaded/seeder.rb", SplitGameFiles.seeder("SplitAutoSeeder"))
require SplitGameFiles.write("autoloaded/game.rb",
                             SplitGameFiles.game("SplitAutoGame", above: "autoload :SplitAutoSeeder, File.join(__dir__, 'seeder.rb')",
                                                                  body: "SplitAutoSeeder.seed"))

# A part required by another letter case than its file has, where the file system allows it.
SplitGameFiles.write("cased/Seeder.rb", SplitGameFiles.seeder("SplitCasedSeeder"))
if File.file?(File.join(SplitGameFiles::FOLDER, "cased/seeder.rb"))
  SplitGameFiles.write("cased/declared.rb", SplitGameFiles.game("SplitCasedGame", body: "SplitCasedSeeder.seed"))
  require SplitGameFiles.write("cased/main.rb", "require_relative 'seeder'\nrequire_relative 'declared'\n")
end

# The `srand` is in the file of the game's block.
require SplitGameFiles.write("own/game.rb", SplitGameFiles.game("SplitOwnGame", above: SplitGameFiles.seeder("SplitOwnSeeder"),
                                                                                body: "SplitOwnSeeder.seed"))

# A part kept in another folder than the game's, and brought in two times.
SplitGameFiles.write("twice/elsewhere/tally.rb", <<~RUBY)
  class SplitTally
    game_variables :count

    attr_reader :count

    def initialize
      @count = 0
    end

    def step(by)
      @count += by
    end
  end
RUBY
require SplitGameFiles.write("twice/port/game.rb",
                             SplitGameFiles.game("SplitTwiceGame", above: "require_relative '../elsewhere/tally'\n" * 2,
                                                                   body: "tally = SplitTally.new",
                                                                   pass: "tally.step(5); m = tally.count"))

# Two games one file loads. Only the second has a part with a class variable.
SplitGameFiles.write("pair/counter.rb", <<~RUBY)
  module SplitPairCounter
    @@seen = 0

    def self.seen = @@seen
  end
RUBY
SplitGameFiles.write("pair/plain.rb", SplitGameFiles.game("SplitPlainGame"))
SplitGameFiles.write("pair/counting.rb", SplitGameFiles.game("SplitCountingGame", above: "require_relative 'counter'",
                                                                                 pass: "m = SplitPairCounter.seen"))
require SplitGameFiles.write("pair/all.rb", "require_relative 'plain'\nrequire_relative 'counting'\n")

# A part with a class variable setup reads, and one each the game reads, writes and takes apart as
# it plays.
SplitGameFiles.write("counted/parts/counter.rb", <<~RUBY)
  module SplitCounter
    @@limit = 7

    def self.limit = @@limit
    def self.bump = @@limit += 1
    def self.both = ((@@limit, other = 1, 2))
  end
RUBY
require SplitGameFiles.write("counted/game.rb", <<~RUBY)
  require_relative "parts/counter"

  module SplitCountedGame
    def self.in_setup
      VBlank.game("COUNTED", consoles: %i[gba gbc snes genesis ps1 dos]) do
        m = 0
        limit = SplitCounter.limit
        game_loop { m = limit }
      end
    end

    def self.read = passing { SplitCounter.limit }
    def self.write = passing { SplitCounter.bump }
    def self.taken_apart = passing { SplitCounter.both }

    def self.passing(&work)
      VBlank.game("COUNTED", consoles: %i[gba]) do
        game_loop { instance_exec(&work) }
      end
    end
  end
RUBY

# Scenes of a part whose setup uses class variables, in a game that starts them over.
SplitGameFiles.write("restart/scenes.rb", <<~RUBY)
  module SplitShared
    @@seen = 3
    @@count = 0
    @@last = 0
    def self.seen = @@seen
    def self.bump = (@@count += 1)
    def self.mark = (@@last = 5)
  end

  class SplitScene < VBlank::Scene
    def update = @n += 1
  end

  class SplitReadingScene < SplitScene
    def initialize = @n = SplitShared.seen
  end

  class SplitCountingScene < SplitScene
    @@made = 0
    def initialize
      @@made += 1
      @n = @@made
    end
  end

  class SplitBumpingScene < SplitScene
    def initialize = @n = SplitShared.bump
  end

  class SplitMarkingScene < SplitScene
    def initialize
      SplitShared.mark
      @n = 1
    end
  end

  # A class whose class variable each way of calling it adds to.
  class SplitIds
    @@n = 0
    def next_id = @@n += 1
    def self.up = @@n += 1
    IDS = new
  end

  class SplitSubIds < SplitIds; end

  # A class whose class variable its superclass's took over, which Ruby raises on a read of.
  class SplitAbove; end
  class SplitBelow < SplitAbove; end
  SplitBelow.class_variable_set(:@@over, 1)
  SplitAbove.class_variable_set(:@@over, 2)

  class SplitLocalIdsScene < SplitScene
    def initialize
      ids = SplitIds.new
      @n = ids.next_id
    end
  end

  class SplitGivenIdsScene < SplitScene
    def initialize(ids) = @n = ids.next_id
  end

  class SplitMethodIdsScene < SplitScene
    def initialize = @n = SplitIds.method(:up).call
  end

  class SplitConstantIdsScene < SplitScene
    def initialize = @n = SplitIds::IDS.next_id
  end

  class SplitNewIdsScene < SplitScene
    def initialize = @n = SplitIds.new.next_id
  end

  class SplitHeldIdsScene < SplitScene
    def initialize
      @s = SplitIds.new
      @n = @s.next_id
    end
  end

  class SplitAliasedIdsScene < SplitScene
    def initialize
      s = SplitIds
      @n = s.up
    end
  end

  class SplitSentIdsScene < SplitScene
    def initialize = @n = SplitIds.public_send(:up)
  end

  class SplitSetIdsScene < SplitScene
    def initialize
      SplitIds.class_variable_set(:@@n, SplitIds.class_variable_get(:@@n) + 1)
      @n = 1
    end
  end

  class SplitSubclassIdsScene < SplitScene
    def initialize = @n = SplitSubIds.up
  end
RUBY
require SplitGameFiles.write("restart/game.rb", <<~RUBY)
  require_relative "scenes"

  module SplitRestartGame
    def self.game(kind)
      VBlank.game("RESTART", consoles: %i[gba]) do
        k = 0
        part :play
        given = kind == SplitGivenIdsScene ? [SplitIds.new] : []
        owner = scene kind, *given
        game_loop do
          k += 1
          owner.update
          start_over :play if k == 4
        end
      end
    end
  end
RUBY

# A part with a `srand` that a second game's file loads after a first game has.
SplitGameFiles.write("again/seeder.rb", SplitGameFiles.seeder("SplitAgainSeeder"))
require SplitGameFiles.write("again/first.rb", SplitGameFiles.game("SplitAgainFirstGame", above: "require_relative 'seeder'"))
require SplitGameFiles.write("again/second.rb", SplitGameFiles.game("SplitAgainSecondGame", above: "require_relative 'seeder'",
                                                                                            body: "SplitAgainSeeder.seed"))

# A part with a class no line of setup reaches: it has a `name` of its own, and a class variable.
SplitGameFiles.write("own_name/part.rb", "class SplitOwnName\n  @@hits = 0\n  def self.name(id) = id\nend\n")
require SplitGameFiles.write("own_name/game.rb", SplitGameFiles.game("SplitOwnNameGame", above: "require_relative 'part'"))

# A gem's file that a game's file loads.
SplitGameFiles.write("gemmed/vendor/gems/thing.rb", "module SplitThing\nend\n")
require SplitGameFiles.write("gemmed/game.rb", SplitGameFiles.game("SplitGemmedGame", above: "require_relative 'vendor/gems/thing'"))

# A test of the game, beside it, with a class variable of its own.
require SplitGameFiles.write("tested/game.rb", SplitGameFiles.game("SplitTestedGame"))
require SplitGameFiles.write("tested/test_game.rb", "require_relative 'game'\nclass SplitTestedGameTest\n  @@played = nil\nend\n")

# A part whose verb writes a local of the game block by its name.
SplitGameFiles.write("dice/dice.rb", "module SplitDice\n  def self.roll(game) = game.roll(:hearts, 9..9)\nend\n")
SplitGameFiles.write("dice_loaded/dice.rb", "module SplitLoadedDice\n  def self.roll(game) = game.roll(:hearts, 9..9)\nend\n")
require SplitGameFiles.write("dice/game.rb", SplitGameFiles.game("SplitDiceGame", above: "require_relative 'dice'",
                                                                                  body: "hearts = 1\nSplitDice.roll(self)",
                                                                                  pass: "m = hearts"))
require SplitGameFiles.write("dice_loaded/game.rb",
                             SplitGameFiles.game("SplitLoadedDiceGame", above: "load File.join(__dir__, 'dice.rb')",
                                                                        body: "hearts = 1\nSplitLoadedDice.roll(self)",
                                                                        pass: "m = hearts"))

# A game split into files does what Ruby does, or is refused in words.
class TestSplitGame < Minitest::Test
  # The files are written and loaded once for the process, and one test starts a Ractor of its own.
  runs_on_the_main_ractor!

  include RactorWorkers

  def test_a_part_the_game_s_file_loads_above_the_game_plays
    played = game_player.run(CompiledSplitGame.game.program(console: game_console), frames: 3)

    assert_equal 6, played[:m]
  end

  def test_a_part_with_game_variables_loaded_above_the_game_plays
    played = game_player.run(CompiledRelativeGame.game.program(console: game_console), frames: 3)

    assert_equal 9, played[:m]
  end

  def test_a_part_a_front_door_loads_before_the_file_declaring_the_game_plays
    played = game_player.run(CompiledFrontDoorGame.game.program(console: game_console), frames: 3)

    assert_equal 12, played[:m]
  end

  def test_a_part_from_another_folder_loaded_two_times_plays
    played = game_player.run(SplitTwiceGame.game.program(console: game_console), frames: 3)

    assert_equal 15, played[:m]
  end

  def test_srand_in_a_required_part_is_refused_naming_the_line
    assert_match(/seeder\.rb:2: `Random\.srand`/, refusal_of(SplitSeededGame))
  end

  def test_srand_under_a_front_door_two_folders_up_is_refused
    assert_match(/seeder\.rb:2: `Kernel\.srand`/, refusal_of(SplitUpGame))
  end

  def test_srand_under_a_front_door_that_works_out_the_names_is_refused
    assert_match(/seeder\.rb:2: `Random\.srand`/, refusal_of(SplitNamedGame))
  end

  def test_srand_in_a_folder_beside_the_game_is_refused
    assert_match(/seeder\.rb:2: `Random\.srand`/, refusal_of(SplitSharedGame))
  end

  def test_srand_in_a_file_given_to_load_is_refused
    assert_match(/seeder\.rb:2: `Random\.srand`/, refusal_of(SplitLoadedGame))
  end

  def test_srand_in_a_file_ruby_autoloads_in_setup_is_refused
    assert_match(/seeder\.rb:2: `Random\.srand`/, refusal_of(SplitAutoGame))
  end

  def test_srand_in_a_part_required_in_another_letter_case_is_refused
    skip_for_machine "needs a file system that reads a name in any letter case" unless defined?(SplitCasedGame)

    assert_match(/seeder\.rb:2: `Random\.srand`/i, refusal_of(SplitCasedGame))
  end

  def test_srand_in_the_block_s_file_is_refused_when_another_ractor_builds_the_game
    refusal = refusal_in_another_ractor { SplitOwnGame.game }

    assert_match(/game\.rb:2: `Random\.srand`/, refusal)
  end

  def test_a_class_variable_setup_reads_in_a_part_gives_ruby_s_answer
    played = game_player.run(SplitCountedGame.in_setup.program(console: game_console), frames: 3)

    assert_equal 7, played[:m]
  end

  def test_a_class_variable_the_game_reads_as_it_plays_is_refused_naming_it_and_the_line
    refusal = assert_raises(VBlank::BuildError) { SplitCountedGame.read.program(console: :gba) }

    assert_match(/counter\.rb:4: A class variable \(`@@limit`\) cannot run on the console/, refusal.message)
    assert_match(/use a constant for data that does not change/, refusal.message)
  end

  def test_a_class_variable_the_game_writes_as_it_plays_is_refused
    refusal = assert_raises(VBlank::BuildError) { SplitCountedGame.write.program(console: :gba) }

    assert_match(/counter\.rb:5: A class variable \(`@@limit`\)/, refusal.message)
  end

  def test_a_class_variable_taken_apart_into_as_the_game_plays_is_refused
    refusal = assert_raises(VBlank::BuildError) { SplitCountedGame.taken_apart.program(console: :gba) }

    assert_match(/counter\.rb:6: A class variable \(`@@limit`\)/, refusal.message)
  end

  def test_a_class_variable_the_game_reads_is_refused_when_another_ractor_builds_it
    refusal = refusal_in_another_ractor { SplitCountedGame.read }

    assert_match(/counter\.rb:4: A class variable/, refusal)
  end

  def test_a_game_is_not_refused_for_the_class_variable_of_another_game_one_file_loads_with_it
    assert SplitPlainGame.game.program(console: :gba)
    assert_match(/counter\.rb:4: A class variable/, refusal_of(SplitCountingGame))
  end

  def test_a_game_is_not_refused_for_the_class_variable_of_a_test_beside_it
    assert SplitTestedGame.game.program(console: :gba)
  end

  def test_a_class_with_a_name_of_its_own_beside_a_class_variable_builds
    assert SplitOwnNameGame.game.program(console: :gba)
  end

  def test_a_scene_started_over_whose_setup_reads_a_class_variable_of_a_part_is_refused
    assert_match(/`start_over` in a game where SplitReadingScene's setup reads `@@seen`/, restart_refusal(:SplitReadingScene))
  end

  def test_a_scene_started_over_whose_setup_adds_to_a_class_variable_is_refused
    assert_match(/SplitCountingScene's setup reads `@@made`/, restart_refusal(:SplitCountingScene))
  end

  def test_a_scene_started_over_whose_setup_calls_a_method_that_adds_to_a_class_variable_is_refused
    assert_match(/SplitBumpingScene's setup reads `@@count`/, restart_refusal(:SplitBumpingScene))
  end

  # A write is a change outside the scene, as a write of a class's `@` variable is.
  def test_a_scene_started_over_whose_setup_writes_a_class_variable_is_refused
    assert_match(/SplitMarkingScene changes `SplitShared\.@@last` outside the scene/, restart_refusal(:SplitMarkingScene))
  end

  # Ruby adds to the class variable again each time the scene is made, however the scene reaches it.
  def test_a_scene_started_over_that_adds_to_a_class_variable_through_an_object_or_a_call_is_refused
    %i[SplitLocalIdsScene SplitGivenIdsScene SplitMethodIdsScene SplitConstantIdsScene SplitNewIdsScene
       SplitHeldIdsScene SplitAliasedIdsScene SplitSentIdsScene SplitSetIdsScene SplitSubclassIdsScene].each do |scene|
      assert_match(/#{scene} changes `SplitIds\.@@n` outside the scene/, restart_refusal(scene), scene.to_s)
    end
  end

  def test_srand_in_a_part_an_earlier_game_loaded_first_is_refused
    assert SplitAgainFirstGame.game.program(console: :gba)

    assert_match(/seeder\.rb:2: `Random\.srand`/, refusal_of(SplitAgainSecondGame))
  end

  def test_ruby_s_a_gem_s_and_vblank_s_own_files_are_never_the_game_s
    ShareableConstants.require_file(VBlank.root.join("examples/breakout").to_s)
    files = VBlank::RubyCompiler::GameFiles.code_of_game(File.join(SplitGameFiles::FOLDER, "gemmed/game.rb"))

    assert_includes files, VBlank.root.join("examples/breakout.rb").to_s
    assert_empty files.grep(%r{/gems/|/lib/vblank|/lib/ruby/})
  end

  def test_a_part_saved_again_is_read_again
    part = SplitGameFiles.write("saved/part.rb", "module SplitSavedPart\nend\n")
    refute VBlank::RubyCompiler::GameFiles.scan(part).names_stop_iteration

    SplitGameFiles.write("saved/part.rb", "module SplitSavedPart\n  def self.done = StopIteration\nend\n")
    File.utime(Time.now + 5, Time.now + 5, part)

    assert VBlank::RubyCompiler::GameFiles.scan(part).names_stop_iteration
  end

  def test_two_ractors_build_at_once
    said = without_the_experimental_warning do
      [Ractor.shareable_proc { SplitOwnGame.game }, Ractor.shareable_proc { SplitCountedGame.read }].map do |build|
        Ractor.new(build) do |given|
          given.call.program(console: :gba)
          "built"
        rescue VBlank::BuildError => e
          e.message
        end
      end.map { |ractor| value_raising_its_cause(ractor) }
    end

    assert_match(/`Random\.srand`/, said.first)
    assert_match(/counter\.rb:4: A class variable/, said.last)
  end

  # The files nobody loads are not read, whatever is in them.
  def test_a_file_beside_the_game_that_ruby_cannot_read_does_not_stop_the_build
    SplitGameFiles.write("odd/latin.rb", "# caf\xE9\nputs 1\n".b)
    SplitGameFiles.write("odd/home/latin.rb", "# caf\xE9\nrequire_relative 'x'\n".b)
    SplitGameFiles.write("odd/home/broken.rb", "def ( {{{ require_relative 'x")
    closed = SplitGameFiles.write("odd/home/closed.rb", "srand\n")
    require SplitGameFiles.write("odd/home/game.rb", SplitGameFiles.game("SplitOddGame"))

    closed_to_reads(closed) { assert SplitOddGame.game.program(console: :gba) }
  end

  def test_a_loaded_file_that_can_no_longer_be_read_is_passed_over
    closed = SplitGameFiles.write("closed/part.rb", "module SplitClosedPart\nend\n")
    require SplitGameFiles.write("closed/game.rb", SplitGameFiles.game("SplitClosedGame", above: "require_relative 'part'"))

    closed_to_reads(closed) { assert SplitClosedGame.game.program(console: :gba) }
  end

  # Work counted, not time: what is read is what Ruby loaded, however many files lie about.
  def test_only_the_files_ruby_loaded_are_read_however_full_the_folder_of_the_game_is
    30.times { |i| SplitGameFiles.write("full/other#{i}.rb", "require_relative 'other#{(i + 1) % 30}'\n") }
    SplitGameFiles.write("full/part.rb", "module SplitFullPart\nend\n")
    require SplitGameFiles.write("full/game.rb", SplitGameFiles.game("SplitFullGame", above: "require_relative 'part'"))

    read = files_read_in("full") { 2.times { SplitFullGame.game.program(console: :gba) } }

    assert_includes read, "game.rb"
    assert_empty read - %w[game.rb part.rb], "a file Ruby did not load was read"
    assert_equal read.uniq, read, "a file that did not change was read again"
  end

  private def restart_refusal(scene)
    assert_raises(VBlank::BuildError) { SplitRestartGame.game(Object.const_get(scene)).program(console: :gba) }.message
  end

  def test_a_local_a_part_writes_by_its_name_holds_what_was_written
    played = game_player.run(SplitDiceGame.game.program(console: game_console), frames: 3)

    assert_equal 9, played[:m]
  end

  def test_a_local_a_loaded_part_writes_by_its_name_holds_what_was_written
    played = game_player.run(SplitLoadedDiceGame.game.program(console: game_console), frames: 3)

    assert_equal 9, played[:m]
  end

  def test_a_local_a_part_writes_by_its_name_holds_it_when_another_ractor_builds_the_game
    [-> { SplitDiceGame.game }, -> { SplitLoadedDiceGame.game }].each do |game|
      assert_equal 9, played_in_another_ractor(&game)
    end
  end

  private def refusal_of(game)
    assert_raises(VBlank::BuildError) { game.game.program(console: :gba) }.message
  end

  # What a Ractor of its own says building the game the block gives, or "built".
  private def refusal_in_another_ractor(&game)
    build = Ractor.shareable_proc(&game)
    without_the_experimental_warning do
      value_raising_its_cause(Ractor.new(build) do |given|
        given.call.program(console: :gba)
        "built"
      rescue VBlank::BuildError => e
        e.message
      end)
    end
  end

  # What `m` holds once the game the block gives is built and played in a Ractor of its own.
  private def played_in_another_ractor(&game)
    build = Ractor.shareable_proc(&game)
    without_the_experimental_warning do
      value_raising_its_cause(Ractor.new(build) do |given|
        VBlank::IR::Backends::Reference.new.run(given.call.program(console: :gba), frames: 3)[:m]
      end)
    end
  end

  # The names of the files of the folder +name+ whose text is read while the block runs, one for
  # each read.
  private def files_read_in(name, &)
    folder = "#{File.join(SplitGameFiles::FOLDER, name)}/"
    read = []
    watch = TracePoint.new(:call) do |point|
      next unless point.method_id == :read && point.self.equal?(VBlank::RubyCompiler::GameFiles)

      file = point.binding.local_variable_get(:file)
      read << file.delete_prefix(folder) if file.start_with?(folder)
    end
    watch.enable(target_thread: Thread.current, &)
    read
  end

  # Runs the block with +path+ closed to reads by the system's own permissions, and opens it after.
  # On Windows `chmod` does not close a file to reads, so there its access list denies this user.
  private def closed_to_reads(path)
    mode = File.stat(path).mode
    if Gem.win_platform?
      system("icacls", path, "/deny", "#{ENV.fetch('USERNAME')}:(RD)", out: File::NULL, exception: true)
    else
      File.chmod(0, path)
    end
    skip_for_machine "this user reads where permissions close" if readable?(path)
    yield
  ensure
    open_to_reads(path, mode) if mode
  end

  private def open_to_reads(path, mode)
    return File.chmod(mode & 0o7777, path) unless Gem.win_platform?

    system("icacls", path, "/remove:d", ENV.fetch("USERNAME"), out: File::NULL, exception: true)
  end

  # Tried rather than asked: File.readable? answers yes on Windows for what an access list closes.
  private def readable?(path)
    File.binread(path)
    true
  rescue Errno::EACCES, Errno::EPERM
    false
  end
end
