# frozen_string_literal: true

require "test_helper"
require "crowded_build_checks"

class TestCrowdedSpriteRowsOnTheColor < Minitest::Test
  include CrowdedBuildChecks

  private def console = :gbc

  private def block_size = [8, 8]

  private def block_step = 12

  private def blocks_that_fit = 10

  private def pieces_past_limit = 11
end
