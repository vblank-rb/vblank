# frozen_string_literal: true

require "test_helper"
require "shape_count_plans"

class TestGenesisShapeCountPlans < Minitest::Test
  include ShapeCountPlans

  private def console = :genesis
  private def counts_slides? = true
  private def plan_of(program) = VBlank::IR::Backends::Genesis::Runtime::Wakes.plan_of(program)
end
