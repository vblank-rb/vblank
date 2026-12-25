# frozen_string_literal: true

require "pack_first_color_solid_tests"

# A background from the data pack told `first_color_solid: true` and `cells_in_front: true`, on
# every run that plays games as the Super Nintendo. The test itself is in
# test/pack_first_color_solid_tests.rb.
class TestPackBackgroundFirstColorInFrontOnTheSuperNintendo < Minitest::Test
  include PackFirstColorSolidInFrontRefusedTests
end
