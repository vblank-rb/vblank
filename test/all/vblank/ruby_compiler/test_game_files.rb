# frozen_string_literal: true

require "test_helper"

# What the compiler reads of a game's files.
class TestGameFiles < Minitest::Test
  # A method can leave the `loop do` that calls it by raising StopIteration, so a game that names it
  # anywhere has each of its loops gone round while building, as one with a `break` is.
  def test_a_file_that_names_stop_iteration_is_seen
    Dir.mktmpdir do |dir|
      named = File.join(dir, "named.rb")
      plain = File.join(dir, "plain.rb")
      File.write(named, "def done = raise(StopIteration)\n")
      File.write(plain, "def done = 1\n")

      assert VBlank::RubyCompiler::GameFiles.scan(named).names_stop_iteration
      refute VBlank::RubyCompiler::GameFiles.scan(plain).names_stop_iteration
    end
  end
end
