# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A local of the setting up that the console writes: each number a line gave it before that write
# is stored in its variable ahead of it (RubyCompiler::Places#store_numbers_setup_left), and code
# the console ran in between reads it (RubyCompiler::SetupWrites#keep_number_worked_out).
class TestSetupNumbersStoredAhead < Minitest::Test
  include RubyAnswers

  # A loop on the console writes the local, so the number a line gave it before the loop is
  # stored ahead of the loop.
  def test_a_line_before_a_loop_that_writes_the_local_is_stored_ahead_of_it
    agrees("a line between a loop that reads and a loop that writes", reads: %i[out]) do
      v = var(:v, 2)
      x = 1
      out = 0
      repeat(v) { out += x }
      x += 1
      repeat(v) { x += 3 }
      repeat(v) { out += x * 100 }
      game_loop {}
    end
  end

  # A routine that setup calls reads the number the local held then, and not the one a later line
  # works out on the console.
  def test_a_routine_called_in_setup_reads_the_number_before_a_later_console_value
    agrees("x = v + 9 after a func that reads x was called", reads: %i[out]) do
      v = var(:v, 2)
      x = 1
      m = 0
      out = 0
      func(:add) { m += x + v }
      call :add
      x = v + 9
      out = (m * 100) + x
      game_loop {}
    end
  end

  def test_a_routine_called_in_setup_reads_the_number_before_a_later_copy_of_a_variable
    agrees("x = v after a func that reads x was called", reads: %i[out]) do
      v = var(:v, 2)
      x = 1
      m = 0
      out = 0
      func(:add) { m += x + v }
      call :add
      x = v
      out = (m * 100) + x
      game_loop {}
    end
  end

  def test_a_routine_called_in_setup_reads_the_number_before_a_later_drawn_one
    agrees("x = rand after a func that reads x was called", reads: %i[out]) do
      v = var(:v, 2)
      x = 1
      m = 0
      out = 0
      func(:add) { m += x + v }
      call :add
      x = rand(3..3)
      out = (m * 100) + x
      game_loop {}
    end
  end

  def test_each_call_reads_the_number_the_local_held_at_it
    agrees("two calls with a number set between, then a copy of a variable", reads: %i[out]) do
      v = var(:v, 2)
      x = 1
      m = 0
      out = 0
      func(:add) { m += x + v }
      call :add
      x = 5
      call :add
      x = v
      out = (m * 100) + x
      game_loop {}
    end
  end

  # A `repeat` the console runs reads the local's variable as a routine does.
  def test_a_repeat_reads_the_numbers_the_local_held_before_it_is_given_a_variable
    agrees("x = v after two repeats that read x with a number set between", reads: %i[out]) do
      v = var(:v, 2)
      x = 1
      m = 0
      out = 0
      repeat(v) { m += x }
      x = 5
      repeat(v) { m += x }
      x = v
      repeat(v) { m += x * 100 }
      out = m
      game_loop {}
    end
  end
end
