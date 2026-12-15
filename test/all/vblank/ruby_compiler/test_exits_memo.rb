# frozen_string_literal: true

require "test_helper"

# What a walk that reads a line's exits keeps for the build, and what it must not reuse.
class TestExitsMemo < Minitest::Test
  # A walk reduced to the two things the answer reads besides the line: whether a `next` gives an
  # answer, and the kind of the way out.
  class ReadingWalk
    include VBlank::RubyCompiler::Exits

    Way = Struct.new(:kind)

    attr_writer :next_answers

    def initialize(kind) = @exit = Way.new(kind)

    def leaves?(line) = leaves_in_expression?(line, inside: true)
  end

  def line_of(source) = Prism.parse(source).value.statements.body.first

  def test_a_next_leaves_where_the_block_gives_an_answer_and_not_where_it_does_not
    line = line_of("(next 3)")
    walk = ReadingWalk.new(:method)
    VBlank::RubyCompiler::Source.checking_files_once do
      walk.next_answers = false
      refute walk.leaves?(line)
      walk.next_answers = true
      assert walk.leaves?(line), "the answer kept for a walk where a next gives none was reused"
      walk.next_answers = false
      refute walk.leaves?(line)
    end
  end

  def test_a_next_leaves_in_a_block_walk_and_not_in_a_method_walk
    line = line_of("(next 3)")
    VBlank::RubyCompiler::Source.checking_files_once do
      refute ReadingWalk.new(:method).leaves?(line)
      assert ReadingWalk.new(:block).leaves?(line), "the answer kept for a method walk was reused"
    end
  end
end

# The lines of a method body that give its answer, which a walk keeps for the build.
class TestAnswerLinesMemo < Minitest::Test
  # A walk reduced to what the lines read besides the body: whether a `next` gives an answer.
  class ReadingWalk
    include VBlank::RubyCompiler::Methods

    attr_writer :next_answers

    def lines_of(body) = answer_lines_of(body)
  end

  def test_a_next_gives_an_answer_in_one_walk_and_not_in_another
    body = Prism.parse("[1].each { |i| next 7 if i }; 3").value.statements
    walk = ReadingWalk.new
    VBlank::RubyCompiler::Source.checking_files_once do
      walk.next_answers = false
      without = walk.lines_of(body).size
      walk.next_answers = true
      with = walk.lines_of(body).size
      assert_operator with, :>, without, "the lines kept for a walk where a next gives no answer were reused"
      walk.next_answers = false
      assert_equal without, walk.lines_of(body).size
    end
  end
end
