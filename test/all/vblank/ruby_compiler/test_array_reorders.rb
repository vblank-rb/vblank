# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An enemy a game keeps in an Array, taken out once it is spent and sorted by where it stands.
ReorderFoe = Struct.new(:x, :hp)
ReorderWeight = Struct.new(:w, :id)

# A spark of the game's own class, which rises and burns out.
class ReorderSpark
  def initialize(y) = (@y = y) && (@calls = 0)
  attr_reader :y, :calls

  def rise
    @calls += 1
    @y -= 2
  end
end

# The changes of an Array that take items out of the middle or put them in another order, on the plain Ruby compiler
# (RubyCompiler::ArrayReorders): `delete_at`, `delete_if`, `reject!`, `sort!` and `sort_by!`, on numbers and on a game's
# objects, held to Ruby's own answers (RubyAnswers). Keys are all different where a sort is checked, since Ruby does not
# say where level items go.
class TestArrayReorders < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "ReorderFoe", "ReorderSpark"]

  def test_delete_at_of_numbers
    agrees("xs.delete_at", reads: %i[a b n s xs], passes: 6, on: COMPILER) do
      xs = [10, 20, 30, 40, 50, 60]
      a = 0
      b = 0
      n = 0
      s = 0
      game_loop do
        n += 1
        a += xs.delete_at(n % 2) if xs.size > 2
        xs.delete_at(-1) if n == 3
        xs.delete_at(9)
        b += xs[0]
        s = xs.size
      end
    end
  end

  def test_delete_at_of_objects_frees_their_slots
    agrees("foes.delete_at", reads: %i[a n s], passes: 10, on: COMPILER, rooms: { ReorderFoe => 4 }) do
      foes = [ReorderFoe.new(1, 1), ReorderFoe.new(2, 2)]
      a = 0
      n = 0
      s = 0
      game_loop do
        n += 1
        foes << ReorderFoe.new(n * 10, n)
        gone = foes.delete_at(n % foes.size)
        a += gone.x + foes[0].hp
        s = foes.size
      end
    end
  end

  def test_delete_if_of_numbers
    agrees("xs.delete_if", reads: %i[n s xs], passes: 6, on: COMPILER) do
      xs = Array.new(4) { |at| at * 3 }
      n = 0
      s = 0
      game_loop do
        n += 1
        xs << (n * 5) << (n * 7)
        xs.delete_if { |x| x.odd? }
        xs.reject! { |x| x > 40 }
        s = xs.size
      end
    end
  end

  def test_delete_if_of_objects_frees_their_slots
    agrees("sparks.delete_if", reads: %i[a n s], passes: 12, on: COMPILER, rooms: { ReorderSpark => 4 }) do
      sparks = []
      a = 0
      n = 0
      s = 0
      game_loop do
        n += 1
        sparks << ReorderSpark.new(n * 10) if n.odd?
        sparks.each(&:rise)
        sparks.delete_if { |spark| spark.calls > 3 }
        a = 0
        sparks.each { |spark| a = (a * 7) + spark.y }
        s = sparks.size
      end
    end
  end

  # The block asked of each item from the front, once, and its own changes kept, as Ruby's.
  def test_delete_if_asks_each_item_once_in_order
    agrees("delete_if counting", reads: %i[asked order xs], passes: 3, on: COMPILER) do
      xs = [5, 1, 4, 1, 5, 9, 2, 6]
      asked = 0
      order = 0
      game_loop do
        xs.delete_if do |x|
          asked += 1
          order = (order * 3) + x
          x == 1 || x == 9
        end
        order &= 0xFFFFF
      end
    end
  end

  # Ruby moves a kept item down before it asks of the next, and changes the size at the end, so a block that reads the
  # Array sees the items moved so far.
  def test_a_delete_if_block_that_reads_the_array
    agrees("xs.delete_if { |x| x > xs[1] }", reads: %i[xs s], passes: 3, on: COMPILER) do
      xs = [4, 9, 2, 7, 1, 8, 3]
      s = 0
      game_loop do
        xs.delete_if { |x| x > xs[1] + xs.size }
        s = xs.size
      end
    end
  end

  def test_sort_of_numbers
    agrees("xs.sort!", reads: %i[xs ys n], passes: 4, on: COMPILER) do
      xs = [31, 4, -15, 92, 6, 53, 58, 97]
      ys = [2.5, -1.0, 7.25, 0.5]
      n = 0
      game_loop do
        n += 1
        xs[n % 8] = (n * 37) % 101
        xs.sort!
        ys[0] = n * 1.5
        ys.sort! { |one, other| other <=> one }
      end
    end
  end

  def test_sort_of_objects
    agrees("foes.sort_by!", reads: %i[a b c n], passes: 5, on: COMPILER) do
      foes = [ReorderFoe.new(9, 1), ReorderFoe.new(5, 2), ReorderFoe.new(7, 3), ReorderFoe.new(1, 4)]
      first = foes[0]
      a = 0
      b = 0
      c = 0
      n = 0
      game_loop do
        n += 1
        foes[n % 4].x += 10
        foes.sort_by!(&:x)
        a = (foes[0].hp * 1000) + (foes[1].hp * 100) + (foes[2].hp * 10) + foes[3].hp
        foes.sort! { |one, other| other.hp <=> one.hp }
        b = (foes[0].x * 1000) + foes[3].x
        first.hp += 10
        c = first.x + foes[0].hp
      end
    end
  end

  # A key that is one field is read where the sort compares; level keys keep their order,
  # fractions and negatives included, and a key worked out from the field still has its list.
  def test_sort_of_objects_by_a_field_with_level_keys
    agrees("foes.sort_by! { |f| f.w }", reads: %i[a b c n], passes: 6, on: COMPILER) do
      foes = [ReorderWeight.new(1.5, 1), ReorderWeight.new(-2.0, 2), ReorderWeight.new(1.5, 3), ReorderWeight.new(0.25, 4)]
      a = 0
      b = 0
      c = 0
      n = 0
      game_loop do
        n += 1
        foes[n % 4].w = (n % 3) * 0.5 - 0.5
        foes.sort_by! { |foe| foe.w }
        a = (foes[0].id * 1000) + (foes[1].id * 100) + (foes[2].id * 10) + foes[3].id
        foes.sort_by! { |foe| -foe.id }
        b = (foes[0].id * 1000) + (foes[3].id * 10)
        foes.sort_by!(&:id)
        c = (foes[0].id * 1000) + (foes[3].id * 10)
      end
    end
  end

  # The key is an Array of fields, as PLAIN_RUBY.md shows for ties: the first field decides, and the
  # second where the first is level. Items level in both keep their order.
  def test_sort_by_an_array_of_fields
    agrees("foes.sort_by! { |f| [f.w, -f.id] }", reads: %i[a b n], passes: 6, on: COMPILER) do
      foes = [ReorderWeight.new(1.5, 1), ReorderWeight.new(1.5, 2), ReorderWeight.new(-2.0, 3), ReorderWeight.new(1.5, 4)]
      a = 0
      b = 0
      n = 0
      game_loop do
        n += 1
        foes[n % 4].w = (n % 3) * 0.5 - 0.5
        foes.sort_by! { |foe| [foe.w, -foe.id] }
        a = (foes[0].id * 1000) + (foes[1].id * 100) + (foes[2].id * 10) + foes[3].id
        foes.sort_by! { |foe| [foe.id % 2, foe.w] }
        b = (foes[0].id * 1000) + (foes[1].id * 100) + (foes[2].id * 10) + foes[3].id
      end
    end
  end

  # The Array grows on a line after the sort, so the keys list needs room for the items it will hold
  # by then.
  def test_sort_by_a_worked_out_key_of_an_array_added_to_after_it
    agrees("foes.sort_by! { -x }; foes << spare", reads: %i[a n], passes: 6, on: COMPILER) do
      foes = [ReorderFoe.new(2, 0), ReorderFoe.new(2, 2), ReorderFoe.new(2, 3)]
      spare = ReorderFoe.new(7, 9)
      a = 0
      n = 0
      game_loop do
        n += 1
        2.times do
          foes.sort_by! { |foe| -foe.x }
          foes << spare if foes.size < 5
        end
        a = (a * 3) + foes.size + foes[0].hp
      end
    end
  end

  # The title's actors as Mean Bean Machine's plain Ruby reading of them keeps them: parts
  # made in setup, each run once a frame by a method of its own; sparks started now and then in the
  # lowest free actor slot, each rising until it has run its calls, then deleted and its slot freed.
  def test_the_title_actors_shape
    agrees("title actors", reads: %i[shown n], passes: 40, on: COMPILER, rooms: { ReorderSpark => 6 }) do
      parts = [ReorderFoe.new(3, 0), ReorderFoe.new(-5, 0), ReorderFoe.new(8, 0)]
      sparks = []
      free = Array.new(8, 1)
      n = 0
      shown = 0
      game_loop do
        n += 1
        parts.each { |part| part.hp += part.x }
        if n % 3 == 1
          slot = 0
          slot += 1 while free[slot].zero?
          free[slot] = 0
          spark = ReorderSpark.new(slot * 100)
          sparks << spark
        end
        sparks.each(&:rise)
        sparks.each { |each_spark| free[each_spark.y / 100] = 1 if each_spark.calls > 6 }
        sparks.delete_if { |each_spark| each_spark.calls > 6 }
        shown = (parts.sum(&:hp) * 100) + sparks.size
      end
    end
  end

  def test_what_is_not_built_is_refused_naming_it
    refused("sort! of objects with no block", /`sort!` with no block, on an Array of a ReorderFoe/, on: :compiled) do
      foes = [ReorderFoe.new(1, 1), ReorderFoe.new(2, 2)]
      game_loop { foes.sort! }
    end
    refused("a sort! block that changes the game", /A block given to `sort!` that changes the game/, on: :compiled) do
      xs = [3, 1, 2]
      asked = 0
      game_loop do
        xs.sort! do |one, other|
          asked += 1
          one <=> other
        end
      end
    end
    refused("the answer of reject!", /The answer of `reject!`/, on: :compiled) do
      xs = [3, 1, 2]
      a = 0
      game_loop { a = 1 if xs.reject!(&:even?) }
    end
    refused("a delete_if block that changes an Array", /changes the game/, on: :compiled) do
      xs = [3, 1, 2]
      ys = [0]
      game_loop { xs.delete_if { |x| (ys << x) && x.even? } }
    end
  end
end
