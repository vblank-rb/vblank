# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"

# Every cache VBlank keeps for a game is in one folder of the game's own repository, and nothing in
# that folder can be committed by a plain `git add`.
class TestCacheFolder < Minitest::Test
  CacheFolder = VBlank::Cartridge::CacheFolder

  private def with_repository
    Dir.mktmpdir do |folder|
      root = File.realpath(folder)
      FileUtils.mkdir_p(File.join(root, ".git"))
      FileUtils.mkdir_p(File.join(root, "games", "rocket", "lib"))
      yield root, File.join(root, "games", "rocket", "lib", "rocket.rb")
    end
  end

  def test_a_kind_of_cache_is_a_folder_of_its_own_in_the_games_repository
    with_repository do |root, game_file|
      assert_equal File.join(root, ".cache", "vblank", "packs"), CacheFolder.for("packs", from: game_file)
      assert_equal File.join(root, ".cache", "vblank", "known"), CacheFolder.for("known", from: game_file)
    end
  end

  def test_the_folder_ignores_everything_in_it
    with_repository do |root, game_file|
      CacheFolder.for("packs", from: game_file)

      assert_equal "*\n", File.read(File.join(root, ".cache", "vblank", ".gitignore"))
    end
  end

  def test_a_worktree_whose_git_is_a_file_is_a_repository_too
    with_repository do |root, game_file|
      FileUtils.rm_rf(File.join(root, ".git"))
      File.write(File.join(root, ".git"), "gitdir: elsewhere\n")

      assert_equal File.join(root, ".cache", "vblank", "packs"), CacheFolder.for("packs", from: game_file)
    end
  end

  def test_a_game_outside_any_repository_keeps_its_caches_in_the_users_folder
    Dir.mktmpdir do |folder|
      assert_equal File.join(Dir.home, ".cache", "vblank", "packs"), CacheFolder.for("packs", from: File.join(File.realpath(folder), "rocket.rb"))
    end
  end
end
