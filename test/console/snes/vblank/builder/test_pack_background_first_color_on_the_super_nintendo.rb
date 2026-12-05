# frozen_string_literal: true

require "pack_first_color_solid_tests"

# A background from the data pack told `first_color_solid: true`, on every run that plays games as
# the SuperNintendo. Colour 0 of its background palette is not a colour of its own, so its build refuses
# the setting in words. The tests themselves are in test/pack_first_color_solid_tests.rb.
class TestPackBackgroundFirstColorOnTheSuperNintendo < Minitest::Test
  include PackFirstColorSolidRefusedTests
end
