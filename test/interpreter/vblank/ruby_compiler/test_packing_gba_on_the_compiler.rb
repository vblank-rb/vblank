# frozen_string_literal: true

require "test_helper"
require "packing_gba_tests"

# PackingGBATests's routines in a game on the plain Ruby compiler: walked from their trees (RubyCompiler::UnpackingBlock),
# and held to the same bytes as today's front end writes. The program is the same on every lowering, which the
# tests' own files hold to the interpreter, so these play on the interpreter alone.
class TestPackingGBAOnTheCompiler < Minitest::Test
  include PackingGBATests
  include UnpackingBuilders::Compiled
end
