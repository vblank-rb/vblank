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

  # How many times the routine's block was built. Not a plain number: a number the block holds is
  # part of what the routine is declared from, and would change it.
  Counter = Struct.new(:count)

  # The made-up port with no `cache:`, +built+ counting the builds of its routine.
  private def game_without_cache(folder, built, **options)
    game_program(lambda do |builder|
      pack = builder.data_pack(from: original(folder), version: "1", **options) do |slots|
        slots.colors :palette, at: PALETTE_AT, count: 16
        slots.tiles :walls, count: 2
        slots.numbers :heights, count: HEIGHTS.length, width: :byte, signed: false
        slots.fill_from_copy do |copy, into|
          built.count += 1
          copy.copy_bytes at: TILES_AT, count: 64, into: into[:walls]
          copy.copy_bytes at: SPEEDS_AT, count: HEIGHTS.length, into: into[:heights]
        end
      end
      [pack[:palette], pack[:walls].tile(0), pack[:walls].tile(1), builder.table(:speeds, pack[:heights])]
    end)
  end

  private def picture(program) = game_player.run(program, frames: 3).screen.to_a

  private def with_pack_setting(value, &) = VBlank::Original::PackCache.with_default_folder(value, &)

  def test_a_second_build_reads_the_pack_the_first_kept_in_the_folder_the_setting_names
    Dir.mktmpdir do |folder|
      with_pack_setting(File.join(folder, "packs")) do
        built = Counter.new(0)
        first = picture(game_without_cache(folder, built))
        VBlank::Original::RoutineBuild.forget_built
        second = picture(game_without_cache(folder, built))

        assert_equal 1, built.count
        assert_equal first, second
        refute_empty Dir.glob(File.join(folder, "packs", "*.pack"))
      end
    end
  end

  def test_the_setting_set_to_zero_keeps_nothing
    Dir.mktmpdir do |folder|
      with_pack_setting("0") do
        built = Counter.new(0)
        picture(game_without_cache(folder, built))
        VBlank::Original::RoutineBuild.forget_built
        picture(game_without_cache(folder, built))

        assert_equal 2, built.count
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
        built = Counter.new(0)
        first = game_without_cache(folder, built)
        first_pack = picture(first)
        VBlank::Original::RoutineBuild.forget_built
        second_pack = picture(game_without_cache(folder, built))

        assert_equal 1, built.count
        assert_equal first_pack, second_pack
      end
    end
  end

  def test_cache_false_keeps_nothing_even_with_a_default_folder
    Dir.mktmpdir do |folder|
      with_pack_setting(File.join(folder, "packs")) do
        built = Counter.new(0)
        picture(game_without_cache(folder, built, cache: false))
        VBlank::Original::RoutineBuild.forget_built
        picture(game_without_cache(folder, built, cache: false))

        assert_equal 2, built.count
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
end
