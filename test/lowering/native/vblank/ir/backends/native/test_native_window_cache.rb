# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A window build keeps SDL, which takes a while to compile and is the same for every game, and
# lets go of what it compiled of a game once the folder is big. Left to zig, every game's compiled
# files went into the one folder SDL is kept in and stayed there, which reached 24 GB.
class TestNativeWindowCache < Minitest::Test
  Native = VBlank::IR::Backends::Native
  Zig = Native::Zig
  # A folder only these tests build in, in any checkout. No other window build takes its lock, which
  # would stop the clearing these tests look at. SDL is compiled into it the first time and kept.
  OWN_CACHE = File.join(Dir.home, ".cache", "vblank", "native-cache-test").freeze

  # These tests take turns in that folder, since a run plays them in several processes at once,
  # as another checkout's can, and one building there stops another's clearing.
  def setup
    super
    FileUtils.mkdir_p(OWN_CACHE)
    @turn = File.open("#{OWN_CACHE}.turn", File::CREAT | File::RDWR)
    @turn.flock(File::LOCK_EX)
    @cache_before = ENV.fetch("VBLANK_CACHE_NATIVE_PATH", nil)
    ENV["VBLANK_CACHE_NATIVE_PATH"] = OWN_CACHE
  end

  def teardown
    ENV["VBLANK_CACHE_NATIVE_PATH"] = @cache_before
    @turn&.close
    super
  end

  private def game_counting_by(step)
    VBlank.game("WINCACHE#{step}", consoles: %i[gba]) do
      screen :bitmap
      counter = var :"counter_#{step}", 0
      game_loop { counter += step }
    end
  end

  private def build(step)
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_counting_by(step), File.join(dir, "game"), err: nil)
      assert_path_exists exe
    end
  end

  # What SDL compiled in the folder, with when each file was written, and what the folder holds
  # besides. Taken with no build running in the folder, so nothing is half written.
  private def kept_now
    Zig.with_sdl_cache_alone(nil) do |kept|
      record = File.join(kept, Zig::SDL_CACHE_RECORD)
      listed = File.readlines(record, chomp: true)
      # The objects and libraries, under the names either system gives them, not zig's notes on
      # them, which it writes again whenever it reads them.
      sdl_files = listed.grep(%r{\Ao/}).flat_map { |entry| Dir.glob(File.join(kept, entry, "**", "*")) << File.join(kept, entry) }
                        .select { |path| path.end_with?(".o", ".a", ".obj", ".lib") && File.file?(path) }
      { record_time: File.mtime(record), sdl_times: sdl_files.to_h { |path| [path, File.mtime(path)] },
        others: Zig.cache_entries(kept) - listed }
    end
  end

  def test_games_built_with_a_window_are_cleared_from_the_kept_folder_and_sdl_is_not_compiled_again
    build(1) # may compile SDL, and keeps it
    before = kept_now
    build(2)
    build(3)
    after_builds = kept_now

    refute_empty before.fetch(:sdl_times), "SDL's files are on the record"
    assert_equal before.fetch(:sdl_times), after_builds.fetch(:sdl_times), "SDL's files were written again"
    assert_equal before.fetch(:record_time), after_builds.fetch(:record_time), "SDL was compiled again"

    Zig.with_sdl_cache(nil, most_bytes: 0) { nil } # a folder past its bound is cleared after the build
    cleared = kept_now

    assert_empty cleared.fetch(:others), "a game's compiled files were kept"
    assert_equal before.fetch(:sdl_times), cleared.fetch(:sdl_times), "clearing took SDL's files"
    assert_equal before.fetch(:record_time), cleared.fetch(:record_time)
  end

  def test_a_game_built_again_is_found_in_the_folder_and_built_once_it_was_cleared
    build(4)
    build(4)
    Zig.with_sdl_cache(nil, most_bytes: 0) { nil }
    build(4)
  end

  # A folder made for another build file or zig is removed once nothing has used it for days, only
  # when nobody is building in it, and its lock file stays, since a build holding a lock on a file
  # that was removed shares it with no one.
  def test_a_folder_for_another_build_file_goes_when_unused_and_its_lock_file_stays
    build(5)
    old = File.join(Zig.sdl_build_cache_dir, "sdl-cache-000000000000-test-old")
    recent = File.join(Zig.sdl_build_cache_dir, "sdl-cache-000000000001-test-recent")
    busy = File.join(Zig.sdl_build_cache_dir, "sdl-cache-000000000002-test-busy")
    [old, recent, busy].each do |folder|
      FileUtils.mkdir_p(folder)
      FileUtils.touch("#{folder}.lock")
    end
    long_ago = Time.now - ((Zig::SDL_CACHE_UNUSED_DAYS + 1) * 24 * 60 * 60)
    [old, busy].each { |folder| File.utime(long_ago, long_ago, "#{folder}.lock") }

    File.open("#{busy}.lock", File::RDWR) do |lock|
      lock.flock(File::LOCK_SH) # a build running in it
      Zig.with_sdl_cache(nil, most_bytes: 0) { nil }
    end

    refute_path_exists old
    assert_path_exists "#{old}.lock"
    assert_path_exists recent
    assert_path_exists busy
  ensure
    [old, recent, busy].compact.each { |folder| FileUtils.rm_rf([folder, "#{folder}.lock"]) }
  end
end
