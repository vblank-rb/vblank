# frozen_string_literal: true

require "test_helper"

# A test of the old source rewrite brings in its game files with `plain_ruby: :rewritten`, since a
# game that names no front end is the compiler's.
class TestRequireGameFileRewritten < Minitest::Test
  runs_on_the_main_ractor! # the compiler's record of the files it reads is the main Ractor's

  # The rewritten test below notes this file as one that names the rewrite, which a Ractor keeps
  # for the rest of its run; the test of the compiler's default must not meet it.
  def teardown
    Ractor.current[VBlank.singleton_class::FILES_NAMING_REWRITTEN] = nil
  end

  def test_a_file_brought_in_naming_no_front_end_is_the_compiler_s
    path = File.expand_path("../../../fixtures/rewritten_marker_unnamed.rb", __dir__)

    assert VBlank.require_game_file("../../../fixtures/rewritten_marker_unnamed")
    assert_includes VBlank::RubyCompiler.compiled_game_files, path
  end

  def test_a_file_brought_in_for_the_rewrite_is_rewritten
    path = File.expand_path("../../../fixtures/rewritten_marker_named.rb", __dir__)

    assert VBlank.require_game_file("../../../fixtures/rewritten_marker_named", plain_ruby: :rewritten)
    refute_includes VBlank::RubyCompiler.compiled_game_files, path
  end

  def test_another_front_end_name_is_refused
    error = assert_raises(ArgumentError) { VBlank.require_game_file("../../../fixtures/rewritten_marker_named", plain_ruby: :other) }

    assert_match(/plain_ruby: is :other/, error.message)
  end
end
