# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A counter whose method changes the number it is read by.
class OrderedCounter
  def initialize = @count = 0
  attr_reader :count

  def bump = @count += 1
end

OrderedPoint = Struct.new(:x, :y)

# Moves a point it is handed, and answers where it left it.
class OrderedMover
  def push(point) = point.x += 5

  def push_twice(point)
    point.x += 1
    point.x
  end
end

# Values the game works out, taken where Ruby takes them: a read of a place is what the place
# held when Ruby read it, whatever later in the same line writes the place, and an Array or Range
# holds what its items were when it was made.
class TestOrder < Minitest::Test
  include RubyAnswers

  def test_a_local_read_before_the_same_line_changes_it
    agrees("m = x + (x += 1)", reads: %i[m n x], passes: 3, on: COMPILER) do
      x = 0
      m = n = 0
      game_loop do
        m = x + (x += 1)
        n = (x += 1) + (x += 1)
      end
    end
  end

  def test_a_field_read_before_a_method_changes_it
    agrees("m = c.count + c.bump", reads: %i[m n], passes: 3, on: COMPILER) do
      c = OrderedCounter.new
      m = n = 0
      game_loop do
        m = c.count + c.bump
        n = c.bump + c.bump
      end
    end
  end

  def test_a_struct_field_read_before_a_method_moves_it
    agrees("m = pt.x + mover.push_twice(pt)", reads: %i[m], passes: 3, on: COMPILER) do
      pt = OrderedPoint.new(0, 0)
      mover = OrderedMover.new
      m = 0
      game_loop do
        mover.push(pt)
        m = pt.x + mover.push_twice(pt)
      end
    end
  end

  def test_the_value_of_an_assignment_is_what_it_wrote
    agrees("y = (h.x += 5)", reads: %i[m n k], passes: 3, on: COMPILER) do
      h = OrderedPoint.new(1, 0)
      x = 2
      m = n = k = 0
      game_loop do
        m = (h.x += 5)
        n = (x = x + 1)
        k = h.x - (h.x += 5)
      end
    end
  end

  def test_a_compound_assignment_reads_its_place_first
    agrees("x += (x += 1)", reads: %i[x y], passes: 3, on: COMPILER) do
      x = 1
      y = 1
      game_loop do
        x += (x += 1)
        y *= (y += 1)
      end
    end
  end

  def test_an_array_holds_its_items_as_they_were_when_made
    agrees("arr = [a, b]; a += 100; arr.max", reads: %i[m n], passes: 2, on: COMPILER) do
      a = 1
      b = 2
      m = n = 0
      game_loop do
        a += 0
        arr = [a, b]
        a += 100
        m = arr.max
        n = [a, (a += 1)].min
      end
    end
  end

  def test_an_array_kept_across_a_loop_the_game_runs
    agrees("arr = [a, 0] read in a while that changes a", reads: %i[m a], passes: 2, on: COMPILER) do
      a = 1
      n = 3
      m = 0
      game_loop do
        n += 0
        arr = [a, 0]
        i = 0
        while i < n
          m += arr.max
          a += 1
          i += 1
        end
      end
    end
  end

  def test_a_copy_made_in_a_loop_taken_back_stays
    agrees("arr.max in a known loop that becomes the game's", reads: %i[m], passes: 2, on: COMPILER) do
      a = 0
      t = 0
      c = 5
      m = 0
      game_loop do
        a += 0
        t = 1
        arr = [t, c]
        i = 0
        loop do
          i += 1
          break if i > 2
          if a.zero?
            t += 10
          else
            break if arr.max > 100
          end
        end
        m = arr.min
      end
    end
  end

  def test_a_multiple_assignment_works_its_right_side_out_first
    agrees("a, b = b, a", reads: %i[a b c m], passes: 3, on: COMPILER) do
      a = 1
      b = 2
      c = 0
      pt = OrderedPoint.new(5, 6)
      m = 0
      game_loop do
        a, b = b, a
        pt.x, pt.y = pt.y, pt.x + a
        c, m = (c += 1), pt.x
      end
    end
  end

  def test_a_case_subject_is_read_once
    agrees("case x when (x += 1)", reads: %i[m], passes: 3, on: COMPILER) do
      x = 0
      m = 0
      game_loop do
        m = case x
            when (x += 1) then 1
            when x - 1 then 2
            else 3
            end
      end
    end
  end

  # The test of a loop the game runs is worked out on every round, so an Array made before the
  # loop holds what its items were then, whatever the body writes after.
  def test_an_array_read_in_a_while_test_holds_its_items_as_made
    agrees("while arr.max + i < 5", reads: %i[m a], passes: 2, on: COMPILER) do
      a = 0
      k = 0
      m = 0
      game_loop do
        k += 0
        a = k
        arr = [a, -100]
        i = 0
        while arr.max + i < 5
          a += 1
          i += 1
        end
        m = i
      end
    end
  end

  def test_an_array_read_in_an_until_test_holds_its_items_as_made
    agrees("until arr.max + i >= 5", reads: %i[m a], passes: 2, on: COMPILER) do
      a = 0
      k = 0
      m = 0
      game_loop do
        k += 0
        a = k
        arr = [a, -100]
        i = 0
        until arr.max + i >= 5
          a += 1
          i += 1
        end
        m = i
      end
    end
  end

  def test_an_array_read_in_a_loop_break_test_holds_its_items_as_made
    agrees("loop { break if arr.max + i >= 5 }", reads: %i[m a], passes: 2, on: COMPILER) do
      a = 0
      k = 0
      m = 0
      game_loop do
        k += 0
        a = k
        arr = [a, -100]
        i = 0
        loop do
          break if arr.max + i >= 5

          a += 1
          i += 1
        end
        m = i
      end
    end
  end

  def test_an_array_read_in_a_while_test_and_its_body
    agrees("while arr.max + i < 5 ... n += arr.max", reads: %i[m n a], passes: 2, on: COMPILER) do
      a = 0
      k = 0
      m = 0
      n = 0
      game_loop do
        k += 0
        a = k
        arr = [a, -100]
        i = 0
        while arr.max + i < 5
          a += 1
          n += arr.max
          i += 1
        end
        m = i
      end
    end
  end

  def test_an_assignment_in_a_while_test_reads_the_place_each_round
    agrees("while (j += 1) < 4", reads: %i[m j], passes: 2, on: COMPILER) do
      j = 0
      m = 0
      game_loop do
        j = 0 if j > 10
        m = 0
        m += j while (j += 1) < 4
      end
    end
  end

  def test_no_copy_where_nothing_writes_before_the_use
    program = built_program(:compiled) do
      x = 0
      y = 0
      m = 0
      game_loop do
        x += 1
        m = x + (y += 1)
      end
    end
    assert_empty hidden_copies(program), "x is read where nothing after it in the line writes x"
  end

  private def hidden_copies(program)
    prefix = VBlank::IR::Build::KEPT_VARIABLE_PREFIX
    program.walk.select { |node| node.kind == :set && node.operand_named(:var).to_s.start_with?(prefix) }
  end
end
