# frozen_string_literal: true

require "test_helper"
require "shape_count_plans"

class TestSNESShapeCountPlans < Minitest::Test
  include ShapeCountPlans

  private def console = :snes
  private def counts_slides? = true
  private def plan_of(program) = VBlank::IR::Backends::SNES::Runtime::SoundProgram.timer_clock(program)
end
