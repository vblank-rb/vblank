# frozen_string_literal: true

require "test_helper"

# What a mark in the walk costs (RubyCompiler::PerFrameVerbs#undo_mark). Marks are made at tests,
# calls and lines that may be taken back, far more often than a value is noted as not nil, so a
# mark shares the notes and only the first note after one copies them.
class TestUndoMarkCost < Minitest::Test
  def test_more_marks_copy_the_not_nil_notes_no_more_often
    few, few_marks = copies_and_marks(tests: 2)
    many, many_marks = copies_and_marks(tests: 8)

    assert_operator many_marks, :>, few_marks, "the count no longer sees the marks"
    assert_equal few, many, "#{many_marks} marks made #{many} copies against #{few}"
  end

  private

  # The copies of a Hash kept by identity, which the notes are, that a build of the game with
  # +tests+ tests in its loop makes, and the marks it makes.
  def copies_and_marks(tests:)
    copies = marks = 0
    trace = TracePoint.new(:c_call, :call) do |point|
      case point.method_id
      when :undo_mark then marks += 1
      when :dup then copies += 1 if Hash === point.self && point.self.compare_by_identity?
      end
    end
    game = testing_game(tests)
    trace.enable(target_thread: Thread.current) { game.program(console: :gba) }
    [copies, marks]
  end

  def testing_game(tests)
    VBlank.game("MARKS", consoles: %i[gba]) do
      screen :bitmap
      at = 0
      seen = 0
      game_loop do
        at = (at + 1) & 127
        seen += 1 if at > 1
        seen += 1 if at > 2
        seen += 1 if at > 3 && tests > 2
        seen += 1 if at > 4 && tests > 3
        seen += 1 if at > 5 && tests > 4
        seen += 1 if at > 6 && tests > 5
        seen += 1 if at > 7 && tests > 6
        seen += 1 if at > 8 && tests > 7
        draw_number seen, 0, 0, :white
      end
    end
  end
end
