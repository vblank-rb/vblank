# frozen_string_literal: true

require "test_helper"

# A game's module that answers `constants` itself, with a table of its own and no arguments, as a
# module of a port's harvested labels may (`module_function`, `def constants`).
module RoutineFilesOwnConstants
  module_function

  def constants = { "VDP_CTRL" => 0xC00004 }

  # A module inside it, reached only by walking into it.
  module Inner
    def self.width = 8
  end
end

# The files an unpacking routine was built from (Original::RoutineFiles), found by walking every
# module the process can reach.
class TestRoutineFiles < Minitest::Test
  def test_a_module_answering_constants_itself_is_walked
    files = VBlank::Original::RoutineFiles.recorded(read: [], blocks: [])

    assert_includes files.digests.keys, __FILE__
  end
end
