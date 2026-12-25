# frozen_string_literal: true

require "test_helper"

require "differential"

# Dividing, multiplying and wrapping by a power of two — the arithmetic the console can
# do for nothing, and the one new operator that lets a program ask for a wrap at all.
#
# Nothing here is a new spelling: the DSL gains `%`, which a Ruby programmer already
# writes, and `/` and `*` are unchanged. The speed comes from the lowering recognising
# the divisor, so these tests care about two things — that the answers are right
# (especially on negatives, where the shortcut and the honest routine round differently)
# and that the shortcut is actually being taken.
#
# The `var` lines in this file stay: a plain number's `/` rounds down, as Ruby's does, and these
# are about the verb's division, which rounds toward zero.
class TestPowerOfTwoMath < Minitest::Test
  include Differential

  # Markers sit at `answer + OFFSET` so a negative answer still lands on screen.
  OFFSET = 100

  private def build(&block)
    b = VBlank::Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  # A program whose marker x is `answer + OFFSET`, the answer the block's of the game's number,
  # which starts as +number+. Returns [program, marker_x].
  private def answer_program(number, &shape)
    program = build do
      screen :bitmap
      clear_screen :blue
      n = number
      game_loop do
        n += 1 if pressed(:a) # a write, so that n is a number the game keeps
        answer = instance_exec(n, &shape)
        draw_rect_at answer + OFFSET, 40, 2, 2, :red
        wait_vblank
      end
    end
    screen = Reference.new.run(program).screen
    [program, (0...240).find { |x| screen.pixel(x, 40) == Color.resolve(:red) }]
  end

  # Assert an expression's answer, and that the console gets the same picture.
  private def assert_answer(expected, &block)
    program = build do
      screen :bitmap
      clear_screen :blue
      answer = instance_exec(&block)
      draw_rect_at answer + OFFSET, 40, 2, 2, Color.resolve(:red)
      halt
    end
    screen = Reference.new.run(program).screen
    marker = (0...240).find { |x| screen.pixel(x, 40) == Color.resolve(:red) }
    assert_equal expected, marker - OFFSET
    assert_backends_agree(program)
  end

  private def assert_answer_from(expected, number, &shape)
    program, marker = answer_program(number, &shape)
    assert_equal expected, marker - OFFSET
    assert_backends_agree(program)
  end

  # --- dividing: truncation toward zero survives the shortcut ---

  # An arithmetic shift rounds toward minus infinity, so a bare shift would make this
  # -2. `/` truncates toward zero everywhere else in this framework, and the shortcut is
  # only allowed if it keeps doing that.
  def test_a_negative_numerator_divided_by_a_power_of_two_truncates_toward_zero
    # `var`: a plain number's `/` rounds down, as Ruby's does. These are about the verb's
    # division, which rounds toward zero.
    assert_answer(-1) { var(:n, -7) / 4 }
  end

  def test_the_same_division_by_a_divisor_no_shift_can_reduce
    assert_answer(-2) { var(:n, -7) / 3 }
  end

  def test_a_positive_numerator_is_unaffected
    assert_answer(1) { var(:n, 7) / 4 }
  end

  # The boundary: a numerator that divides exactly must not be nudged by the correction.
  def test_a_numerator_that_divides_exactly_is_not_nudged
    assert_answer(-2) { var(:n, -8) / 4 }
    assert_answer(2) { var(:n, 8) / 4 }
  end

  def test_dividing_by_a_large_power_of_two
    assert_answer(-1) { var(:n, -65_536) / 65_536 }
    assert_answer(0) { var(:n, -65_535) / 65_536 } # toward zero, so 0 and not -1
  end

  # --- multiplying ---

  def test_multiplying_by_a_power_of_two
    assert_answer_from(-24, -3) { |n| n * 8 }
    assert_answer_from(24, 3) { |n| n * 8 }
  end

  # One more or one less than a power of two, and -1, are a shift and an add or a subtract in one
  # instruction: what a counted loop's worked-out numbers multiply by (`i * 3 + 1`, `100 - i`).
  def test_multiplying_by_one_more_or_one_less_than_a_power_of_two
    assert_answer_from(-15, -5) { |n| n * 3 }
    assert_answer_from(45, 9) { |n| n * 5 }
    assert_answer_from(-49, -7) { |n| n * 7 }
    assert_answer_from(62, 2) { |n| n * 31 }
    assert_answer_from(-9, 9) { |n| n * -1 }
  end

  # A number less a variable is one reverse subtract, the number riding inside it.
  def test_a_number_less_a_variable
    assert_answer_from(91, 9) { |n| 100 - n }
    assert_answer_from(-30, 35) { |n| 5 - n }
    assert_answer_from(7, -7) { |n| 0 - n }
  end

  def test_a_number_less_a_variable_emits_less_than_a_variable_less_a_variable
    fixed = emitted_bytes do
      screen :bitmap
      n = 9
      d = 100
      out = 0
      game_loop do
        n += 1 if pressed(:a) # a write, so that n is a number the game keeps
        d += 1 if pressed(:a) # a write, so that d is a number the game keeps
        out = 100 - n
        halt
      end
    end
    computed = emitted_bytes do
      screen :bitmap
      n = 9
      d = 100
      out = 0
      game_loop do
        n += 1 if pressed(:a) # a write, so that n is a number the game keeps
        d += 1 if pressed(:a) # a write, so that d is a number the game keeps
        out = d - n
        halt
      end
    end

    assert_operator fixed, :<, computed
  end

  # A loop's count held in a register is read straight into the one instruction working it out.
  def test_a_counted_loop_works_numbers_out_from_its_held_count
    program = build do
      screen :bitmap
      clear_screen :blue
      a = 0
      b = 0
      c = 0
      repeat(5) do |k|
        a += (k * 3) + 1
        b += 100 - k
        c ^= k + 7
      end
      draw_rect_at a, 40, 2, 2, Color.resolve(:red)
      draw_rect_at b - 400, 50, 2, 2, Color.resolve(:red)
      draw_rect_at c, 60, 2, 2, Color.resolve(:red)
      halt
    end
    assert_backends_agree(program)
  end

  def test_a_multiply_by_one_more_than_a_power_of_two_emits_less_than_a_computed_one
    fixed = emitted_bytes do
      screen :bitmap
      n = 100
      d = 5
      out = 0
      game_loop do
        n += 1 if pressed(:a) # a write, so that n is a number the game keeps
        d += 1 if pressed(:a) # a write, so that d is a number the game keeps
        out = n * 5
        halt
      end
    end
    computed = emitted_bytes do
      screen :bitmap
      n = 100
      d = 5
      out = 0
      game_loop do
        n += 1 if pressed(:a) # a write, so that n is a number the game keeps
        d += 1 if pressed(:a) # a write, so that d is a number the game keeps
        out = n * d
        halt
      end
    end

    assert_operator fixed, :<, computed
  end

  # --- wrapping ---

  # The reason `%` exists: an angle that stepped below zero belongs near a full turn,
  # not at -1. Ruby's `%` already means that, so nothing new has to be learned.
  def test_wrapping_a_value_that_went_below_zero
    assert_answer_from(63, -1) { |n| n % 64 }
    assert_answer_from(60, -4) { |n| n % 64 }
  end

  def test_wrapping_a_value_inside_the_range_leaves_it_alone
    assert_answer_from(5, 5) { |n| n % 64 }
    assert_answer_from(0, 0) { |n| n % 64 }
  end

  def test_wrapping_past_the_top_of_the_range
    assert_answer_from(1, 65) { |n| n % 64 }
  end

  # The same meaning when the size is not a power of two, where it is a real division
  # and the leftover the hardware hands back has the wrong sign to use directly.
  def test_wrapping_onto_a_size_that_is_not_a_power_of_two
    assert_answer_from(2, -7) { |n| n % 3 }
    assert_answer_from(1, 7) { |n| n % 3 }
    assert_answer_from(0, 9) { |n| n % 3 }
  end

  # A negative size is unusual but Ruby defines it, so both backends must agree.
  def test_wrapping_onto_a_negative_size
    assert_answer_from(-2, 7) { |n| n % -3 }
  end

  # --- the shortcut is actually taken ---

  # If the reduction silently stopped happening the answers above would all still pass,
  # because the honest routine computes the same thing. This is what notices.
  private def emitted_bytes(&block)
    VBlank::IR::Backends::GBA.new.lower(build(&block)).bytesize
  end

  def test_a_divide_by_a_power_of_two_emits_less_than_one_by_a_computed_divisor
    fixed = emitted_bytes do
      screen :bitmap
      # `var`: a plain number's `/` rounds down, as Ruby's does, which is other code.
      n = var :n, 100
      out = var(:out, 0)
      out = n / 256
      halt
    end
    computed = emitted_bytes do
      screen :bitmap
      # `var`: a plain number's `/` rounds down, as Ruby's does, which is other code.
      n = var :n, 100
      d = var :d, 256
      out = var(:out, 0)
      out = n / d
      halt
    end

    assert_operator fixed, :<, computed,
                    "a divide by a power of two should shift, not call the divide routine"
  end

  def test_a_multiply_and_a_wrap_by_a_power_of_two_emit_less_than_computed_ones
    [->(n, d) { n * d }, ->(n, d) { n % d }].each do |op|
      fixed = emitted_bytes do
        screen :bitmap
        n = 100
        d = 64
        out = 0
        game_loop do
          n += 1 if pressed(:a) # a write, so that n is a number the game keeps
          d += 1 if pressed(:a) # a write, so that d is a number the game keeps
          out = op.call(n, 64)
          halt
        end
      end
      computed = emitted_bytes do
        screen :bitmap
        n = 100
        d = 64
        out = 0
        game_loop do
          n += 1 if pressed(:a) # a write, so that n is a number the game keeps
          d += 1 if pressed(:a) # a write, so that d is a number the game keeps
          out = op.call(n, d)
          halt
        end
      end

      assert_operator fixed, :<, computed
    end
  end

  # A divisor that is not a power of two has no shift to reduce to. It is reduced a
  # different way (see TestConstantDivision), and that way is dearer than a shift — so
  # a power of two must stay the cheapest of them.
  def test_a_power_of_two_divisor_beats_one_that_is_not
    two = emitted_bytes do
      screen :bitmap
      # `var`: a plain number's `/` rounds down, as Ruby's does, which is other code.
      n = var :n, 100
      out = var(:out, 0)
      out = n / 256
      halt
    end
    three = emitted_bytes do
      screen :bitmap
      # `var`: a plain number's `/` rounds down, as Ruby's does, which is other code.
      n = var :n, 100
      out = var(:out, 0)
      out = n / 100
      halt
    end

    assert_operator two, :<, three
  end
end
