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

  # Rows that read as one paragraph to a reflow are left on their own lines: only the long line is
  # broken, and what carries over is indented under it.
  def test_breaks_only_the_long_line_of_a_block_that_is_not_filled_prose
    long = "one two three four five six seven eight nine"
    { # the lines before the long one, its mark, what of it fits on its line, and the lines after
      "tag" => [["# @param name the name"], "@param width", "one two three four five", ["# @return the table"]],
      "label" => [[], "GBA:", "one two three four five six seven", ["# Color: two", "# SNES: three"]],
      "dash" => [[], "left -", "one two three four five six", ["# right - two", "# up - three"]],
      "ragged" => [["# Short one."], "Then", "one two three four five six seven", ["# And a last short line."]],
    }.each do |name, (before, mark, fits, after)|
      source = [*before, "# #{mark} #{long}", *after].join("\n")
      expected = [*before, "# #{mark} #{fits}", "#   #{long.delete_prefix("#{fits} ")}", *after].join("\n")

      assert_equal "#{expected}\n", rewrap("#{source}\n"), name
    end
  end

  def test_breaks_the_long_line_of_a_row_alone_however_full_the_others_are
    source = "# GBA: one two three four five six\n# Color: one two three four five six seven eight nine\n"

    assert_equal "# GBA: one two three four five six\n# Color: one two three four five six\n#   seven eight nine\n",
                 rewrap(source)
  end

  # The sentence goes on over the line, so the word and colon that start the next are no label.
  def test_wraps_a_sentence_whose_next_line_starts_with_a_word_and_a_colon
    source = "# One two three four five six seven eight nine, and it would\n# show: ten eleven twelve.\n"

    assert_equal "# One two three four five six seven\n# eight nine, and it would show: ten\n# eleven twelve.\n",
                 rewrap(source)
  end

  def test_leaves_a_label_after_a_finished_sentence_on_a_line_of_its_own
    source = "# One two three four five six seven eight nine.\n# GBA: ten eleven twelve.\n"

    assert_equal "# One two three four five six seven\n#   eight nine.\n# GBA: ten eleven twelve.\n", rewrap(source)
  end

  def test_leaves_commented_out_code_and_samples
    assert_untouched("# total = first_number + second_number + third_number\n# show(total)\n")
    assert_untouched("# screen :tiled\n# background :level, tiles: :dungeon, map: the_dungeon_map\n")
    assert_untouched("# sprites.each_with_index { |sprite, place| sprite.show(place) }\n")
    assert_untouched("# call-seq:\n# fill_rect x, y, width, height, color and the rest of it\n")
    assert_untouched("# draw_text \"Press start to play\", 40, 100, :white\n# puts \"one two three four five six\"\n")
  end

  # Each is ordinary prose that the hook would otherwise refuse and leave to be wrapped by hand.
  def test_takes_prose_that_only_looks_like_something_else
    long = (["word"] * 30).join(" ")
    [
      "# +places+ #{long}",
      "# #each_row #{long}",
      "# Pass [x, y] #{long}",
      "# Pass `a`/`b c` #{long} and `d e`",
      "# ## Why\n# #{long}",
      "# ```\n# x\n# ```\n# #{long}",
    ].each do |source|
      wrapped = rewrap("#{source}\n", width: 100)

      assert(wrapped.lines(chomp: true).all? { |line| line.length <= 100 }, wrapped)
      assert_equal source.scan(/[^\s#]+/), wrapped.scan(/[^\s#]+/)
    end
  end

  def test_never_starts_a_line_with_what_reads_as_a_list
    words = (["word"] * 19).join(" ")
    wrapped = rewrap("# #{words} abc - and then more\n", width: 100) # "abc" ends at the width

    assert_equal "# #{words}\n# abc - and then more\n", wrapped
  end

  def test_leaves_fenced_code_labels_and_a_link_alone_on_its_line
    long = (["word"] * 12).join(" ")

    assert_untouched("# ```ruby\n# draw #{long}\n# ```\n")
    assert_untouched("# https://example.com/#{"a" * 60}\n")
    assert_untouched("#   #{long}\n")
    assert_untouched("# | #{long} |\n")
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
