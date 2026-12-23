# frozen_string_literal: true

require "test_helper"
require "shape_count_plans"

class TestPS1ShapeCountPlans < Minitest::Test
  include ShapeCountPlans

  private def console = :ps1
  private def plan_of(program) = VBlank::IR::Backends::PS1::Runtime::DriverTimer.plan_of(program)
end
