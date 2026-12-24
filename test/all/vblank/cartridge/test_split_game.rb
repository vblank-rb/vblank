# frozen_string_literal: true

require "test_helper"
require "ractor_workers"
require "support/shareable_constants"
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

# A part with a `srand` that a second game's file loads after a first game has.
SplitGameFiles.write("again/seeder.rb", SplitGameFiles.seeder("SplitAgainSeeder"))
require SplitGameFiles.write("again/first.rb", SplitGameFiles.game("SplitAgainFirstGame", above: "require_relative 'seeder'"))
require SplitGameFiles.write("again/second.rb", SplitGameFiles.game("SplitAgainSecondGame", above: "require_relative 'seeder'",
                                                                                            body: "SplitAgainSeeder.seed"))

# A gem's file that a game's file loads.
SplitGameFiles.write("gemmed/vendor/gems/thing.rb", "module SplitThing\nend\n")
require SplitGameFiles.write("gemmed/game.rb", SplitGameFiles.game("SplitGemmedGame", above: "require_relative 'vendor/gems/thing'"))

# A game split into files does what Ruby does, or is refused in words.
class TestSplitGame < Minitest::Test
  # The files are written and loaded once for the process, and one test starts a Ractor of its own.
  runs_on_the_main_ractor!

  include RactorWorkers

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
    refute VBlank::RubyCompiler::GameFiles.scan(part).seeds

    SplitGameFiles.write("saved/part.rb", SplitGameFiles.seeder("SplitSavedPart"))
    File.utime(Time.now + 5, Time.now + 5, part)

    assert VBlank::RubyCompiler::GameFiles.scan(part).seeds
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
