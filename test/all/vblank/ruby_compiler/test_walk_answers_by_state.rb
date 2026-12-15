# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose method answers by the number it is given.
class WalkAnswersPart
  def initialize(n) = @n = n
  attr_accessor :n
  def peek_if(v); if v > 2 then @n + 1 else @n - 1 end; end
  def each_twice(v); w = v; 2.times { |i| next w if i > 0; w += 1 }; w; end
end

# The compiler works out some answers about a piece of source once, and the answer depends on
# the state the walk is in. These games walk the same source in two states, so an answer reused
# across states gives the wrong total.
class TestWalkAnswersByState < Minitest::Test
  include RubyAnswers

  # One block, held and run by `map` (its `next` gives an answer) and by `each` (it does not).
  def test_one_block_run_where_its_next_is_read_and_where_it_is_not
    agrees("one block, two readers", reads: %i[m t], passes: 4, on: COMPILER) do
      m = 0
      t = 0
      step = proc { |i| (next i * 2 if i > 1; m += 1) }
      game_loop do
        m += 1
        t += [1, 2, 3].map(&step).sum
        [1, 2, 3].each(&step)
        t += 1
      end
    end
  end

  # One method body, called as a line (nothing reads its answer) and where its answer is read.
  def test_one_method_body_called_where_its_answer_is_read_and_where_it_is_not
    agrees("one body, two callers", reads: %i[m t], passes: 4, on: COMPILER) do
      m = 0
      t = 0
      part = WalkAnswersPart.new(1)
      step = proc { |i| next part.each_twice(i) + 1 if i > 1; part.each_twice(i) }
      game_loop do
        m += 1
        part.peek_if(m)
        t += part.peek_if(m)
        part.n += 1
      end
    end
  end

  # One method whose body holds a block with a `next v`, called from a block that gives its own
  # answer and from the game loop, where a `next` means something else.
  def test_one_method_body_called_in_and_out_of_a_block_that_gives_an_answer
    agrees("body with next, two states", reads: %i[m t], passes: 4, on: COMPILER) do
      m = 0
      t = 0
      part = WalkAnswersPart.new(1)
      step = proc { |i| next part.each_twice(i) + 1 if i > 1; part.each_twice(i) }
      game_loop do
        m += 1
        t += part.each_twice(m)
        t += [1, 2].map(&step).sum
      end
    end
  end
end
