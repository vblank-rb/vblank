# frozen_string_literal: true

require "test_helper"
require "crowded_build_checks"

class TestCrowdedSpriteRowsOnTheGenesis < Minitest::Test
  include CrowdedBuildChecks

  private def console = :genesis

  private def block_size = [32, 8]

  private def block_step = 28

  private def blocks_that_fit = 10

  private def pieces_past_limit = 21
end
