# frozen_string_literal: true

require "test_helper"
require VBlank.root.join("tools/comment_rewrap").to_s

# tools/comment_rewrap.rb wraps long prose comments and leaves everything it cannot be sure of.
class TestCommentRewrap < Minitest::Test
  runs_on_the_main_ractor! # Ripper is a C extension that only the main Ractor may call

  def rewrap(source, width: 40)
    CommentRewrap.rewrap(source, width: width)
  end

  def assert_untouched(source)
    assert_equal source, rewrap(source)
  end

  def test_wraps_a_long_prose_paragraph
    source = "# One two three four five six seven eight nine ten eleven twelve.\n# Short.\nx = 1\n"
    expected = "# One two three four five six seven\n# eight nine ten eleven twelve. Short.\nx = 1\n"

    assert_equal expected, rewrap(source)
  end

  def test_keeps_the_indent
    source = "  # One two three four five six seven eight nine ten eleven twelve.\n  def a; end\n"
    wrapped = rewrap(source)

    assert(wrapped.lines.first(2).all? { |line| line.start_with?("  # ") })
    assert(wrapped.lines.all? { |line| line.chomp.length <= 40 })
  end

  def test_leaves_a_paragraph_already_within_the_width
    assert_untouched("# One two three\n# four five\nx = 1\n")
  end

  def test_keeps_paragraphs_apart_at_a_blank_comment_line
    source = "# One two three four five six seven eight nine ten.\n#\n# Next paragraph.\n"
    expected = "# One two three four five six seven\n# eight nine ten.\n#\n# Next paragraph.\n"

    assert_equal expected, rewrap(source)
  end

  def test_leaves_a_list
    assert_untouched("# - one two three four five six seven eight nine ten eleven\n# - next\n")
    assert_untouched("# 1. one two three four five six seven eight nine ten eleven\n")
    assert_untouched("# * one two three four five six seven eight nine ten eleven\n")
  end

  def test_leaves_a_table
    assert_untouched("# | one two three four five six seven eight nine ten eleven |\n")
  end

  def test_leaves_a_heading
    assert_untouched("# # One two three four five six seven eight nine ten eleven twelve\n")
    assert_untouched("# ### One two three four five six seven eight nine ten eleven twelve\n")
  end

  def test_leaves_indented_code_in_a_comment
    assert_untouched("#   puts one_two_three_four_five_six_seven_eight_nine_ten_eleven\n")
  end

  def test_leaves_rdoc_markers_and_tool_comments
    assert_untouched("#--\n# One two three four five six seven eight nine ten eleven twelve.\n#++\n")
    assert_untouched("# frozen_string_literal: true and so on and on and on and on and on\n")
    assert_untouched("# rubocop:disable Layout/LineLength because one two three four five six\n")
    assert_untouched("#!/usr/bin/env ruby one two three four five six seven eight nine ten\n")
  end

  def test_leaves_columns_aligned_with_two_spaces
    assert_untouched("# name  meaning of one two three four five six seven eight nine ten\n")
  end

  def test_leaves_a_paragraph_that_may_continue_a_list_item
    assert_untouched("# - item\n# continues one two three four five six seven eight nine ten eleven\n")
  end

  def test_keeps_a_backtick_span_whole_on_one_line
    source = "# One two three four five six seven `code that is\n# cut` eight nine ten eleven twelve\n"
    wrapped = rewrap(source)

    assert_includes wrapped, "`code that is cut`"
    assert(wrapped.lines.all? { |line| line.chomp.length <= 40 })
  end

  def test_leaves_a_paragraph_with_an_unclosed_backtick
    assert_untouched("# One two three four five six seven `code that is eight nine ten eleven twelve\n")
  end

  def test_leaves_a_long_word_alone
    source = "# See https://example.com/a/very/long/address/that/does/not/fit/in/forty\n"

    assert_untouched(source)
  end

  def test_leaves_a_hash_inside_a_string_or_heredoc
    source = "text = <<~TEXT\n  # one two three four five six seven eight nine ten eleven twelve\nTEXT\n"

    assert_untouched(source)
  end

  def test_leaves_trailing_comments_beside_code
    assert_untouched("x = 1 # one two three four five six seven eight nine ten eleven twelve\n")
  end

  def test_rewrap_files_writes_only_changed_files
    Dir.mktmpdir do |dir|
      long = File.join(dir, "long.rb")
      fine = File.join(dir, "fine.rb")
      File.write(long, "# #{(['word'] * 30).join(' ')}\nx = 1\n")
      File.write(fine, "# short\nx = 1\n")

      assert_equal [long], CommentRewrap.rewrap_files([long, fine], width: 40)
      assert(File.readlines(long).all? { |line| line.chomp.length <= 40 })
    end
  end
end
