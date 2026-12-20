# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "json"
require "tmpdir"
require "vblank/testing/cartridge_cache"

# A game's own kind of cache is a kept folder: marked, with the limits the game sets, and a person's
# settings win.
class TestCartridgeCacheKept < Minitest::Test
  runs_on_the_main_ractor! # the folder is found from the working folder, which this changes

  def setup
    @repository = File.realpath(Dir.mktmpdir("cartridge-cache-kept"))
    FileUtils.mkdir_p(File.join(@repository, ".git"))
  end

  def teardown
    FileUtils.rm_rf(@repository)
  end

  private def marker_of(kind)
    JSON.parse(File.read(File.join(@repository, ".cache", "vblank", kind, ".kept")))
  end

  def test_a_kind_a_game_names_is_a_kept_folder_with_the_days_the_game_sets
    Dir.chdir(@repository) do
      VBlank::Testing::CartridgeCache.new(kind: "from-the-pack", days: 30, env: {})
    end

    assert_equal 30, marker_of("from-the-pack").fetch("days")
  end

  # The whole game's builds are a kind of their own, in `.cache/vblank/whole` beside the slices'.
  def test_the_whole_games_cache_is_the_kind_whole
    Dir.chdir(@repository) { VBlank::Testing::CartridgeCache.whole(env: {}) }

    assert File.file?(File.join(@repository, ".cache", "vblank", "whole", ".kept"))
    refute File.exist?(File.join(@repository, ".cache", "vblank", "builds"))
  end

  def test_a_persons_days_win_over_the_games
    Dir.chdir(@repository) do
      VBlank::Testing::CartridgeCache.new(kind: "from-the-pack", days: 30,
                                          env: { "VBLANK_CACHE_FROM_THE_PACK_DAYS" => "3" })
    end

    assert_equal 3, marker_of("from-the-pack").fetch("days")
  end

  def test_a_cartridge_is_several_files_so_no_size_cap_is_set_unless_a_person_sets_one
    folder = File.join(@repository, ".cache", "vblank", "from-the-pack")
    big = File.join(folder, "library", "big.marshal")
    FileUtils.mkdir_p(File.dirname(big))
    File.open(big, "wb") { |file| file.truncate(300 * 1024 * 1024) } # sparse: 300 MB on paper
    long_ago = Time.now - (2 * 86_400)
    File.utime(long_ago, long_ago, big, File.dirname(big))
    Dir.chdir(@repository) { VBlank::Testing::CartridgeCache.new(kind: "from-the-pack", env: {}) }

    assert_path_exists big

    FileUtils.rm_f(File.join(folder, ".pruned"))
    Dir.chdir(@repository) do
      env = { "VBLANK_CACHE_MB" => "100" }
      VBlank::Testing::CartridgeCache.new(kind: "from-the-pack", env: env)
    end

    refute_path_exists big
  end
end
