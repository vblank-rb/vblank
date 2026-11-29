# frozen_string_literal: true

require "test_helper"

# A small value a game makes as it plays.
CostVec = Struct.new(:x, :y) do
  def +(other) = CostVec.new(x + other.x, y + other.y)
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

  private

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
