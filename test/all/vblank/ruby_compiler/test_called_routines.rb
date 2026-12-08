# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose `update` is long: many lines, a `return` part way, a number handed in.
class CalledRoutinePart
  def initialize(start)
    @a = start
    @b = 0
    @c = 0
    @done = 0
  end

  def total = @a + @b + @c + @done

  def update(step)
    @a += step
    @b += @a
    @c += @b
    return @done += 100 if @c > 400

    @a += 1
    @b += 2
    @c += 3
    @a += @b - @c
    @b += @a - @c
    @c += @a - @b
    @a += 4
    @b += 5
    @c += 6
    @a += @c - @b
    @b += @c - @a
    @c += @b - @a
    @a += 7
    @b += 8
    @c += 9
    @a += @b
    @b += @c
    @c += @a
    @done += 1
  end
end

# A part whose long methods answer with a local they made themselves.
class CalledAnswerPart
  def initialize(start)
    @a = start
    @b = 0
    @c = 0
  end

  def total = @a + @b + @c

  def compute(step)
    r = step + @a
    r += 1
    r += 2
    r += 3
    r += 4
    r += 5
    r += 6
    r += 7
    r += 8
    r += 9
    r += 10
    r += 11
    r += 12
    r += 13
    r += 14
    r += 15
    r += 16
    r += 17
    r += 18
    r += 19
    r += 20
    @a += 1
    @b += @a
    @c += @b
    r & 0xFFFF
  end

  def compute_early(step)
    r = step + @a
    return r if r > 1000

    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    r + @c
  end

  # Long, and hands the number it worked out to a block, which keeps it in a local of the caller.
  def compute_into(step)
    r = step + @a
    r += 1
    r += 2
    r += 3
    r += 4
    r += 5
    r += 6
    r += 7
    r += 8
    r += 9
    r += 10
    r += 11
    r += 12
    r += 13
    r += 14
    r += 15
    r += 16
    r += 17
    r += 18
    r += 19
    r += 20
    @a += 1
    @b += @a
    @c += @b
    yield r & 0xFFFF
  end

  # Long, and gives back the part itself.
  def advance
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a &= 0xFF
    @b &= 0xFFF
    @c &= 0xFFFF
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a += 1
    @b += @a
    @c += @b
    @a &= 0xFF
    @b &= 0xFFF
    @c &= 0xFFFF
    self
  end
end

# A long method of a part, called from the game loop, answers as Ruby does. The build may make such a
# call a routine of its own (see Builder#hoist_into_routine); what the game does must not change.
class TestCalledRoutines < Minitest::Test
  include RubyAnswers

  def test_long_updates_of_several_parts_answer_as_ruby_does
    agrees("four parts, each updated by a long method", reads: %i[m], passes: 12, on: COMPILER) do
      parts = [CalledRoutinePart.new(1), CalledRoutinePart.new(2), CalledRoutinePart.new(3), CalledRoutinePart.new(4)]
      m = 0
      game_loop do
        parts.each { |part| part.update(m + 1) }
        m = parts.sum(&:total) & 0xFFFF
      end
    end
  end

  def test_a_long_update_that_returns_part_way_answers_as_ruby_does
    agrees("update returns early once c is big", reads: %i[m], passes: 20, on: COMPILER) do
      part = CalledRoutinePart.new(5)
      m = 0
      game_loop do
        part.update(3)
        m = part.total & 0xFFFF
      end
    end
  end
  # The same part called with different numbers, and two parts of one class called with the same, are not one routine.
  def test_calls_that_differ_in_the_part_or_the_number_answer_as_ruby_does
    agrees("two numbers, two parts", reads: %i[m], passes: 10, on: COMPILER) do
      first = CalledRoutinePart.new(1)
      second = CalledRoutinePart.new(9)
      m = 0
      game_loop do
        first.update(2)
        first.update(3)
        second.update(2)
        first.update(2)
        m = (first.total + second.total) & 0xFFFF
      end
    end
  end

  # Two calls that build the same code share a routine, which writes the first call's own variables, so a
  # call's answer made of its own variables is not shared: the second call answers from its own.
  def test_a_local_answered_by_a_long_method_called_twice_alike
    agrees("an answer from a local, twice", reads: %i[x y], passes: 4, on: COMPILER) do
      part = CalledAnswerPart.new(1)
      x = 0
      y = 0
      game_loop do
        x = part.compute(2)
        y = part.compute(2)
      end
    end
  end

  def test_a_long_method_answering_in_a_loop_adds_each_answer
    agrees("an answer from a local, in a loop", reads: %i[x], passes: 4, on: COMPILER) do
      part = CalledAnswerPart.new(1)
      x = 0
      game_loop do
        x = 0
        2.times { x += part.compute(2) }
        x &= 0xFFFF
      end
    end
  end

  def test_a_long_method_that_returns_early_called_twice_alike
    agrees("an early return, twice", reads: %i[x y], passes: 4, on: COMPILER) do
      part = CalledAnswerPart.new(1)
      x = 0
      y = 0
      game_loop do
        x = part.compute_early(2)
        y = part.compute_early(2)
      end
    end
  end

  def test_a_long_method_giving_back_the_part_called_twice_alike
    agrees("the part given back, twice", reads: %i[x], passes: 4, on: COMPILER) do
      part = CalledAnswerPart.new(1)
      x = 0
      game_loop do
        first = part.advance
        second = part.advance
        x = first.total + second.total
      end
    end
  end

  # What a call leaves in the caller's locals through a block it is given is written by the call's own
  # statements, so a second call that shares the routine still leaves its own answer there.
  def test_a_local_of_the_caller_set_by_a_block_the_long_method_yields_to
    agrees("a block keeps the answer, twice", reads: %i[x y], passes: 4, on: COMPILER) do
      part = CalledAnswerPart.new(1)
      x = 0
      y = 0
      game_loop do
        part.compute_into(2) { |answer| x = answer }
        part.compute_into(2) { |answer| y = answer }
      end
    end
  end

  # A walk the build takes back and does again (a known loop that turns out to be one the game runs) leaves
  # no routine behind that its calls made: a routine nothing calls would sit in the cartridge, and in the
  # console's quick memory, never run.
  def test_a_long_method_in_a_walk_taken_back_leaves_no_routine_nothing_calls
    program = built_program(:compiled) do
      parts = [CalledRoutinePart.new(1), CalledRoutinePart.new(2)]
      m = 0
      game_loop do
        parts.each do |part|
          part.update(m + 1)
          break if m > 300
        end
        m = parts.sum(&:total) & 0xFFFF
      end
    end
    found = VBlank::IR::Guardrails::Checks::RoutineNeverCalled.new.detect(program)

    assert_empty found.map(&:message), "a routine the build made and nothing calls"
  end
end
