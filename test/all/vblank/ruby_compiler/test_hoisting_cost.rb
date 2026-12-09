# frozen_string_literal: true

require "test_helper"

# What it costs the builder to take back the statements recorded since a mark (Builder#statement_mark), which the
# compiler does at each call it weighs for being a routine of its own (PerFrameVerbs#hoist_into_routine). The statements
# are the last few of a container that may hold thousands, so the search must cost in step with them and never with the
# statements recorded before the mark. Counted in blocks run and not seconds, so a busy machine cannot fail it.
class TestHoistingCost < Minitest::Test
  BEFORE_THE_MARK = 3000
  SINCE_THE_MARK = 3

  # Measured at over three thousand when the container was searched from its start.
  SEARCH_STEPS_AT_MOST = 20

  def test_taking_the_last_statements_does_not_search_the_ones_before_the_mark
    builder = VBlank::Builder.new
    BEFORE_THE_MARK.times { builder.clear_screen(:red) }
    mark = builder.statement_mark
    SINCE_THE_MARK.times { builder.clear_screen(:blue) }

    taken = nil
    steps = search_steps_while { taken = builder.take_statements_since(mark) }

    assert_equal SINCE_THE_MARK, taken.length
    assert_operator steps, :<=, SEARCH_STEPS_AT_MOST
  end

  private

  # How many blocks run to find a statement in a container while the block runs.
  def search_steps_while
    steps = 0
    searches = %i[index_of_mark take_statements_since]
    trace = TracePoint.new(:b_call) { |point| steps += 1 if searches.include?(point.method_id) }
    trace.enable { yield }
    steps
  end
end
