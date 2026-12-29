# frozen_string_literal: true

require "test_helper"

# A game that reads `frames_since_power_on` is lowered from a copy of its program, whose reads take
# the count held through a pass. The copy is as finished as the program it was made from, so the
# plan of the whole game is worked out once for it and not again for each loop lowered.
class TestHeldFrameCountPlans < Minitest::Test
  # A library method is wrapped to count its calls, which changes the whole process.
  runs_on_the_main_ractor!

  VBlank::IR::Backends::LoweringPlan.prepend(Module.new do
    def initialize(...)
      Thread.current[:lowering_plans_made] += 1 if Thread.current[:lowering_plans_made]
      super
    end
  end)

  def test_the_plan_is_not_made_again_for_each_loop
    assert_equal plans_made_for(loops: 2), plans_made_for(loops: 30)
  end

  private

  # How many times a build of a game with +loops+ loops works out its plan.
  def plans_made_for(loops:)
    Thread.current[:lowering_plans_made] = 0
    VBlank.build("HELD", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      turns = 0
      game_loop do
        turns = frames_since_power_on % 4
        loops.times { |row| repeat(turns) { pixel row, 0, :red } }
      end
    end
    Thread.current[:lowering_plans_made]
  ensure
    Thread.current[:lowering_plans_made] = nil
  end
end
