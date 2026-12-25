# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A variable that a finished call is done with holds the same local of a later one. Whether a read
# may give nil is asked of the call whose local it goes into, not of every call that had the
# variable (VBlank::RubyCompiler::NilAnswers#note_variable_lent), and a nil that goes on from a call
# still reaches whatever asks for it.
class TestNilAnswersInLentVariables < Minitest::Test
  include RubyAnswers

  # A method called twice, whose local both calls keep in one variable and put in an Array by way of
  # a field, and one that asks for nil.
  class Shelf
    attr_reader :kept, :missing

    def initialize
      @jars = [1, 2, 3]
      @lids = [4, 5]
      @kept = [0, 0, 0]
      @hand = 0
      @at = 0
      @missing = 0
    end

    def step
      keep(@at)
      keep(1 - @at)
      @missing = lacking(@at)
      @jars[0] += 1
      @lids[0] += 1
      @at = (@at * 2) + 1
      @at = 0 if @at > 2
    end

    def keep(at)
      jars = @jars[at]
      jars += 1 if at == 1
      @hand = jars
      @kept[at] = @hand
      nil
    end

    def lacking(at)
      lids = @lids[at]
      lids = 6 if at == 1
      lids.nil? ? 1 : 0
    end
  end

  def test_what_a_shelf_keeps
    agrees("two calls' local in one variable, then one asked for nil", reads: %i[first second missing], passes: 6, on: COMPILER) do
      shelf = Shelf.new
      first = second = missing = 0
      game_loop do
        shelf.step
        first = shelf.kept[0]
        second = shelf.kept[1]
        missing = shelf.missing
      end
    end
  end

  def test_a_number_never_asked_for_nil_keeps_no_nil_though_its_variable_is_used_again
    program = built_program(:compiled) do
      shelf = Shelf.new
      game_loop do
        shelf.step
        draw_rect_at shelf.kept[0], 8, shelf.missing, 1, :white
      end
    end

    lists = program.walk.select { |node| node.kind == :list_new }.map(&:name)

    assert_equal 3, lists.size, "the lists are #{lists.inspect}, one for each Array and no other"
  end

  # Reads past the end of its Array in one method after another. No line that reads asks for nil:
  # each hands what it read on, and another line asks.
  class Relay
    attr_reader :lacking

    def initialize
      @row = [3, 1, 2]
      @at = 0
      @hand = 0
      @shelf = [0, 0]
      @lacking = 0
    end

    def step
      @at = (@at + 1) % 5
      @row[0] = @at
      into_field(@at)
      warm(@at)
      into_array(@at + 1)
      warm(@at)
      @lacking += 1 if @hand.nil?
      @lacking += 10 if @shelf[1].nil?
      @lacking += 100 if given(given(@at, 0), 1).nil?
      @lacking += 1000 if asked?(given(@at + 1, 0), given(@at, 0))
      turns
    end

    # Its local is in the variable the others had, and it is asked for nil and never is.
    def warm(at)
      here = @row[at % 3]
      here = 5 if at == 4
      @lacking += 7 if here.nil?
      nil
    end

    def into_field(at)
      here = @row[at]
      here = 5 if at == 1
      @hand = here
      nil
    end

    def into_array(at)
      here = @row[at]
      here = 5 if at == 1
      @shelf[1] = here
      nil
    end

    def given(at, more)
      return at if at.nil?

      here = @row[at + more]
      here = 0 if at == 2
      here
    end

    def asked?(one, other)
      first = one
      first = 4 if @at == 1
      second = other
      second = 4 if @at == 2
      first.nil? && !second.nil?
    end

    # What one turn reads, the next turn asks about, with a call between that is lent variables.
    def turns
      last = 0
      3.times do |turn|
        @lacking += 10_000 if last.nil?
        warm(turn)
        last = given(@at, turn)
      end
      @lacking += 50_000 if last.nil?
    end
  end

  def test_a_nil_read_in_one_call_and_asked_about_in_another
    agrees("nil handed on through a field, an Array, an argument and a turn", reads: %i[lacking], passes: 11, on: COMPILER) do
      relay = Relay.new
      lacking = 0
      game_loop do
        relay.step
        lacking = relay.lacking
      end
    end
  end

  # Reads a number that may be nil and asks for nil only where a call inside it is done, which had
  # variables of its own meanwhile.
  class Keeper
    attr_reader :total

    def initialize
      @row = [3, 1, 2]
      @at = 0
      @total = 0
    end

    def step
      @at = (@at + 1) % 5
      @row[1] = @at
      @total += outer(@at)
      @total += outer(inner(@at))
    end

    def outer(at)
      mine = @row[at]
      mine = 9 if at == 1
      more = inner(at % 3)
      mine.nil? ? more * 100 : mine + more
    end

    def inner(at)
      here = @row[at % 3]
      here += 1 if at == 2
      here
    end
  end

  def test_a_nil_held_while_another_call_runs
    agrees("nil asked about after an inner call", reads: %i[total], passes: 11, on: COMPILER) do
      keeper = Keeper.new
      total = 0
      game_loop do
        keeper.step
        total = keeper.total
      end
    end
  end
end
