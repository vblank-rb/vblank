# frozen_string_literal: true

require "test_helper"

# What the lowering counts of each node and keeps of each statement's place in the code, on a
# program lowered by hand: each node at its places, what nested nodes claim taken out of the node
# around them, and the statements inside a stretch of code.
class TestAttribution < Minitest::Test
  # As much of the code being emitted as the counting reads.
  Code = Struct.new(:pos, :branches)

  # As much of a node as the counting reads. Two alike are still two nodes.
  Statement = Struct.new(:kind, :name, :source)

  def setup
    @code = Code.new(0, 0)
    @counts = VBlank::IR::Backends::GBA::Attribution.new(@code)
    @outer = Statement.new(:repeat, nil, "game.rb:1")
    @inner = Statement.new(:set, :x, "game.rb:2")
  end

  private def emit(instructions, jumps: 0)
    @code.pos += instructions * 4
    @code.branches += jumps
  end

  # +@outer+ with +@inner+ inside it: +before+ instructions of its own, a jump among them, then the
  # inner statement's, then one more and a jump back.
  private def lower_nested(before:)
    @counts.measure_statement(@outer) do
      emit(before, jumps: 1)
      @counts.measure_statement(@inner) { emit(3, jumps: 1) }
      emit(1, jumps: 1)
    end
  end

  # The statements inside +span+ as a plain reading of every statement gives them.
  private def scanned_within(span) = @counts.statement_spans.select { |part| span.cover?(part.from) && part.to <= span.end }

  private def assert_statements_within(span)
    assert_equal scanned_within(span), @counts.statements_within(span), "the statements inside #{span}"
  end

  def test_each_node_is_counted_alone_over_both_its_places
    lower_nested(before: 2)
    lower_nested(before: 4)

    outer = @counts.emitted[@outer]
    inner = @counts.emitted[@inner]

    assert_equal [2 + 1 + 4 + 1, 4, 2], [outer.instructions, outer.jumps, outer.times]
    assert_equal [6, 2, 2], [inner.instructions, inner.jumps, inner.times]
  end

  # A statement in a statement in a statement: the innermost one's code and jumps are its own, and
  # neither of the two around it is charged for them, or charged less by them twice.
  def test_each_of_three_nested_statements_is_charged_its_own_jumps
    middle = Statement.new(:when, nil, "game.rb:3")
    @counts.measure_statement(@outer) do
      emit(2, jumps: 1)
      @counts.measure_statement(middle) do
        emit(3, jumps: 1)
        @counts.measure_statement(@inner) { emit(4, jumps: 2) }
      end
      emit(1)
    end

    charged = [@outer, middle, @inner].map { |node| @counts.emitted[node].then { |count| [count.instructions, count.jumps] } }

    assert_equal [[3, 1], [3, 1], [4, 2]], charged
  end

  def test_the_statements_inside_a_stretch_of_code_in_the_order_they_were_lowered
    lower_nested(before: 2)
    first_end = @code.pos
    lower_nested(before: 4)

    [0..first_end, first_end..@code.pos, 0..@code.pos, 4..first_end].each { |span| assert_statements_within(span) }
    assert_equal ["game.rb:2", "game.rb:1"], @counts.statements_within(0..first_end).map(&:source)
  end

  def test_a_statement_lowered_after_a_question_is_in_the_next_answer
    lower_nested(before: 2)
    assert_statements_within(0..1000)

    lower_nested(before: 4)
    assert_statements_within(0..1000)
  end

  def test_a_second_lowering_answers_for_itself_alone
    lower_nested(before: 2)
    assert_statements_within(0..1000)

    @counts.reset
    assert_empty @counts.statements_within(0..1000), "nothing is lowered yet"

    @code.pos = 0
    @counts.measure_statement(@inner) { emit(2) }

    assert_statements_within(0..1000)
    assert_equal ["game.rb:2"], @counts.statements_within(0..1000).map(&:source)
  end
end
