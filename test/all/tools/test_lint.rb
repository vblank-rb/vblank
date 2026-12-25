# frozen_string_literal: true

require "test_helper"
require "stringio"
require VBlank.root.join("tools/comment_rewrap").to_s
require VBlank.root.join("tools/lint").to_s

# tools/lint.rb holds a long comment line to account only where the commit adds or changes it,
# so touching a file does not mean rewrapping every old comment in it.
class TestLint < Minitest::Test
  runs_on_the_main_ractor! # runs RuboCop and git in child processes and prints to the real output

  OLD_LONG = "# #{(['old'] * 40).join(' ')}"
  NEW_LONG = "# #{(['new'] * 40).join(' ')}"

  def test_reads_the_added_lines_from_a_zero_context_diff
    diff = <<~DIFF
      diff --git a/lib/a.rb b/lib/a.rb
      --- a/lib/a.rb
      +++ b/lib/a.rb
      @@ -3 +3,2 @@ def x
      -old
      +new
      +newer
      @@ -10,2 +11,0 @@
      -gone
      -gone
      diff --git a/lib/b.rb b/lib/b.rb
      --- /dev/null
      +++ b/lib/b.rb
      @@ -0,0 +1,3 @@
      +a
      +b
      +c
    DIFF

    lines = Lint.parse_added_lines(diff)

    assert_equal [3, 4], lines["lib/a.rb"].to_a.sort
    assert_equal [1, 2, 3], lines["lib/b.rb"].to_a.sort
  end

  def test_reports_a_long_comment_only_on_an_added_line
    with_scratch_file("#{OLD_LONG}\nx = 1\n#{NEW_LONG}\ny = 2\n") do |path|
      output = capture_check([path], { path => Set[3] })

      assert_includes output, ":3:"
      refute_includes output, ":1:"
    end
  end

  def test_whole_file_check_reports_every_long_comment
    with_scratch_file("#{OLD_LONG}\nx = 1\n#{NEW_LONG}\n") do |path|
      output = capture_check([path], nil)

      assert_includes output, ":1:"
      assert_includes output, ":3:"
    end
  end

  def test_trailing_whitespace_is_reported_anywhere_in_the_file
    with_scratch_file("x = 1 \ny = 2\n") do |path|
      assert_includes capture_check([path], { path => Set[2] }), ":1:"
    end
  end

  def test_a_method_defined_twice_in_a_module_is_reported
    with_scratch_file("module Twice\n  private def add(node) node end\n\n  def add(node) [node] end\nend\n") do |path|
      assert_includes capture_check([path], { path => Set[4] }), ":4:3: Lint/DuplicateMethods"
    end
  end

  def test_a_test_minitest_never_runs_is_reported
    with_scratch_file("class TestThing\n  private\n\n  def test_hidden; end\nend\n") do |path|
      assert_includes capture_check([path], { path => Set[1] }), ":4:7: VBlank/NonPublicTest"
    end
  end

  def test_check_passes_when_the_only_long_comment_is_old
    with_scratch_file("#{OLD_LONG}\nx = 1\ny = 2\n") do |path|
      assert_equal [true, ""], check_result([path], { path => Set[3] })
    end
  end

  def test_fix_limited_to_changed_lines_rewraps_only_that_paragraph
    source = "#{OLD_LONG}\nx = 1\n#{NEW_LONG}\ny = 2\n"
    wrapped = CommentRewrap.rewrap(source, only_lines: Set[3])
    lines = wrapped.lines.map(&:chomp)

    assert_equal OLD_LONG, lines.first
    assert(lines.all? { |line| line == OLD_LONG || line.length <= 100 })
    assert_operator lines.length, :>, 4
  end

  # The repository's lines end with a line feed alone, on Windows too: the hook stages what it
  # mends, and `check` then refuses a carriage return.
  def test_a_mended_file_ends_its_lines_with_a_line_feed_alone
    with_scratch_file("") do |path|
      File.binwrite(path, "class Thing\n  X = 1\n\nend\n")
      Lint.mend_whitespace([path])

      assert_equal "class Thing\n  X = 1\nend\n", File.binread(path)
    end
  end

  def test_a_fixed_file_ends_its_lines_with_a_line_feed_alone
    with_scratch_file("") do |path|
      File.binwrite(path, "class Thing\n  X = 1\n\nend\n")
      capture_subprocess_io { Lint.fix([path]) }

      assert_equal "class Thing\n  X = 1\nend\n", File.binread(path)
    end
  end

  private

  # A file in a folder of its own whose .rubocop.yml holds the project's line length, so the run
  # does not depend on any checkout's settings.
  def with_scratch_file(source)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, ".rubocop.yml"), "AllCops:\n  NewCops: disable\nLayout/LineLength:\n  Max: 100\n")
      path = File.join(dir, "scratch.rb")
      File.write(path, source)
      yield path
    end
  end

  def capture_check(files, added)
    check_result(files, added).last
  end

  def check_result(files, added)
    out = StringIO.new
    ok = Lint.check(files, added_lines: added, out: out)
    [ok, out.string]
  end
end
