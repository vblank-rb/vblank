# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "made_up_original"

# A build whose pack is kept builds no unpacking routine. Building a port's routine takes a big
# port many seconds, and a build drawn from a kept pack used to build it all the same, only to work
# out the pack's key. The pack cache now keeps, beside each pack, what the routine was built from:
# the files read while it was built, each with its digest. A later build whose files are unchanged
# reads the pack without building the routine. The answer key is the same game built with no cache.
class TestPackCacheRoutineIndex < Minitest::Test
  include MadeUpOriginal

  # The made-up port, its walls unpacked only where the file +choice+ holds "unpack". The file is
  # read as the game file loads, before the pack is declared (#read_levels): the compiled routine
  # itself cannot open a file.
  private def game_choosing_walls(folder, cache, choice) = game_reading_levels(folder, cache, read_levels(choice))

  # How many routines were built (not handed out again) since +before+, a RoutineBuild.builds_made.
  private def routines_built_since(before) = VBlank::Original::RoutineBuild.builds_made - before

  private def picture(program) = game_player.run(program, frames: 3).screen.to_a

  # The picture of the game built with no cache, the file +choice+ holding +chosen+.
  private def answer(folder, chosen)
    choice = File.join(folder, "answer_choice.txt")
    File.write(choice, chosen)
    picture(game_choosing_walls(folder, nil, choice))
  end

  def test_a_second_build_with_the_pack_kept_builds_no_routine
    in_ignored_folder do |folder|
      builds_before = VBlank::Original::RoutineBuild.builds_made
      choice = File.join(folder, "choice.txt")
      File.write(choice, "unpack")
      first = picture(game_choosing_walls(folder, File.join(folder, "packs"), choice))
      second = picture(game_choosing_walls(folder, File.join(folder, "packs"), choice))

      assert_equal 1, routines_built_since(builds_before)
      assert_equal answer(folder, "unpack"), first
      assert_equal first, second
    end
  end

  # A new process has no routine built before: the cache on disk alone says the pack is kept.
  def test_a_build_with_no_routine_built_before_reads_the_kept_pack
    in_ignored_folder do |folder|
      builds_before = VBlank::Original::RoutineBuild.builds_made
      choice = File.join(folder, "choice.txt")
      File.write(choice, "unpack")
      first = picture(game_choosing_walls(folder, File.join(folder, "packs"), choice))
      VBlank::Original::RoutineBuild.forget_built
      second = picture(game_choosing_walls(folder, File.join(folder, "packs"), choice))

      assert_equal 1, routines_built_since(builds_before)
      assert_equal first, second
    end
  end

  def test_a_changed_file_the_routine_reads_builds_it_again
    in_ignored_folder do |folder|
      builds_before = VBlank::Original::RoutineBuild.builds_made
      choice = File.join(folder, "choice.txt")
      File.write(choice, "leave")
      before = picture(game_choosing_walls(folder, File.join(folder, "packs"), choice))
      File.write(choice, "unpack")
      after = picture(game_choosing_walls(folder, File.join(folder, "packs"), choice))

      assert_equal 2, routines_built_since(builds_before)
      assert_equal answer(folder, "leave"), before
      assert_equal answer(folder, "unpack"), after
      refute_equal before, after
    end
  end

  # The routine is built again where the file changed, and the program it builds is the one kept
  # before, so the pack kept for it is read and the routine is not played again.
  def test_a_file_changed_back_reads_the_pack_kept_for_it
    in_ignored_folder do |folder|
      builds_before = VBlank::Original::RoutineBuild.builds_made
      choice = File.join(folder, "choice.txt")
      cache = File.join(folder, "packs")
      File.write(choice, "unpack")
      first = picture(game_choosing_walls(folder, cache, choice))
      File.write(choice, "leave")
      picture(game_choosing_walls(folder, cache, choice))
      File.write(choice, "unpack")
      again = picture(game_choosing_walls(folder, cache, choice))

      assert_equal 3, routines_built_since(builds_before)
      assert_equal first, again
      assert_equal 2, Dir.glob(File.join(cache, "*#{VBlank::Original::PackCache::ENTRY_EXTENSION}")).size
    end
  end

  # What a port read from a file of its own before its pack is declared, as a game file reads its
  # levels as it loads. Not plain data, so only the file it was read from tells two apart.
  Levels = Struct.new(:unpack_walls)

  private def read_levels(path) = Levels.new(File.read(path).strip == "unpack")

  # The made-up port, its walls unpacked where +levels+ (read before) says so.
  private def game_reading_levels(folder, cache, levels)
    game_program(lambda do |builder|
      pack = builder.data_pack(from: original(folder), version: "1", cache: cache) do |slots|
        slots.colors :palette, at: PALETTE_AT, count: 16
        slots.tiles :walls, count: 2
        slots.numbers :heights, count: HEIGHTS.length, width: :byte, signed: false
        slots.fill_from_copy do |copy, into|
          copy.copy_bytes at: TILES_AT, count: 64, into: into[:walls] if levels.unpack_walls
          copy.copy_bytes at: SPEEDS_AT, count: HEIGHTS.length, into: into[:heights]
        end
      end
      [pack[:palette], pack[:walls].tile(0), pack[:walls].tile(1), builder.table(:speeds, pack[:heights])]
    end)
  end

  # A folder of the repository's that git ignores, since a file read outside the routine's build is
  # passed over in the machine's folder for temporary files, which holds a build's own scratch.
  # These count the routines built, so the routine is compiled, not run as plain Ruby.
  private def in_ignored_folder(&)
    VBlank::Original::PlainUnpacking.turned_off { Dir.mktmpdir("pack-cache-index-", VBlank.root.join("build").tap(&:mkpath), &) }
  end

  def test_a_changed_file_read_before_the_pack_is_declared_builds_the_routine_again
    in_ignored_folder do |folder|
      builds_before = VBlank::Original::RoutineBuild.builds_made
      path = File.join(folder, "levels.txt")
      cache = File.join(folder, "packs")
      File.write(path, "leave")
      before = picture(game_reading_levels(folder, cache, read_levels(path)))
      File.write(path, "unpack")
      after = picture(game_reading_levels(folder, cache, read_levels(path)))

      assert_equal 2, routines_built_since(builds_before)
      assert_equal picture(game_reading_levels(folder, nil, read_levels(path))), after
      refute_equal before, after
    end
  end

  # With no cache the routine is built once all the same, and later builds of the same game in
  # this process share it.
  def test_builds_with_no_cache_share_the_routine_built_first
    in_ignored_folder do |folder|
      builds_before = VBlank::Original::RoutineBuild.builds_made
      choice = File.join(folder, "choice.txt")
      File.write(choice, "unpack")
      first = picture(game_choosing_walls(folder, nil, choice))
      second = picture(game_choosing_walls(folder, nil, choice))

      assert_equal 1, routines_built_since(builds_before)
      assert_equal first, second
    end
  end

  # Reads are watched from the moment the library loads, so every other open in the process passes
  # through the watch: a file opened by its flags, as Tempfile opens one, opens as it would without it.
  def test_a_file_opened_by_its_flags_opens_with_reads_watched
    Tempfile.create("watched") do |file|
      file.write("kept")
      file.flush

      assert_equal "kept", File.read(file.path)
    end
    assert VBlank::Original::FilesRead.write_only?(File::WRONLY | File::CREAT)
    refute VBlank::Original::FilesRead.write_only?(File::RDWR | File::CREAT)
    refute VBlank::Original::FilesRead.write_only?(File::RDONLY)
  end
end
