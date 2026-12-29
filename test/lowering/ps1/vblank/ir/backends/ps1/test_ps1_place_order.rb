# frozen_string_literal: true

require "test_helper"
require "place_order_program"

# The PlayStation's own ordering of a run's shapes (PS1::Runtime::PlaceOrder) gives, set for set,
# the order and the groups the run's statements give (IR::PlaceRun#order_statements, played by the
# interpreter). Pictures would miss a wrong group that happens to draw right.
class TestPS1PlaceOrder < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # Frames enough for the processor to order every set.
  FRAMES = 120

  # A run of 64 shapes at the most is sorted by insertion, a longer one a digit at a time
  # (IR::PlaceRun::MOST_INSERTION_SORTED), so both sizes are asked.
  def test_a_run_of_up_to_sixty_four_shapes_is_ordered_as_its_statements_order_it
    assert_ordered_alike(PlaceOrderProgram.written(64) + PlaceOrderProgram.drawn(200, 64) + PlaceOrderProgram.wild(100, 64), most: 64)
  end

  def test_a_longer_run_is_ordered_as_its_statements_order_it
    assert_ordered_alike(PlaceOrderProgram.written(200) + PlaceOrderProgram.drawn(40, 200, seed: 7) + PlaceOrderProgram.wild(40, 200), most: 200)
  end

  private def assert_ordered_alike(sets, most:)
    program = PlaceOrderProgram.program(sets, most: most, console: :ps1)
    interpreted = VBlank::IR::Backends::Reference.new.run(program, max_steps: 100_000_000, frames: 1)
    played = PS1::HeadlessRun.new.run(program, frames: FRAMES)

    assert_equal [1, 1], [interpreted[:done], played[:done]], "both ordered every set"
    want = PlaceOrderProgram.answers(interpreted, sets)
    got = PlaceOrderProgram.answers(played, sets)
    sets.zip(want, got).each do |set, expected, ordered|
      assert_equal expected, ordered, "#{set.name}: #{set.balls.length} shapes, seen from #{set.eye}"
    end
  end
end
