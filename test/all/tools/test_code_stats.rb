# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require VBlank.root.join("tools/code_stats").to_s

# tools/code_stats.rb counts what git tracks. These cases give it a few made-up files and check
# the numbers it reports, not the table's looks.
class TestCodeStats < Minitest::Test
  RUBY_TEXT = <<~RUBY
    # frozen_string_literal: true

    # A comment
    module Shapes
      class Square
        def area
          4 # trailing comments leave a line as code
        end

        def perimeter = 8
      end
    end

    =begin
    block comment
    =end
    puts "done"
  RUBY

  C_TEXT = <<~C
    // one comment
    /* a block
       over two lines */
    int main(void) {
      return 0; /* trailing */
    }

    /* single */ int x;
  C

  def test_ruby_counts_code_comments_classes_and_methods
    counts = CodeStats::Counter.count(RUBY_TEXT, :ruby)
    assert_equal 17, counts.lines
    assert_equal 9, counts.code
    assert_equal 2, counts.classes
    assert_equal 2, counts.methods
  end

  def test_c_skips_line_and_block_comments
    counts = CodeStats::Counter.count(C_TEXT, :c)
    assert_equal 4, counts.code
    assert_equal 0, counts.methods
  end

  def test_a_class_opening_the_singleton_is_not_a_class
    assert_equal 0, CodeStats::Counter.count("class << self\nend\n", :ruby).classes
  end

  def test_report_puts_files_in_rows_by_where_they_sit
    Dir.mktmpdir do |root|
      files = {
        "lib/vblank/audio.rb" => "module VBlank\nend\n",
        "lib/vblank/audio/note.rb" => "class Note\n  def pitch = 1\nend\n",
        "lib/vblank/ir/backends/gba.rb" => "# front door\n",
        "lib/vblank/ir/backends/gba/asm.rb" => "class Asm\nend\n",
        "lib/vblank/ir/backends/blocks.rb" => "class Blocks\nend\n",
        "lib/vblank/ir/node.rb" => "class Node\nend\n",
        "lib/vblank/ir/backends/js/runtime/rg.js" => "var a = 1;\n",
        "test/all/vblank/test_a.rb" => "class T\n  def test_one = 1\n  def helper = 2\nend\n",
        "test/lowering/snes/test_b.rb" => "class U\n  def test_two = 1\nend\n",
        "test/test_helper.rb" => "x = 1\n",
        "ruby-snes-emulator/ext/probe.c" => "int y;\n",
        "ruby-snes-emulator/core/vendored.c" => "int z;\n",
        ".claude/skipped.rb" => "x = 1\n"
      }
      files.each do |path, text|
        full = File.join(root, path)
        FileUtils.mkdir_p(File.dirname(full))
        File.write(full, text)
      end

      report = CodeStats.report(root: root, files: files.keys)
      by_label = report.rows.to_h { |row| [row.label, row.counts] }

      assert_equal 2, by_label.fetch("audio").files
      assert_equal 2, by_label.fetch("ir/backends/gba").files
      assert_equal 1, by_label.fetch("ir/backends shared").files
      assert_equal 1, by_label.fetch("ir core").files
      assert_equal 1, by_label.fetch("lib JavaScript").files
      assert_equal 1, by_label.fetch("test/all").files
      assert_equal 1, by_label.fetch("test/lowering/snes").files
      assert_equal 1, by_label.fetch("test helpers").files
      assert_equal 1, by_label.fetch("ruby-snes-emulator C").files
      assert_equal 2, report.test_methods
      assert_equal 0, by_label.keys.grep(/vendored|skipped/).size
    end
  end

  def test_format_prints_the_footer
    Dir.mktmpdir do |root|
      File.write(File.join(root, "tool.rb"), "x = 1\n")
      text = CodeStats.format(CodeStats.report(root: root, files: ["tool.rb"]))
      assert_match(/Total code lines: 0/, text)
      assert_match(/Code to test ratio: -/, text)
    end
  end
end
