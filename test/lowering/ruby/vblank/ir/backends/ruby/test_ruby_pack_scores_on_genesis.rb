# frozen_string_literal: true

require "test_helper"
require "pack_scores_on_genesis_tests"
require "named_console_runs"

# Songs of the Genesis's own kind whose notes are in the pack, its pack left out, played as
# Ruby and checked against the interpreter on every frame (PackScoresOnGenesisTests in
# test/pack_scores_on_genesis_tests.rb).
class TestRubyPackScoresOnGenesis < Minitest::Test
  include PackScoresOnGenesisTests

  # These games are the Genesis's on every run.
  private def game_player = NamedConsoleRuns::Ruby.new
end
