# frozen_string_literal: true

require "test_helper"
require "play_on_console_cases"

# A test's own `play` run on the Super Nintendo's build, as `rake test:consoles` runs it.
class TestSnesPlayOnConsole < Minitest::Test
  include PlayOnConsoleCases

  CONSOLE = :snes

  # Made before a Ractor runs a test, which cannot make it.
  VBlank::Testing::CartridgeCheckedPlayer.for(CONSOLE)
end
