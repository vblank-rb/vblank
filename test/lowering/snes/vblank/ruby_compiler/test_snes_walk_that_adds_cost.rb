# frozen_string_literal: true

require "test_helper"
require "walk_that_adds_cost_games"

# A walk of an Array drawn as sprites whose body can add to the Array reads the link to the next
# thing after the body (SNES::Lowering#emit_walk_turn), and costs a few instructions a thing more
# than the same walk where nothing adds.
class TestSNESWalkThatAddsCost < Minitest::Test
  # A frame's master clocks: 262 lines of 1364.
  FRAME_CLOCKS = 262 * 1364

  # Master clocks a thing, counted from the instructions, in the fast copy of the cartridge: 6 a
  # byte of code or internal cycle, 8 a byte of work memory (fullsnes, "SNES Timing").
  #
  # Each turn the walk that can add runs LDX of the thing's place (28), TAX of the next thing's
  # (12), a long branch back (36) and a long branch over the add's own code (36): 112. The other
  # runs LDX (28), BMI (12), BRA (18) and a short branch over its count (18): 76. That is 36.
  # Each pass it also counts the walk as under way and then as over, two 32-bit steps of 160,
  # which is 16 a thing over 20 things. With the memory refresh's 3 in 100, that comes to 54.
  #
  # The rest of the limit is room for the profile's reading. A turn that ends by jumping back to
  # load the place again costs 22 more, and is over it.
  MOST_EXTRA = 60

  def test_the_walk_that_can_add_costs_a_few_instructions_a_thing_more
    extra = WalkThatAddsCostGames.extra_a_thing(:snes, FRAME_CLOCKS)

    assert_operator extra, :<=, MOST_EXTRA, "the walk that can add costs #{extra.round(1)} master clocks a thing more"
  end
end
