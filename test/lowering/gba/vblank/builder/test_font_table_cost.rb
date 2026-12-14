# frozen_string_literal: true

require "test_helper"

# Finding which fonts a game declared means walking the program tree, so a build that asks for a
# font on every text line must not walk the tree once more for each line. This counts walks of the
# whole tree while a game with two declared fonts is written, finished and lowered for the Advance,
# with few text lines and with many. A count of calls, so a busy machine cannot fail it.
class TestFontTableCost < Minitest::Test
  FEW_LINES = 4
  MANY_LINES = 44

  # Walks started on the top of the program, which are the whole-tree walks.
  class WalkCount
    attr_reader :walks

    def initialize(program)
      @walks = 0
      count = self
      program.define_singleton_method(:walk) do |&block|
        count.add
        super(&block)
      end
    end

    def add = @walks += 1
  end

  private def whole_tree_walks_for(lines)
    builder = Builder.new
    counter = WalkCount.new(builder.program)
    builder.instance_eval do
      screen :bitmap
      font :small_a do
        glyph "A", "#.\n.#"
      end
      font :small_b do
        glyph "B", "##\n##"
      end
      lines.times do |row|
        draw_text "A", 0, row * 3, :white, font: (row.even? ? :small_a : :default)
        draw_text "B", 20, row * 3, :white, font: :small_b
      end
    end
    builder.finalize_program
    GBA.new.lower(builder.program)
    counter.walks
  end

  # Measured before the change: each text line added about four whole-tree walks (the build's two
  # font lookups per line pair, and the guardrail's). After it, the count is the same for any number
  # of lines: the walks the other passes make, and one to find the fonts.
  def test_whole_tree_walks_do_not_grow_with_the_text_lines
    few = whole_tree_walks_for(FEW_LINES)
    many = whole_tree_walks_for(MANY_LINES)

    assert_equal few, many, "#{MANY_LINES - FEW_LINES} more text lines made #{many - few} more tree walks"
  end
end
