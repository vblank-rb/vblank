# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "made_up_original"

# A game on the plain Ruby compiler is built again from the start while a round finds a place its
# loop writes. The unpacking routine builds the same pack each time, so a game build plays it once,
# however many rounds it takes, and a second build of the game plays it again.
class TestUnpackingPlayedOnce < Minitest::Test
  include MadeUpOriginal

  # A game whose loop writes `pass`, which the first round does not know, so it is built twice.
  private def game_needing_two_rounds(folder, cache, byte_at, version = "1")
    from = original(folder)
    VBlank.game("PLAYONCE", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      clear_screen :black
      data_pack(from: from, version: version, cache: cache) do |slots|
        slots.numbers :first, count: 4, width: :byte, signed: false
        slots.fill_from_copy(:first) { |copy, into| into[:first][0] = copy.byte(byte_at) }
      end
      pass = 0
      game_loop do
        pass += 1
      end
    end
  end

  private def packs_played_by
    before = VBlank::Original::RoutineBuild.packs_played
    yield
    VBlank::Original::RoutineBuild.packs_played - before
  end

  def test_the_routine_is_played_once_for_every_round_of_a_game_build
    Dir.mktmpdir do |folder|
      game = game_needing_two_rounds(folder, false, 0)

      assert_equal 1, packs_played_by { game.program(console: game_console) }
    end
  end

  def test_a_second_build_of_the_game_plays_it_again
    Dir.mktmpdir do |folder|
      game_needing_two_rounds(folder, false, 0).program(console: game_console)
      again = game_needing_two_rounds(folder, false, 0)

      assert_equal 1, packs_played_by { again.program(console: game_console) }
    end
  end

  # Inside one scope, a pack made for another build version is not the one kept for this: it is
  # played, and then kept for its own rounds.
  def test_a_pack_for_another_build_version_is_played_too
    Dir.mktmpdir do |folder|
      played = packs_played_by do
        VBlank::Original::RoutineBuild.keeping_packs_for_one_build do
          game_needing_two_rounds(folder, false, 0, "1").program(console: game_console)
          game_needing_two_rounds(folder, false, 0, "2").program(console: game_console)
        end
      end

      assert_equal 2, played
    end
  end

  # Two games that differ only in the copy byte their routine reads share one scope: each reads
  # its own byte, so the pack kept for the first is not handed to the second.
  def test_two_games_differing_in_the_byte_they_read_each_read_their_own
    Dir.mktmpdir do |folder|
      firsts = []
      played = packs_played_by do
        VBlank::Original::RoutineBuild.keeping_packs_for_one_build do
          [0, 1].each do |byte_at|
            game = game_needing_two_rounds(folder, false, byte_at)
            game.program(console: game_console)
            firsts << VBlank::Original::Pack.from_bytes(game.data_pack_file).bytes_of(:first).getbyte(0)
          end
        end
      end

      assert_equal [COPY.getbyte(0), COPY.getbyte(1)], firsts
      assert_equal 2, played
    end
  end
end
