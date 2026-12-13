# frozen_string_literal: true

require "test_helper"
require "prism"
require "tmpdir"
require "fileutils"

# Where a call of a verb that goes on reading its arguments is written
# (RubyCompiler::ReadingVerbs.site).
class TestReadingVerbsSites < Minitest::Test
  Where = Struct.new(:path, :lineno)

  GAME_TEXT = "game = proc do\n  sprite :dot, rate: 1\nend\n"

  def test_a_call_is_setup_s_own_where_the_block_is_the_games
    in_two_copies_of_a_file do |here, _there|
      assert ReadingVerbs.site(Where.new(here, 2), :sprite, found_in(here))
    end
  end

  # Two files of the same name in two folders, with the same text, hold a block at the same place.
  # The block of another file is not setup's.
  def test_a_block_of_another_file_at_the_same_place_is_not_setups
    in_two_copies_of_a_file do |here, there|
      assert_nil ReadingVerbs.site(Where.new(here, 2), :sprite, found_in(there))
    end
  end

  ReadingVerbs = VBlank::RubyCompiler::ReadingVerbs

  private

  def in_two_copies_of_a_file
    Dir.mktmpdir("reading-verbs-sites") do |folder|
      here = File.join(folder, "one", "game.rb")
      there = File.join(folder, "two", "game.rb")
      FileUtils.mkdir_p([File.dirname(here), File.dirname(there)])
      File.write(here, GAME_TEXT)
      File.write(there, GAME_TEXT)
      yield here, there
    end
  end

  # The block of the file's `proc do`, as the game block's tree is told (Source::Found).
  def found_in(file)
    call = Prism.parse_file(file).value.statements.body.first.value
    VBlank::RubyCompiler::Source::Found.new(node: call.block, file: file, nesting: [], scopes: [])
  end
end
