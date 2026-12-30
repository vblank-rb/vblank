# frozen_string_literal: true

require "test_helper"
require "running_child"
require "fileutils"
require "stringio"
require "tmpdir"
require "vblank/testing/cartridge_cache"
require "vblank/live/build_inputs"

# A game that takes long to build keeps its cartridges in a Testing::CartridgeCache: built once for
# every test and every later run, and again only when what it is built from changes. The games here
# are one-pixel games built in the test.
class TestCartridgeCache < Minitest::Test
  include RunningChild

  # Far longer than a child takes to build one game. It only catches a child that hangs.
  SECONDS_TO_BUILD = 120

  private def dot_game(color)
    VBlank.game("DOT", consoles: %i[gba]) do
      screen :bitmap
      pixel setting(:floors, 1), 10, color
      halt
    end
  end

  # Whether asking +cache+ for +game+'s cartridge read it from disk (:hit) or built it (:miss), as the
  # report a game's run prints says. The report is read after every ask, which empties it, so it
  # counts this ask alone.
  private def ask(cache, game, **settings)
    cache.cartridge(game, console: :gba, **settings)
    said = StringIO.new
    cache.report(said)
    counted = said.string.match(/(\d+) hits, (\d+) misses/)&.captures&.map(&:to_i)
    flunk "expected one ask in the report, got: #{said.string.inspect}" unless counted&.sum == 1
    counted.first == 1 ? :hit : :miss
  end

  # A list written in setup is worked out by NumberRanges into Hashes whose default is a block, which the
  # built program's cache holds, and Marshal cannot dump those.
  def test_a_cartridge_whose_program_worked_out_number_ranges_is_stored_and_read_back
    Dir.mktmpdir do |folder|
      game = VBlank.game("RANGES", consoles: %i[gba]) do
        screen :bitmap
        scores = [0] * 4
        scores[1] = 7
        pixel scores[1], 10, :red
        halt
      end

      assert_equal :miss, ask(VBlank::Testing::CartridgeCache.new(folder), game)
      assert_equal :hit, ask(VBlank::Testing::CartridgeCache.new(folder), game)
    end
  end

  def test_a_cartridge_is_built_once_and_read_back_by_a_later_run
    Dir.mktmpdir do |folder|
      game = dot_game(:red)
      first = VBlank::Testing::CartridgeCache.new(folder)

      assert_equal :miss, ask(first, game)
      later = VBlank::Testing::CartridgeCache.new(folder)

      assert_equal :hit, ask(later, game)
      assert_equal first.cartridge(game, console: :gba).buffer, later.cartridge(game, console: :gba).buffer
    end
  end

  # The snapshots a comparison starts from are kept beside the builds, and storing a build, which
  # prunes the folders of other libraries' builds, leaves them where they are.
  def test_snapshots_are_kept_beside_the_builds
    Dir.mktmpdir do |folder|
      cache = VBlank::Testing::CartridgeCache.new(folder)
      snapshots = cache.snapshots
      FileUtils.mkdir_p(snapshots.folder)
      File.write(File.join(snapshots.folder, "kept.state"), "a state")
      ask(cache, dot_game(:red))

      assert_equal File.join(File.expand_path(folder), "snapshots"), snapshots.folder
      assert_path_exists File.join(snapshots.folder, "kept.state")
    end
  end

  # Two games whose programs say the same thing, one holding a picture's rows as one shared object
  # and one as two equal copies, as the same game does on a process that has shared some of its
  # pieces with tests before it and one that has not. Marshal writes those differently, so a key
  # made from it rebuilt one cartridge on several processes.
  #
  # A game here is what the cache asks of one, around a program built by hand: one fill step in it
  # twice, or two equal fill steps.
  HandBuiltGame = Struct.new(:program_made, :title, :code, :maker, :options) do
    def program(**) = program_made
    def variant_for(_console) = nil
    def merged_settings(settings) = settings
    def build_rom(**) = ROM.assemble(GBA.new.lower(program_made), title: title)
  end

  # The fill steps are made by IR::Build, mixed into a module of its own so its names stay out of this
  # class.
  module HandBuilt
    extend VBlank::IR::Build

    def self.two_fills(shared:)
      first = fill_rect(0, 0, 8, 8, :red)
      program(screen(:bitmap), first, shared ? first : fill_rect(0, 0, 8, 8, :red), halt, console: :gba)
    end
  end

  private def two_fills_game(shared:) = HandBuiltGame.new(HandBuilt.two_fills(shared: shared), "TWO", nil, nil, {})

  def test_a_game_is_known_by_what_its_program_says_not_by_which_pieces_it_shares
    Dir.mktmpdir do |folder|
      ask(VBlank::Testing::CartridgeCache.new(folder), two_fills_game(shared: true), variant: nil)
      # A cache made afresh, so the second ask reaches the disk rather than this Ractor's own copy.
      later = VBlank::Testing::CartridgeCache.new(folder)

      assert_equal :hit, ask(later, two_fills_game(shared: false), variant: nil), "the second program built again"
    end
  end

  def test_a_game_that_builds_something_else_is_built_again
    Dir.mktmpdir do |folder|
      cache = VBlank::Testing::CartridgeCache.new(folder)
      ask(cache, dot_game(:red))

      assert_equal :miss, ask(cache, dot_game(:blue))
      assert_equal :miss, ask(cache, dot_game(:red), settings: { floors: 2 })
    end
  end

  def test_a_changed_input_builds_the_game_again
    Dir.mktmpdir do |folder|
      input = File.join(folder, "copy.bin")
      File.write(input, "first")
      ask(VBlank::Testing::CartridgeCache.new(folder, inputs: [input]), dot_game(:red))
      File.write(input, "second")

      assert_equal :miss, ask(VBlank::Testing::CartridgeCache.new(folder, inputs: [input]), dot_game(:red))
    end
  end

  def test_a_fresh_run_builds_every_cartridge
    Dir.mktmpdir do |folder|
      ask(VBlank::Testing::CartridgeCache.new(folder), dot_game(:red))

      assert_equal :miss, ask(VBlank::Testing::CartridgeCache.new(folder, env: { "NO_BUILD_CACHE" => "1" }), dot_game(:red))
    end
  end

  def test_a_game_keyed_by_its_sources_is_built_again_when_one_changes
    Dir.mktmpdir do |folder|
      source = File.join(folder, "rocket.rb")
      File.write(source, "first")
      ask(VBlank::Testing::CartridgeCache.new(folder, sources: [source]), dot_game(:red))

      assert_equal :hit, ask(VBlank::Testing::CartridgeCache.new(folder, sources: [source]), dot_game(:blue))
      File.write(source, "second")
      assert_equal :miss, ask(VBlank::Testing::CartridgeCache.new(folder, sources: [source]), dot_game(:red))
    end
  end

  # "lib/**/*" matches the folders under lib as well as its files; a folder has no contents to key on.
  def test_sources_given_as_a_whole_tree_key_on_its_files_and_pass_over_its_folders
    Dir.mktmpdir do |folder|
      FileUtils.mkdir_p(File.join(folder, "lib", "rocket"))
      source = File.join(folder, "lib", "rocket", "ship.rb")
      File.write(source, "first")
      tree = File.join(folder, "lib", "**", "*")
      ask(VBlank::Testing::CartridgeCache.new(folder, sources: [tree]), dot_game(:red))

      assert_equal :hit, ask(VBlank::Testing::CartridgeCache.new(folder, sources: [tree]), dot_game(:blue))
      File.write(source, "second")
      assert_equal :miss, ask(VBlank::Testing::CartridgeCache.new(folder, sources: [tree]), dot_game(:red))
    end
  end

  def test_a_cartridge_is_written_as_a_file_for_an_emulator
    Dir.mktmpdir do |folder|
      cache = VBlank::Testing::CartridgeCache.new(folder)

      path = cache.cartridge_path(dot_game(:red), console: :gba)

      assert path.end_with?(".gba")
      assert_equal cache.cartridge(dot_game(:red), console: :gba).buffer, File.binread(path)
    end
  end

  # A run ends with what the cache did: built twice is one miss and one hit; with an input changed,
  # a miss that says so; and the report of a run is forgotten once written.
  def test_a_run_s_report_counts_hits_and_misses_and_says_why_each_missed
    Dir.mktmpdir do |folder|
      input = File.join(folder, "copy.bin").tap { File.write(it, "first") }
      game = dot_game(:red)
      2.times { VBlank::Testing::CartridgeCache.new(folder, inputs: [input]).cartridge(game, console: :gba) }
      File.write(input, "second")
      cache = VBlank::Testing::CartridgeCache.new(folder, inputs: [input])
      cache.cartridge(game, console: :gba)
      out = StringIO.new

      cache.report(out)

      assert_match(/Build cache: 1 hits, 2 misses \(keys \d+\.\d s\)/, out.string)
      assert_match(/miss +\d+\.\d s  not cached yet +DOT gba/, out.string)
      assert_match(/miss +\d+\.\d s  an extra input changed +DOT gba/, out.string)
      assert_match(/hits saved about \d+ s of building/, out.string)
      cache.report(out.reopen)
      assert_empty out.string
    end
  end

  # Two cartridges of one title, asked for under labels of their own, are two lines in the report,
  # and each miss is explained against its own label's last build, never the other's.
  def test_a_label_names_a_cartridge_in_the_report_and_keeps_its_last_build_apart
    Dir.mktmpdir do |folder|
      VBlank::Testing::CartridgeCache.new(folder).cartridge(dot_game(:red), console: :gba, label: "DOT red")
      cache = VBlank::Testing::CartridgeCache.new(folder)
      cache.cartridge(dot_game(:blue), console: :gba, label: "DOT blue")
      cache.cartridge(dot_game(:green), console: :gba, label: "DOT red")
      out = StringIO.new

      cache.report(out)

      assert_match(/not cached yet +DOT blue$/, out.string)
      assert_match(/the game changed +DOT red$/, out.string)
    end
  end

  def test_a_labelled_cartridge_is_written_as_a_file_too
    Dir.mktmpdir do |folder|
      path = VBlank::Testing::CartridgeCache.new(folder).cartridge_path(dot_game(:red), console: :gba, label: "DOT red")

      assert path.end_with?(".gba")
    end
  end

  # A log a stopped run left days ago is not this run's, and is deleted unread.
  def test_a_stopped_run_s_old_log_is_left_out_of_the_report
    Dir.mktmpdir do |folder|
      old = File.join(folder, "runs", "1-1.jsonl")
      FileUtils.mkdir_p(File.dirname(old))
      File.write(old, %({"label":"OLD","result":"miss","reason":"x","key_seconds":1,"build_seconds":9}\n))
      File.utime(Time.now - (3 * 86_400), Time.now - (3 * 86_400), old)
      out = StringIO.new

      VBlank::Testing::CartridgeCache.new(folder).report(out)

      assert_empty out.string
      refute_path_exists old
    end
  end

  # Tidying after a build reads the age of every file it finds, and another process can rename or
  # remove one between the finding and the reading. A link to nothing stands in for such a file:
  # found by name, gone when its age is read.
  def test_a_file_gone_before_the_tidying_reads_its_age_is_passed_over
    Dir.mktmpdir do |folder|
      ask(VBlank::Testing::CartridgeCache.new(folder), dot_game(:red))
      library_folder = Dir.glob(File.join(folder, "*")).find { File.basename(it).match?(/\A\h{16}\z/) }
      missing = File.join(folder, "missing")
      %w[gone.marshal gone.marshal.1.1].each { File.symlink(missing, File.join(library_folder, it)) }
      File.symlink(missing, File.join(folder, "last", "gone.json"))

      cartridge = VBlank::Testing::CartridgeCache.new(folder).cartridge(dot_game(:blue), console: :gba)

      assert_equal dot_game(:blue).build_rom(out: nil, err: nil, console: :gba).buffer, cartridge.buffer
    end
  end

  # The report reads every run log it finds, and another process can remove one between the finding
  # and the reading. A link to nothing stands in for such a log.
  def test_a_run_log_gone_before_the_report_reads_it_is_passed_over
    Dir.mktmpdir do |folder|
      cache = VBlank::Testing::CartridgeCache.new(folder)
      FileUtils.mkdir_p(File.join(folder, "runs"))
      File.symlink(File.join(folder, "missing"), File.join(folder, "runs", "left.jsonl"))
      out = StringIO.new

      cache.report(out)

      assert_empty out.string
    end
  end

  def test_a_cache_can_be_shared_with_every_ractor
    Dir.mktmpdir { |folder| assert Ractor.shareable?(VBlank::Testing::CartridgeCache.new(folder)) }
  end

  # A game the Color refuses to build (a glide), counting its builds in +log+.
  private def glide_game(log)
    VBlank.game("GLIDE", consoles: %i[gba gbc]) do
      File.write(log, "built\n", mode: "a")
      instrument :tone, pcm: [60, -60] * 400, rate: 8000, note: :C4
      part = VBlank::Audio::Score::Part.new(plays: :tone, notes: [VBlank::Audio::Score::Note.new(at: 0, key: :C4),
                                                                  VBlank::Audio::Score::Note.new(at: 24, key: :C5, glides: true)])
      music = songs :music, [VBlank::Audio::Score.new(parts: [part])]
      music.play 0
      game_loop { nil }
    end
  end

  def test_a_build_that_fails_is_built_once_and_raises_the_same_error_again
    Dir.mktmpdir do |folder|
      log = File.join(folder, "builds.log")
      game = glide_game(log)
      cache = VBlank::Testing::CartridgeCache.new(File.join(folder, "cache"))

      first = assert_raises(VBlank::BuildError) { cache.cartridge(game, console: :gbc) }
      builds = File.readlines(log).size
      second = assert_raises(VBlank::BuildError) { cache.cartridge(game, console: :gbc) }

      assert_equal builds, File.readlines(log).size
      assert_equal first.message, second.message
    end
  end

  # A cartridge no run has read for longer than the cache keeps one is removed, its lock with it,
  # as a later cartridge is stored.
  def test_an_expired_cartridge_is_removed_with_its_lock
    Dir.mktmpdir do |folder|
      ask(VBlank::Testing::CartridgeCache.new(folder), dot_game(:red))
      library_folder = Dir.glob(File.join(folder, "*")).find { File.basename(it).match?(/\A\h{16}\z/) }
      old = %w[old.marshal old.marshal.lock].map { File.join(library_folder, it) }
      long_ago = Time.now - (30 * 86_400)
      old.each { File.write(it, "") }
      File.utime(long_ago, long_ago, *old)

      assert_equal :miss, ask(VBlank::Testing::CartridgeCache.new(folder), dot_game(:blue))
      old.each { refute_path_exists it }
    end
  end

  # A cache's folder where a game's is, outside the machine's temporary folder:
  # Original::RoutineFiles passes over what was read under the temporary folder before an unpacking
  # routine was built.
  private def in_a_project_folder
    build = VBlank.root.join("build").to_s
    FileUtils.mkdir_p(build)
    Dir.mktmpdir("cartridge-cache-", build) { |folder| yield folder }
  end

  # A game that reads +table+, a file of its own, as it is built.
  private def table_game(table, color)
    VBlank.game("TABLE", consoles: %i[gba]) do
      screen :bitmap
      pixel Integer(File.read(table)), 10, color
      halt
    end
  end

  private def files_under(folder, paths) = paths.select { it.start_with?(File.join(File.expand_path(folder), "")) }

  # What the cache reads for itself is no input to a game's data pack. A miss, a miss over an older
  # build of the same label and a hit read all it keeps. An input the game names and a file the
  # game reads as it builds are the game's, and are noted.
  def test_only_the_game_s_files_are_noted_as_the_cache_reads
    in_a_project_folder do |folder|
      table = File.join(folder, "table.txt").tap { File.write(it, "5") }
      input = File.join(folder, "copy.bin").tap { File.write(it, "first") }
      kept = File.join(folder, "cache")
      cache = -> { VBlank::Testing::CartridgeCache.new(kept, inputs: [input]) }
      assert_equal :miss, ask(cache.call, table_game(table, :red))
      assert_equal :miss, ask(cache.call, table_game(table, :blue))
      assert_equal :hit, ask(cache.call, table_game(table, :red))
      noted = VBlank::Original::FilesRead.read_in_process

      assert_empty files_under(kept, noted)
      assert_includes noted, File.expand_path(table)
      assert_includes noted, File.expand_path(input)
    end
  end

  # The lock of an expired entry is opened to remove it, and is the cache's own like the rest.
  def test_the_lock_of_an_expired_entry_is_not_noted_as_the_cache_removes_it
    in_a_project_folder do |folder|
      ask(VBlank::Testing::CartridgeCache.new(folder), dot_game(:red))
      library_folder = Dir.glob(File.join(folder, "*")).find { File.basename(it).match?(/\A\h{16}\z/) }
      old = %w[old.marshal old.marshal.lock].map { File.join(library_folder, it) }
      long_ago = Time.now - (30 * 86_400)
      old.each { File.write(it, "") }
      File.utime(long_ago, long_ago, *old)

      ask(VBlank::Testing::CartridgeCache.new(folder), dot_game(:blue))

      assert_empty files_under(folder, VBlank::Original::FilesRead.read_in_process)
    end
  end

  # A game that registers its levels from a file of its own that defines no method and no constant,
  # builds its data pack by them, and prints how often the unpacked bytes are in its cartridge.
  LEVELS_GAME = <<~'CHILD'
    require "vblank"
    require "vblank/testing/cartridge_cache"
    require "digest"

    project = ARGV.fetch(0)
    Levels = Struct.new(:unpack_walls)
    REGISTRY = {}
    load File.join(project, "levels", "one.rb")

    copy = (0...0x210).map { |at| (at * 37 + 11) & 0xFF }.pack("C*")
    File.binwrite(File.join(project, "made_up.gba"), copy)
    original = VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM",
                                          env: { "MADE_UP_ROM" => File.join(project, "made_up.gba") },
                                          settings_file: File.join(project, "made_up.yml"),
                                          releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
    levels = REGISTRY.fetch(:one)
    packs = File.join(project, "packs")
    game = VBlank.game("LEVELS", consoles: %i[gba]) do
      screen :bitmap
      pack = data_pack(from: original, version: "1", cache: packs) do |slots|
        slots.numbers :heights, count: 8, width: :byte, signed: false
        slots.numbers :other, count: 8, width: :byte, signed: false
        slots.fill_from_copy do |read, into|
          read.copy_bytes at: 0xA0, count: 8, into: into[:heights] if levels.unpack_walls
          read.copy_bytes at: 0xA0, count: 8, into: into[:other] # copied whatever the levels say
        end
      end
      heights = table(:heights, pack[:heights])
      pixel heights[1], 10, :red
      halt
    end
    builds = VBlank::Testing::CartridgeCache.new(File.join(project, "builds"), sources: [File.join(project, "levels", "*.rb")])
    rom = VBlank::Original::PlainUnpacking.turned_off { builds.cartridge(game, console: :gba) }
    puts "unpacked=#{rom.buffer.b.scan(copy.byteslice(0xA0, 8)).size}"
  CHILD

  # The cache keys on the game's +sources+, so an edit to one builds again. That build must see the
  # edit too: its data pack is made again only if the file is recorded as one the routine used.
  # The game is kept at one path for both builds, as a game's file is, since that path is recorded.
  def test_an_edit_to_a_source_the_cache_keys_on_reaches_the_game_s_data
    in_a_project_folder do |folder|
      level = File.join(folder, "levels", "one.rb")
      FileUtils.mkdir_p(File.dirname(level))
      File.write(level, "REGISTRY[:one] = Levels.new(false)\n")
      game = File.join(folder, "levels_game.rb").tap { File.write(it, LEVELS_GAME) }

      assert_includes ruby_within(SECONDS_TO_BUILD, "load ARGV.shift", game, folder), "unpacked=0"
      File.write(level, "REGISTRY[:one] = Levels.new(true)\n")

      assert_includes ruby_within(SECONDS_TO_BUILD, "load ARGV.shift", game, folder), "unpacked=1"
    end
  end

  # A game with a data pack records the files read in the process as its routine is built, which is
  # inside the build, while the cache holds its lock. Windows does not let a locked file be read,
  # not even by the process that locked it.
  def test_an_unpacking_routine_s_files_can_be_recorded_while_the_cache_builds
    in_a_project_folder do |folder|
      recorded = []
      game = VBlank.game("RECORDED", consoles: %i[gba]) do
        recorded << VBlank::Original::RoutineFiles.recorded(read: [], blocks: [])
        screen :bitmap
        halt
      end

      VBlank::Testing::CartridgeCache.new(folder).cartridge(game, console: :gba)

      refute_empty recorded
      assert_empty files_under(folder, recorded.flat_map { it.digests.keys })
    end
  end

  def test_the_files_recorded_for_a_data_pack_stay_unchanged_as_a_cartridge_joins_the_cache
    in_a_project_folder do |folder|
      ask(VBlank::Testing::CartridgeCache.new(folder), dot_game(:red))
      ask(VBlank::Testing::CartridgeCache.new(folder), dot_game(:blue))
      assert_equal :hit, ask(VBlank::Testing::CartridgeCache.new(folder), dot_game(:red))
      before = VBlank::Original::RoutineFiles.recorded(read: [], blocks: [])

      ask(VBlank::Testing::CartridgeCache.new(folder), dot_game(:green))

      changed = before.digests.reject { |path, digest| VBlank::Original::RoutineFiles.digest_of(path) == digest }
      assert_empty files_under(folder, changed.keys)
    end
  end

  # A half-written record of what the last build was made from is a fault of the cache's files and
  # not of the game, so the game is built on the next ask and not refused for ever.
  def test_a_damaged_cache_file_is_not_kept_as_the_games_failed_build
    Dir.mktmpdir do |folder|
      cache = VBlank::Testing::CartridgeCache.new(folder)
      ask(cache, dot_game(:red), settings: { floors: 1 })
      damaged = Dir.glob(File.join(folder, "**", "last", "*.json"))
      assert_equal 1, damaged.size
      damaged.each { |path| File.write(path, "{ half written") }

      assert_raises(JSON::ParserError) { ask(cache, dot_game(:blue), settings: { floors: 1 }) }
      damaged.each { |path| File.delete(path) }

      assert_equal :miss, ask(cache, dot_game(:blue), settings: { floors: 1 })
    end
  end
end

# A cache asked while Live::BuildInputs records a build puts none of its own files in the record.
class TestCartridgeCacheInARecordedBuild < Minitest::Test
  runs_on_the_main_ractor! # only the main Ractor records a build

  private def dot_game(color)
    VBlank.game("DOT", consoles: %i[gba]) do
      screen :bitmap
      pixel 1, 10, color
      halt
    end
  end

  def test_the_cache_s_own_files_are_no_input_of_a_recorded_build
    Dir.mktmpdir do |folder|
      first, second, third = Array.new(3) { VBlank::Testing::CartridgeCache.new(folder) }
      first.cartridge(dot_game(:red), console: :gba)

      record = VBlank::Live::BuildInputs.recording do
        second.cartridge(dot_game(:blue), console: :gba) # a miss over an older build of the label
        third.cartridge(dot_game(:red), console: :gba)   # a hit
      end

      own = File.join(File.expand_path(folder), "")
      assert_empty record.paths.keys.select { it.start_with?(own) }
      assert_empty record.globs.flat_map(&:found).map { File.expand_path(it) }.select { it.start_with?(own) }
    end
  end
end
