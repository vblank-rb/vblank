# frozen_string_literal: true

require "test_helper"
require "shared_place_cost_games"

# What the numbers a game needs only for a moment cost the Genesis's work RAM: the index of a loop,
# the count and the limit the loop keeps of its own, and the copies the compiler makes between two
# statements. The 68000 holds a loop's count in a data register while the body allows
# (Genesis::Lowering#with_counter_held), but each number still has a place in work RAM for the calls
# and waits around it. Those of routines that are never running at the same moment share one place
# (IR::ScratchSlots), as compilers overlay the locals of routines that do not recurse. The bytes are
# pinned: a regression back to a place for each is a cost. The numbers are the interpreter's on
# every pass.
class TestGenesisSharedPlaceCost < Minitest::Test
  def test_the_loop_numbers_of_routines_that_never_run_at_once_share_their_places
    bytes = SharedPlaceCostGames.in_between_bytes(SharedPlaceCostGames.sibling_loops(:genesis), :genesis)

    assert_operator bytes, :<=, 16, "#{bytes} bytes kept for seven loops' numbers"
  end

  def test_the_compilers_copies_of_routines_that_never_run_at_once_share_their_places
    bytes = SharedPlaceCostGames.in_between_bytes(SharedPlaceCostGames.compiled_temporaries(:genesis), :genesis)

    assert_operator bytes, :<=, 12, "#{bytes} bytes kept for the copies"
  end

  def test_the_sibling_loops_are_the_interpreters_on_every_pass
    game_player.run(SharedPlaceCostGames.sibling_loops(:genesis).program(console: :genesis), frames: 10)
  end

  def test_the_compiled_temporaries_are_the_interpreters_on_every_pass
    game_player.run(SharedPlaceCostGames.compiled_temporaries(:genesis).program(console: :genesis), frames: 10)
  end
end
