# frozen_string_literal: true

require "test_helper"

# What a read of an Array at a place worked out in play asks of the whole Array (its kinds of item,
# whether it holds objects): asked once for what the Array holds, and not at each line that reads it
# (RubyCompiler::ArrayFacts). A game may keep a big level in an Array.
class TestWholeArrayQuestionsCost < Minitest::Test
  # The methods asked of each item of an Array.
  PER_ITEM = %i[kind_of_item keepable?].freeze
  ITEMS = 200

  def test_more_lines_that_read_an_array_ask_nothing_more_of_its_items
    once = items_asked(reads: 1)
    often = items_asked(reads: 8)

    assert_operator once, :>=, ITEMS, "the count no longer sees the questions"
    # A line asks its own few values these too; asking the Array again asks them of every item.
    assert_operator often - once, :<, ITEMS, "8 reads asked #{often} items, 1 read asked #{once}"
  end

  private

  def items_asked(reads:)
    asked = 0
    trace = TracePoint.new(:call) { |point| asked += 1 if PER_ITEM.include?(point.method_id) }
    game = reading_game(reads)
    trace.enable(target_thread: Thread.current) { game.program(console: :gba) }
    asked
  end

  def reading_game(reads)
    VBlank.game("BIGREAD", consoles: %i[gba]) do
      level = (1..ITEMS).to_a
      at = 0
      seen = 0
      game_loop do
        at = (at + 1) & 127
        seen = level[at]
        seen += level[at] if reads > 1
        seen += level[at] if reads > 2
        seen += level[at] if reads > 3
        seen += level[at] if reads > 4
        seen += level[at] if reads > 5
        seen += level[at] if reads > 6
        seen += level[at] if reads > 7
        draw_number seen, 0, 0, :white
      end
    end
  end
end
