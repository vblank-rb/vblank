# frozen_string_literal: true

require "test_helper"
require "proven_number_cost_games"

# Plain numbers the build proves small from the way a game steps them (a count reset by the test
# after it, a step under a test, a clamp after a step, a place turned round at walls:
# Backends::GuardedSteps), measured in the emulator on the Game Boy Color: a pass over them costs no
# more than a pass over the same numbers declared with `var` and a half width.
class TestGBCProvenNumberCost < Minitest::Test
  # A frame's cycles at double speed: 154 lines of 912.
  FRAME_CYCLES = 140_448

  # Measured: a pass over the five numbers was 4700 cycles, and the same game with each number
  # declared half-wide was 4842.
  def test_plain_numbers_cost_no_more_than_declared_ones
    plain = ProvenNumberCostGames.cycles_a_pass(:gbc, FRAME_CYCLES, declared: false)
    declared = ProvenNumberCostGames.cycles_a_pass(:gbc, FRAME_CYCLES, declared: true)

    assert_operator plain, :<=, declared, "plain #{plain.round(1)} cycles, declared #{declared.round(1)}"
  end

  # The numbers are the interpreter's on every pass.
  def test_the_numbers_are_the_interpreters_on_every_pass
    game_player.run(ProvenNumberCostGames.game(:gbc).program(console: :gbc), frames: 300)
  end
end
