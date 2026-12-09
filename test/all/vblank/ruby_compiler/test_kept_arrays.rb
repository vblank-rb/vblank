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

  def pair(value) = [value, @items.size]

  def both(one, other, third)
    last = @items
    @items = [one.sum, other.sum]
    @items = [third[0]] if third[0] == 1
    one.sum + (other.sum * 3) + (third.sum * 5) + (last.sum * 7)
  end

  def unless_even(value)
    return nil if value.even?

    [value, 1]
  end

  def longer(one, other)
    return one if one.size > other.size

    other
  end
end

# A part of another class, with methods of the same names.
class ArrayOther
  def initialize(kept) = @kept = kept

  def items = @kept

  def items=(given)
    @kept = given
  end

  def longer(one, other) = [one.size, other.size, 3]
end

# A part that keeps an Array it is given, or passes one through.
class ArrayKeepsItems
  def initialize = @held = nil

  attr_reader :held

  def keep(items) = @held = items

  def pass_through(items) = items
end

# A thing that cannot change, with a member that holds an Array.
ArrayRead = Data.define(:items)

# A Struct with a member that holds an Array.
ArrayHeld = Struct.new(:items, :n)

# The places of a game that hold one of several Arrays: locals of the pass set on some paths, setup's locals, instance variables
# and fields given another Array, on the plain Ruby compiler.
class TestKeptArrays < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "ArrayHolder", "ArrayOther", "ArrayRead", "ArrayHeld", "ArrayKeepsItems"]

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

  def test_a_setup_local_started_over_with_known_items_and_added_to
    agrees("xs = Array.new(capacity: 8)", reads: %i[a b], passes: 60, on: COMPILER) do
      xs = Array.new(capacity: 8)
      ys = [7]
      a = 0
      b = 0
      game_loop do
        a += 1
        if a % 9 == 1
          xs = Array.new(capacity: 8)
          xs.push a
          ys = [1, 2] if a > 20
        end
        xs.push a if xs.size < 8
        b = ((b * 3) + xs.sum + xs.last + xs.first + ys.sum + xs.size) % 10_007
      end
    end
  end

  def test_a_setup_local_started_over_while_a_local_of_the_pass_holds_the_old_one
    agrees("old = xs; xs = Array.new(capacity: 8)", reads: %i[a b], passes: 60, on: COMPILER) do
      xs = Array.new(capacity: 8)
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.push a
        old = xs
        if a % 5 == 0
          xs = Array.new(capacity: 8)
          xs.push 100
        end
        b = ((b * 3) + old.sum + (old.size * 11) + xs.sum) % 10_007
      end
    end
  end

  # What else may hold the Array a name had when the name is given a new one, in place of it (:replaced_arrays): each is read
  # after the name is given another, and must still answer what Ruby does.
  def test_a_started_over_array_that_a_part_kept_in_a_field
    agrees("keeper.keep(xs); xs = Array.new", reads: %i[a b], passes: 60, on: COMPILER) do
      xs = Array.new(capacity: 8)
      keeper = ArrayKeepsItems.new
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.push a if xs.size < 8
        keeper.keep(xs) if a == 3
        if a % 7 == 0
          xs = Array.new(capacity: 8)
          xs.push 100
        end
        b = ((b * 3) + xs.sum + (keeper.held ? keeper.held.sum : 0)) % 10_007
      end
    end
  end

  def test_a_started_over_array_that_a_part_method_holds_as_a_parameter_while_it_is_given_another
    agrees("keeper.restart(xs)", reads: %i[a b], passes: 60, on: COMPILER) do
      xs = Array.new(capacity: 8)
      keeper = ArrayKeepsItems.new
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.push a if xs.size < 8
        old = keeper.pass_through(xs)
        if a % 7 == 0
          xs = Array.new(capacity: 8)
          xs.push 100
        end
        b = ((b * 3) + xs.sum + old.sum) % 10_007
      end
    end
  end

  def test_a_started_over_array_that_a_struct_field_holds
    agrees("held = ArrayHeld.new(xs, 0); xs = Array.new", reads: %i[a b], passes: 60, on: COMPILER) do
      xs = Array.new(capacity: 8)
      held = ArrayHeld.new(xs, 0)
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.push a if xs.size < 8
        if a % 7 == 0
          xs = Array.new(capacity: 8)
          xs.push 100
        end
        b = ((b * 3) + xs.sum + held.items.sum) % 10_007
      end
    end
  end

  def test_a_started_over_array_that_an_array_of_arrays_holds
    agrees("rows = [xs]; xs = Array.new", reads: %i[a b], passes: 60, on: COMPILER) do
      xs = Array.new(capacity: 8)
      rows = [xs, [5]]
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.push a if xs.size < 8
        if a % 7 == 0
          xs = Array.new(capacity: 8)
          xs.push 100
        end
        b = ((b * 3) + xs.sum + rows[0].sum) % 10_007
      end
    end
  end

  def test_a_started_over_array_that_a_local_of_a_block_holds
    agrees("3.times { |i| old = xs }", reads: %i[a b], passes: 60, on: COMPILER) do
      xs = Array.new(capacity: 8)
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.push a if xs.size < 8
        2.times do |i|
          old = xs
          if a % 7 == 0 && i.zero?
            xs = Array.new(capacity: 8)
            xs.push 100
          end
          b = ((b * 3) + xs.sum + old.sum + i) % 10_007
        end
      end
    end
  end

  def test_a_started_over_array_that_a_func_given_it_holds_across_the_new_one
    agrees("func(:restart) { xs = Array.new }", reads: %i[a b], passes: 60, on: COMPILER) do
      xs = Array.new(capacity: 8)
      keeper = ArrayKeepsItems.new
      a = 0
      b = 0
      func(:restart) do
        xs = Array.new(capacity: 8)
        xs.push 100
      end
      game_loop do
        a += 1
        xs.push a if xs.size < 8
        keeper.keep(xs)
        call :restart if a % 7 == 0
        b = ((b * 3) + xs.sum + keeper.held.sum) % 10_007
      end
    end
  end

  def test_a_started_over_array_that_a_setup_local_holds_as_a_second_name
    agrees("ys = xs; xs = Array.new", reads: %i[a b], passes: 60, on: COMPILER) do
      xs = Array.new(capacity: 8)
      ys = xs
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.push a if xs.size < 8
        if a % 7 == 0
          xs = Array.new(capacity: 8)
          xs.push 100
        end
        b = ((b * 3) + xs.sum + ys.sum) % 10_007
      end
    end
  end

  def test_a_started_over_array_that_is_then_put_in_a_struct_field_and_started_over_again
    agrees("held.items = xs; xs = Array.new", reads: %i[a b], passes: 60, on: COMPILER) do
      xs = Array.new(capacity: 8)
      held = ArrayHeld.new([0], 0)
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.push a if xs.size < 8
        held.items = xs if a % 7 == 3
        if a % 7 == 0
          xs = Array.new(capacity: 8)
          xs.push 100
        end
        b = ((b * 3) + xs.sum + held.items.sum) % 10_007
      end
    end
  end

  # An Array that holds Arrays and is changed is refused, so no list of lists can keep the old Array.
  def test_a_started_over_array_that_is_then_put_in_a_list_of_lists_is_refused
    refused("rows[0] = xs; xs = Array.new", /holds an Array/, on: :compiled) do
      xs = Array.new(capacity: 8)
      rows = [[1], [2]]
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.push a if xs.size < 8
        rows[0] = xs if a % 7 == 3
        if a % 7 == 0
          xs = Array.new(capacity: 8)
          xs.push 100
        end
        b = ((b * 3) + xs.sum + rows[0].sum) % 10_007
      end
    end
  end

  # A walk holds the Array it started on: `xs.each` goes on over the old Array after `xs` is given a new one, which a func called
  # from the block may do too.
  def test_a_started_over_array_that_a_walk_of_it_still_holds
    agrees("xs.each { xs = [4, 5, 6] }", reads: %i[a b], passes: 6, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.each do |x|
          b = ((b * 3) + x) % 10_007
          xs = [4, 5, 6] if x == 1 || x == 4
        end
      end
    end
  end

  def test_a_started_over_array_that_an_each_with_index_still_holds
    agrees("xs.each_with_index { xs = [4, 5, 6] }", reads: %i[a b], passes: 6, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        xs.each_with_index do |x, i|
          b = ((b * 3) + x + i) % 10_007
          xs = [4, 5, 6] if x == 1 || x == 4
        end
      end
    end
  end

  # `for` over an Array is not built, so no walk of that kind holds the old one.
  def test_a_for_loop_over_an_array_is_refused
    refused("for x in xs", /`for` over an Array/, on: :compiled) do
      xs = [1, 2, 3]
      b = 0
      game_loop do
        for x in xs
          b += x
          xs = [4, 5, 6] if x == 1
        end
      end
    end
  end

  def test_a_started_over_array_that_a_walk_holds_while_a_func_it_calls_gives_the_name_another
    agrees("xs.each { call :restart }", reads: %i[a b], passes: 6, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      func(:restart) { xs = [4, 5, 6] }
      game_loop do
        a += 1
        xs.each do |x|
          b = ((b * 3) + x) % 10_007
          call :restart if x == 1 || x == 4
        end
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

  # One made in a loop and kept by a name outside it takes one row only where nothing else holds it (ArrayOutlives): a part, a
  # Struct, a list of lists or a second name that holds a round's Array keeps reading it once the next round has made another.
  def test_one_made_in_a_loop_and_kept_outside_it_that_a_part_also_keeps
    agrees("last = [i, a]; keeper.keep(last)", reads: %i[a b], passes: 30, on: COMPILER) do
      keeper = ArrayKeepsItems.new
      a = 0
      b = 0
      game_loop do
        a += 1
        last = nil
        3.times do |i|
          last = [i, a]
          keeper.keep(last) if i.zero?
        end
        b = ((b * 3) + last.sum + keeper.held.sum) % 10_007
      end
    end
  end

  def test_one_made_in_a_loop_and_kept_outside_it_that_a_struct_also_holds
    agrees("last = [i, a]; held.items = last", reads: %i[a b], passes: 30, on: COMPILER) do
      held = ArrayHeld.new([0], 0)
      a = 0
      b = 0
      game_loop do
        a += 1
        last = nil
        3.times do |i|
          last = [i, a]
          held.items = last if i.zero?
        end
        b = ((b * 3) + last.sum + held.items.sum) % 10_007
      end
    end
  end

  def test_one_made_in_a_loop_and_kept_outside_it_that_a_second_name_also_holds
    agrees("last = [i, a]; first = last", reads: %i[a b], passes: 30, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        last = nil
        first = nil
        3.times do |i|
          last = [i, a]
          first = last if i.zero?
        end
        b = ((b * 3) + last.sum + first.sum) % 10_007
      end
    end
  end

  def test_one_made_in_a_loop_and_kept_outside_it_that_a_part_method_holds_as_a_parameter
    agrees("last = [i, a]; keeper.pass_through(last)", reads: %i[a b], passes: 30, on: COMPILER) do
      keeper = ArrayKeepsItems.new
      a = 0
      b = 0
      game_loop do
        a += 1
        last = nil
        kept = [0]
        3.times do |i|
          last = [i, a]
          kept = keeper.pass_through(last) if i.zero?
        end
        b = ((b * 3) + last.sum + kept.sum) % 10_007
      end
    end
  end

  # The same for an Array made on each round of a loop and kept by a name outside it (ArrayOutlives): a walk of the one the name
  # holds goes on over it after the name is given the next.
  def test_one_made_in_a_loop_and_kept_outside_it_that_a_walk_still_holds
    agrees("last.each { last = [i, a] }", reads: %i[a b], passes: 30, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        last = [1, 2, 3]
        last.each do |x|
          b = ((b * 3) + x + a) % 10_007
          last = [x + 10, a] if x < 3
        end
        b = ((b * 3) + last.sum) % 10_007
      end
    end
  end

  def test_one_made_in_a_counted_loop_and_kept_outside_it_while_a_walk_of_the_last_runs
    agrees("3.times { |i| last = [i, a] }; last.each", reads: %i[a b], passes: 30, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        last = nil
        3.times { |i| last = [i, a] }
        last.each_with_index do |x, i|
          b = ((b * 3) + x + i) % 10_007
          2.times { |j| last = [j, a + x] } if i.zero?
        end
        b = ((b * 3) + last.sum) % 10_007
      end
    end
  end

  # The rounds are one line each that the game runs, so each round needs a row of its own.
  def test_one_made_in_a_loop_the_game_counts_and_kept_outside_it
    agrees("(a & 3).times { best = [i] }", reads: %i[a b], passes: 12, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        best = [0, 0]
        (a & 3).times do |i|
          now = [i, (a * i) % 5]
          now[0] += 1
          best = now if i != 1
        end
        last = nil
        i = 0
        while i < (a & 3)
          row = [i, a % 4]
          row << 1
          b += last[0] if last
          last = row if i != 1
          i += 1
        end
        b = ((b * 3) + best.sum + (last ? last.sum : 7)) % 10_007
      end
    end
  end

  # A build that does not know the place yet takes it as written on each round, and goes on to the next build.
  def test_a_loop_s_test_that_gives_an_array_or_nil
    agrees("while (z = holder.unless_even(c))", reads: %i[a b], passes: 6, on: COMPILER) do
      holder = ArrayHolder.new([1])
      a = 0
      b = 0
      c = 5
      game_loop do
        a += 1
        if (z = holder.unless_even(a)) then b += z.sum end
        while (z = holder.unless_even(c))
          c += 1
          b += z.size
        end
        c += a
      end
    end
  end

  # A `while` is no scope of its own, so a local made in it holds its Array in the rounds after.
  def test_one_made_on_one_round_of_a_while_and_added_to_on_each
    agrees("y ||= [1, 2]", reads: %i[a b], passes: 5, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        i = 0
        while i < 4
          i += 1
          y ||= Array.new(2, a)
          y << i if y.size < 6
          b = ((b * 3) + y.sum) % 10_007
        end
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

  # What a method of each of several objects gives.
  def test_the_array_one_of_several_parts_gives
    agrees("target.longer(xs, ys)", reads: %i[a b], passes: 30, on: COMPILER) do
      one = ArrayHolder.new([1, 2])
      two = ArrayOther.new([3])
      target = one
      a = 0
      b = 0
      game_loop do
        a += 1
        target = a.even? ? one : two
        q = target.items
        q << 4 if q.size < 4
        made = target.longer([a], q)
        made << 1 if made.size < 5
        b = ((b * 3) + q.sum + made.sum) % 10_007
        target.items = [a] if a % 7 == 0
      end
    end
  end

  # Each kind of reader gives the Array setup made.
  def test_the_array_a_reader_of_one_of_several_parts_gives
    agrees("target.items.sum", reads: %i[a b c], passes: 40, on: COMPILER) do
      one = ArrayHolder.new([4])
      two = ArrayHolder.new([1, 2])
      def_one = ArrayOther.new([6])
      s = ArrayHeld.new([7, 8], 1)
      u = ArrayHeld.new([9], 2)
      d = ArrayRead.new([1, 3].freeze)
      e = ArrayRead.new([5].freeze)
      none = ArrayHolder.new(nil)
      kept = one
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        p = a.odd? ? one : two
        b = ((b * 3) + p.items.sum + p.items[0] + p.items.size) % 10_007
        p.items.each { |x| b += x }
        b += p.items.equal?(one.items) ? 1 : 2
        b += p.items.nil? ? 3 : 4
        q = p.items
        q << a % 5 if q.size < 5
        m = a % 3 == 0 ? def_one : two
        c = ((c * 3) + m.items.sum) % 10_007
        r = a % 4 == 0 ? s : u
        c += r.items.sum
        r.items << 1 if r.items.size < 4
        f = a % 5 == 0 ? d : e
        c += f.items.sum + (f.items[1] || 2)
        n = a % 6 == 0 ? none : one
        c += n.items ? n.items.size : 7
        kept = two if a == 9
        kept.items[0] += 1 if a % 2 == 0
        c = (c + kept.items.sum) % 10_007
      end
    end
  end

  def test_what_a_loop_breaks_with
    agrees("loop { break q }", reads: %i[a b], passes: 30, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        i = 0
        got = loop do
          q = [i, a % 3]
          q << 2
          i += 1
          break q if i > a % 4
        end
        b = ((b * 3) + got.sum + got.size) % 10_007
        other = loop do
          i += 1
          r = [i]
          break r if i > 5
        end
        other << 1
        b += other.sum
      end
    end
  end

  def test_a_right_side_that_gives_the_place_another
    agrees("xs[0] + (xs = [a]; xs[0])", reads: %i[a b c], passes: 20, on: COMPILER) do
      xs = [1, 2, 3]
      ys = [4]
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        b = xs[0] + (xs = [a, 2, 1]; xs[0]) + xs[1]
        xs << (xs = ys; 7) if ys.size < 8 && xs.size < 8
        ys = [a] if ys.size > 6
        c = [xs.size, (xs = [9]; 1), xs[0]].sum
        xs[(xs = [5, 6]; 0)] += xs.size
        xs[0] += (xs = [2, a]; 1)
        xs, ys, c = ys, xs, xs.size + ys.size
        b = ((b * 3) + xs.sum + (ys.sum * 2) + c) % 10_007
      end
    end
  end

  # A routine runs inside the lines that call it, whose locals still hold theirs.
  def test_one_held_by_a_local_while_a_routine_makes_others
    agrees("held = @xs; call :remake", reads: %i[m], passes: 5, on: COMPILER) do
      a = 0
      m = 0
      @xs = [1]
      func(:remake) do
        @xs = [a]
        @xs = [a, 1]
      end
      game_loop do
        a += 1
        held = @xs
        call :remake
        m = (m * 3) + held.sum + (held.size * 5)
        held << 2 if held.size < 6
      end
    end
  end

  def test_one_made_by_a_routine_called_from_many_lines
    agrees("func(:renew) { xs = [a] }", reads: %i[a b], passes: 150, on: COMPILER) do
      xs = [1]
      a = 0
      b = 0
      func(:renew) { xs = [a % 5, xs.size] }
      func(:twice) do
        call :renew
        call :renew
      end
      game_loop do
        a += 1
        call :twice
        2.times { call :twice }
        3.times { |i| call :renew if i == a % 3 }
        old = xs
        call :renew
        b = ((b * 3) + xs.sum + old.sum) % 10_007
      end
    end
  end

  # A row is free as soon as no line can reach its Array: a place given another on every round needs one more than it holds.
  def test_a_place_given_another_on_every_round_takes_two_rows
    skip_when_shortcut_is_off(:row_reuse, "it counts the rows a pool is made with")
    game = proc do
      xs = [1]
      a = 0
      b = 0
      game_loop do
        a += 1
        (a % 50).times { |i| xs = [i, a] }
        b = (b + xs[0]) % 1000
      end
    end
    program = built_program(:compiled, &game)
    # One of setup's, and two, each of two items and the size.
    assert_equal [(1 + 2) * (2 + 1)], program.walk.select { |node| node.kind == :list_new }.map(&:capacity)
    assert_empty warnings_of(&game)
    agrees("(a % 50).times { xs = [i, a] }", reads: %i[a b], passes: 200, on: COMPILER, &game)
  end

  # As many Arrays as a loop goes round, of which one or two can be reached at a time.
  def test_a_local_made_again_on_every_round_fills_no_room
    agrees("arr = [c, a] in a loop in a loop", reads: %i[a b c], passes: 200, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        arr = [a, 1]
        4.times do |i|
          (a % 6).times do |j|
            arr = [c, j]
            arr = (j.odd? ? [c] : arr)
            c = (c + arr.sum) % 97
            z = a.even? ? [0] * (b & 3) : [c, i]
            z << j
            b = ((b * 3) + z.sum + arr.size) % 10_007
          end
        end
        b = (b + arr.sum) % 10_007
      end
    end
  end

  # Each is reached through a local, an argument or an Array being walked while the lines after make more.
  def test_one_reached_only_by_what_a_line_took_is_not_made_over
    agrees("holder.both([a], holder.pair(a))", reads: %i[a b], passes: 200, on: COMPILER) do
      holder = ArrayHolder.new([1])
      a = 0
      b = 0
      game_loop do
        a += 1
        4.times do |i|
          b = ((b * 3) + holder.both([a % 5, i], holder.pair(i), holder.pair(a % 3))) % 10_007
          holder.items = [i, a % 4]
          holder.items.each do |x|
            holder.items = [x + 1, i]
            b = ((b * 3) + x + holder.pair(b % 7).sum) % 10_007
          end
          kept = holder.items
          holder.items = [9]
          holder.items = holder.pair(1)
          b = ((b * 3) + kept.sum + (kept.equal?(holder.items) ? 1 : 0)) % 10_007
        end
      end
    end
  end

  # Every place and every line is found in the first build, which is none of the game's. The second knows them and learns what the pool needs.
  def test_many_places_are_found_in_one_build
    assert_equal 3, builds_of(&many_places)
  end

  private def many_places
    lines = Array.new(20) { |at| "    x#{at} = [a, #{at}]\n    x#{at} << 1 if a > #{at}\n    a += x#{at}.size\n" }
    starts = Array.new(20) { |at| "  x#{at} = [#{at}]\n" }
    source = "proc do\n  a = 0\n#{starts.join}  game_loop do\n    a += 1\n#{lines.join}  end\nend\n"
    path = File.join(Dir.mktmpdir, "many_places.rb")
    File.write(path, source)
    eval(source, binding, path, 1) # rubocop:disable Security/Eval -- the program this test made
  end

  # How many times the game is built, its setup run with an Array to note each in.
  private def builds_of(&game)
    builds = RubyAnswers::Builds.new
    noted = proc do
      builds << :built
      instance_exec(&game)
    end
    built_program(:compiled, &noted)
    builds.count
  end

  private def warnings_of(rooms: {}, &game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game, rooms: rooms))
    found = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    found.warnings.map(&:message).grep(/room/)
  end
end
