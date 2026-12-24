# frozen_string_literal: true

require "test_helper"

# The line a build that stopped starts with (Messages::BuildStopped).
class TestBuildStopped < Minitest::Test
  def test_the_consoles_not_built_are_listed_with_commas_and_dos_takes_no_the
    consoles = %i[gbc dos genesis].map { |name| VBlank::Console.described(name) }

    assert_equal "Build stopped: MANY for the Game Boy Color, DOS and the Sega Genesis has a problem to fix. " \
                 "Nothing was built for that console.",
                 VBlank::Messages::BuildStopped.headline("MANY", consoles: consoles)
  end
end
