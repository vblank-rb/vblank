# frozen_string_literal: true

require "test_helper"
require "early_try_games"
require "random_walker"
require "stringio"

# Trying a read as nil before the build has settled saves readings. A refused try changes nothing:
# the cartridge is the one a build that tries no read early makes.
class TestEarlyTriesCartridge < Minitest::Test
  # Each random game is a class loaded from a file as the test runs, which changes the whole
  # process.
  runs_on_the_main_ractor!

  # Random games (RandomWalker) that try reads early.
  SEEDS = [120, 29, 93, 57, 4, 16, 7, 68, 47, 30, 77, 49].freeze

  def test_a_refused_try_kept_in_a_local_leaves_nothing_in_the_cartridge
    assert_same_cartridge(&EarlyTryGames.kept_in_a_local)
  end

  def test_a_refused_try_kept_in_a_member_leaves_nothing_in_the_cartridge
    assert_same_cartridge(&EarlyTryGames.kept_in_a_member)
  end

  def test_a_try_refused_by_a_later_build_leaves_nothing_in_the_cartridge
    assert_same_cartridge(&EarlyTryGames.refused_on_a_line_walked_later)
  end

  def test_a_try_put_in_an_array_later_leaves_nothing_in_the_cartridge
    assert_same_cartridge(&EarlyTryGames.put_in_an_array_on_a_line_walked_later)
  end

  def test_refused_tries_leave_the_cartridge_of_a_build_with_none
    assert_same_cartridge(&EarlyTryGames.refused_read_beside_one_that_is_popped)
    assert_same_cartridge(&EarlyTryGames.refused_a_stage_at_a_time)
  end

  # Tries that hold: the same cartridge from fewer readings.
  def test_tries_that_hold_make_the_same_cartridge
    assert_same_cartridge do
      items = [1, 2, 3]
      queue = [4]
      at = sum = 0
      game_loop do
        at += 1
        _unread = items[at]
        value = queue.pop
        sum += value || 2
        queue << at if at.even?
      end
    end
  end

  def test_random_games_make_the_same_cartridge
    Dir.mktmpdir("early_tries") do |folder|
      SEEDS.each do |seed|
        path = File.join(folder, "random_walk_#{seed}.rb")
        File.write(path, RandomWalker.source(seed))
        load path
        assert_same_cartridge("seed #{seed}", &Object.const_get(RandomWalker.module_name(seed)).game)
      end
    end
  end

  private def assert_same_cartridge(case_name = "the game", &game)
    early = cartridge(&game)
    Ractor.current[:ruby_compiler_early_tries] = false
    assert early == cartridge(&game), "#{case_name}: trying a read early made another cartridge"
  ensure
    Ractor.current[:ruby_compiler_early_tries] = nil
  end

  private def cartridge(&game) = VBlank.build("EARLY", console: :gba, out: StringIO.new, err: StringIO.new, &game).buffer
end
