# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose fields hold Arrays, given others as the game plays.
class ArrayHolder
  def initialize(items)
    @items = items
    @other = nil
  end

  attr_accessor :items, :other

  def swap
    @items, @other = @other, @items
  end

  def renew(value)
    old = @items
    @items = [value, old.size]
    old
  end

  def longer(one, other)
    return one if one.size > other.size

    other
  end
end

# A Struct with a member that holds an Array.
ArrayHeld = Struct.new(:items, :n)

# The places of a game that hold one of several Arrays: locals of the pass set on some paths, setup's locals, instance variables
# and fields given another Array, on the plain Ruby compiler.
class TestKeptArrays < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "ArrayHolder", "ArrayHeld"]

  def test_a_local_given_one_array_on_each_side_of_a_branch
    agrees("if a.odd?; q = [a]", reads: %i[a b], passes: 4, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        if a.odd?
          q = [a, 1]
          q << 2
        else
          q = [5, 6]
          b += q[1]
        end
        q << a
        b = (b * 2) + q.sum + (q.size * 100)
        r = a > 2 ? [1, 2] : [3]
        r << 4
        b += r.sum
      end
    end
  end

  def test_a_local_first_set_under_a_test
    agrees("q = [a] if a.odd?", reads: %i[a b], passes: 4, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        q = [a] if a.odd?
        q << 3 if q
        b += q ? q.sum : 7
        b += 1 if q.nil?
      end
    end
  end

  def test_a_setup_local_given_a_new_array_on_every_pass
    agrees("xs = [a, xs.size]", reads: %i[a b c], passes: 150, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        old = xs
        xs = [a % 7, xs.size]
        xs << 4 if a.even?
        b = ((b * 3) + xs.sum + old.sum + (old.size * 10)) % 10_007
        c += 1 if old.equal?(xs)
      end
    end
  end

  def test_two_arrays_swapped
    agrees("xs, ys = ys, xs", reads: %i[a b c], passes: 150, on: COMPILER) do
      xs = [1, 2, 3]
      ys = [4, 5, 6]
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        xs[a % 3] += 1
        ys[0] = xs[1]
        xs, ys = ys, xs
        b = ((b * 3) + xs.sum + (ys[2] * 5)) % 10_007
        c = xs.equal?(ys) ? 1 : 2
      end
    end
  end

  def test_two_names_for_one_array_in_turn
    agrees("ys = xs", reads: %i[a b c], passes: 20, on: COMPILER) do
      xs = [1]
      ys = [2]
      @zs = xs
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        ys = xs if a == 3
        xs = [a] if (a % 5).zero?
        @zs = ys if a == 12
        xs << a if xs.size < 6
        ys[0] += 2
        @zs[0] += 1
        b = (b + (xs.sum * 3) + (ys.sum * 5) + (@zs.sum * 7)) % 10_007
        c = (c + (xs.equal?(ys) ? 1 : 0) + (ys.equal?(@zs) ? 10 : 0) + (xs.equal?(@zs) ? 100 : 0)) % 10_007
      end
    end
  end

  def test_a_part_s_field
    agrees("holder.renew(a)", reads: %i[a b c], passes: 60, on: COMPILER) do
      first = [4, 5]
      holder = ArrayHolder.new(first)
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        old = holder.renew(a)
        old << 9 if old.size < 4
        holder.other = old if a.odd?
        holder.swap if (a % 4).zero? && holder.other
        b = ((b * 3) + holder.items.sum + old.sum + first.size) % 10_007
        c += holder.other.size if holder.other
        c = (c + holder.longer(holder.items, [1, a]).sum) % 10_007
      end
    end
  end

  def test_a_place_that_holds_nil_first
    agrees("xs = nil", reads: %i[a b c], passes: 40, on: COMPILER) do
      xs = nil
      @ys = nil
      box = ArrayHeld.new(nil, 3)
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        xs = [a] if a == 2
        xs = nil if a == 9
        @ys ||= [1, 2]
        @ys << a if @ys.size < 5
        @ys = nil if (a % 11).zero?
        box.items = xs if a == 3
        box.items << 1 if box.items && box.items.size < 4
        b += xs ? xs.sum : 100
        c = ((c * 3) + (xs&.size || 0) + (@ys.nil? ? 50 : @ys.sum) + (box.items || [7]).size) % 10_007
      end
    end
  end

  def test_one_replaced_while_it_is_walked
    agrees("xs.each { xs = ... }", reads: %i[a b], passes: 30, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.each do |x|
          b = ((b * 3) + x + xs.size) % 10_007
          xs = [x, a % 5] if x == 2
        end
        xs << 2 if xs.size < 4
        while xs.size > 2
          xs = [2, xs.last, 1]
          xs.pop
        end
        xs << 3
      end
    end
  end

  def test_one_made_in_a_loop_and_kept_outside_it
    agrees("best = [i]", reads: %i[a b], passes: 30, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        best = [0, 0]
        4.times do |i|
          now = [i, (a * i) % 5]
          now[0] += 1
          best = now if now[1] > best[1]
        end
        i = 0
        last = nil
        while i < 3
          row = [i, a % 4]
          row << 1
          b += last[0] if last
          last = row if i != 1
          i += 1
        end
        b = ((b * 3) + best.sum + last.sum) % 10_007
      end
    end
  end

  def test_fractions_and_nil_items
    agrees("fs = [0.5, f]", reads: %i[a b], passes: 20, on: COMPILER) do
      fs = [0.25, 0.5]
      ns = [nil, 3]
      f = 0.0
      a = 0
      b = 0
      game_loop do
        a += 1
        f += 0.25
        f = 0.0 if f > 2.0
        fs = [f, 0.5] if a.even?
        fs[0] += 0.25
        b += 1 if fs.sum > 1.5
        b += 2 if fs.max == 0.75
        ns = [a % 4, nil, 2] if a % 3 == 1
        ns << nil if ns.size < 5
        ns.shift if a % 4 == 2
        b = ((b * 3) + ns.count(nil) + (ns[0] || 5) + ns.size) % 10_007
        ns.compact! if a % 7 == 0
        b += ns.include?(nil) ? 4 : 5
        b += ns.include?(3) ? 8 : 9
      end
    end
  end
end
