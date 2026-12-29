# frozen_string_literal: true

require "test_helper"

# The slot a depth falls in, which orders the faces of a run (IR::DepthSlots): 128 slots to each
# doubling of the distance, from half a whole on.
class TestDepthSlots < Minitest::Test
  include VBlank::IR::Build

  WHOLE = 1 << 16

  private def slot_of(depth)
    lines = VBlank::IR::DepthSlots.statements(var_ref(:depth), slot: :slot, scratch: :scratch)
    Reference.new.run(program(set(:depth, depth), *lines, halt))[:slot]
  end

  def test_every_depth_to_half_a_whole_is_the_nearest_slot
    assert_equal [0, 0, 0, 0], [-WHOLE, 0, (WHOLE / 2) - 1, WHOLE / 2].map { |depth| slot_of(depth) }
  end

  def test_each_doubling_of_the_distance_is_128_slots_on
    assert_equal [128, 256, 320, 384], [1, 2, 3, 4].map { |wholes| slot_of(wholes * WHOLE) }
  end

  def test_the_slots_at_four_wholes_are_a_thirty_second_of_a_whole_apart
    assert_equal [384, 384, 385], [0, (WHOLE / 32) - 1, WHOLE / 32].map { |more| slot_of((4 * WHOLE) + more) }
  end

  def test_the_furthest_depth_a_number_holds_is_the_last_slot
    assert_equal 2047, slot_of(VBlank::IR::Int32::MAX)
  end

  def test_the_slot_worked_out_as_a_number_is_the_statements_slot
    depths = [-WHOLE, 0, VBlank::IR::Int32::MAX, *(0..90).flat_map { |k| [(1 << (k % 31)) - 1, (1 << (k % 31)) + (k * 977)] }]

    assert_equal(depths.map { |depth| slot_of(depth) }, depths.map { |depth| VBlank::IR::DepthSlots.of(depth) })
  end
end
