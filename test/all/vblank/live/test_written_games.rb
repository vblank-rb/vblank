# frozen_string_literal: true

require "test_helper"
require "stringio"
require "rbconfig"
require "tmpdir"
require "vblank/live"
require "made_up_original"
require "securerandom"

# GAMES vblank run wrote out, kept while current (Live::WrittenGames), and the record of what each
# build read that says whether they are (Live::BuildInputs). test_cli.rb plays the launches; this
# holds what a launch cannot show: a change to VBlank itself, each kind of read, and that a kept
# game is its owner's alone.
class TestWrittenGames < Minitest::Test
  # Recording wraps the methods the whole process reads files and the environment with.
  runs_on_the_main_ractor!

  include MadeUpOriginal

  WrittenGames = VBlank::Live::WrittenGames
  BuildInputs = VBlank::Live::BuildInputs
  LIBRARY_ONE = WrittenGames::LibraryKey.new(digest: "one", gems: ["fiddle 1.0"])
  LIBRARY_TWO = WrittenGames::LibraryKey.new(digest: "one", gems: ["fiddle 1.1"]) # a gem of another version

  # Another game asked for in the folder +root+, which is when old games are cleared.
  private def asked_again(root)
    WrittenGames.new(root, env: {}).slot(game_file: "other.rb", console: :gba, settings: {})
  end

  # A slot in +root+ with a game kept, built from +inputs+ by the library +library+.
  private def kept_slot(root, inputs: BuildInputs.new, library: LIBRARY_ONE)
    slot = WrittenGames.new(root, env: {})
                       .slot(game_file: File.join(root, "demo.rb"), console: :gba,
                             settings: { shade: "2" })
    slot.prepare
    File.write(slot.writing_path, "# the game\n")
    slot.keep(inputs, console: :gba, settings: { shade: "2" }, library: library)
    slot
  end

  def test_a_kept_game_is_current_only_for_its_console_settings_and_library
    Dir.mktmpdir do |root|
      slot = kept_slot(root)

      assert slot.current?(console: :gba, settings: { shade: "2" }, library: LIBRARY_ONE)
      refute slot.current?(console: :gbc, settings: { shade: "2" }, library: LIBRARY_ONE)
      refute slot.current?(console: :gba, settings: {}, library: LIBRARY_ONE)
      refute slot.current?(console: :gba, settings: { shade: "2" }, library: LIBRARY_TWO)
    end
  end

  # What the log says of a game that has to be built again (CLI, VBLANK_LOG=info).
  def test_it_says_why_a_kept_game_cannot_be_played
    Dir.mktmpdir do |root|
      read = File.join(root, "sizes.rb")
      File.write(read, "1\n")
      asked = { console: :gba, settings: { shade: "2" }, library: LIBRARY_ONE }
      empty = WrittenGames.new(root, env: {}).slot(game_file: File.join(root, "demo.rb"), console: :gba, settings: { shade: "2" })

      assert_equal "no build of it is kept yet", empty.stale_reason(**asked)
      slot = kept_slot(root, inputs: BuildInputs.recording { File.read(read) })
      assert_nil slot.stale_reason(**asked)
      assert_equal "VBlank changed", slot.stale_reason(**asked, library: LIBRARY_TWO)
      File.write(read, "2\n")
      assert_equal "#{read} changed", slot.stale_reason(**asked)
    end
  end

  # A game written for one slice is not the game written for another, nor for the whole game, and
  # slices given in another order are the same build.
  def test_a_kept_game_belongs_to_the_slices_it_was_built_for
    Dir.mktmpdir do |root|
      games = WrittenGames.new(root, env: {})
      slot = games.slot(game_file: File.join(root, "demo.rb"), console: :gba, settings: {}, slices: %i[red blue])
      slot.prepare
      File.write(slot.writing_path, "# the game\n")
      slot.keep(BuildInputs.new, console: :gba, settings: {}, slices: %i[red blue], library: LIBRARY_ONE)

      assert slot.current?(console: :gba, settings: {}, slices: %i[blue red], library: LIBRARY_ONE)
      refute slot.current?(console: :gba, settings: {}, slices: %i[red], library: LIBRARY_ONE)
      refute slot.current?(console: :gba, settings: {}, library: LIBRARY_ONE)
      assert_equal slot.folder, games.slot(game_file: File.join(root, "demo.rb"), console: :gba, settings: {}, slices: %i[blue red]).folder
      refute_equal slot.folder, games.slot(game_file: File.join(root, "demo.rb"), console: :gba, settings: {}, slices: %i[red]).folder
      refute_equal slot.folder, games.slot(game_file: File.join(root, "demo.rb"), console: :gba, settings: {}).folder
    end
  end

  # The library's digest is every file under it, by place and contents.
  def test_the_library_digest_changes_with_any_file_of_the_library
    Dir.mktmpdir do |lib|
      FileUtils.mkdir_p(File.join(lib, "vblank", "data"))
      File.write(File.join(lib, "vblank.rb"), "# one\n")
      File.write(File.join(lib, "vblank", "data", "table.txt"), "1 2 3\n")
      before = WrittenGames.library_digest(lib)
      File.write(File.join(lib, "vblank", "data", "table.txt"), "1 2 4\n")

      refute_equal before, WrittenGames.library_digest(lib)
    end
  end

  # What a build keeps in VBlank's own caches is no input of it. The first build writes the places
  # it learnt and the pack it unpacked, so a record of their reads would be out of date as the
  # build ends, and the next launch of an unchanged game would build it again.
  def test_the_places_a_build_keeps_are_no_input_of_it
    Dir.mktmpdir do |repository|
      Dir.mkdir(File.join(repository, ".git"))
      file = File.join(repository, "kept.rb")
      File.write(file, <<~GAME)
        VBlank.game "KEPT", consoles: %i[gba] do
          screen :bitmap
          x = 0
          game_loop do
            pixel x, 1, :white
            x += 1
          end
        end
      GAME
      inputs = VBlank::RubyCompiler::KnownSeed.with(folder: nil, forced: true) do
        BuildInputs.recording { VBlank::Live::BuildHelper.load_game(file).checked_program(err: StringIO.new, console: :gba) }
      end

      refute_empty Dir.glob(File.join(repository, ".cache", "vblank", "known", "*.known")), "the build kept no places"
      assert_nil inputs.first_change
    end
  end

  def test_a_pack_a_build_keeps_is_no_input_of_it
    Dir.mktmpdir do |folder|
      made = original(folder)
      packs = File.join(folder, "packs")
      # A routine nobody has built before, as on a first build: it is compiled then, where the
      # machine can, into VBlank's cache of compiled programs.
      salt = SecureRandom.random_number(1 << 30)

      first = recorded_pack_build(made, packs, salt)

      refute_empty Dir.glob(File.join(packs, "*.pack")), "the build kept no pack"
      assert_nil first.first_change
      assert_nil recorded_pack_build(made, packs, salt).first_change, "a build that reads the pack kept"
    end
  end

  # Only the pack cache's own reads are left out: a file of the game's in the folder it names for
  # its packs is an input like any other.
  def test_a_file_of_the_games_in_its_pack_folder_is_an_input
    Dir.mktmpdir do |folder|
      made = original(folder)
      packs = File.join(folder, "build")
      Dir.mkdir(packs)
      levels = File.join(packs, "levels.txt")
      File.write(levels, "1")

      inputs = recorded_pack_build(made, packs, SecureRandom.random_number(1 << 30), reading: levels)

      assert_nil inputs.first_change
      File.write(levels, "2")
      refute inputs.current?
    end
  end

  # What a build read of a game that keeps its packs in +packs+, its routine told apart by +salt+,
  # which also reads the file +reading+ where one is given.
  private def recorded_pack_build(made, packs, salt, reading: nil)
    BuildInputs.recording do
      VBlank.build("PACKED", console: :gba, cartridge: false, out: StringIO.new, err: StringIO.new) do
        screen :bitmap
        File.read(reading) if reading
        data_pack(from: made, version: "1", cache: packs) do |slots|
          slots.numbers :speeds, count: 8, width: :byte, signed: false
          slots.numbers :made, count: 1, width: :word, signed: false
          slots.fill_from_copy do |copy, into|
            copy.copy_bytes at: MadeUpOriginal::SPEEDS_AT, count: 8, into: into[:speeds]
            into[:made][0] = salt
          end
        end
        game_loop { clear_screen :black }
      end
    end
  end

  # A build reads on more than one thread. One that records nothing, such as the thread that
  # reports where the build is, must not stop another's reads being recorded.
  def test_a_thread_that_records_nothing_leaves_another_threads_reads_recorded
    Dir.mktmpdir do |dir|
      level = File.join(dir, "level.txt")
      File.write(level, "1")
      inputs = BuildInputs.recording do
        inside = Thread::Queue.new
        leave = Thread::Queue.new
        other = Thread.new do
          BuildInputs.unrecorded do
            inside << true
            leave.pop
          end
        end
        inside.pop
        File.read(level)
        leave << true
        other.join
      end

      File.write(level, "2")
      refute inputs.current?
    end
  end

  # A game can copy its art through a temporary folder of its own, with a program no Ruby read
  # sees. The copy is what says the art may have changed: it is gone, or another, at the next start.
  def test_a_temporary_folder_the_game_makes_is_an_input
    Dir.mktmpdir do |dir|
      art = File.join(dir, "art.txt")
      File.write(art, "one")
      inputs = BuildInputs.recording do
        Dir.mktmpdir do |scratch|
          copy = File.join(scratch, "art.txt")
          system(RbConfig.ruby, "-e", "File.binwrite(ARGV[1], File.binread(ARGV[0]))", art, copy, exception: true)
          File.read(copy)
        end
      end

      File.write(art, "two")
      refute inputs.current?
    end
  end

  # The temporary folder VBlank plays an unpacking into is its own, gone when the pack is read.
  def test_the_temporary_folder_a_pack_is_made_in_is_no_input
    inputs = BuildInputs.recording do
      VBlank::Original::Pack.read_from_temporary_file do |path|
        VBlank::Original::Pack.holding({ speeds: "ab".b }, sha1: "0" * 40, build_version: "1").write(path)
      end
    end

    assert_nil inputs.first_change
  end

  # A game can be in the system's temporary folder, and its build lists the folder it is in.
  def test_a_new_file_in_the_temporary_folder_is_seen_by_a_build_that_listed_it
    added = File.join(Dir.tmpdir, "vblank-written-games-#{SecureRandom.hex(8)}")
    inputs = BuildInputs.recording { Dir.children(Dir.tmpdir) }

    File.write(added, "")

    refute inputs.current?
  ensure
    FileUtils.rm_f(added)
  end

  # What a build does after it asks about a folder can turn on what is in it: its time of change
  # moves when a file is added, and a program the game runs can list it.
  def test_a_folder_asked_about_is_recorded_with_its_listing
    questions = {
      "File.mtime" => ->(dir) { File.mtime(dir) },
      "Pathname#mtime" => ->(dir) { Pathname(dir).mtime },
      "File.stat" => ->(dir) { File.stat(dir).nlink },
      "File.size" => ->(dir) { File.size(dir) },
      "File.directory?" => ->(dir) { Dir.scan(dir) { nil } if File.directory?(dir) },
      "Dir.exist?" => ->(dir) { Dir.exist?(dir) }
    }
    questions.each do |asked, question|
      Dir.mktmpdir do |dir|
        inputs = BuildInputs.recording { question.call(dir) }

        File.write(File.join(dir, "new"), "")

        refute BuildInputs.from_plain(JSON.parse(JSON.generate(inputs.to_plain))).current?, asked
      end
    end
  end

  # The system's temporary folder is asked about to make a folder in it, and every program writes
  # there, so a question about it records no listing.
  def test_a_question_about_the_temporary_folder_records_no_listing_of_it
    added = File.join(Dir.tmpdir, "vblank-written-games-#{SecureRandom.hex(8)}")
    inputs = BuildInputs.recording do
      File.directory?(Dir.tmpdir)
      File.stat(Dir.tmpdir)
    end

    File.write(added, "")

    assert_predicate BuildInputs.from_plain(JSON.parse(JSON.generate(inputs.to_plain))), :current?
  ensure
    FileUtils.rm_f(added)
  end

  # A file in the system's temporary folder is likely gone by the next start, so the build that
  # reads one is told once. A game kept in that folder reads its own files, which stay.
  def test_the_first_temporary_file_a_build_reads_is_told
    Dir.mktmpdir do |game|
      Dir.mktmpdir do |scratch|
        level = File.join(game, "level.txt")
        made = File.join(scratch, "made.txt")
        more = File.join(scratch, "more.txt")
        [level, made, more].each { |file| File.write(file, "1") }
        told = []
        BuildInputs.recording(game_folder: game, on_temporary_read: ->(path) { told << path }) do
          File.read(level)
          File.exist?(File.join(scratch, "never made"))
          File.read(made)
          File.read(more)
        end

        assert_equal [made], told
      end
    end
  end

  # A temporary folder made with no block outlives the build, its copy as it was, while what the
  # copy was made from can change. So a record that holds a temporary file is never current.
  def test_a_build_that_read_a_temporary_file_is_never_current
    Dir.mktmpdir do |game|
      scratch = Dir.mktmpdir
      art = File.join(game, "art.txt")
      File.write(art, "one")
      inputs = BuildInputs.recording(game_folder: game) do
        copy = File.join(scratch, "art.txt")
        system(RbConfig.ruby, "-e", "File.binwrite(ARGV[1], File.binread(ARGV[0]))", art, copy, exception: true)
        File.read(copy)
      end

      File.write(art, "two")

      refute_predicate inputs, :current?
      refute_predicate BuildInputs.from_plain(JSON.parse(JSON.generate(inputs.to_plain))), :current?
    ensure
      FileUtils.remove_entry(scratch) if scratch
    end
  end

  # The window is told as the helper builds, while it still says the next start is quick.
  def test_the_build_helper_says_when_the_next_start_will_build_again
    Dir.mktmpdir do |folder|
      game = File.join(folder, "scratch_reader.rb")
      File.write(game, <<~GAME)
        VBlank.game "SCRATCH", consoles: %i[gba] do
          screen :bitmap
          Dir.mktmpdir do |scratch|
            File.write(File.join(scratch, "made.txt"), "1")
            File.read(File.join(scratch, "made.txt"))
          end
          game_loop { clear_screen :black }
        end
      GAME

      assert_match(/"rebuilds"/, helper_messages(game, folder))
    end
  end

  # What the build helper of the game in +file+ says to its window.
  private def helper_messages(file, folder)
    slot = WrittenGames::Slot.new(File.join(folder, "slot"))
    command = VBlank::Live::BuildHelper.command_line(game_file: file, console: :gba, settings: {}, slot: slot, library: LIBRARY_ONE)
    errors = File.join(folder, "errors.txt")
    heard, telling = IO.pipe
    pid = Process.spawn(*command, VBlank::Live::BuildWatch::PIPE_FD => telling, in: File::NULL, err: errors)
    telling.close
    said = heard.read
    Process.wait(pid)
    assert_match(/written/, said, File.read(errors))
    said
  end

  # A build that fails takes the record of the last one away as it begins, and leaves its game:
  # the next launch is no first build.
  def test_a_game_built_before_is_known_after_a_build_that_failed
    Dir.mktmpdir do |root|
      slot = kept_slot(root)
      slot.prepare

      assert_predicate slot, :built_before?
    end
  end

  # A build that stopped part way, its record taken away as it began, leaves nothing current.
  def test_a_slot_made_ready_for_a_build_is_no_longer_current
    Dir.mktmpdir do |root|
      slot = kept_slot(root)
      slot.prepare

      refute slot.current?(console: :gba, settings: { shade: "2" }, library: LIBRARY_ONE)
    end
  end

  # A written game can hold an original's data, so it is its owner's alone.
  #
  # Windows keeps who may open a file in access lists, not in a mode, so this and the other asks
  # about a mode are made where files have one.
  unless Gem.win_platform?
    def test_a_kept_game_and_its_folder_are_the_owners_alone
      Dir.mktmpdir do |root|
        slot = kept_slot(File.join(root, "written games"))

        assert_equal 0o700, File.stat(slot.folder).mode & 0o777
        assert_equal 0o700, File.stat(File.dirname(slot.folder)).mode & 0o777
        assert_equal 0o600, File.stat(slot.script_path).mode & 0o777
        assert_equal 0o600, File.stat(slot.record_path).mode & 0o777
      end
    end
  end

  def test_the_root_is_the_computers_place_for_caches
    assert_equal "/home/me/Library/Caches/vblank/written-games", WrittenGames.root(env: {}, home: "/home/me", mac: true)
    assert_equal "/xdg/vblank/written-games", WrittenGames.root(env: { "XDG_CACHE_HOME" => "/xdg" }, home: "/home/me", mac: false)
    assert_equal "/home/me/.cache/vblank/written-games", WrittenGames.root(env: {}, home: "/home/me", mac: false)
  end

  # Each kind of read a build makes is recorded, and a change to any of them is seen.
  def test_each_kind_of_read_is_recorded_and_its_change_seen
    Dir.mktmpdir do |dir|
      level = File.join(dir, "level.txt")
      opened = File.join(dir, "opened.txt")
      File.write(level, "1")
      File.write(opened, "a")
      File.write(File.join(dir, "room1.map"), "")
      changes = {
        "a file read" => -> { File.write(level, "2") },
        "a file opened" => -> { File.write(opened, "b") },
        "a file a glob finds" => -> { File.write(File.join(dir, "room2.map"), "") },
        "a file asked about" => -> { File.write(File.join(dir, "optional.txt"), "") },
        "a setting" => -> { ENV["VBLANK_TEST_WRITTEN_GAMES_LEVEL"] = "hard" }
      }
      changes.each do |what, change|
        inputs = BuildInputs.recording do
          File.read(level)
          File.open(opened, &:read)
          Dir.glob("*.map", base: dir)
          File.exist?(File.join(dir, "optional.txt"))
          ENV.fetch("VBLANK_TEST_WRITTEN_GAMES_LEVEL", "easy")
        end
        replayed = BuildInputs.from_plain(JSON.parse(JSON.generate(inputs.to_plain)))

        assert replayed.current?, "nothing has changed yet, before #{what}"
        change.call
        refute replayed.current?, what
      end
    ensure
      ENV.delete("VBLANK_TEST_WRITTEN_GAMES_LEVEL")
    end
  end

  # A kept game that is not as its build left it (edited, or cut short by another build at the same
  # moment) is not current.
  def test_a_kept_game_changed_since_its_build_is_not_current
    Dir.mktmpdir do |root|
      slot = kept_slot(root)
      File.write(slot.script_path, "# something else\n")

      refute slot.current?(console: :gba, settings: { shade: "2" }, library: LIBRARY_ONE)
    end
  end

  # Two builds at once each write a file of their own, so neither takes the other's half-written one.
  def test_each_build_writes_the_game_under_a_name_of_its_own
    Dir.mktmpdir do |root|
      slot = WrittenGames.new(root, env: {})
                       .slot(game_file: File.join(root, "demo.rb"), console: :gba, settings: {})

      assert_includes File.basename(slot.writing_path), Process.pid.to_s
    end
  end

  # The working folder is part of what a game is kept for: a build reads a path relative to it.
  def test_a_game_launched_from_another_folder_is_kept_apart
    Dir.mktmpdir do |root|
      games = WrittenGames.new(root, env: {})
      here = games.slot(game_file: "/games/demo.rb", console: :gba, settings: {}, working_folder: "/one")
      there = games.slot(game_file: "/games/demo.rb", console: :gba, settings: {}, working_folder: "/two")

      refute_equal here.folder, there.folder
    end
  end

  # A folder made already keeps its own permissions: the root is made the owner's alone only when
  # this makes it.
  def test_a_root_made_already_keeps_its_permissions
    Dir.mktmpdir do |root|
      File.chmod(0o755, root)
      kept_slot(root)

      assert_equal 0o755, File.stat(root).mode & 0o777
    end
  end

  # A kept game anyone else can write to is never played: it is built again.
  unless Gem.win_platform?
    def test_a_kept_game_others_can_write_to_is_not_current
      Dir.mktmpdir do |root|
        slot = kept_slot(root)
        File.chmod(0o620, slot.script_path)

        refute slot.current?(console: :gba, settings: { shade: "2" }, library: LIBRARY_ONE)
        File.chmod(0o600, slot.script_path)
        File.chmod(0o770, slot.folder)

        refute slot.current?(console: :gba, settings: { shade: "2" }, library: LIBRARY_ONE)
      end
    end
  end

  # The library's part of the key names every gem loaded and its version.
  def test_the_library_key_names_the_gems_loaded
    key = WrittenGames.library_key

    Gem.loaded_specs.each_value { |spec| assert_includes key.gems, "#{spec.name} #{spec.version}" }
  end

  # Pictures are read by another program (ImageMagick), which no Ruby read sees, so VBlank says
  # it hands the file over (BuildInputs.note_read). A picture named by its full path, and the
  # picture behind an Aseprite export, are recorded, and an edit to either is seen.
  def test_a_picture_another_program_reads_is_recorded
    Dir.mktmpdir do |dir|
      picture = File.join(dir, "ship.png")
      FileUtils.cp(VBlank.root.join("test/fixtures/import_2x2.png"), picture)
      FileUtils.cp(VBlank.root.join("test/fixtures/aseprite/hero.json"), dir)
      FileUtils.cp(VBlank.root.join("test/fixtures/aseprite/hero.png"), dir)
      exported = File.join(dir, "hero.json")
      inputs = BuildInputs.recording do
        VBlank.build("PICTURES", console: :gba, out: StringIO.new, err: StringIO.new) do
          screen :tiled
          image :ship, from: picture, width: 2, height: 2
          sprite :hero, at: [40, 40], from_aseprite: exported
          game_loop { wait_vblank }
        end
      end

      assert inputs.current?
      File.binwrite(picture, File.binread(picture) + "\0")
      refute inputs.current?, "the picture named by its full path"
      FileUtils.cp(VBlank.root.join("test/fixtures/import_2x2.png"), picture)
      assert inputs.current?
      File.binwrite(File.join(dir, "hero.png"), File.binread(File.join(dir, "hero.png")) + "\0")
      refute inputs.current?, "the picture behind the Aseprite export"
    end
  end

  # Reads made other ways than reading a file by its name are recorded too: a file loaded as Ruby,
  # a folder opened and listed, the whole environment, and a glob given its flags by name.
  def test_loads_opened_folders_the_whole_environment_and_glob_flags_are_recorded
    Dir.mktmpdir do |dir|
      loaded = File.join(dir, "loaded.rb")
      File.write(loaded, "1\n")
      FileUtils.mkdir_p(File.join(dir, "rooms"))
      changes = {
        "a file loaded" => -> { File.write(loaded, "2\n") },
        "a folder opened" => -> { File.write(File.join(dir, "rooms", "room2"), "") },
        "the whole environment" => -> { ENV["VBLANK_TEST_WRITTEN_GAMES_WHOLE"] = "now" },
        "a hidden file a glob finds with its flags" => -> { File.write(File.join(dir, ".secret.map"), "") }
      }
      changes.each do |what, change|
        inputs = BuildInputs.recording do
          load loaded
          Dir.new(File.join(dir, "rooms")).each { |name| name }
          ENV.to_h
          Dir.glob("*.map", flags: File::FNM_DOTMATCH, base: dir)
        end

        assert inputs.current?, "nothing has changed yet, before #{what}"
        change.call
        refute inputs.current?, what
      end
    ensure
      ENV.delete("VBLANK_TEST_WRITTEN_GAMES_WHOLE")
    end
  end

  # A file written as the build runs is not something it read.
  def test_a_file_written_is_not_recorded
    Dir.mktmpdir do |dir|
      written = File.join(dir, "out.txt")
      inputs = BuildInputs.recording { File.open(written, "w") { |file| file.write("x") } }

      refute inputs.paths.key?(written)
    end
  end

  # Each game's folder is kept while it is used. A game nobody has played for two weeks goes when
  # the next game is asked for, so the folder does not grow with every game file ever run.
  def test_a_game_nobody_used_for_two_weeks_is_removed_when_a_slot_is_asked_for
    Dir.mktmpdir do |root|
      old = kept_slot(File.join(root, "kept"))
      long_ago = Time.now - (30 * 86_400)
      FileUtils.touch(Dir.glob(File.join(old.folder, "*")), mtime: long_ago)
      File.utime(long_ago, long_ago, old.folder)
      FileUtils.rm_f(File.join(root, "kept", ".pruned")) # the kept_slot's own ask pruned today

      asked_again(File.join(root, "kept"))

      refute_path_exists old.folder
    end
  end

  def test_playing_a_kept_game_counts_as_using_it
    Dir.mktmpdir do |root|
      slot = kept_slot(File.join(root, "kept"))
      long_ago = Time.now - (30 * 86_400)
      FileUtils.touch(Dir.glob(File.join(slot.folder, "*")), mtime: long_ago)
      File.utime(long_ago, long_ago, slot.folder)
      FileUtils.rm_f(File.join(root, "kept", ".pruned")) # the kept_slot's own ask pruned today

      assert slot.current?(console: :gba, settings: { shade: "2" }, library: LIBRARY_ONE)
      asked_again(File.join(root, "kept"))

      assert_path_exists slot.folder
    end
  end

  def test_the_root_is_a_kept_folder_so_a_game_nobody_plays_is_cleared_with_its_marker
    Dir.mktmpdir do |root|
      slot = kept_slot(File.join(root, "kept"))

      assert_path_exists File.join(root, "kept", VBlank::Cartridge::KeptFolder::MARKER)
      assert_equal 0o700, File.stat(File.join(root, "kept")).mode & 0o777 unless Gem.win_platform?
      assert_path_exists slot.folder
    end
  end

  # One variable names the folder and the slots are where it says, so what is pruned is used.
  def test_the_folder_a_person_names_is_where_the_slots_are
    Dir.mktmpdir do |dir|
      named = File.join(dir, "mine")
      env = { "VBLANK_CACHE_WRITTEN_GAMES_PATH" => named }
      slot = WrittenGames.new(File.join(dir, "ignored"), env: env)
                         .slot(game_file: "demo.rb", console: :gba, settings: {})

      assert_equal named, File.dirname(slot.folder)
      assert_path_exists File.join(named, VBlank::Cartridge::KeptFolder::MARKER)
      refute_path_exists File.join(dir, "ignored")
    end
  end

  def test_a_folder_of_a_persons_own_files_is_refused_and_nothing_in_it_is_removed
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "projects", "game"))
      FileUtils.touch(File.join(dir, "projects", "game", "notes"), mtime: Time.now - (400 * 86_400))
      env = { "VBLANK_CACHE_WRITTEN_GAMES_PATH" => File.join(dir, "projects") }

      assert_raises(VBlank::Cartridge::KeptFolder::NotACache) do
        WrittenGames.new(File.join(dir, "unused"), env: env)
                    .slot(game_file: "demo.rb", console: :gba, settings: {})
      end
      assert_path_exists File.join(dir, "projects", "game", "notes")
    end
  end
end
