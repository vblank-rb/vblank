# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"
require "vblank/testing/cartridge_cache"

# A game's test helper sets once that the run builds its cartridges unmeasured
# (Testing.build_unmeasured), so a scene helper shared with the game's films, which builds the
# game's cartridge itself, skips the measuring build in the tests and keeps measuring in a film.
# Measuring plays the cartridge in the emulator, so this is the Advance's run alone.
class TestBuildUnmeasured < Minitest::Test
  # Every test sets the run's setting, which the whole process shares.
  runs_on_the_main_ractor!

  MEASURING = "Building once to measure"

  def teardown
    VBlank::Cartridge::Game.unmeasured_builds = nil
  end

  private def dot_game
    VBlank.game("DOT", consoles: %i[gba]) do
      screen :bitmap
      game_loop do
        pixel 10, 10, :red
        wait_vblank
      end
    end
  end

  # The phases a build of +game+ printed, as a scene helper calls it.
  private def phases_of_build(game, **how)
    said = StringIO.new
    game.build_rom(out: StringIO.new, err: StringIO.new, progress: VBlank::Messages::Progress.to(said), **how)
    said.string
  end

  def test_a_build_measures_where_the_run_set_nothing
    assert_includes phases_of_build(dot_game), MEASURING
  end

  def test_a_run_set_unmeasured_builds_without_measuring
    VBlank::Testing.build_unmeasured

    refute_includes phases_of_build(dot_game), MEASURING
  end

  def test_a_build_asking_to_measure_still_measures
    VBlank::Testing.build_unmeasured

    assert_includes phases_of_build(dot_game, profile: true), MEASURING
  end

  # With the run's cache, the helper's build is kept: a later run, with a cache of its own on the same
  # folder, reads it rather than building.
  def test_a_build_with_the_runs_cache_is_read_back_by_a_later_run
    Dir.mktmpdir do |folder|
      game = dot_game
      VBlank::Testing.build_unmeasured(cache: VBlank::Testing::CartridgeCache.new(folder))
      first = game.build_rom(out: StringIO.new, err: StringIO.new)
      later = VBlank::Testing::CartridgeCache.new(folder)
      VBlank::Testing.build_unmeasured(cache: later)
      again = game.build_rom(out: StringIO.new, err: StringIO.new)
      said = StringIO.new
      later.report(said)

      # The report counts every ask on the folder since the later cache was made: the first build too.
      assert_match(/1 hits, 1 misses/, said.string)
      assert_equal first.buffer, again.buffer
      assert_equal game.build_rom(profile: false, out: nil, err: nil, from_cache: false).buffer, again.buffer
    end
  end
  # A game that names a cache for its whole game keeps that build apart: a slice's build goes to
  # the run's cache, and the whole game's to the other, so many small builds never push out the few
  # big ones. The whole game is the handle a test of test/whole/ plays (Game#as_whole_game): the
  # cache goes by that mark and not by the handle's shape, since a game's helper may build its whole
  # game with a setting always given.
  def test_the_whole_game_is_built_through_a_cache_of_its_own
    Dir.mktmpdir do |slices_folder|
      Dir.mktmpdir do |whole_folder|
        VBlank::Testing.build_unmeasured(cache: VBlank::Testing::CartridgeCache.new(slices_folder),
                                         whole_cache: VBlank::Testing::CartridgeCache.new(whole_folder))
        game = sliced_dot_game
        whole = game.as_whole_game
        slice = game.with_features(:dot)

        whole.build_rom(out: nil, err: nil)
        slice.build_rom(out: nil, err: nil)

        assert_equal [whole.build_rom(out: nil, err: nil, from_cache: false).buffer], kept_buffers(whole_folder)
        assert_equal [slice.build_rom(out: nil, err: nil, from_cache: false).buffer], kept_buffers(slices_folder)
      end
    end
  end

  # A game whose helper always passes a setting has a whole game that is a cut by its shape: the
  # mark is what tells it from a slice.
  def test_a_whole_game_with_a_setting_always_given_is_still_the_whole_game
    Dir.mktmpdir do |slices_folder|
      Dir.mktmpdir do |whole_folder|
        VBlank::Testing.build_unmeasured(cache: VBlank::Testing::CartridgeCache.new(slices_folder),
                                         whole_cache: VBlank::Testing::CartridgeCache.new(whole_folder))
        always = sliced_dot_game.with_settings(console_format: true)

        always.as_whole_game.build_rom(out: nil, err: nil)
        always.build_rom(out: nil, err: nil)

        assert_equal 1, kept_buffers(whole_folder).size
        assert_equal 1, kept_buffers(slices_folder).size
      end
    end
  end

  # The cartridge in each file of the cache folder +folder+, as bytes.
  private def kept_buffers(folder)
    Dir.glob(File.join(folder, "**", "*.marshal")).map { |file| Marshal.load(File.binread(file)).buffer } # rubocop:disable Security/MarshalLoad -- written by CartridgeCache
  end

  def test_without_a_cache_of_its_own_the_whole_game_goes_to_the_runs
    Dir.mktmpdir do |folder|
      VBlank::Testing.build_unmeasured(cache: VBlank::Testing::CartridgeCache.new(folder))

      sliced_dot_game.as_whole_game.build_rom(out: nil, err: nil)

      assert_equal 1, Dir.glob(File.join(folder, "**", "*.marshal")).size
    end
  end

  def test_a_whole_cache_is_a_kind_of_its_own
    assert_equal "whole", VBlank::Testing::CartridgeCache::WHOLE_KIND
    Dir.mktmpdir do |folder|
      whole = VBlank::Testing::CartridgeCache.whole(env: { "VBLANK_CACHE_WHOLE_PATH" => File.join(folder, "whole") })

      assert_kind_of VBlank::Testing::CartridgeCache, whole
    end
  end

  private def sliced_dot_game
    VBlank.game("DOT", consoles: %i[gba], features: { dot: [], extra: [] }) do
      screen :bitmap
      setting :console_format, false
      game_loop do
        pixel 10, 10, :red if feature?(:dot)
        wait_vblank
      end
    end
  end
end
