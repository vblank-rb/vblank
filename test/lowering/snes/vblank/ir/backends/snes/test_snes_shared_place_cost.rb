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
  def test_the_loop_numbers_of_routines_that_never_run_at_once_share_their_places
    bytes = SharedPlaceCostGames.in_between_bytes(SharedPlaceCostGames.sibling_loops(:snes), :snes)

    assert_operator bytes, :<=, 24, "#{bytes} bytes kept for seven loops' numbers"
  end

  def test_the_compilers_copies_of_routines_that_never_run_at_once_share_their_places
    bytes = SharedPlaceCostGames.in_between_bytes(SharedPlaceCostGames.compiled_temporaries(:snes), :snes)

    assert_operator bytes, :<=, 8, "#{bytes} bytes kept for the copies"
  end

  def test_the_sibling_loops_are_the_interpreters_on_every_pass
    game_player.run(SharedPlaceCostGames.sibling_loops(:snes).program(console: :snes), frames: 10)
  end

  def test_the_compiled_temporaries_are_the_interpreters_on_every_pass
    game_player.run(SharedPlaceCostGames.compiled_temporaries(:snes).program(console: :snes), frames: 10)
  end
end
