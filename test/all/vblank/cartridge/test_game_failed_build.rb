# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A game that fails to build fails the same way every time it is asked, and is built once: a game's
# tests that each ask for the program would otherwise each build the whole game and fail again,
# which for a big game is most of a minute a test.
class TestGameFailedBuild < Minitest::Test
  # A game that writes a line to +log+ each time it is built, and whose per-frame code the compiler
  # refuses. (The game's block is copied for the build, so a file is what counts the builds.)
  private def refused_game(log)
    VBlank.game("FAILS", consoles: [game_console], plain_ruby: :compiled) do
      File.write(log, "built\n", mode: "a")
      n = 0
      game_loop { n = n.frozen_thing_nobody_has }
    end
  end

  private def builds_in(log) = File.exist?(log) ? File.readlines(log).size : 0

  def test_a_refused_build_is_built_once_and_raises_the_same_error_again
    Dir.mktmpdir do |dir|
      log = File.join(dir, "builds")
      game = refused_game(log)

      first = assert_raises(StandardError) { game.program(console: game_console) }
      builds = builds_in(log)
      second = assert_raises(StandardError) { game.program(console: game_console) }

      assert_equal builds, builds_in(log)
      assert_equal first.message, second.message
    end
  end

  def test_another_game_of_the_same_title_is_built_again
    Dir.mktmpdir do |dir|
      log = File.join(dir, "builds")
      assert_raises(StandardError) { refused_game(log).program(console: game_console) }
      builds = builds_in(log)
      assert_raises(StandardError) { refused_game(log).program(console: game_console) }

      assert_operator builds_in(log), :>, builds
    end
  end
end
