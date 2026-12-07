# frozen_string_literal: true

require "test_helper"
require "proven_number_cost_games"

# Plain numbers the build proves small from the way a game steps them (a count reset by the test
# after it, a step under a test, a clamp after a step, a place turned round at walls:
# Backends::GuardedSteps), measured in the emulator on the Super Nintendo: a pass over them costs no
# more than a pass over the same numbers declared with `var` and a half width.
class TestSNESProvenNumberCost < Minitest::Test
  # A frame's master clocks: 262 lines of 1364.
  FRAME_CLOCKS = 262 * 1364

  # Measured: a pass over the five numbers was 13498 master clocks, and the same game with each
  # number declared half-wide was 16184.
  def test_plain_numbers_cost_no_more_than_declared_ones
    plain = ProvenNumberCostGames.cycles_a_pass(:snes, FRAME_CLOCKS, declared: false)
    declared = ProvenNumberCostGames.cycles_a_pass(:snes, FRAME_CLOCKS, declared: true)

    assert_operator plain, :<=, declared, "plain #{plain.round(1)} master clocks, declared #{declared.round(1)}"
  end

  # The numbers are the interpreter's on every pass.
  def test_the_numbers_are_the_interpreters_on_every_pass
    game_player.run(ProvenNumberCostGames.game(:snes).program(console: :snes), frames: 300)
  end
end
