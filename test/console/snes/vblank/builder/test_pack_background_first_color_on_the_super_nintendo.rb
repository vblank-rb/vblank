# frozen_string_literal: true

require "pack_first_color_solid_tests"

# A background from the data pack told `first_color_solid: true`, on every run that plays games as
# the Super Nintendo: a pixel of a bank's place 0 shows that bank's first colour, as the Game
# Boy Color shows it. The tests themselves are in test/pack_first_color_solid_tests.rb.
class TestPackBackgroundFirstColorOnTheSuperNintendo < Minitest::Test
  include PackFirstColorSolidTests
end
