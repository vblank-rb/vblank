# frozen_string_literal: true

require "test_helper"

# What finding the line of the author's code that built a statement costs (Builder#author_frame): the frames read are the
# few nearest the framework's own, however deep the stack the author's code runs in.
class TestAuthorFrameCost < Minitest::Test
  STATEMENTS = 20
  DEPTH = 300

  def test_a_statement_stamps_the_line_that_wrote_it
    builder = VBlank::Builder.new
    builder.clear_screen(:white)
    assert_match(/\Atest_author_frame_cost\.rb:\d+\z/, builder.program.walk.find { |node| node.kind == :clear_screen }.source)
  end

  def test_frames_read_do_not_grow_with_the_depth_of_the_stack
    shallow = frames_read_at_depth(1)
    deep = frames_read_at_depth(DEPTH)
    # A backtrace of every frame reads DEPTH more for each statement.
    assert_operator deep - shallow, :<, STATEMENTS * 10, "#{STATEMENTS} statements read #{deep} frames at depth #{DEPTH} and #{shallow} at depth 1"
  end

  # The frames asked of the stack while STATEMENTS statements are built by code that is +depth+ frames deep: the length of
  # each backtrace this thread takes.
  private def frames_read_at_depth(depth)
    builder = VBlank::Builder.new
    read = 0
    trace = TracePoint.new(:c_return) { |point| read += point.return_value.size if point.method_id == :caller_locations }
    recurse_then(depth) { trace.enable(target_thread: Thread.current) { STATEMENTS.times { builder.clear_screen(:white) } } }
    read
  end

  private def recurse_then(depth, &block) = depth.zero? ? block.call : recurse_then(depth - 1, &block)
end
