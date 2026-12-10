# frozen_string_literal: true

require "test_helper"

# An enemy a game keeps in an Array, changed as it plays.
CostFoe = Struct.new(:x, :hp)

# What an Array of a game's objects costs on the Advance, on the plain Ruby compiler: the ARM the GBA lowering emits,
# against the same game written by hand as parallel lists, a list for each field read at the enemy's number, which is
# how the console's own games keep a table of enemies. A straight run of instructions, so its size is its cost
# (.claude/testing/costs.md); a walk's rounds are counted as they run.
class TestObjectArraysCost < Minitest::Test
  # An Array whose items stay where setup put them: the item's place is its slot's number, so a field is one list read,
  # as by hand.
  def test_a_field_at_a_masked_place_costs_what_parallel_lists_do
    objects = emitted_size do
      foes = [CostFoe.new(1, 3), CostFoe.new(5, 2), CostFoe.new(9, 1), CostFoe.new(4, 4)]
      n = 0
      game_loop do
        n += 1
        foes[n & 3].x += foes[(n + 1) & 3].hp
      end
    end
    by_hand = emitted_size do
      xs = list :xs, capacity: 4
      hps = list :hps, capacity: 4
      [1, 5, 9, 4].each { |x| xs << x }
      [3, 2, 1, 4].each { |hp| hps << hp }
      n = 0
      game_loop do
        n += 1
        xs[n & 3] = xs[n & 3] + hps[(n + 1) & 3]
      end
    end

    assert_operator objects, :<=, by_hand
  end

  # A walk of every item: a field read and written a round, as by hand.
  def test_a_walk_costs_what_a_walk_of_parallel_lists_does
    objects = emitted_size do
      foes = [CostFoe.new(1, 3), CostFoe.new(5, 2), CostFoe.new(9, 1), CostFoe.new(4, 4)]
      game_loop do
        foes.each { |foe| foe.x += foe.hp }
      end
    end
    by_hand = emitted_size do
      xs = list :xs, capacity: 4
      hps = list :hps, capacity: 4
      [1, 5, 9, 4].each { |x| xs << x }
      [3, 2, 1, 4].each { |hp| hps << hp }
      game_loop do
        repeat(4) { |at| xs[at] = xs[at] + hps[at] }
      end
    end

    assert_operator objects, :<=, by_hand
  end

  # An Array whose items move (here, one written over now and then) keeps the number of each item's slot in a list, so a
  # field at a place is two list reads where parallel lists by hand read one: the slot's number, then the field. Seven
  # instructions more a read. Adding an object costs its room's search for a free slot and its holder counts
  # (KEPT_OBJECT_ROOM in test_made_objects_cost.rb), against lists by hand that move every field.
  #
  # The gap is the reference itself, not a shape the compiler could fold away: the item's slot is a
  # number worked out as the game plays, so reading it is a full list read (Lists#eval_list_get: the
  # index, the compare that bounds it to the capacity, the shift, the base, the add and the load).
  # The field's read then bounds it again, though a slot number is always inside its room. Skipping
  # that bound would take a list read told its index is in range, as `table_get` has (`in_range`),
  # and saves two of the seven instructions, not all.
  MOVED_FIELD_READ_BYTES = 28

  def test_a_field_of_an_array_whose_items_move_costs_one_more_read
    objects = [1, 2].map do |reads|
      emitted_size do
        foes = [CostFoe.new(1, 3), CostFoe.new(5, 2), CostFoe.new(9, 1), CostFoe.new(4, 4)]
        n = 0
        t = 0
        game_loop do
          n += 1
          t += foes[n & 3].x
          t += foes[(n + 1) & 3].x if reads == 2
          foes[0] = foes[1] if n > 1000
        end
      end
    end
    by_hand = [1, 2].map do |reads|
      emitted_size do
        xs = list :xs, capacity: 4
        4.times { |at| xs << ((at * 4) + 1) }
        n = 0
        t = 0
        game_loop do
          n += 1
          t += xs[n & 3]
          t += xs[(n + 1) & 3] if reads == 2
          xs[0] = xs[1] if n > 1000
        end
      end
    end

    assert_operator objects[1] - objects[0], :<=, by_hand[1] - by_hand[0] + MOVED_FIELD_READ_BYTES, [objects, by_hand].inspect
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
