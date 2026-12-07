# frozen_string_literal: true

require "pack_first_color_solid_tests"

# A background from the data pack told `first_color_solid: true`, on the Game Boy Color: a pixel of
# a bank's place 0 shows that bank's first colour, as the console's background palette has it.
# The run holds the cartridge to the interpreter every pass.
class TestPackBackgroundFirstColorOnTheColor < Minitest::Test
  include PackFirstColorSolidTests
end
