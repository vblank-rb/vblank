# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "vblank/live"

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

  # --- kinds VBlank wrote once and no longer writes ---

  private def with_cache_root
    Dir.mktmpdir do |folder|
      root = File.join(File.realpath(folder), ".cache", "vblank")
      FileUtils.mkdir_p(root)
      yield root
    end
  end

  private def folder_used(root, name, days_ago:)
    path = File.join(root, name)
    FileUtils.mkdir_p(path)
    File.write(File.join(path, "file"), "x")
    stamp = Time.now - (days_ago * 86_400)
    File.utime(stamp, stamp, File.join(path, "file"), path)
    path
  end

  private def listed(root) = Dir.children(root).reject { it.start_with?(".") }.sort

  def test_a_retired_kind_goes_once_unused_past_the_age
    with_cache_root do |root|
      folder_used(root, "game_files", days_ago: 30)

      CacheFolder.prune_retired_kinds(root)

      assert_empty listed(root)
    end
  end

  def test_a_retired_kind_still_in_use_stays
    with_cache_root do |root|
      folder_used(root, "game_files", days_ago: 1)

      CacheFolder.prune_retired_kinds(root)

      assert_equal ["game_files"], listed(root)
    end
  end

  # A game names kinds of its own (CartridgeCache's kind:), and a running test may be reading one.
  def test_a_kind_a_game_names_itself_is_never_removed_however_old
    with_cache_root do |root|
      folder_used(root, "builds-from-the-pack", days_ago: 400)
      folder_used(root, "game_files", days_ago: 400)

      CacheFolder.prune_retired_kinds(root)

      assert_equal ["builds-from-the-pack"], listed(root)
    end
  end

  def test_a_current_kind_is_never_removed_for_its_age
    with_cache_root do |root|
      CacheFolder::KINDS.each { |kind| folder_used(root, kind, days_ago: 400) }

      CacheFolder.prune_retired_kinds(root)

      assert_equal CacheFolder::KINDS.sort, listed(root)
    end
  end

  def test_no_kind_is_both_current_and_retired
    assert_empty CacheFolder::KINDS & CacheFolder::RETIRED_KINDS
  end

  def test_a_folder_that_is_not_a_vblank_cache_is_never_pruned
    Dir.mktmpdir do |folder|
      stale = folder_used(File.realpath(folder), "game_files", days_ago: 400)

      CacheFolder.prune_retired_kinds(File.realpath(folder))

      assert_path_exists stale
    end
  end

  # The list is held to the library. A kind written and not listed would not be removed, but the
  # list must say what is there.
  def test_every_kind_the_library_names_is_in_the_list
    sources = Dir.glob(File.join(VBlank.root, "lib", "**", "*.rb"))
    named = sources.flat_map do |file|
      # A comment's example is no kind
      text = File.readlines(file).reject { it.lstrip.start_with?("#") }.join
      text.scan(/(?:CacheFolder|KeptFolder)\.for\(\s*"([\w-]+)"/).flatten +
        text.scan(/"\.cache", "vblank", "([\w-]+)"/).flatten +
        text.scan(/File\.join\([^()\n]*"vblank", "([\w-]+)"\)/).flatten
    end.uniq

    assert_empty named - CacheFolder::KINDS
    assert_includes named, "known"
  end

  # A kind named by a variable cannot be read from the source, so each such caller is named here.
  def test_a_kind_chosen_by_a_variable_is_in_a_known_caller
    callers = Dir.glob(File.join(VBlank.root, "lib", "**", "*.rb")).select do |file|
      File.read(file).match?(/(?:CacheFolder|KeptFolder)\.for\(\s*[a-z@]/)
    end.map { it.delete_prefix("#{VBlank.root}/") }

    # KeptFolder hands its kind to CacheFolder, and CartridgeCache takes its kind from its caller
    # (default "builds")
    expected = %w[lib/vblank/cartridge/kept_folder.rb lib/vblank/testing/cartridge_cache.rb]
    assert_equal expected, callers.sort
  end

  def test_the_folder_written_games_keep_is_one_of_the_kinds
    root = VBlank::Live::WrittenGames.root(env: {}, home: "/home/someone", mac: false)

    assert_equal "/home/someone/.cache/vblank", File.dirname(root)
    assert_includes CacheFolder::KINDS, File.basename(root)
  end
end
