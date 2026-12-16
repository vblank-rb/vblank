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

  PLACE = VBlank::IR::Nodes::Stop::PLACE
  WITH_NUMBER = "game.rb:30: floor #{PLACE} does not exist (ArgumentError)".freeze

  # A stop whose words hold the count the game has reached.
  def program_with_a_number
    B.program(
      B.screen(:bitmap),
      B.set(:passes, 0),
      B.loop_(
        B.add(:passes, 1),
        B.if_(B.binop(:==, B.var_ref(:passes), B.int(4)), B.stop(WITH_NUMBER, values: [B.var_ref(:passes)])),
        B.wait_vblank
      )
    )
  end

  # The interpreter, played by name: it fills the place with the number the game had as it stopped.
  def test_a_number_in_the_words_is_the_number_the_game_had_as_it_stopped
    error = assert_raises(VBlank::IR::ProgramError) do
      VBlank::IR::Backends::Reference.new.run(program_with_a_number, frames: 10)
    end

    assert_includes error.message, "game.rb:30: floor 4 does not exist (ArgumentError)"
  end

  def test_every_run_stops_in_the_words_around_the_number
    error = assert_raises(VBlank::IR::ProgramError) { game_player.run(program_with_a_number, frames: 10) }

    assert_match(/game\.rb:30: floor .+ does not exist \(ArgumentError\)/, error.message)
  end

  def test_a_cartridge_reads_a_number_it_does_not_keep_as_a_number_sign
    words = VBlank::IR::Nodes::Stop.words(program_with_a_number, 0)

    assert_equal "game.rb:30: floor (a number) does not exist (ArgumentError)", words
  end

  def test_a_cartridge_reads_the_number_from_the_variable_the_stop_names
    words = VBlank::IR::Nodes::Stop.words(program_with_a_number, 0, { passes: 4 })

    assert_equal "game.rb:30: floor 4 does not exist (ArgumentError)", words
  end

  def test_a_value_held_in_a_stops_numbers_can_be_replaced
    held = B.var_ref(:passes)
    stop = B.stop(WITH_NUMBER, values: [held])

    assert held.parent.nil? || held.parent.equal?(stop)
    assert stop.replace_operand(held, B.int(9))
    assert_equal [9], stop.values.map(&:value)
  end

  def test_a_stop_whose_numbers_are_not_values_is_refused
    refused = assert_raises(VBlank::IR::InvariantError) do
      VBlank::IR::Verifier.verify!(B.program(B.screen(:bitmap), B.stop(WITH_NUMBER, values: [3]), B.halt))
    end

    assert_includes refused.message, "values"
  end
end
