# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A part that holds a pool field's handle in a local, and in Hashes of its own.
class FieldHandleKeeper
  def initialize(pool)
    @pool = pool
    @kept = { left: pool.field_ref(:dropped, 0) }
  end

  def write_local(slot, given)
    handle = @pool.field_ref(:dropped, slot)
    handle = given
    handle
  end

  def read_in_hash(slot)
    guard = { left: @pool.field_ref(:dropped, slot) }
    guard[:left] + 0
  end

  def write_in_hash(slot, given)
    guard = { left: @pool.field_ref(:dropped, slot) }
    guard[:left] = given
  end

  def add_in_hash(slot)
    guard = { left: @pool.field_ref(:dropped, slot) }
    guard[:left] += 1
  end

  def write_in_kept(given) = @kept[:left] = given

  def store_in_hash(slot, given)
    guard = { left: @pool.field_ref(:dropped, slot) }
    guard[:left].store!(given)
  end

  def write_another_handle(given)
    guard = { left: @pool.field_ref(:dropped, 1) }
    guard[:left] = @pool.field_ref(:dropped, 2)
    guard[:left] = given
  end
end

# In Ruby, `hash[key] = given` replaces the Hash's entry and leaves what the entry held alone, as
# `handle = given` does for a local. So a write at a key that holds a field's handle does not change
# the field, and the console cannot keep an entry that is sometimes a handle and sometimes a
# value: the write is refused, naming how to change the field, and never made through silently.
class TestHashHoldingAPoolFieldHandle < Minitest::Test
  include CompiledProgram

  def test_a_local_handle_written_leaves_the_field_alone
    played = play { |keeper| keeper.write_local(3, 5) }

    assert_equal 0, played[:left]
  end

  def test_a_handle_in_a_hash_reads_the_field
    played = play { |keeper| keeper.read_in_hash(3) }

    assert_equal 0, played[:left]
  end

  def test_a_write_at_a_key_holding_a_handle_is_refused
    [-> { _1.write_in_hash(3, 5) }, -> { _1.add_in_hash(3) }, -> { _1.write_in_kept(5) },
     -> { _1.write_another_handle(5) }].each do |write|
      error = assert_raises(VBlank::RubyCompiler::Refused) { play(&write) }

      assert_includes error.message, "Hash that holds the handle of a field"
      assert_includes error.message, "leaves the field as it was"
      assert_includes error.message, "store!"
    end
  end

  def test_store_through_the_handle_writes_that_slot_alone
    played = play { |keeper| keeper.store_in_hash(3, 5) }

    assert_equal 5, played[:left]
    assert_equal 0, played[:other]
  end

  private def play(&step)
    program = compiled_program do
      things = pool :thing, dropped: 0, capacity: 4
      4.times { things.spawn dropped: 0 }
      keeper = FieldHandleKeeper.new(things)
      left = other = 0
      game_loop do
        instance_exec(keeper, &step)
        left = things.field_ref(:dropped, 3) + 0
        other = things.field_ref(:dropped, 2) + 0
      end
    end
    game_player.run(program, frames: 3)
  end
end
