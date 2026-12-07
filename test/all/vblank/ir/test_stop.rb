# frozen_string_literal: true

require "test_helper"

# The game stops where a `stop` runs, with its message, on every lowering: the error Ruby raises as
# a line runs, made the game's own stop (IR::Nodes::Stop). The message is kept by the build and the
# cartridge keeps only its number, so the words read back are the words written.
class TestStop < Minitest::Test
  B = VBlank::IR::Build

  FIRST = "game.rb:12: undefined method `step' for nil (NoMethodError)"
  SECOND = "game.rb:20: the room for Spark is full"

  # A count that climbs once a pass, and two stops: the first behind a test the game passes on its
  # sixth pass, the second behind one it never passes.
  def program
    B.program(
      B.screen(:bitmap),
      B.set(:passes, 0),
      B.loop_(
        B.add(:passes, 1),
        B.if_(B.binop(:==, B.var_ref(:passes), B.int(-1)), B.stop(SECOND)),
        B.if_(B.binop(:==, B.var_ref(:passes), B.int(6)), B.stop(FIRST)),
        B.wait_vblank
      )
    )
  end

  def test_the_game_stops_with_the_message_on_the_pass_the_stop_runs
    error = assert_raises(VBlank::IR::ProgramError) { game_player.run(program, frames: 10) }

    assert_includes error.message, FIRST
  end

  def test_the_game_plays_on_until_the_stop_runs
    player = game_player.run(program, frames: 3)

    assert_operator player[:passes], :>=, 3
    assert_operator player[:passes], :<, 6
  end

  def test_each_message_has_a_number_of_its_own
    numbers = VBlank::IR::Nodes::Stop.numbers(program)

    assert_equal({ SECOND => 0, FIRST => 1 }, numbers)
    assert_equal FIRST, VBlank::IR::Nodes::Stop.words(program, 1)
  end
end
