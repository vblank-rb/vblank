# frozen_string_literal: true

require "test_helper"

# The range of `x - x % k` (Backends::NumberRanges), which is how the compiler writes the number it
# divides so that the quotient rounds down as Ruby's does. For x of 0 or more it is 0 or more, and a
# console divides such a number the quick way. It is so only where both sides are sure to be the
# same x.
class TestNumberRangesRoundedDown < Minitest::Test
  NumberRanges = VBlank::IR::Backends::NumberRanges
  Build = VBlank::IR::Build

  # `x - y % k`, +y+ being x where none is given.
  private def taken_off(number, divisor, other = nil)
    Build.binop(:-, number, Build.binop(:%, other || number.copy, divisor.is_a?(Integer) ? Build.int(divisor) : divisor))
  end

  private def masked(name, mask = 1023) = Build.binop(:&, Build.var_ref(name), Build.int(mask))

  # A program holding +lines+ and variables of known ranges: small is 0..897, far 0..200, below
  # -5..897, divisor 0..9, an item of items 0..897, and climbing is not known.
  private def ranges(*lines)
    NumberRanges.new(program_of(*lines))
  end

  private def program_of(*lines)
    lowest_and_highest = { small: [0, 897], far: [0, 200], below: [-5, 897], divisor: [0, 9] }
    sets = lowest_and_highest.flat_map { |name, ends| ends.map { |number| Build.set(name, Build.int(number)) } }
    Build.program(Build.list_new(:items, 4, width: :word, full_of: 7), Build.table(:steps, [3, 40, 90], width: :word, signed: true),
                  *sets, Build.loop_(Build.wait_vblank, Build.add(:climbing, Build.int(1)),
                                      Build.list_set(:items, masked(:climbing, 3), Build.var_ref(:small)), *lines))
  end

  def test_a_number_of_0_or_more_less_its_own_remainder_is_not_below_0
    assert_equal 0..897, ranges.range_of_value(taken_off(Build.var_ref(:small), 20))
  end

  def test_a_sum_of_0_or_more_less_its_own_remainder_is_not_below_0
    tripled = Build.binop(:*, Build.binop(:+, Build.var_ref(:small), Build.int(2)), Build.int(3))

    assert_equal 0..2697, ranges.range_of_value(taken_off(tripled, 20))
  end

  # The plain difference's range of a number well above 0 is tighter than 0 up to its top, and
  # stays.
  def test_a_number_far_above_0_keeps_the_tighter_range
    far = Build.binop(:+, Build.var_ref(:far), Build.int(100))

    assert_equal 81..300, ranges.range_of_value(taken_off(far, 20))
  end

  def test_an_item_of_a_list_and_an_entry_of_a_table_are_the_same_number_twice
    assert_equal 0..897, ranges.range_of_value(taken_off(Build.list_get(:items, masked(:climbing, 3)), 20))
    assert_equal 0..90, ranges.range_of_value(taken_off(Build.table_get(:steps, Build.var_ref(:climbing)), 20))
  end

  def test_what_the_caller_knows_of_a_variable_counts
    range = ranges.range_of_value(taken_off(Build.var_ref(:climbing), 20)) { |name| (0..299 if name == :climbing) }

    assert_equal 0..299, range
  end

  def test_a_number_that_can_be_negative_still_reaches_below_0
    assert_equal(-24..897, ranges.range_of_value(taken_off(Build.var_ref(:below), 20)))
  end

  def test_a_number_nothing_is_known_of_stays_unknown
    assert_nil ranges.range_of_value(taken_off(Build.var_ref(:climbing), 20))
  end

  # 0 leaves the whole number over, and 0xFFFF_FFEC divides as -20, whose remainder is 0 or below.
  def test_a_divisor_of_0_a_negative_one_and_one_the_game_works_out_change_nothing
    small = Build.var_ref(:small)

    assert_equal(-897..897, ranges.range_of_value(taken_off(small, 0)))
    assert_equal 0..916, ranges.range_of_value(taken_off(small, -20))
    assert_equal 0..916, ranges.range_of_value(taken_off(small, 0xFFFF_FFEC))
    assert_nil ranges.range_of_value(taken_off(small, Build.var_ref(:divisor)))
  end

  def test_another_number_on_either_side_changes_nothing
    small = Build.var_ref(:small)
    remainder = Build.binop(:%, small, Build.int(20))

    assert_equal(-19..897, ranges.range_of_value(taken_off(small, 20, masked(:climbing))))
    assert_equal(-19..897, ranges.range_of_value(taken_off(small, 20, Build.binop(:+, small, Build.int(1)))))
    assert_equal(-897..19, ranges.range_of_value(Build.binop(:-, remainder, small.copy)))
    assert_equal(-19..897, ranges.range_of_value(taken_off(Build.list_get(:items, Build.int(1)), 20, Build.list_get(:items, Build.int(2)))))
  end

  # A line of the screen, a timer's count and a button are asked again at each read.
  def test_a_number_that_can_answer_differently_at_the_second_read_changes_nothing
    [Build.read_scanline, Build.timer_ticks(:beat)].each do |read|
      number = Build.binop(:&, read, Build.int(1023))

      assert_equal(-19..1023, ranges.range_of_value(taken_off(number, 20)))
    end
    assert_equal(-19..100, ranges.range_of_value(taken_off(Build.pulled(:a), 20)))
  end

  # The screen's interrupt counts the frames, and a timer's handler runs from one on the Advance:
  # either can land between the two reads.
  def test_a_variable_an_interrupt_can_change_between_the_reads_changes_nothing
    beating = [Build.func(:beat_on, Build.set(:deep, masked(:climbing))),
               Build.on_timer(:beat, Build.set(:ticked, masked(:climbing)), Build.list_set(:items, Build.int(0), Build.int(2)), Build.call(:beat_on))]
    with_handler = NumberRanges.new(Build.program(*program_of.children, *beating))

    assert_equal(-19..1023, ranges.range_of_value(taken_off(masked(VBlank::IR::Frames::COUNT), 20)))
    %i[ticked deep].each { |name| assert_equal(-19..1023, with_handler.range_of_value(taken_off(masked(name), 20)), name) }
    assert_equal(-19..897, with_handler.range_of_value(taken_off(Build.list_get(:items, Build.int(0)), 20)))
    assert_equal 0..897, with_handler.range_of_value(taken_off(Build.var_ref(:small), 20))
  end

  def test_a_number_a_lights_rows_change_changes_nothing
    light = Build.shade_outside(row: :line, left: Build.int(0), right: Build.var_ref(:line), amount: Build.int(50))
    lit = NumberRanges.new(Build.program(*program_of.children, light))

    assert_equal(-19..1023, lit.range_of_value(taken_off(masked(:line), 20)))
  end

  # A bend's lines are worked out from an interrupt on some consoles.
  def test_a_number_a_bends_rows_change_changes_nothing
    bend = Build.scroll_rows(:sea, row: :row, offset: masked(:row, 7), body: [Build.set(:far, Build.var_ref(:row))])
    bent = NumberRanges.new(Build.program(*program_of.children, bend))

    assert_equal(-19..1023, bent.range_of_value(taken_off(masked(:far), 20)))
  end

  def test_a_variable_the_caller_names_as_written_by_its_lowering_changes_nothing
    named = NumberRanges.new(program_of, also_whole: [:small])

    assert_equal 0..897, ranges.range_of_value(taken_off(masked(:small), 20))
    assert_equal(-19..1023, named.range_of_value(taken_off(masked(:small), 20)))
  end

  # The clock's offsets are written by instructions of a lowering's own.
  def test_a_variable_a_lowering_writes_itself_changes_nothing
    assert_equal(-19..1023, ranges.range_of_value(taken_off(masked(VBlank::IR::Clock::OFFSET_DAYS), 20)))
  end

  def test_nothing_is_the_same_twice_in_a_program_with_a_raw_instruction
    raw = ranges(Build.raw("\x00\x00\x00\x00".b))

    assert_equal(-19..1023, raw.range_of_value(taken_off(masked(:climbing), 20)))
  end

  # Every number a small one can be, taken whole: what the game does is inside what is proven.
  def test_every_answer_is_inside_the_range_proven
    int32 = VBlank::IR::Int32
    [[0, 0], [0, 19], [0, 20], [0, 61], [7, 45], [20, 40], [-3, 30]].each do |low, high|
      [1, 3, 20, 100].each do |divisor|
        name = :here
        range = ranges.range_of_value(taken_off(Build.var_ref(name), divisor)) { |asked| (low..high if asked == name) }
        answers = (low..high).map { |number| int32.sub(number, int32.mod(number, divisor)) }

        assert_empty answers.reject { |answer| range.cover?(answer) }, "#{low}..#{high} less its remainder by #{divisor}, proven #{range}"
      end
    end
  end
end
