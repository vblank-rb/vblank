# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"
require "made_up_original"

# A port's unpacking is run once for a copy and a routine. Built all-in-one, a game's unpacking
# routine runs on the interpreter as the game is built, which for a big port takes most of a
# minute; `data_pack(cache:)` keeps what it wrote, so the next build with the same copy and the same
# routine reads that back. The answer key is the same game built with no cache.
class TestPackCache < Minitest::Test
  include MadeUpOriginal

  # The made-up port's unpacked pack, kept in +cache+; +swapped+ writes the routine's two lines the
  # other way round, which fills the same slots with a routine that is not the same.
  private def cached_game(folder, cache, swapped: false)
    game_program(lambda do |builder|
      pack = builder.data_pack(from: original(folder), version: "1", cache: cache) do |slots|
        slots.colors :palette, at: PALETTE_AT, count: 16
        slots.tiles :walls, count: 2
        slots.numbers :heights, count: HEIGHTS.length, width: :byte, signed: false
        slots.fill_from_copy do |copy, into|
          if swapped
            copy.copy_bytes at: SPEEDS_AT, count: HEIGHTS.length, into: into[:heights]
            copy.copy_bytes at: TILES_AT, count: 64, into: into[:walls]
          else
            copy.copy_bytes at: TILES_AT, count: 64, into: into[:walls]
            copy.copy_bytes at: SPEEDS_AT, count: HEIGHTS.length, into: into[:heights]
          end
        end
      end
      [pack[:palette], pack[:walls].tile(0), pack[:walls].tile(1), builder.table(:speeds, pack[:heights])]
    end)
  end

  private def picture(program) = game_player.run(program, frames: 3).screen.to_a

  private def kept_entries(cache) = Dir.glob(File.join(cache, "**", "*.pack"))

  # What was kept, its walls made blank, so a build that reads it draws something else.
  private def blank_the_cached_walls(cache)
    kept_entries(cache).each do |path|
      kept = Pack.read(path)
      Pack.holding(kept.slots.merge(walls: "\0".b * kept.bytes_of(:walls).bytesize), sha1: kept.rom_sha1,
                                                                                     build_version: kept.build_version).write(path)
    end
  end

  Pack = VBlank::Original::Pack
  CACHED_SHA1 = "0123456789abcdef0123456789abcdef01234567"

  # The pack the cache keeps for +unpacking+, the block's walls written by the block it is handed.
  private def cached_walls(cache, unpacking)
    made = cache.pack(unpacking, sha1: CACHED_SHA1, build_version: "1") do |path|
      Pack.holding({ walls: yield }, sha1: CACHED_SHA1, build_version: "1").write(path)
    end
    made.bytes_of(:walls)
  end

  def test_a_second_build_with_the_same_copy_and_routine_reads_what_the_first_kept
    Dir.mktmpdir do |folder|
      cache = File.join(folder, "packs")
      first = picture(cached_game(folder, cache))

      assert_equal 1, kept_entries(cache).size
      assert_equal first, picture(cached_game(folder, cache)), "a pack read back plays as the one it was made from"

      blank_the_cached_walls(cache)

      refute_equal first, picture(cached_game(folder, cache)), "the second build reads the kept pack, not the routine"
    end
  end

  def test_a_changed_routine_makes_the_pack_again
    Dir.mktmpdir do |folder|
      cache = File.join(folder, "packs")
      first = picture(cached_game(folder, cache))
      blank_the_cached_walls(cache)

      assert_equal first, picture(cached_game(folder, cache, swapped: true))
      assert_equal 2, kept_entries(cache).size
    end
  end

  # The key is made from the copy's bytes themselves, so a different copy makes its pack again even
  # where it says it has the SHA-1 of the copy kept before.
  def test_a_different_copy_makes_the_pack_again_whatever_its_sha1_says
    Dir.mktmpdir do |folder|
      cache = File.join(folder, "packs")
      program = halting_program
      kept = VBlank::Original::PackCache.new(cache)
      first = cached_walls(kept, UnpackingOfCopy.new(program: program, copy_bytes: "one copy")) { "first" }
      second = cached_walls(kept, UnpackingOfCopy.new(program: program, copy_bytes: "another copy")) { "second" }

      assert_equal %w[first second], [first, second]
      assert_equal 2, kept_entries(cache).size
    end
  end

  # A game's own test that plays its routine itself keeps the slots it wrote, and reads them back
  # the next time without playing it.
  def test_slots_a_test_kept_are_read_back_without_playing_the_routine_again
    Dir.mktmpdir do |folder|
      kept = VBlank::Original::PackCache.new(folder)
      unpacking = UnpackingOfCopy.new(program: halting_program, copy_bytes: "a copy")
      first = kept.slot_bytes(unpacking) { { walls: "first".b, heights: "\1\2".b } }
      second = kept.slot_bytes(unpacking) { flunk "the routine played again" }

      assert_equal({ walls: "first", heights: "\1\2" }, first)
      assert_equal first, second
    end
  end

  def test_an_entry_that_cannot_be_read_is_made_again
    Dir.mktmpdir do |folder|
      cache = File.join(folder, "packs")
      first = picture(cached_game(folder, cache))
      kept_entries(cache).each { |path| File.binwrite(path, "not a pack") }

      assert_equal first, picture(cached_game(folder, cache))
    end
  end

  def test_an_entry_no_build_has_read_for_a_week_is_pruned_when_the_next_is_stored
    Dir.mktmpdir do |folder|
      cache = File.join(folder, "packs")
      FileUtils.mkdir_p(cache)
      old = File.join(cache, "old#{VBlank::Original::PackCache::ENTRY_EXTENSION}")
      File.binwrite(old, Marshal.dump({}))
      eight_days_ago = Time.now - (8 * 86_400)
      File.utime(eight_days_ago, eight_days_ago, old)

      picture(cached_game(folder, cache))

      refute File.exist?(old)
      assert_equal 1, kept_entries(cache).size
    end
  end

  # Builds on threads of one process that miss together each store the bytes they made, and none
  # takes the half-written entry of another from under it. Each thread waits for every other to
  # have missed before it stores, so they store together; the race is tried for several copies,
  # each a key of its own, since one try can pass by luck.
  def test_builds_on_threads_that_miss_together_keep_one_entry_and_say_nothing
    Dir.mktmpdir do |folder|
      cache = VBlank::Original::PackCache.new(folder)
      program = halting_program
      said = warnings_from do
        COPIES_TRIED.times { |copy| store_on_threads_at_once(cache, UnpackingOfCopy.new(program: program, copy_bytes: "copy-#{copy}")) }
      end

      assert_empty said
      assert_equal COPIES_TRIED, Dir.glob(File.join(folder, "*")).size, "one entry for each copy, and nothing half-written"
    end
  end

  # Windows refuses a rename over a file somebody has open. Where another build stored the entry
  # for the same key first and still has it open, that entry holds the same bytes: a hit.
  def test_a_build_whose_entry_another_stored_first_and_holds_open_says_nothing
    Dir.mktmpdir do |folder|
      cache = VBlank::Original::PackCache.new(folder)
      unpacking = UnpackingOfCopy.new(program: halting_program, copy_bytes: "a copy")
      walls = nil
      said = warnings_from do
        held = nil
        walls = cached_walls(cache, unpacking) do
          cached_walls(cache, unpacking) { "walls" }
          held = File.open(kept_entries(folder).fetch(0), "rb")
          "walls"
        end
      ensure
        held&.close
      end

      assert_equal "walls", walls
      assert_empty said
      assert_equal 1, Dir.glob(File.join(folder, "*")).size, "the other build's entry, and nothing half-written"
    end
  end

  # A folder standing where the entry goes is a rename no build can make, with no entry to read.
  def test_an_entry_that_cannot_be_written_is_said_and_the_build_goes_on
    Dir.mktmpdir do |folder|
      cache = VBlank::Original::PackCache.new(folder)
      unpacking = UnpackingOfCopy.new(program: halting_program, copy_bytes: "a copy")
      cached_walls(cache, unpacking) { "walls" }
      entry = kept_entries(folder).fetch(0)
      File.delete(entry)
      Dir.mkdir(entry)

      walls = nil
      said = warnings_from { walls = cached_walls(cache, unpacking) { "walls" } }

      assert_equal "walls", walls
      assert_includes said, "The data pack was not cached"
    end
  end

  # An entry of the same name but shorter is not the one this build made, so a rename refused
  # over it is said. Windows refuses the rename because the entry is held open. Other systems
  # rename over an open file, and refuse it in a folder nobody can write.
  def test_a_shorter_entry_that_cannot_be_replaced_is_said
    Dir.mktmpdir do |folder|
      cache = VBlank::Original::PackCache.new(folder)
      unpacking = UnpackingOfCopy.new(program: halting_program, copy_bytes: "a copy")
      walls = nil
      said = warnings_from do
        held = nil
        made = cache.pack(unpacking, sha1: CACHED_SHA1, build_version: "1") do |path|
          cached_walls(cache, unpacking) { "short" }
          held = File.open(kept_entries(folder).fetch(0), "rb")
          Pack.holding({ walls: "walls much longer than the other's" }, sha1: CACHED_SHA1, build_version: "1").write(path)
          # Only once this build's own entry is written, which needs the folder too.
          File.chmod(0o555, folder)
        end
        walls = made.bytes_of(:walls)
      ensure
        held&.close
        File.chmod(0o755, folder)
      end

      assert_equal "walls much longer than the other's", walls
      assert_includes said, "The data pack was not cached"
    end
  end

  # A file somebody holds open, as a virus scanner does a moment after it is written, can be
  # neither renamed nor removed on Windows. The build goes on with the pack it made.
  def test_a_build_goes_on_where_its_half_written_entry_is_held_open
    Dir.mktmpdir do |folder|
      cache = VBlank::Original::PackCache.new(folder)
      unpacking = UnpackingOfCopy.new(program: halting_program, copy_bytes: "a copy")
      made = nil
      held = nil
      warnings_from do
        made = cache.pack(unpacking, sha1: CACHED_SHA1, build_version: "1") do |path|
          Pack.holding({ walls: "walls" }, sha1: CACHED_SHA1, build_version: "1").write(path)
          held = File.open(path, "rb")
        end
      ensure
        held&.close
      end

      assert_equal "walls", made.bytes_of(:walls)
    end
  end

  # Windows also refuses to open an entry while a rename replaces it, so a build that reads as
  # others store takes that for a miss and goes on. A race reaches it, so it tries several copies.
  def test_a_build_reading_an_entry_while_others_store_it_goes_on
    Dir.mktmpdir do |folder|
      cache = VBlank::Original::PackCache.new(folder)
      program = halting_program
      said = warnings_from do
        COPIES_TRIED.times do |copy|
          unpacking = UnpackingOfCopy.new(program: program, copy_bytes: "copy-#{copy}")
          store_on_threads_at_once(cache, unpacking) { 20.times { cached_walls(cache, unpacking) { "\1".b * 65_536 } } }
        end
      end

      assert_empty said
    end
  end

  COPIES_TRIED = 10
  THREADS_STORING = 8
  THREADS_READING = 3

  # What the cache asks of an unpacking: its program and the copy it reads.
  UnpackingOfCopy = Data.define(:program, :copy_bytes)

  # THREADS_STORING builds of one copy on threads, every one missing before any stores. A block is
  # run on THREADS_READING more threads while they store.
  private def store_on_threads_at_once(cache, unpacking, &reading)
    missed = Queue.new
    go = Queue.new
    threads = Array.new(THREADS_STORING) do
      Thread.new do
        cached_walls(cache, unpacking) do
          missed << true
          go.pop
          "\1".b * 65_536
        end
      rescue StandardError
        # Counted as a miss, so the others go on and the join below raises this error.
        missed << true
        raise
      end
    end
    THREADS_STORING.times { missed.pop }
    threads += Array.new(THREADS_READING) { Thread.new(&reading) } if reading
    THREADS_STORING.times { go << true }
    threads.each(&:join)
  end

  # What the block warns. Minitest's capture_io takes a lock no test in a Ractor can read, and
  # $stderr is this Ractor's own, so it is swapped here, for the block's threads too.
  private def warnings_from
    said = StringIO.new
    before = $stderr
    $stderr = said
    yield
    said.string
  ensure
    $stderr = before
  end

  private def halting_program
    builder = VBlank::Builder.new
    builder.halt
    builder.finalize_program
    builder.program
  end

  def test_a_build_with_no_cache_keeps_nothing
    Dir.mktmpdir do |folder|
      picture(game_program(lambda do |builder|
  pack = builder.data_pack(from: original(folder), version: "1") do |slots|
    slots.colors :palette, at: PALETTE_AT, count: 16
    slots.tiles :walls, count: 2
    slots.numbers :heights, count: HEIGHTS.length, width: :byte, signed: false
    slots.fill_from_copy do |copy, into|
      copy.copy_bytes at: TILES_AT, count: 64, into: into[:walls]
      copy.copy_bytes at: SPEEDS_AT, count: HEIGHTS.length, into: into[:heights]
    end
  end
  [pack[:palette], pack[:walls].tile(0), pack[:walls].tile(1), builder.table(:speeds, pack[:heights])]
end))

      assert_empty Dir.glob(File.join(folder, "**", "*.pack"))
    end
  end
end
