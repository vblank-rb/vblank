# frozen_string_literal: true

require "test_helper"
require "walk_that_adds_cost_games"

# A walk of an Array drawn as sprites whose body can add to the Array reads the link to the next
# thing after the body (GBC::Lowering#emit_stepped_walk), and costs one load a thing more than the
# same walk where nothing adds.
class TestGBCWalkThatAddsCost < Minitest::Test
  # A frame's processor cycles at the double speed the build runs at.
  FRAME_CYCLES = 140_448

  # LD A,[n16], 16 cycles: the thing's distance, loaded again once the body is over, where a walk
  # that cannot add has it in A still (rgbds, gbz80(7), "LD A,[n16]").
  LOAD_CYCLES = 16

  # The profile gives the share of a frame in floating point, which reads the load a little to
  # either side of 16. No instruction takes less than 4 cycles, so one more is well over this.
  READING_ERROR = 0.01

  def test_the_walk_that_can_add_costs_one_load_a_thing_more
    extra = WalkThatAddsCostGames.extra_a_thing(:gbc, FRAME_CYCLES)

    assert_operator extra, :<=, LOAD_CYCLES + READING_ERROR, "the walk that can add costs #{extra.round(2)} cycles a thing more"
  end
end
