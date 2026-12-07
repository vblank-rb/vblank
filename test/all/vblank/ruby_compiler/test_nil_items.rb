# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that holds an Array the game gives nil.
class NilItemKeeper
  def initialize(items) = @items = items

  def take = @items.shift
  def at(place) = @items[place]
end

# nil as an item of an Array beside numbers of one kind: the game answers as Ruby does (RubyAnswers).
class TestNilItems < Minitest::Test
  include RubyAnswers

  def test_an_array_of_nothing_but_nil_at_first
    agrees("Array.new(8), xs[i] = k, xs[i] = nil, xs[-k]", reads: %i[m], passes: 10, on: COMPILER) do
      xs = Array.new(8)
      fs = Array.new(3)
      k = m = 0
      game_loop do
        k += 1
        m += xs[k % 8] || 3
        xs[k % 8] = k
        xs[(k * 3) % 8] = nil if k % 4 == 0
        m += xs[0].nil? ? 10 : xs[0]
        xs[-k] = k if k < 6
        m += (xs[-1] || 3) + (xs[-k] || 4) + (xs[k] || 5)
        m += 1000 if fs[1]
        fs[1] = 1.5 if k == 3
        m += 2000 if (fs[1] || 0.0) > 1.0
        fs[1] = nil if k == 6
      end
    end
  end

  def test_logical_writes_of_items
    agrees("xs[i] ||= k, xs[i] &&= xs[i] + 1", reads: %i[m], passes: 12, on: COMPILER) do
      xs = Array.new(4)
      k = m = 0
      game_loop do
        k += 1
        xs[k & 3] ||= k
        m += xs[k & 3]
        y = (xs[0] ||= 5)
        m += y
        xs[2] = nil if k % 3 == 0
        xs[1] &&= xs[1] + 1
        xs[0] += 1
        xs[3] = nil if k == 7
      end
    end
  end

  def test_items_that_are_nil_walked_and_asked_for
    agrees("each, include?(nil), count(nil), index(nil), max", reads: %i[m], passes: 9, on: COMPILER) do
      xs = [1, nil, 3]
      one = [4]
      full = [4, nil]
      k = m = 0
      game_loop do
        k += 1
        xs[k % 3] = k.even? ? nil : k
        xs.each { |x| m += x ? x : 10 }
        xs.each_with_index do |x, at|
          m += at if x.nil?
          next unless x

          m += x
        end
        m += 1 if xs.include?(nil)
        m += 10 if xs.include?(3)
        m += 100 if xs.include?(0)
        m += (1000 * xs.count(nil)) + (xs.index(nil) || 7)
        one[0] = k.even? ? nil : k
        m += one.max || 9
        full[1] = k
        m += full.sum + full.max
        m += case xs[k % 3] when nil then 1 when xs[0] then 2 else 3 end
        m += case xs[1] when xs[2], 4 then 10 else 20 end
      end
    end
  end

  # What says an item is nil moves with the item.
  def test_items_that_are_nil_moved
    agrees("<< nil, shift, pop, clear, compact!", reads: %i[m], passes: 14, on: COMPILER) do
      q = []
      r = [1, nil, 2, nil]
      p = NilItemKeeper.new(q)
      k = m = 0
      game_loop do
        k += 1
        q << (k.even? ? nil : k)
        q << k if k == 3
        x = q.first
        m += (x || 5) + q.size
        y = p.take if k > 3
        m += y || 50
        m += q.last.nil? ? 60 : 70
        m += p.at(1) || 8
        q.clear if k == 9
        q << x
        q << q[-1] if q.size < 6
        z = q.pop
        m += z || 90
        r << (k % 3 == 0 ? nil : k)
        r.compact! if k % 4 == 0
        r.shift if r.size > 6
        r.each { |item| m = ((m * 3) + (item || 7)) % 10_007 }
      end
    end
  end

  def test_an_array_given_nothing_but_nil
    agrees("q << nil and nothing else", reads: %i[m], passes: 6, on: COMPILER) do
      q = []
      k = m = 0
      game_loop do
        k += 1
        m += q.size
        m += 1 if q[0].nil?
        m += 10 if q.include?(nil)
        q << nil
      end
    end
  end

  # An item read and written in one line, by its own number or through another name.
  def test_items_read_and_written_in_one_line
    agrees("xs[0] = xs[(xs[0] || 1) & 3], ys = xs", reads: %i[m], passes: 10, on: COMPILER) do
      xs = [0, nil, 3, 1]
      ys = xs
      k = m = n = 0
      game_loop do
        k += 1
        xs[0] = xs[(xs[0] || 1) & 3]
        xs[(xs[3] || 2) & 3] = k.even? ? nil : k
        n = xs[(n || 2) & 3]
        m += (n || 40) + (xs[0] || 9) + (xs[1] || 5) + ((xs[2] || 6) * 2) + ((xs[3] || 7) * 3)
        xs[1] = k if k.odd?
        if xs[1]
          ys[1] = nil if k % 3 == 0
          m += xs[1] || 100
        end
        t = xs[0]
        xs[0] = xs[1]
        xs[1] = t
      end
    end
  end

  # What the write gives is what was given, though the place is worked out from the item written.
  # Both what an Array holds nothing but, and Ruby's words for which comes first.
  def test_the_biggest_of_nothing_but_nil
    agrees("[nil, nil].max, [nil].min", reads: %i[m], passes: 4, on: COMPILER) do
      xs = [nil, nil]
      ys = [nil]
      m = 0
      game_loop do
        m += (xs.max || 4) + (ys.min || 5)
        xs << nil
        xs.pop
        ys[0] = nil
      end
    end
    stops("[k, nil].max", /comparison of Integer with nil failed/, passes: 4, on: COMPILER) do
      xs = [1, nil]
      m = 0
      game_loop do
        xs[0] += 1
        m = xs.max
      end
    end
  end

  def test_the_answer_of_a_write_at_a_place_worked_out_from_the_items
    agrees("m += (xs[xs[0] & 3] = k)", reads: %i[m], passes: 6, on: COMPILER) do
      xs = [0, 5, 6, 7]
      ys = [0, 5, nil, 7]
      zs = [0, 5, nil, 7]
      k = m = 0
      game_loop do
        k += 1
        m += (xs[xs[0] & 3] = k)
        m += (xs[xs[0] & 3] += k)
        ys[0] ||= 1
        m += (ys[ys[0] & 3] = k) + (xs[0] * 10)
        zs[zs[0] & 3] = 6 if zs[0] && k == 1
        m += zs[2] || 50
        zs[zs[0] & 3] = k.even? ? nil : k if zs[0]
        zs.each { |z| m = ((m * 3) + (z || 9)) % 10_007 }
        zs[0] ||= k & 1
        ys[k & 3] = nil if k == 3
      end
    end
  end

  def test_what_ruby_raises_for_an_item_that_is_nil_stops_the_game
    stops("xs[1] += 1", /undefined method '\+' for nil \(NoMethodError\)/, passes: 4, on: COMPILER) do
      xs = [1, nil]
      m = 0
      game_loop do
        xs[0] += 1
        m += 1
        xs[1] += 1 if m == 2
      end
    end
    stops("xs.sum", /nil can't be coerced into Integer \(TypeError\)/, passes: 4, on: COMPILER) do
      xs = [1, nil]
      m = 0
      game_loop do
        xs[0] += 1
        m = xs.sum
      end
    end
    stops("xs.max", /comparison of NilClass with a number failed \(ArgumentError\)/, passes: 4, on: COMPILER) do
      xs = [nil, 1]
      m = 0
      game_loop do
        xs[1] += 1
        m = xs.max
      end
    end
  end
end
