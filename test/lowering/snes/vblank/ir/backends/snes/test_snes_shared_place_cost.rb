# frozen_string_literal: true

require "test_helper"
require "shared_place_cost_games"

# What the numbers a game needs only for a moment cost the Super Nintendo's work RAM: the index of a
# loop, the count and the limit the loop keeps of its own, and the copies the compiler makes between
# two statements. Those of routines that are never running at the same moment share one place
# (IR::ScratchSlots), as compilers for small processors overlay the locals of routines that do not
# recurse, and the console's own games reuse the direct page's scratch (fullsnes, "CPU Registers
# and Flags"; SNESdev wiki, "Direct page"). The bytes are pinned: a regression back to a place for
# each is a cost. The numbers are the interpreter's on every pass.
class TestSNESSharedPlaceCost < Minitest::Test
  include SharedPlaceCostTests

  private def console = :snes

  private def most_loop_bytes = 24

  private def most_copy_bytes = 8
end
