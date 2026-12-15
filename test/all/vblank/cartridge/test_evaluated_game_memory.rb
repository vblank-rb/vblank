# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What a build of a plain Ruby game leaves behind. A test process builds a game for every test,
# so whatever a build leaves in memory, megabytes each time, adds up until a long run swaps the
# machine.
class TestEvaluatedGameMemory < Minitest::Test
  include RubyAnswers

  BUILDS = 12
  MARKER = "class TestEvaluatedGameMemory"

  # The parse trees of this file that are still alive after a garbage collection.
  private def live_trees_of_this_file
    GC.start
    ObjectSpace.each_object(Prism::ProgramNode).count { |tree| tree.location.slice.include?(MARKER) }
  end

  def test_builds_of_a_game_leave_no_parse_tree_of_its_file_alive
    # What earlier tests of this file still hold is not this test's.
    before = live_trees_of_this_file

    BUILDS.times do
      built_program(:compiled) do
        n = 0
        func(:first) { n += 1 }
        game_loop { call :first }
      end
    end

    # The builds' own parse trees are collected; one the compiler caches by file may stay.
    assert_operator live_trees_of_this_file - before, :<=, 2, "each of #{BUILDS} builds left a parse tree of this file alive"
  end

  # A game whose block reads a local of the method around it, as a test's own game often does, and
  # where that local reaches the game and what it built.
  private def build_game_and_drop_it(rows)
    held = []
    game = VBlank.game("MEMORY", consoles: [:gba]) do
      x = var :x, rows + held.size
      game_loop { x += 1 }
    end
    held << game << game.program(console: :gba)
    nil
  end

  private def live_of(kind)
    GC.start
    ObjectSpace.each_object(kind).count
  end

  # What a Ractor keeps of the latest builds, and a few more: the collector reads the stack as it
  # finds it, so the latest may look alive.
  MOST_HELD = VBlank::Cartridge::Game::MOST_CACHED_BUILDS_PER_RACTOR + 3
  GAMES = MOST_HELD * 3

  def test_games_nobody_holds_are_collected_with_their_builders
    builders_before = live_of(VBlank::Builder)
    evaluated_before = live_of(VBlank::Cartridge::EvaluatedGame)

    GAMES.times { |n| build_game_and_drop_it(n) }

    assert_operator live_of(VBlank::Builder) - builders_before, :<=, MOST_HELD,
                    "#{GAMES} games were dropped, and their builders are still held"
    assert_operator live_of(VBlank::Cartridge::EvaluatedGame) - evaluated_before, :<=, MOST_HELD,
                    "#{GAMES} games were dropped, and what each built is still held"
  end
end
