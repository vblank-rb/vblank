# frozen_string_literal: true

require "test_helper"

# A foe a game aims at, or at nothing.
class OperatorCostFoe
  def initialize(x) = @x = x
  attr_accessor :x

  def move(by) = @x += by
  def far? = @x > 12
end

# What `||`, `&&`, `||=`, `&&=` and `&.` cost on the Advance on what may be nil, in the bytes of ARM the
# GBA lowering emits for a line, against the same line with a number of the game's own for "none". A
# straight run of instructions, so its size is its cost (.claude/testing/costs.md).
class TestNilOperatorsCost < Minitest::Test
  NONE = 0xFF

  # A number has a variable beside it that says whether it is there, so a line that gives it one stores
  # twice (TestNilPlacesCost::NUMBER_PRESENT_STORE), and `||=` loads the number it stores there.
  # `||=` stores it on both sides of its test, which the by-hand `if` with no `else` has no jump over: one more store, 4 bytes.
  NUMBER_PRESENT_STORES = { or_write: 16, and_write: 8 }.freeze

  def test_a_value_or_another_costs_what_the_test_by_hand_costs
    assert_costs_no_more :or_value, "m += n || 5 emits more than m += n != NONE ? n : 5"
    assert_costs_no_more :or_assigned, "x = n || 5 emits more than x = n != NONE ? n : 5"
    assert_costs_no_more :chain, "n || (k > 70 && k) || 9 emits more than the tests by hand"
    assert_costs_no_more :and_test, "if n && n > 3 emits more than if n != NONE && n > 3"
  end

  def test_a_safe_call_costs_what_the_test_by_hand_costs
    assert_costs_no_more :safe, "@target&.move(1) emits more than xs[cur] = xs[cur] + 1 if cur != NONE"
    assert_costs_no_more :safe_or, "@target&.x || 0 emits more than cur != NONE ? xs[cur] : 0"
    assert_costs_no_more :safe_test, "if @target&.far? emits more than `if cur != NONE` around `xs[cur] > 12`"
    assert_costs_no_more :safe_equal, "if @target&.x == 12 emits more than `if cur != NONE` around `xs[cur] == 12`"
  end

  def test_a_write_where_nil_or_not_costs_the_test_by_hand_and_the_store_that_says_it_is_there
    assert_costs_no_more :or_write, "n ||= k emits more than n = k if n == NONE and its flag's store", NUMBER_PRESENT_STORES[:or_write]
    assert_costs_no_more :and_write, "n &&= n + 1 emits more than n = n + 1 if n != NONE and its flag's store", NUMBER_PRESENT_STORES[:and_write]
  end

  # After `n ||= k` the number is a plain one: a use of it tests nothing.
  def test_a_use_after_an_or_write_costs_what_the_use_by_hand_costs
    assert_operator or_nil(:or_write_used) - or_nil(:or_write), :<=, by_hand(:or_write_used) - by_hand(:or_write),
                    "m += n after n ||= k emits more than m += n"
  end

  # A part made by `||=` where it is used is one made while building, as one made above the game loop is.
  def test_a_part_made_by_lines_written_alike_in_two_routines_costs_what_one_made_above_costs
    above = emitted_size do
      k = 0
      @field = OperatorCostFoe.new(3)
      func(:one) { @field.move(1) }
      func(:two) { @field.move(2) }
      game_loop do
        k += 1
        k.odd? ? call(:one) : call(:two)
      end
    end
    lazily = emitted_size do
      k = 0
      func(:one) { f = (@field ||= OperatorCostFoe.new(3)); f.move(1) }
      func(:two) { f = (@field ||= OperatorCostFoe.new(3)); f.move(2) }
      game_loop do
        k += 1
        k.odd? ? call(:one) : call(:two)
      end
    end

    assert_equal above, lazily
  end

  private

  def assert_costs_no_more(work, message, more = 0)
    assert_operator or_nil(work) - or_nil(:nothing), :<=, by_hand(work) - by_hand(:nothing) + more, message
  end

  def by_hand(work)
    emitted_size do
      n = NONE
      k = 0
      m = 0
      xs = list :xs, capacity: 8, full_of: 0
      cur = NONE
      game_loop do
        k += 1
        xs[0] = xs[0] + 1
        cur = 1 if k == 60
        cur = NONE if k == 80
        n = k if k == 60
        n = NONE if k == 80
        m += 1 if n != NONE
        m += 1 if cur != NONE
        n = k if (work == :or_write || work == :or_write_used) && n == NONE
        m += n if work == :or_write_used
        n = n + 1 if work == :and_write && n != NONE
        m += n != NONE ? n : 5 if work == :or_value
        x = n != NONE ? n : 5 if work == :or_assigned
        m += x if work == :or_assigned
        m += n != NONE ? n : (k > 70 ? k : 9) if work == :chain
        m += 7 if work == :and_test && n != NONE && n > 3
        xs[cur] = xs[cur] + 1 if work == :safe && cur != NONE
        m += cur != NONE ? xs[cur] : 0 if work == :safe_or
        if work == :safe_test && cur != NONE
          m += 7 if xs[cur] > 12
        end
        if work == :safe_equal && cur != NONE
          m += 7 if xs[cur] == 12
        end
      end
    end
  end

  def or_nil(work)
    emitted_size do
      n = nil
      k = 0
      m = 0
      @target = nil
      @foe = OperatorCostFoe.new(4)
      game_loop do
        k += 1
        @foe.move(1)
        @target = OperatorCostFoe.new(k) if k == 60
        @target = nil if k == 80
        # Changed by this name, so its class is in a room whatever the line costed does.
        @target.move(1) if k == 90 && @target
        n = k if k == 60
        n = nil if k == 80
        m += 1 if n
        m += 1 if @target
        n ||= k if (work == :or_write || work == :or_write_used)
        m += n if work == :or_write_used
        n &&= n + 1 if work == :and_write
        m += n || 5 if work == :or_value
        x = n || 5 if work == :or_assigned
        m += x if work == :or_assigned
        m += n || (k > 70 && k) || 9 if work == :chain
        m += 7 if work == :and_test && n && n > 3
        @target&.move(1) if work == :safe
        m += @target&.x || 0 if work == :safe_or
        m += 7 if work == :safe_test && @target&.far?
        m += 7 if work == :safe_equal && @target&.x == 12
      end
    end
  end

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
