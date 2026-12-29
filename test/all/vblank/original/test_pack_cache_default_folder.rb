# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "open3"
require "rbconfig"
require "made_up_original"

# A game that names no `cache:` keeps packs all the same, in the game's own cache folder, so a build
# unpacks a copy once and every later build reads the kept pack. `cache: false` keeps none. The answer
# key is the same game with no cache.
class TestPackCacheDefaultFolder < Minitest::Test
  include MadeUpOriginal

  # The test of a build with no harness runs Ruby, whose settings only the main Ractor reads.
  runs_on_the_main_ractor!

  # The made-up port with no `cache:`.
  private def game_without_cache(folder, **options)
    game_program(lambda do |builder|
      pack = builder.data_pack(from: original(folder), version: "1", **options) do |slots|
        slots.colors :palette, at: PALETTE_AT, count: 16
        slots.tiles :walls, count: 2
        slots.numbers :heights, count: HEIGHTS.length, width: :byte, signed: false
        slots.fill_from_copy do |copy, into|
          copy.copy_bytes at: TILES_AT, count: 64, into: into[:walls]
          copy.copy_bytes at: SPEEDS_AT, count: HEIGHTS.length, into: into[:heights]
        end
      end
      [pack[:palette], pack[:walls].tile(0), pack[:walls].tile(1), builder.table(:speeds, pack[:heights])]
    end)
  end

  private def picture(program) = game_player.run(program, frames: 3).screen.to_a

  # These count the routines built, so the routine is compiled, not run as plain Ruby.
  private def with_pack_setting(value, &)
    VBlank::Original::PlainUnpacking.turned_off { VBlank::Original::PackCache.with_default_folder(value, &) }
  end

  def test_a_second_build_reads_the_pack_the_first_kept_in_the_folder_the_setting_names
    Dir.mktmpdir do |folder|
      with_pack_setting(File.join(folder, "packs")) do
        builds_before = VBlank::Original::RoutineBuild.builds_made
        first = picture(game_without_cache(folder))
        VBlank::Original::RoutineBuild.forget_built
        second = picture(game_without_cache(folder))

        assert_equal 1, VBlank::Original::RoutineBuild.builds_made - builds_before
        assert_equal first, second
        refute_empty Dir.glob(File.join(folder, "packs", "*.pack"))
      end
    end
  end

  def test_the_setting_set_to_zero_keeps_nothing
    Dir.mktmpdir do |folder|
      with_pack_setting("0") do
        builds_before = VBlank::Original::RoutineBuild.builds_made
        picture(game_without_cache(folder))
        VBlank::Original::RoutineBuild.forget_built
        picture(game_without_cache(folder))

        assert_equal 2, VBlank::Original::RoutineBuild.builds_made - builds_before
      end
    end
  end

  def test_a_run_of_a_games_tests_keeps_packs_in_the_games_own_repository_unless_told_otherwise
    Dir.mktmpdir do |folder|
      root = File.realpath(folder)
      FileUtils.mkdir_p(File.join(root, ".git"))
      with_pack_setting("") do
        assert_equal File.join(root, ".cache", "vblank", "packs"),
                     VBlank::Original::PackCache.default_folder(from: File.join(root, "games", "rocket", "pack.rb"))
      end
    end
  end

  def test_two_builds_with_no_setting_keep_the_pack_in_the_games_cache_folder_and_make_the_same_bytes
    Dir.mktmpdir do |folder|
      root = File.realpath(folder)
      FileUtils.mkdir_p(File.join(root, ".git"))
      with_pack_setting("") do
        builds_before = VBlank::Original::RoutineBuild.builds_made
        first = game_without_cache(folder)
        first_pack = picture(first)
        VBlank::Original::RoutineBuild.forget_built
        second_pack = picture(game_without_cache(folder))

        assert_equal 1, VBlank::Original::RoutineBuild.builds_made - builds_before
        assert_equal first_pack, second_pack
      end
    end
  end

  def test_cache_false_keeps_nothing_even_with_a_default_folder
    Dir.mktmpdir do |folder|
      with_pack_setting(File.join(folder, "packs")) do
        builds_before = VBlank::Original::RoutineBuild.builds_made
        picture(game_without_cache(folder, cache: false))
        VBlank::Original::RoutineBuild.forget_built
        picture(game_without_cache(folder, cache: false))

        assert_equal 2, VBlank::Original::RoutineBuild.builds_made - builds_before
        assert_empty Dir.glob(File.join(folder, "packs", "*"))
      end
    end
  end

  def test_a_game_outside_any_repository_keeps_packs_in_the_users_folder
    Dir.mktmpdir do |folder|
      with_pack_setting("") do
        assert_equal File.join(Dir.home, ".cache", "vblank", "packs"),
                     VBlank::Original::PackCache.default_folder(from: File.join(File.realpath(folder), "pack.rb"))
      end
    end
  end

  # A command-line build loads no test harness, so it is played in a process that loads only the library.
  def test_a_command_line_build_with_no_harness_keeps_packs_in_the_games_cache_folder
    Dir.mktmpdir do |folder|
      root = File.realpath(folder)
      FileUtils.mkdir_p(File.join(root, ".git"))
      script = File.join(root, "ask.rb")
      File.write(script, <<~RUBY)
        require "vblank"
        puts VBlank::Original::PackCache.default_folder(from: ARGV.first).inspect
      RUBY
      env = { "VBLANK_PACK_CACHE" => nil }
      out, status = Open3.capture2e(env, RbConfig.ruby, "-I", File.join(VBlank.root, "lib"), script,
                                    File.join(root, "game.rb"))

      assert_predicate status, :success?, out
      assert_equal File.join(root, ".cache", "vblank", "packs").inspect, out.lines.last.strip
    end
  end

  def test_the_cache_folder_ignores_itself_before_a_pack_lands_in_it
    Dir.mktmpdir do |folder|
      root = File.realpath(folder)
      FileUtils.mkdir_p(File.join(root, ".git"))
      packs = VBlank::Cartridge::CacheFolder.for("packs", from: File.join(root, "game.rb"))

      assert_equal "*\n", File.read(File.join(root, ".cache", "vblank", ".gitignore"))
      refute_path_exists packs
    end
  end

  private def default_folder_of(from)
    cache = VBlank::Original::PackCache
    cache.with_default_folder("") { cache.default_folder(from: from) }
  end

  def test_the_default_folder_is_a_kept_folder_that_clears_itself
    Dir.mktmpdir do |folder|
      root = File.realpath(folder)
      FileUtils.mkdir_p(File.join(root, ".git"))
      from = File.join(root, "game.rb")
      packs = default_folder_of(from)
      FileUtils.touch(File.join(packs, "old.pack"), mtime: Time.now - (30 * 86_400))
      FileUtils.rm_f(File.join(packs, ".pruned"))

      default_folder_of(from)

      assert_path_exists File.join(packs, VBlank::Cartridge::KeptFolder::MARKER)
      refute_path_exists File.join(packs, "old.pack")
    end
  end

  # One variable names the folder; VBLANK_PACK_CACHE only switches the cache off.
  def test_the_switch_with_a_folder_in_it_is_refused_naming_the_variable_for_a_folder
    error = assert_raises(VBlank::Cartridge::KeptFolder::SettingError) do
      VBlank::Original::PackCache.default_folder(from: "game.rb",
                                                 env: { "VBLANK_PACK_CACHE" => "/somewhere" })
    end

    assert_includes error.message, "VBLANK_CACHE_PACKS_PATH"
  end

  def test_the_switch_set_to_zero_gives_no_folder
    off = { "VBLANK_PACK_CACHE" => "0" }

    assert_nil VBlank::Original::PackCache.default_folder(from: "game.rb", env: off)
  end

  def test_a_persons_folder_variable_names_the_packs_folder
    Dir.mktmpdir do |folder|
      mine = File.join(File.realpath(folder), "mine")
      env = { "VBLANK_CACHE_PACKS_PATH" => mine }

      assert_equal mine, VBlank::Original::PackCache.default_folder(from: "game.rb", env: env)
    end
  end
end
