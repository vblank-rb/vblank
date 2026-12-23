# frozen_string_literal: true

require "test_helper"
require "shape_count_plans"

class TestGBCShapeCountPlans < Minitest::Test
  include ShapeCountPlans

  private def console = :gbc
  private def plan_of(program) = VBlank::IR::Backends::GBC::Runtime::DriverTimer.plan_of(program, VBlank::IR::Tunes.declared_songs(program))
end
