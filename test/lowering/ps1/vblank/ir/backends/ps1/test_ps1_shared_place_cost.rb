# frozen_string_literal: true

require "test_helper"
require "shared_place_cost_games"

# What the numbers a game needs only for a moment cost the PlayStation's RAM: the index of a loop,
# the count and the limit the loop keeps of its own, and the copies the compiler makes between two
# statements. The R3000 holds a loop's count in a saved register while the body allows
# (PS1::Lowering#with_counter_held), but each number still has a place, in the scratchpad or main
# RAM, for the calls and waits around it. Those of routines that are never running at the same
# moment share one place (IR::ScratchSlots), as compilers overlay the locals of routines that do not
# recurse. The bytes are pinned: a regression back to a place for each is a cost. The numbers are
# the interpreter's on every pass.
class TestPS1SharedPlaceCost < Minitest::Test
  include SharedPlaceCostTests

  private def console = :ps1

  private def most_loop_bytes = 16

  private def most_copy_bytes = 12
end
