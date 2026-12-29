# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "stringio"
require "pack_games"

# A registered pack game (test/pack_games.rb), built all-in-one with its routine run as plain Ruby
# (Original::PlainUnpacking) and built the compiled way, holds the same pack byte for byte. Their
# builders are not on the plain Ruby compiler, so the test switches the plain way on for them
# (PlainUnpacking.on_any_builder).
#
# Building every game twice takes many minutes, so a run draws one game of each kind (each kit) by
# its seed, which TESTOPTS=--seed=N draws again. EVERY_PACK_GAME=1 builds them all. A game whose run
# is given up is compiled by that build, so it is not compiled a second time.
#
# It builds games without playing one, so one run of it is enough, beside the registry's on the
# interpreter's run.
class TestPlainUnpackingOfPackGames < Minitest::Test
  # The plain way forks, which only the main Ractor can.
  runs_on_the_main_ractor!

  # A build's pack file, or what it refused with.
  Made = Data.define(:pack_file, :refusal)

  # Games whose routine takes the compiled way minutes, and whose plain run is given up: drawn by
  # no seed.
  TOO_SLOW_TO_DRAW = %i[adlib_log_from_a_pack_slot].freeze

  def test_a_drawn_game_of_each_kind_makes_the_compiled_pack_as_plain_ruby
    skip_for_machine "this test needs fork, which Windows has not" unless Process.respond_to?(:fork)
    assert_empty TOO_SLOW_TO_DRAW - PackGames::ALL.map(&:name), "no game is registered by this name"

    ways = drawn_games.map { |game| compare_ways(game) }

    assert_includes ways, true, "no drawn game's routine ran as plain Ruby (seed #{Minitest.seed})"
  end

  private

  def drawn_games
    return PackGames::ALL if ENV["EVERY_PACK_GAME"] == "1"

    random = Random.new(Minitest.seed)
    PackGames::ALL.reject { |game| TOO_SLOW_TO_DRAW.include?(game.name) }
                  .group_by(&:kit).values.map { |games| games.sample(random: random) }
  end

  # Whether +game+'s routine ran as plain Ruby, its pack then held to the compiled way's.
  def compare_ways(game)
    plain, lines = logged { made(game) { |build| VBlank::Original::PlainUnpacking.on_any_builder(&build) } }
    return false unless lines.include?("ran as plain Ruby")

    compiled = made(game) { |build| VBlank::Original::PlainUnpacking.turned_off(&build) }
    assert_equal compiled, plain, "#{game.name} made another pack as plain Ruby (seed #{Minitest.seed}): #{lines}"
    true
  end

  def made(game)
    Dir.mktmpdir do |folder|
      built = nil
      yield(-> { built = game.kit.new.build(game, folder, PackGames::ALL_IN_ONE) })
      Made.new(pack_file: built.pack_file, refusal: nil)
    end
  rescue StandardError => e
    Made.new(pack_file: nil, refusal: e.message.gsub(%r{\S*/d\d{8}-[^/\s]+}, "FOLDER"))
  end

  def logged
    before = VBlank.logger
    lines = StringIO.new
    VBlank.logger = VBlank::Logger.new(lines, level: :info)
    [yield, lines.string]
  ensure
    VBlank.logger = before
  end
end
