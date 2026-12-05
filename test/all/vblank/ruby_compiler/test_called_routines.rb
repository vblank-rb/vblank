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
end
