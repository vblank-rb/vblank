# frozen_string_literal: true

require "test_helper"

# What finding the line of the author's code that built a statement costs (Builder#author_frame): the frames looked at are
# the few nearest the framework's own, however deep the stack the author's code runs in.
class TestAuthorFrameCost < Minitest::Test
  STATEMENTS = 20
  DEPTH = 300

  def test_a_statement_stamps_the_line_that_wrote_it
    builder = VBlank::Builder.new
    builder.clear_screen(:white)
    assert_match(/\Atest_author_frame_cost\.rb:\d+\z/, builder.program.walk.find { |node| node.kind == :clear_screen }.source)
  end

  def test_objects_made_finding_the_line_do_not_grow_with_the_depth_of_the_stack
    shallow = objects_made_at_depth(1)
    deep = objects_made_at_depth(DEPTH)
    # A backtrace of every frame makes an object for each of them: DEPTH more for each statement.
    assert_operator deep - shallow, :<, STATEMENTS * 10, "#{STATEMENTS} statements made #{deep} objects at depth #{DEPTH} and #{shallow} at depth 1"
  end

  # The line an error names is the author's, from near the framework's frames or far from them.
  def test_a_message_names_the_line_of_the_author_code_whatever_the_depth
    shallow = recurse_then(1) { VBlank::Messages::AuthorSource.author_source }
    deep = recurse_then(DEPTH) { VBlank::Messages::AuthorSource.author_source }
    assert_match(/test_author_frame_cost\.rb:\d+\z/, shallow)
    assert_equal shallow.sub(/:\d+\z/, ""), deep.sub(/:\d+\z/, "")
  end

  def test_objects_made_naming_the_line_do_not_grow_with_the_depth_of_the_stack
    shallow = recurse_then(1) { count_objects { STATEMENTS.times { VBlank::Messages::AuthorSource.author_source } } }
    deep = recurse_then(DEPTH) { count_objects { STATEMENTS.times { VBlank::Messages::AuthorSource.author_source } } }
    assert_operator deep - shallow, :<, STATEMENTS * 10, "#{STATEMENTS} calls made #{deep} objects at depth #{DEPTH} and #{shallow} at depth 1"
  end

  # The objects made while STATEMENTS statements are built by code that is +depth+ frames deep.
  private def objects_made_at_depth(depth)
    builder = VBlank::Builder.new
    recurse_then(depth) { count_objects { STATEMENTS.times { builder.clear_screen(:white) } } }
  end

  private def recurse_then(depth, &block) = depth.zero? ? block.call : recurse_then(depth - 1, &block)

  private def count_objects
    GC.disable
    before = GC.stat(:total_allocated_objects)
    yield
    GC.stat(:total_allocated_objects) - before
  ensure
    GC.enable
  end
end
