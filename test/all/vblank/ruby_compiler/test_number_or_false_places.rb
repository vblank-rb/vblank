# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A place that holds a whole number on some passes and true or false on others, in a variable, an
# Array, a field or a pool, held to Ruby's own answers: each read tells which it holds.

class TestNumberOrFalsePlaces < Minitest::Test
  include RubyAnswers

  Box = Struct.new(:v)

  def test_and_into_array
    agrees("and into array", reads: %i[t f n], passes: 4) do
      xs = [0, 0]
      k = 0
      t = 0
      f = 0
      n = 0
      game_loop do
        k += 1
        xs[0] = k > 2 && 5
        t += 1 if xs[0]
        f += 1 if xs[0] == false
        n += 1 if xs[0] == 5
      end
    end
  end

  def test_and_into_array_zero
    agrees("and zero into array", reads: %i[t f], passes: 4) do
      xs = [3, 3]
      k = 0
      t = 0
      f = 0
      game_loop do
        k += 1
        xs[k % 2] = k > 2 && 0
        t += 1 if xs[k % 2]
        f += 1 if xs[(k + 1) % 2] == false
      end
    end
  end

  def test_and_into_struct
    agrees("and into struct", reads: %i[t f], passes: 4) do
      b = Box.new(1)
      k = 0
      t = 0
      f = 0
      game_loop do
        k += 1
        b.v = k > 2 && 0
        t += 1 if b.v
        f += 1 if b.v == false
      end
    end
  end

  def test_and_into_pool
    agrees("and into pool", reads: %i[t f], passes: 4) do
      bs = [Box.new(1), Box.new(2)]
      k = 0
      t = 0
      f = 0
      game_loop do
        k += 1
        bs[k % 2].v = k > 2 && 0
        t += 1 if bs[k % 2].v
        f += 1 if bs[(k + 1) % 2].v == false
      end
    end
  end

  def test_and_from_lambda
    agrees("and from lambda", reads: %i[t f], passes: 4) do
      pick = ->(n) { n > 2 && 0 }
      k = 0
      t = 0
      f = 0
      game_loop do
        k += 1
        x = pick.call(k)
        t += 1 if x
        f += 1 if x == false
      end
    end
  end

  def test_and_ops
    agrees("and ops", reads: %i[a b c d e], passes: 4) do
      k = 0
      a = 0
      b = 0
      c = 0
      d = 0
      e = 0
      game_loop do
        k += 1
        x = k > 2 && 0
        a += 1 if !x
        b += 1 if x.nil?
        c += 1 if x == 0
        d += 1 if x != false
        e += 1 if x.equal?(false)
      end
    end
  end

  def test_and_zero_p
    agrees("zero? on number side", reads: %i[c], passes: 4) do
      k = 0
      c = 0
      game_loop do
        k += 1
        x = k > 2 && 0
        c += 1 if x && x.zero?
      end
    end
  end

  def test_and_kept_across_passes
    agrees("and kept", reads: %i[t f s], passes: 5) do
      k = 0
      x = 0
      t = 0
      f = 0
      s = 0
      game_loop do
        k += 1
        x = k.odd? && k if k < 4
        t += 1 if x
        f += 1 if x == false
        s += x if x
      end
    end
  end

  def test_room_delete_at_gives_the_item
    agrees("room delete_at item", reads: %i[t f s], passes: 5) do
      xs = [1, true, false, 4, false, 9]
      t = 0
      f = 0
      s = 0
      game_loop do
        gone = xs.delete_at(1)
        t += 1 if gone
        f += 1 if gone == false
        s += gone if gone == 4 || gone == 9
      end
    end
  end

  def test_and_then_arith
    agrees("and arith", reads: %i[s], passes: 4) do
      k = 0
      s = 0
      game_loop do
        k += 1
        x = k > 2 && k * 2
        s += (x || 100)
      end
    end
  end

  # --- room path ---

  def test_room_write_nil_false
    agrees("room write", reads: %i[t f z], passes: 6) do
      xs = [1, true, false, 4]
      k = 0
      t = 0
      f = 0
      z = 0
      game_loop do
        xs[k % 4] = nil if k == 1
        xs[k % 4] = false if k == 3
        xs[k % 4] = 0 if k == 4
        t += 1 if xs[k % 4]
        f += 1 if xs[k % 4] == false
        z += 1 if xs[k % 4].nil?
        k += 1
      end
    end
  end

  def test_room_one_vs_true
    agrees("1 vs true", reads: %i[a b], passes: 4) do
      xs = [1, true, 0, false]
      k = 0
      a = 0
      b = 0
      game_loop do
        a += 1 if xs[k % 4] == 1
        b += 1 if xs[k % 4] == true
        k += 1
      end
    end
  end

  def test_room_push
    agrees("room push", reads: %i[t n], passes: 4) do
      xs = [1, true, false, 4]
      k = 0
      t = 0
      n = 0
      game_loop do
        xs << (k.even? ? false : 3)
        t += 1 if xs[k + 4]
        n = xs.size
        k += 1
      end
    end
  end

  def test_room_shift
    agrees("room shift", reads: %i[t f n], passes: 3) do
      xs = [1, true, false, 4, nil, 6]
      k = 0
      t = 0
      f = 0
      n = 0
      game_loop do
        xs.shift
        t += 1 if xs[k % 2]
        f += 1 if xs[0] == false
        n = xs.size
        k += 1
      end
    end
  end

  def test_room_unshift
    agrees("room unshift", reads: %i[t f], passes: 3) do
      xs = [1, true, false, 4]
      k = 0
      t = 0
      f = 0
      game_loop do
        xs.unshift(false)
        t += 1 if xs[k % 3]
        f += 1 if xs[1] == false
        k += 1
      end
    end
  end

  def test_room_delete_at
    agrees("room delete_at", reads: %i[t f], passes: 3) do
      xs = [1, true, false, 4, false, 9]
      k = 0
      t = 0
      f = 0
      game_loop do
        xs.delete_at(1)
        t += 1 if xs[k]
        f += 1 if xs[1] == false
        k += 1
      end
    end
  end

  def test_room_item_arith
    agrees("room arith", reads: %i[s], passes: 4) do
      xs = [1, true, false, 4]
      k = 0
      s = 0
      game_loop do
        v = xs[k % 4]
        s += v if v.is_a?(Integer)
        k += 1
      end
    end
  end

  def test_room_item_into_struct
    agrees("room into struct", reads: %i[t f], passes: 4) do
      xs = [1, true, false, 0]
      b = Box.new(9)
      k = 0
      t = 0
      f = 0
      game_loop do
        b.v = xs[k % 4]
        t += 1 if b.v
        f += 1 if b.v == false
        k += 1
      end
    end
  end

  def test_room_item_into_other_array
    agrees("room into array", reads: %i[t f], passes: 4) do
      xs = [1, true, false, 0]
      ys = [5, 5]
      k = 0
      t = 0
      f = 0
      game_loop do
        ys[k % 2] = xs[k % 4]
        t += 1 if ys[k % 2]
        f += 1 if ys[k % 2] == false
        k += 1
      end
    end
  end

  def test_room_index
    agrees("room index", reads: %i[a b], passes: 2) do
      xs = [1, true, false, 0]
      a = 0
      b = 0
      game_loop do
        a = xs.index(false)
        b = xs.count(true)
      end
    end
  end

  def test_and_or_default
    agrees("and or default", reads: %i[s], passes: 4) do
      k = 0
      s = 0
      game_loop do
        k += 1
        x = k > 2 && 4
        y = x || 100
        s += y
      end
    end
  end

  def test_local_mix_or_default
    agrees("local or default", reads: %i[s], passes: 4) do
      k = 0
      s = 0
      x = false
      game_loop do
        k += 1
        x = 4 if k > 2
        y = x || 100
        s += y
      end
    end
  end
end
