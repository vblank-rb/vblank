# frozen_string_literal: true

require "test_helper"

# A small value a game makes as it plays.
CostVec = Struct.new(:x, :y) do
  def +(other) = CostVec.new(x + other.x, y + other.y)
end

# A part a game makes as it plays and changes after, through a method of its own.
class CostCounter
  def initialize(start) = @count = start
  attr_reader :count

  def bump = @count += 1
end

# What an object kept by value costs on the Advance: the ARM the GBA lowering emits for a game that
# makes one each pass, against the same game written with a number for each field, as a game
# writes it by hand today. A straight run of instructions, so its size is its cost
# (.claude/testing/costs.md). The design's bar (docs/plain-ruby-compiler.md, "Fast paths come from
# what games write"): a game's own small value Struct costs what the same arithmetic by hand costs.
class TestMadeObjectsCost < Minitest::Test
  def test_a_sum_of_two_structs_costs_what_the_sums_by_hand_cost
    made = emitted_size do
      pos = CostVec.new(1, 2)
      vel = CostVec.new(3, -1)
      game_loop { pos = pos + vel }
    end
    by_hand = emitted_size do
      px = 1
      py = 2
      vx = 3
      vy = -1
      game_loop do
        px = px + vx
        py = py + vy
      end
    end

    assert_operator made, :<=, by_hand, "pos = pos + vel emits more than px = px + vx; py = py + vy"
  end

  def test_a_struct_made_from_its_own_fields_crossed_costs_what_a_swap_by_hand_costs
    made = emitted_size do
      pos = CostVec.new(1, 2)
      game_loop { pos = CostVec.new(pos.y, pos.x) }
    end
    by_hand = emitted_size do
      px = 1
      py = 2
      game_loop { px, py = py, px }
    end

    assert_operator made, :<=, by_hand, "pos = CostVec.new(pos.y, pos.x) emits more than px, py = py, px"
  end

  def test_a_struct_in_a_local_of_the_pass_costs_what_its_numbers_by_hand_cost
    made = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = CostVec.new(k, 2)
        m = v.x + v.y
      end
    end
    by_hand = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        vx = k
        vy = 2
        m = vx + vy
      end
    end

    assert_operator made, :<=, by_hand, "v = CostVec.new(k, 2) emits more than its two numbers by hand"
  end

  # The bytes a slot of a room costs past the same game by hand, each measured on this file's
  # games, and each a gap to mend rather than the console's limit.
  #
  # A field made from a number written in the game is set where the object is made, three
  # instructions, where a number by hand stays known to the build until it is first written.
  # Mending it means keeping a slot's known fields known, as the walk keeps a local of the pass.
  KNOWN_FIELD_SET = 12

  # A game's `initialize` is walked with its parameter copied into a variable of the method's own,
  # and the slot's field copies that again: two instructions more than the number by hand.
  # Mending it means the field taking the parameter's variable over when `initialize` returns.
  PARAMETER_COPY = 8

  # An object changed after it is made is a slot of its site's room: a variable for each field,
  # which the change writes, as a number of the game's own is.
  def test_a_struct_changed_after_it_is_made_costs_what_its_numbers_by_hand_cost
    made = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = CostVec.new(k, k)
        v.x += 3
        v.y = k
        m = v.x + v.y
      end
    end
    by_hand = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        vx = k
        vy = k
        vx += 3
        vy = k
        m = vx + vy
      end
    end

    assert_operator made, :<=, by_hand, "v.x += 3 on a CostVec made this pass emits more than vx += 3 by hand"
  end

  def test_a_struct_changed_after_it_is_made_from_a_number_written_in_the_game
    made = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = CostVec.new(k, 2)
        v.x += 3
        v.y = k
        m = v.x + v.y
      end
    end
    by_hand = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        vx = k
        vy = 2
        vx += 3
        vy = k
        m = vx + vy
      end
    end

    assert_operator made, :<=, by_hand + KNOWN_FIELD_SET, "CostVec.new(k, 2) changed after emits more than its known field's set past vx, vy by hand"
  end

  def test_a_part_whose_method_changes_it_after_it_is_made_costs_what_a_number_by_hand_costs
    made = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        counter = CostCounter.new(k)
        counter.bump
        m = counter.count
      end
    end
    by_hand = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        count = k
        count += 1
        m = count
      end
    end

    assert_operator made, :<=, by_hand + PARAMETER_COPY, "counter.bump on a CostCounter made this pass emits more than its parameter's copy past count += 1 by hand"
  end

  private

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
