# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "made_up_original"

# A game that names no `cache:` has its tests keep packs all the same, so a test run unpacks a copy
# once and every later process reads the kept pack. The answer key is the same game with no cache.
class TestPackCacheDefaultFolder < Minitest::Test
  include MadeUpOriginal

  # How many times the routine's block was built. Not a plain number: a number the block holds is
  # part of what the routine is declared from, and would change it.
  Counter = Struct.new(:count)

  # The made-up port with no `cache:`, +built+ counting the builds of its routine.
  private def game_without_cache(folder, built)
    game_program(lambda do |builder|
      pack = builder.data_pack(from: original(folder), version: "1") do |slots|
        slots.colors :palette, at: PALETTE_AT, count: 16
        slots.tiles :walls, count: 2
        slots.numbers :heights, count: HEIGHTS.length, width: :byte, signed: false
        slots.fill_from_copy do |copy, into|
          built.count += 1
          copy.unpack_lz77 at: LZ77_AT, into: into[:walls]
          copy.unpack_rle at: RLE_AT, into: into[:heights]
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
end
