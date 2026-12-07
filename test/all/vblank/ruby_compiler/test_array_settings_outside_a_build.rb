# frozen_string_literal: true

require "test_helper"

# A game's Ruby also runs as plain Ruby outside a build (a test of its own classes, a script): there
# `Array.new(capacity: n)` must make an ordinary Array, since the settings only a build reads are dropped.
class TestArraySettingsOutsideABuild < Minitest::Test
  def test_capacity_width_and_fast_are_dropped_where_no_build_is_running
    made = Array.new(capacity: 8, width: :byte, fast: true)

    assert_equal [], made
  end

  def test_the_other_arguments_still_reach_rubys_own_new
    assert_equal [7, 7, 7], Array.new(3, 7, capacity: 8)
    assert_equal [1, 2, 3], Array.new(3, capacity: 8) { |i| i + 1 }
  end

  def test_no_settings_where_a_build_is_running_still_make_the_array
    table = {}.compare_by_identity
    made = VBlank::RubyCompiler::ArraySettings.keeping(table) { Array.new(3, 7) }

    assert_equal [7, 7, 7], made
    assert_empty table
  end

  def test_an_unknown_keyword_is_left_to_rubys_own_new
    assert_raises(TypeError) { Array.new(speed: 3) }
  end
end
