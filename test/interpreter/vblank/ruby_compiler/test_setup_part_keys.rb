# frozen_string_literal: true

require "test_helper"

# SetupParts is asked for the key of a name of the game block again and again while setup runs.
class TestSetupPartKeys < Minitest::Test
  def test_the_key_of_a_name_is_made_once
    parts = VBlank::RubyCompiler::SetupParts.new(VBlank::RubyCompiler::Source.tree_of(proc {}))

    assert_same parts.key(:lives), parts.key(:lives)
    refute_equal parts.key(:lives), parts.key(:score)
  end
end
