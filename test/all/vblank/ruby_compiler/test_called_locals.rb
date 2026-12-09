# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods keep a local the console must hold in a variable: `now` is read after a field it
# was worked out from changes.
class CalledLocalsPart
  def initialize
    @a = 1
    @b = 0
  end

  attr_reader :a, :b

  # Answers nothing; its local is dead when it ends.
  def mix(step)
    now = @a + step
    @a = now ^ 5
    @b += now
  end

  # Answers a value that names its local.
  def answer(step)
    now = @a + step
    @a = now ^ 5
    now + @b
  end
end

# A part whose method is long enough to be a routine and calls itself between setting its local and reading it.
class CalledLocalsRecursive
  def initialize
    @a = 1
    @b = 0
    @c = 0
  end

  attr_reader :b, :c

  def deep(n)
    now = @a + 7
    @a = (now ^ 5) & 63
    deep(n - 1) if n > 0
    @b += now
    @c += now * 3 + 1
    @c ^= now + 7
    @b += (now & 3) + 2
    @c += now - 1
    @b ^= now + 9
    @c += (now >> 1) + 4
    @b += now * 2
    @c ^= (now & 7) + 3
    @b += now + 11
    nil
  end

  # Mutual recursion: `ping` and `pong` call each other, each with a local read after the call.
  def ping(n)
    now = @a + 7
    @a = (now ^ 5) & 63
    pong(n) if n > 0
    @b += now
    @c += now * 3 + 1
    @c ^= now + 7
    @b += (now & 3) + 2
    @c += now - 1
    @b ^= now + 9
    @c += (now >> 1) + 4
    @b += now * 2
    @c ^= (now & 7) + 3
    @b += now + 11
    nil
  end

  def pong(n)
    later = @a + 3
    @a = (later ^ 9) & 63
    ping(n - 1) if n > 0
    @b += later
    @c += later * 3 + 1
    @c ^= later + 7
    @b += (later & 3) + 2
    @c += later - 1
    @b ^= later + 9
    @c += (later >> 1) + 4
    @b += later * 2
    @c ^= (later & 7) + 3
    @b += later + 11
    nil
  end
end

# The variables a method's locals are kept in, where the method is called from many lines. Each line's call
# walks the method again, and a local at the same line of it need not have a variable for each call: the
# console's quick memory is small.
class TestCalledLocals < Minitest::Test
  include RubyAnswers

  COMPILER = RubyAnswers::COMPILER

  private def hidden_variables(program)
    prefix = VBlank::IR::Build::KEPT_VARIABLE_PREFIX
    program.walk.filter_map { |node| node.operand_named(:var).to_s if node.kind == :set && node.operand_named(:var).to_s.start_with?(prefix) }.uniq
  end

  def test_calls_from_separate_lines_share_the_variable_of_a_local

    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    program = built_program(:compiled) do
      screen :bitmap
      part = CalledLocalsPart.new
      m = 0
      game_loop do
        part.mix(1)
        part.mix(2)
        part.mix(3)
        part.mix(4)
        part.mix(5)
        part.mix(6)
        m = part.b
      end
    end

    assert_operator hidden_variables(program).size, :<=, 2, "six calls of a method with one local: #{hidden_variables(program).inspect}"
  end

  def test_calls_from_separate_lines_answer_as_ruby_does
    agrees("six calls, one local", reads: %i[m n], passes: 6, on: COMPILER) do
      screen :bitmap
      part = CalledLocalsPart.new
      m = 0
      n = 0
      game_loop do
        part.mix(1)
        part.mix(2)
        part.mix(3)
        part.mix(4)
        m = part.b
        n = part.a
      end
    end
  end

  def test_two_answers_that_name_their_locals_in_one_line_answer_as_ruby_does
    agrees("two answers added", reads: %i[x], passes: 6, on: COMPILER) do
      screen :bitmap
      part = CalledLocalsPart.new
      x = 0
      game_loop do
        x = part.answer(1) + part.answer(2)
      end
    end
  end

  def test_answers_that_name_their_locals_in_separate_lines_answer_as_ruby_does
    agrees("answers kept in locals", reads: %i[x y z], passes: 6, on: COMPILER) do
      screen :bitmap
      part = CalledLocalsPart.new
      x = 0
      y = 0
      z = 0
      game_loop do
        x = part.answer(1)
        y = part.answer(2)
        z = part.answer(3) + y
      end
    end
  end

  def test_a_call_inside_a_call_answers_as_ruby_does
    agrees("a call as an argument", reads: %i[x], passes: 6, on: COMPILER) do
      screen :bitmap
      part = CalledLocalsPart.new
      x = 0
      game_loop do
        part.mix(part.answer(1))
        part.mix(part.answer(2))
        x = part.b
      end
    end
  end

  def test_a_recursive_call_after_a_routine_of_the_method_answers_as_ruby_does
    agrees("recursion", reads: %i[x y], passes: 4, on: COMPILER) do
      screen :bitmap
      part = CalledLocalsRecursive.new
      x = 0
      y = 0
      game_loop do
        part.deep(0)
        part.deep(1)
        x = part.b
        y = part.c
      end
    end
  end

  def test_calls_that_recurse_through_each_other_after_a_routine_answer_as_ruby_does
    agrees("mutual recursion", reads: %i[x y], passes: 4, on: COMPILER) do
      screen :bitmap
      part = CalledLocalsRecursive.new
      x = 0
      y = 0
      game_loop do
        part.ping(0)
        part.ping(1)
        part.pong(1)
        x = part.b
        y = part.c
      end
    end
  end
end
