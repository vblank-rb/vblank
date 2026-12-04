# frozen_string_literal: true

require "test_helper"
require "packing_genesis_tests"

# PackingGenesisTests's routines in a game on the plain Ruby compiler: walked from their trees (RubyCompiler::UnpackingBlock),
# and held to the same bytes as today's front end writes. The program is the same on every lowering, which the
# tests' own files hold to the interpreter, so these play on the interpreter alone.
class TestPackingGenesisOnTheCompiler < Minitest::Test
  include PackingGenesisTests
  include UnpackingBuilders::Compiled
end
