# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An `every` or `after` reached more than once in a pass keeps a count for each copy of the code that reaches it, not one for
# the line. A `func` is one copy, so its timer is one however often it is called.
# A repeat of a loop or a lambda called twice is a copy each, as on today's front end: so `[a, b].each { |part|
# every(30) { part.blink } }` blinks both parts.
class TestTimersReachedTwice < Minitest::Test
  include RubyAnswers

  def test_every_in_a_counted_loop_counts_once_for_each_round
    agrees("3.times { every(2) }", reads: %i[m], passes: 4, on: BOTH) do
      m = 0
      game_loop do
        3.times { every(2) { m += 1 } }
      end
    end
  end

  def test_after_in_a_counted_loop_counts_once_for_each_round
    agrees("3.times { after(2) }", reads: %i[m], passes: 4, on: BOTH) do
      m = 0
      game_loop do
        3.times { after(2) { m += 1 } }
      end
    end
  end

  def test_every_in_a_func_called_twice_is_the_one_timer_the_func_has
    agrees("func with every, called twice", reads: %i[m], passes: 5, on: BOTH) do
      m = 0
      func(:tick) { every(2) { m += 1 } }
      game_loop do
        call :tick
        call :tick
      end
    end
  end

  def test_every_in_a_lambda_called_twice_has_a_count_for_each_call
    agrees("lambda with every, called twice", reads: %i[m], passes: 5, on: BOTH) do
      m = 0
      tick = -> { every(2) { m += 1 } }
      game_loop do
        tick.call
        tick.call
      end
    end
  end
end
