# frozen_string_literal: true

require "test_helper"
require "pack_scores_on_genesis_tests"

# Songs of the Genesis's own kind whose notes are in the pack, its pack left out, played on the
# interpreter (PackScoresOnGenesisTests in test/pack_scores_on_genesis_tests.rb).
class TestPackScoresOnGenesisInterpreter < Minitest::Test
  include PackScoresOnGenesisTests
end
