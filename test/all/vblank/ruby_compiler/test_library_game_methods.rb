# frozen_string_literal: true

require "test_helper"

# A file of the library can name the methods of it that are game code (RubyCompiler::LIBRARY_GAME_METHODS):
# those are walked where a game reaches them, and the rest of the file runs as Ruby.
class TestLibraryGameMethods < Minitest::Test
  Calls = VBlank::RubyCompiler::Calls
  Spotlights = VBlank::Builder::Spotlights

  # The method Ruby holds under +name+: which method that is, is what these tests ask.
  private def spotlights_method(name) = Spotlights.method(name) # rubocop:disable VBlank/ReachAround -- which method Ruby holds is the subject

  def test_a_method_the_file_names_is_walked
    assert Calls.walked_library_method?(spotlights_method(:work_out_half_width))
  end

  def test_the_other_methods_of_that_file_run_as_ruby
    refute Calls.walked_library_method?(spotlights_method(:shade_node))
    refute Calls.walked_library_method?(spotlights_method(:declare_tables))
  end

  def test_a_file_named_whole_has_every_method_walked
    assert Calls.walked_library_method?(VBlank::DSL::Bounds.instance_method(:overlaps?))
  end

  def test_a_block_in_a_named_method_is_game_code_and_one_in_another_method_is_not
    file, named = Calls.behind_setup_walker(spotlights_method(:work_out_half_width)).source_location
    other = spotlights_method(:shade_node).source_location.last

    assert VBlank::RubyCompiler.library_game_line?(file, named + 1)
    refute VBlank::RubyCompiler.library_game_line?(file, other + 1)
  end
end
