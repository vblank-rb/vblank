# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A part that holds a pool and keeps a slot's fields in a Hash of handles, since a name holds a
# value and `hp -= by` on a local would leave the slot as it was.
class SlotWounder
  def initialize(pool) = @pool = pool

  def wound(slot, by)
    hit = %i[hp state].to_h { |field| [field, @pool.field_ref(field, slot)] }
    hit[:hp] -= by
    hit[:state] = 7 if hit[:hp] <= 0
  end
end

# `hit[:hp] -= n` on a Hash of field handles writes the slot's field.
class TestHashOfPoolFieldHandles < Minitest::Test
  include CompiledProgram

  def test_a_slot_is_wounded_through_a_hash_of_its_field_handles
    program = compiled_program do
      things = pool :thing, hp: 10, state: 0, capacity: 4
      things.spawn hp: 10, state: 0
      things.spawn hp: 10, state: 0
      # The first spawn takes slot 3 and the second slot 2: a pool gives its slots from the back.
      wounder = SlotWounder.new(things)
      first = second = states = 0
      game_loop do
        wounder.wound(3, 4)
        first = things.field_ref(:hp, 2) + 0
        second = things.field_ref(:hp, 3) + 0
        states = things.field_ref(:state, 3) + 0
      end
    end
    played = game_player.run(program, frames: 3)

    assert_equal 10, played[:first]
    assert_equal(-2, played[:second])
    assert_equal 7, played[:states]
  end
end
