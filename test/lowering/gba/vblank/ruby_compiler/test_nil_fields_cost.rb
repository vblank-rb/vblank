# frozen_string_literal: true

require "test_helper"

# A link of a list, its next one or nil.
class CostLink
  def initialize(n, after)
    @n = n
    @after = after
    @hp = nil
  end

  attr_accessor :n, :after, :hp
end

# A part that counts, and holds nothing beside.
class CostHolder
  def initialize(x)
    @x = x
    @target = nil
  end

  attr_reader :x

  def move(by) = @x += by
end

# What nil in a field of an object costs on the Advance, in the bytes of ARM the GBA lowering emits for a
# line, against lists of numbers kept by hand with a number of the game's own for "none". A straight run of
# instructions, so its size is its cost (.claude/testing/costs.md).
class TestNilFieldsCost < Minitest::Test
  NONE = 0xFF

  # A room's lists start farther into memory than the two lists by hand, so the address of one takes an
  # instruction more.
  FAR_LIST = 4

  def test_a_test_of_a_field_for_nil_costs_what_the_test_by_hand_costs
    assert_operator link(:test) - link(:nothing), :<=, by_hand(:test) - by_hand(:nothing) + FAR_LIST, "if @at.after emits more than if nexts[at] != NONE"
    assert_operator link(:test_number) - link(:nothing), :<=, by_hand(:test_number) - by_hand(:nothing) + FAR_LIST, "if @at.hp emits more than if hps[at] != NONE"
  end

  # Inside `if @at.after` the field is the plain value: nothing tests it again.
  def test_a_use_inside_its_own_test_costs_what_the_use_by_hand_costs
    assert_operator link(:use) - link(:nothing), :<=, by_hand(:use) - by_hand(:nothing) + FAR_LIST, "m += @at.after.n if @at.after emits more than by hand"
    assert_operator link(:use_number) - link(:nothing), :<=, by_hand(:use_number) - by_hand(:nothing) + (2 * FAR_LIST), "m += @at.hp if @at.hp emits more than by hand"
  end

  # `node = node.after while node`: the test at the top of a round says node is there for the whole of it,
  # so a round is the same lists read as by hand.
  def test_a_round_of_a_walk_costs_what_the_walk_by_hand_costs
    assert_operator link(:walk) - link(:nothing), :<=, by_hand(:walk) - by_hand(:nothing) + (3 * FAR_LIST), "a walk of links emits more than one of their numbers"
  end

  # What says a number is not nil is a second list write.
  NUMBER_PRESENT_WRITE = 40

  # A field that lets go of the object it held: a test of the slot, its holders less one, and the pass it was
  # let go of in. By hand nothing counts who holds a link.
  FIELD_LET_GO = 156

  def test_what_a_field_is_given_costs_its_write_and_its_counts
    assert_operator link(:give_number) - link(:nothing), :<=, by_hand(:give_number) - by_hand(:nothing) + NUMBER_PRESENT_WRITE, "@at.hp = k emits more than its two writes"
    assert_operator link(:clear) - link(:nothing), :<=, by_hand(:clear) - by_hand(:nothing) + FIELD_LET_GO, "@at.after = nil emits more than its let-go past the write"
  end

  # The call of the func that makes it, and its return.
  MAKING_FUNC_BYTES = 32

  # A part made once and only called on in another func is one part, in no room, though a field of it holds nil.
  def test_a_part_made_once_that_holds_nil_costs_what_one_made_above_the_loop_does
    assert_operator made_once, :<=, made_above + MAKING_FUNC_BYTES, "a make-once part with a nil field emits more than its func past one made above the loop"
  end

  private

  def made_once
    emitted_size do
      k = 0
      m = 0
      func(:init) { @foe ||= CostHolder.new(3) }
      func(:play) do
        @foe.move(k)
        m += @foe.x
      end
      game_loop do
        k += 1
        call :init
        call :play
      end
    end
  end

  def made_above
    emitted_size do
      k = 0
      m = 0
      @foe = CostHolder.new(3)
      func(:play) do
        @foe.move(k)
        m += @foe.x
      end
      game_loop do
        k += 1
        call :play
      end
    end
  end

  def link(work)
    emitted_size do
      @at = CostLink.new(1, nil)
      k = 0
      m = 0
      game_loop do
        k += 1
        @at.n += 1
        @at.after = CostLink.new(k, nil) if k == 60
        @at.hp = k if k == 70
        @at = CostLink.new(k, @at) if k == 90
        m += 5 if work == :test && @at.after
        m += 5 if work == :test_number && @at.hp
        m += @at.after.n if work == :use && @at.after
        m += @at.hp if work == :use_number && @at.hp
        @at.hp = k if work == :give_number
        @at.after = nil if work == :clear
        if work == :walk
          node = @at.after
          while node
            m += node.n
            node = node.after
          end
        end
      end
    end
  end

  def by_hand(work)
    emitted_size do
      ns = list :ns, capacity: 8, full_of: 0
      nexts = list :nexts, capacity: 8, full_of: NONE
      hps = list :hps, capacity: 8, full_of: NONE
      at = 0
      k = 0
      m = 0
      game_loop do
        k += 1
        at = k if k == 90
        ns[at] = ns[at] + 1
        m += 5 if work == :test && nexts[at] != NONE
        m += 5 if work == :test_number && hps[at] != NONE
        m += ns[nexts[at]] if work == :use && nexts[at] != NONE
        m += hps[at] if work == :use_number && hps[at] != NONE
        hps[at] = k if work == :give_number
        nexts[at] = NONE if work == :clear
        if work == :walk
          node = nexts[at]
          while node != NONE
            m += ns[node]
            node = nexts[node]
          end
        end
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
