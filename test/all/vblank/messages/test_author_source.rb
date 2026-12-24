# frozen_string_literal: true

require "test_helper"

# Messages::AuthorSource.author_source: the line of the author's code, found from near the framework's frames or far.
class TestAuthorSource < Minitest::Test
  CALLS = 20
  DEPTH = 300

  def test_a_message_names_the_line_of_the_author_code_whatever_the_depth
    shallow = recurse_then(1) { VBlank::Messages::AuthorSource.author_source }
    deep = recurse_then(DEPTH) { VBlank::Messages::AuthorSource.author_source }
    assert_match(/test_author_source\.rb:\d+\z/, shallow)
    assert_equal shallow.sub(/:\d+\z/, ""), deep.sub(/:\d+\z/, "")
  end

  def test_frames_read_do_not_grow_with_the_depth_of_the_stack
    shallow = frames_read_at_depth(1)
    deep = frames_read_at_depth(DEPTH)
    assert_operator deep - shallow, :<, CALLS * 10, "#{CALLS} calls read #{deep} frames at depth #{DEPTH} and #{shallow} at depth 1"
  end

  def test_a_line_is_taken_apart_after_its_path_on_windows_and_on_macos
    ["C:/pong/hero.rb", "/Users/ada/pong/hero.rb", "hero.rb"].each do |path|
      assert_equal [path, 42], VBlank::Messages::AuthorSource.path_and_line("#{path}:42")
      assert_equal [path, nil], VBlank::Messages::AuthorSource.path_and_line(path)
    end
  end

  def test_a_line_is_named_by_its_file_and_number_on_windows_and_on_macos
    ["C:/pong/hero.rb:42", "/Users/ada/pong/hero.rb:42", "hero.rb:42"].each do |where|
      assert_equal "hero.rb:42", VBlank::Messages::AuthorSource.file_and_line(where)
    end
  end

  # The length of each backtrace this thread takes while CALLS calls are made by code +depth+ frames deep.
  private def frames_read_at_depth(depth)
    read = 0
    trace = TracePoint.new(:c_return) { |point| read += point.return_value.size if point.method_id == :caller_locations }
    recurse_then(depth) { trace.enable(target_thread: Thread.current) { CALLS.times { VBlank::Messages::AuthorSource.author_source } } }
    read
  end

  private def recurse_then(depth, &block) = depth.zero? ? block.call : recurse_then(depth - 1, &block)
end
