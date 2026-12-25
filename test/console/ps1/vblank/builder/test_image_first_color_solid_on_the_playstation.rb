# frozen_string_literal: true

require "first_color_solid_stack_tests"

# `image ..., first_color_solid: true` on every run that plays games as the PlayStation. The tests
# themselves are in test/first_color_solid_stack_tests.rb.
class TestImageFirstColorSolidOnThePlayStation < Minitest::Test
  include FirstColorSolidDrawnTests
  include FirstColorSolidSpriteBehindRefusedTests
end
