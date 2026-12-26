# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A point the games below hand on.
CirclePoint = Struct.new(:x, :y)

# Games of methods that call one another in circles of two and three, with lambdas over their
# locals handed to a walker that calls itself, and points and numbers handed on. Each is what
# tools/compiler_random/self_calls.rb draws from the seed named, written out: no test draws a
# program. A drawn game too big for the Game Boy Color's memory was left for the next seed, so
# that every lowering plays all of these.
class TestPlainRubyAnswersCircles < Minitest::Test
  include RubyAnswers

  # Seed 1.
  def test_circle_game_1
    agrees("game 1", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring1a(n, z)
        return 2 if n <= 0

        r = -3
        s = -2
        r += ring1b(n - 1, n)
        each1(2, ->(v1) { r = s + z; s = ring1b(n - 1, n) + -2; s = [r, v1].max })
        r %= 997
        s %= 997
        s += ring1b(n - 1, z) + n
        r %= 997
        s %= 997
        s = [s, ((s * ring1b(n - 2, 0)) % 89)].max
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring1b(n, z)
        return n if n <= 0

        r = 4
        s = z
        each1(2, ->(v2) { r = v2 + z })
        r %= 997
        s %= 997
        each1(n, ->(v3) { r += n + v3 })
        r %= 997
        s %= 997
        if r.odd?
          r = (r + z) % 97
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        each1(2, ->(v4) { r += z - r })
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def each1(k, f)
        return if k <= 0
        f.call(k)
        each1(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring1a(k.clamp(0, 3), 4)) % 997
      end
    end
  end

  # Seed 2.
  def test_circle_game_2
    agrees("game 2", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring2a(n, z)
        return -1 if n <= 0

        r = 4
        s = z
        r += ring2b(n - 1, r % 13)
        each2(n, ->(v1) { s = r + v1 })
        r %= 997
        s %= 997
        r += -2 + z
        r %= 997
        s %= 997
        s = (s + z) % 97
        r %= 997
        s %= 997
        2.times do |i0|
          r += 0
        end
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring2b(n, z)
        return n if n <= 0

        r = 3
        s = n
        each2(n, ->(v2) { r += n - z })
        r %= 997
        s %= 997
        each2(n, ->(v3) { r += v3 + s })
        r %= 997
        s %= 997
        each2(2, ->(v4) { s += v4; s = n + v4; r = [s, v4].max })
        r %= 997
        s %= 997
        s = [s, z + -2].max
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each2(k, f)
        return if k <= 0
        f.call(k)
        each2(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring2a(k.clamp(0, 3), 4)) % 997
      end
    end
  end

  # Seed 3.
  def test_circle_game_3
    agrees("game 3", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring3a(n, z)
        return 5 if n <= 0

        r = -3
        s = z
        r += ring3b(n - 1, z)
        each3(2, ->(v1) { r += r + r })
        r %= 997
        s %= 997
        s = (r + z) % 97
        r %= 997
        s %= 997
        if n > 1
          s += z + z
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring3b(n, z)
        return -1 if n <= 0

        r = 2
        s = 5
        each3(n, ->(v2) { r += ring3a(n - 1, v2 + 2) - v2 })
        r %= 997
        s %= 997
        s += r - z
        r %= 997
        s %= 997
        2.times do |i0|
          r += n
        end
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def each3(k, f)
        return if k <= 0
        f.call(k)
        each3(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring3a(k.clamp(0, 3), -2)) % 997
      end
    end
  end

  # Seed 6.
  def test_circle_game_4
    agrees("game 4", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring4a(n, z)
        return z.x if n <= 0

        r = -2
        s = n
        r += ring4b(n - 1, CirclePoint.new(n, n))
        each4(n, ->(v1) { r = ((z.y) % 89) })
        r %= 997
        s %= 997
        each4(2, ->(v2) { r = r + ring4a(n - 2, CirclePoint.new(v2, n + 2)); r += 4 + v2; s = [s, -3].max; each4(v2 & 1, ->(y2) { r += z.x - z.y }) })
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def ring4b(n, z)
        return z.x if n <= 0

        r = 3
        s = n
        r += ring4a(n - 1, CirclePoint.new(z.x + 1, z.y))
        each4(n, ->(v3) { s += z.y; s += ring4a([v3, n].min - 1, z) - z.y; z.y = (z.y + n) % 31 })
        r %= 997
        s %= 997
        if s > 2
          s += ((z.x) % 89)
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def each4(k, f)
        return if k <= 0
        f.call(k)
        each4(k - 1, f)
      end
      @point = CirclePoint.new(0, 1)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring4a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 7.
  def test_circle_game_5
    agrees("game 5", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring5a(n, z)
        return 0 if n <= 0

        r = 4
        s = z
        r += ring5b(n - 2, r % 13)
        each5(n, ->(v1) { s += r })
        r %= 997
        s %= 997
        r += 0 + ring5b(n - 1, n + 2)
        r %= 997
        s %= 997
        r += r + z
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring5b(n, z)
        return z if n <= 0

        r = 0
        s = -2
        r += ring5a(n - 2, n)
        each5(n, ->(v2) { s = z })
        r %= 997
        s %= 997
        each5(n, ->(v3) { r += 0; r += v3 + z; s = [s, z].max; each5(v3 & 1, ->(y3) { s += z - ring5a(n - 2, z) }) })
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def each5(k, f)
        return if k <= 0
        f.call(k)
        each5(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring5a(k.clamp(0, 3), -2)) % 997
      end
    end
  end

  # Seed 8.
  def test_circle_game_6
    agrees("game 6", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring6a(n, z)
        return n if n <= 0

        r = 5
        s = 0
        r += ring6b(n - 1, r % 13)
        each6(n, ->(v1) { s = s })
        r %= 997
        s %= 997
        r = [r, s + z].max
        r %= 997
        s %= 997
        s += ((s * z) % 89)
        r %= 997
        s %= 997
        r = [r, r].max
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring6b(n, z)
        return n if n <= 0

        r = -1
        s = n
        each6(n, ->(v2) { s += n - n })
        r %= 997
        s %= 997
        each6(n, ->(v3) { r += z + ring6b(n - 1, -3); s += z })
        r %= 997
        s %= 997
        each6(n, ->(v4) { s += -3 })
        r %= 997
        s %= 997
        each6(n, ->(v5) { r = z + ring6b([v5, n].min - 1, 4); each6(v5 & 1, ->(y5) { s += v5 }) })
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def each6(k, f)
        return if k <= 0
        f.call(k)
        each6(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring6a(k.clamp(0, 3), -3)) % 997
      end
    end
  end

  # Seed 10.
  def test_circle_game_7
    agrees("game 7", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring7a(n, z)
        return -3 if n <= 0

        r = -3
        s = -2
        r += ring7b(n - 2, z)
        each7(2, ->(v1) { r += r; s = z.x })
        r %= 997
        s %= 997
        n.times do |i0|
          r += n + r
        end
        r %= 997
        s %= 997
        r += r + z.x
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring7b(n, z)
        return z.x if n <= 0

        r = 3
        s = -3
        each7(n, ->(v2) { s += ((n * n) % 89); r += n + s; s = [r, n].max; each7(v2 & 1, ->(y2) { s += s - ring7a([v2, n].min - 1, z) }) })
        r %= 997
        s %= 997
        s += -2 + z.x
        r %= 997
        s %= 997
        each7(n, ->(v3) { s += z.x; z.x = (z.x + 1) % 31; r += z.x - z.y; s = [r, s].max })
        r %= 997
        s %= 997
        if s > 2
          r += n
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def each7(k, f)
        return if k <= 0
        f.call(k)
        each7(k - 1, f)
      end
      @point = CirclePoint.new(4, 3)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring7a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 12.
  def test_circle_game_8
    agrees("game 8", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring8a(n, z)
        return -1 if n <= 0

        r = -3
        s = z
        each8(n, ->(v1) { s = z; each8(v1 & 1, ->(y1) { s += r }) })
        r %= 997
        s %= 997
        r += z + n
        r %= 997
        s %= 997
        each8(n, ->(v2) { s += ring8b(n - 1, 3) + r })
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring8b(n, z)
        return -2 if n <= 0

        r = 2
        s = z
        each8(n, ->(v3) { s += v3; r += z - s })
        r %= 997
        s %= 997
        n.times do |i0|
          r += z - z
        end
        r %= 997
        s %= 997
        r += n + 0
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring8c(n, z)
        return -2 if n <= 0

        r = 1
        s = n
        each8(2, ->(v4) { r += v4; r = r })
        r %= 997
        s %= 997
        r += z + n
        r %= 997
        s %= 997
        s = (r + z) % 97
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each8(k, f)
        return if k <= 0
        f.call(k)
        each8(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring8a(k.clamp(0, 3), 0)) % 997
      end
    end
  end

  # Seed 13.
  def test_circle_game_9
    agrees("game 9", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring9a(n, z)
        return 3 if n <= 0

        r = 0
        s = n
        each9(2, ->(v1) { s = z.x + ring9b([v1, n].min - 1, CirclePoint.new(r % 13, s % 13)); each9(v1 & 1, ->(y1) { r += n + ring9b(n - 2, z) }) })
        r %= 997
        s %= 997
        n.times do |i0|
          s += 3 - i0
        end
        r %= 997
        s %= 997
        each9(n, ->(v2) { r += ((-2 * ring9b([v2, n].min - 1, CirclePoint.new(n, v2))) % 89); each9(v2 & 1, ->(y2) { r += y2 + s }) })
        r %= 997
        s %= 997
        each9(n, ->(v3) { s = ring9b(n - 1, z) - n; r = [r, v3].max })
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def ring9b(n, z)
        return -3 if n <= 0

        r = 4
        s = z.y
        each9(n, ->(v4) { z.x = (z.x + 1) % 31; r += ((v4 * v4) % 89); s = n; each9(v4 & 1, ->(y4) { s += ((s) % 89) }) })
        r %= 997
        s %= 997
        s += z.x
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def each9(k, f)
        return if k <= 0
        f.call(k)
        each9(k - 1, f)
      end
      @point = CirclePoint.new(1, -2)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring9a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 15.
  def test_circle_game_10
    agrees("game 10", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring10a(n, z)
        return 4 if n <= 0

        r = 4
        s = z.x
        r += ring10b(n - 1, CirclePoint.new(n, n))
        each10(n, ->(v1) { s += r + r; each10(v1 & 1, ->(y1) { s += s + z.x }) })
        r %= 997
        s %= 997
        z.y = (z.y + z.x) % 31
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def ring10b(n, z)
        return z.x if n <= 0

        r = 0
        s = z.y
        r += ring10a(n - 2, CirclePoint.new(n, n))
        each10(n, ->(v2) { r += v2 + z.x; r = r })
        r %= 997
        s %= 997
        r += r + ring10b(n - 2, CirclePoint.new(z.x + 1, z.y))
        r %= 997
        s %= 997
        r = [r, ring10b(n - 1, CirclePoint.new(z.x + 1, z.y)) + n].max
        r %= 997
        s %= 997
        r += n
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def each10(k, f)
        return if k <= 0
        f.call(k)
        each10(k - 1, f)
      end
      @point = CirclePoint.new(2, 1)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring10a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 16.
  def test_circle_game_11
    agrees("game 11", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring11a(n, z)
        return -2 if n <= 0

        r = 1
        s = n
        r += ring11b(n - 2, CirclePoint.new(n, n))
        each11(n, ->(v1) { r += r + ring11b(n - 1, z) })
        r %= 997
        s %= 997
        each11(n, ->(v2) { s += z.x + v2; s = n - n })
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def ring11b(n, z)
        return n if n <= 0

        r = 3
        s = z.y
        each11(2, ->(v3) { r += r })
        r %= 997
        s %= 997
        each11(n, ->(v4) { s += s - n; s += z.x; s = [s, v4].max })
        r %= 997
        s %= 997
        s += ring11c(n - 1, z) + n
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring11c(n, z)
        return n if n <= 0

        r = -3
        s = z.y
        each11(n, ->(v5) { r += s; r += s })
        r %= 997
        s %= 997
        r += ring11c(n - 1, CirclePoint.new(z.x + 1, z.y)) + n
        r %= 997
        s %= 997
        2.times do |i0|
          r += z.y
        end
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def each11(k, f)
        return if k <= 0
        f.call(k)
        each11(k - 1, f)
      end
      @point = CirclePoint.new(0, 2)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring11a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 17.
  def test_circle_game_12
    agrees("game 12", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring12a(n, z)
        return 3 if n <= 0

        r = 3
        s = 1
        r += ring12b(n - 1, z)
        each12(n, ->(v1) { r = s + z.y; r = [r, 3].max })
        r %= 997
        s %= 997
        z.x = (z.x + 1) % 31
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring12b(n, z)
        return -1 if n <= 0

        r = -2
        s = 5
        r += ring12a(n - 2, CirclePoint.new(z.x + 1, z.y))
        each12(n, ->(v2) { s += ((n * z.x) % 89) })
        r %= 997
        s %= 997
        each12(2, ->(v3) { r += ((n * n) % 89); s = z.y; r = [r, r].max })
        r %= 997
        s %= 997
        each12(n, ->(v4) { z.x = (z.x + 1) % 31; s += ring12a([v4, n].min - 1, CirclePoint.new(v4, n + 2)) + z.x })
        r %= 997
        s %= 997
        2.times do |i0|
          s += i0 + n
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each12(k, f)
        return if k <= 0
        f.call(k)
        each12(k - 1, f)
      end
      @point = CirclePoint.new(4, 0)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring12a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 18.
  def test_circle_game_13
    agrees("game 13", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring13a(n, z)
        return n if n <= 0

        r = -1
        s = n
        each13(2, ->(v1) { z.y = (z.y + s) % 31; s = v1; s = [r, z.x].max })
        r %= 997
        s %= 997
        n.times do |i0|
          s += s + s
        end
        r %= 997
        s %= 997
        s = [s, s + s].max
        r %= 997
        s %= 997
        each13(n, ->(v2) { r += ring13a(n - 2, CirclePoint.new(v2, n + 2)) - r })
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def ring13b(n, z)
        return n if n <= 0

        r = 0
        s = n
        each13(2, ->(v3) { r += z.y; r += ring13b([v3, n].min - 1, CirclePoint.new(v3, n + 2)) + s })
        r %= 997
        s %= 997
        2.times do |i0|
          s += n
        end
        r %= 997
        s %= 997
        z.x = (z.x + 1) % 31
        r %= 997
        s %= 997
        each13(n, ->(v4) { s += n - v4; z.x = (z.x + 1) % 31; s += ((ring13b([v4, n].min - 1, CirclePoint.new(z.x + 1, z.y)) * z.y) % 89); each13(v4 & 1, ->(y4) { r += r - ring13a(n - 1, CirclePoint.new(r % 13, s % 13)) }) })
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each13(k, f)
        return if k <= 0
        f.call(k)
        each13(k - 1, f)
      end
      @point = CirclePoint.new(3, 3)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring13a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 19.
  def test_circle_game_14
    agrees("game 14", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring14a(n, z)
        return 5 if n <= 0

        r = -1
        s = n
        each14(n, ->(v1) { r = v1; each14(v1 & 1, ->(y1) { s += n + y1 }) })
        r %= 997
        s %= 997
        r += z + n
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring14b(n, z)
        return n if n <= 0

        r = 3
        s = z
        r += ring14c(n - 1, z + 1)
        each14(n, ->(v2) { r = z + ring14c(n - 1, z + 1); r = ring14a([v2, n].min - 1, v2 + 2) - r })
        r %= 997
        s %= 997
        each14(2, ->(v3) { s += ((n * z) % 89); s = [r, s].max })
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring14c(n, z)
        return z if n <= 0

        r = -2
        s = n
        each14(n, ->(v4) { s += s - z; r += ring14a([v4, n].min - 1, r % 13) + v4 })
        r %= 997
        s %= 997
        s = (r + z) % 97
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each14(k, f)
        return if k <= 0
        f.call(k)
        each14(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring14a(k.clamp(0, 3), 4)) % 997
      end
    end
  end

  # Seed 21.
  def test_circle_game_15
    agrees("game 15", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring15a(n, z)
        return -3 if n <= 0

        r = 0
        s = z
        r += ring15b(n - 2, z + 1)
        each15(2, ->(v1) { r += ring15b(n - 1, 2) - v1 })
        r %= 997
        s %= 997
        s = (s + z) % 97
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring15b(n, z)
        return n if n <= 0

        r = 1
        s = z
        each15(n, ->(v2) { s += ((n * z) % 89) })
        r %= 997
        s %= 997
        s = [s, n + r].max
        r %= 997
        s %= 997
        if r.odd?
          s = [s, -2 + ring15a(n - 2, z)].max
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each15(k, f)
        return if k <= 0
        f.call(k)
        each15(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring15a(k.clamp(0, 3), 3)) % 997
      end
    end
  end

  # Seed 22.
  def test_circle_game_16
    agrees("game 16", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring16a(n, z)
        return n if n <= 0

        r = 1
        s = 5
        r += ring16b(n - 2, CirclePoint.new(z.x + 1, z.y))
        each16(2, ->(v1) { r = -1 - r })
        r %= 997
        s %= 997
        each16(n, ->(v2) { s += n + z.y })
        r %= 997
        s %= 997
        r += 2 + z.y
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring16b(n, z)
        return n if n <= 0

        r = 2
        s = n
        each16(2, ->(v3) { r += v3 + ring16a([v3, n].min - 1, z); r += r + z.y })
        r %= 997
        s %= 997
        if n > 1
          s += -1 - ring16b(n - 1, z)
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        n.times do |i0|
          r += ring16b(n - 1, z) + z.x
        end
        r %= 997
        s %= 997
        r += z.x - ring16a(n - 1, z)
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def each16(k, f)
        return if k <= 0
        f.call(k)
        each16(k - 1, f)
      end
      @point = CirclePoint.new(3, 3)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring16a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 23.
  def test_circle_game_17
    agrees("game 17", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring17a(n, z)
        return 3 if n <= 0

        r = 4
        s = n
        r += ring17b(n - 1, z + 1)
        each17(2, ->(v1) { s += n; s = [r, n].max })
        r %= 997
        s %= 997
        n.times do |i0|
          r += ring17a(n - 1, z) + i0
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring17b(n, z)
        return 0 if n <= 0

        r = 3
        s = n
        each17(n, ->(v2) { s += ring17c([v2, n].min - 1, 2) + z; r += n })
        r %= 997
        s %= 997
        each17(2, ->(v3) { s = ring17c(n - 1, v3 + 2) + z; s = ring17c([v3, n].min - 1, 2) + v3 })
        r %= 997
        s %= 997
        r += -3
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring17c(n, z)
        return -1 if n <= 0

        r = -2
        s = 2
        each17(2, ->(v4) { s = s - ring17a(n - 1, z + 1) })
        r %= 997
        s %= 997
        each17(n, ->(v5) { r += ((ring17a(n - 1, v5 + 2) * r) % 89); r = [s, n].max })
        r %= 997
        s %= 997
        s += z
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def each17(k, f)
        return if k <= 0
        f.call(k)
        each17(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring17a(k.clamp(0, 3), 1)) % 997
      end
    end
  end

  # Seed 24.
  def test_circle_game_18
    agrees("game 18", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring18a(n, z)
        return -2 if n <= 0

        r = 1
        s = z.x
        r += ring18b(n - 1, CirclePoint.new(n, n + 2))
        each18(n, ->(v1) { s += v1 })
        r %= 997
        s %= 997
        s += s + n
        r %= 997
        s %= 997
        each18(2, ->(v2) { s += v2 + ring18b([v2, n].min - 1, CirclePoint.new(v2, n + 2)); s = n })
        r %= 997
        s %= 997
        z.x = (z.x + 1) % 31
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def ring18b(n, z)
        return n if n <= 0

        r = -1
        s = n
        each18(n, ->(v3) { s = ring18a(n - 1, CirclePoint.new(z.x + 1, z.y)) + s; each18(v3 & 1, ->(y3) { r += y3 + z.x }) })
        r %= 997
        s %= 997
        r += s
        r %= 997
        s %= 997
        s += s
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def each18(k, f)
        return if k <= 0
        f.call(k)
        each18(k - 1, f)
      end
      @point = CirclePoint.new(-3, 4)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring18a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 26.
  def test_circle_game_19
    agrees("game 19", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring19a(n, z)
        return z.x if n <= 0

        r = -3
        s = z.x
        each19(2, ->(v1) { s += 3 + r; r = [r, s].max; each19(v1 & 1, ->(y1) { s += v1 }) })
        r %= 997
        s %= 997
        if n > 1
          z.x = (z.x + 1) % 31
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def ring19b(n, z)
        return 2 if n <= 0

        r = 3
        s = n
        r += ring19c(n - 2, z)
        each19(n, ->(v2) { r = ((z.y) % 89) })
        r %= 997
        s %= 997
        2.times do |i0|
          r += ring19a(n - 2, CirclePoint.new(z.x + 1, z.y)) - r
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring19c(n, z)
        return n if n <= 0

        r = 5
        s = z.x
        r += ring19a(n - 1, z)
        each19(2, ->(v3) { r += r + ring19a(n - 1, z); r = [r, v3].max })
        r %= 997
        s %= 997
        if s > 2
          r = [r, ring19a(n - 1, z) + n].max
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each19(k, f)
        return if k <= 0
        f.call(k)
        each19(k - 1, f)
      end
      @point = CirclePoint.new(0, -3)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring19a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 27.
  def test_circle_game_20
    agrees("game 20", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring20a(n, z)
        return 5 if n <= 0

        r = 2
        s = z
        r += ring20b(n - 2, z + 1)
        each20(2, ->(v1) { r = ((v1 * z) % 89) })
        r %= 997
        s %= 997
        s = [s, n].max
        r %= 997
        s %= 997
        each20(n, ->(v2) { r += 4 - ring20b(n - 1, r % 13) })
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring20b(n, z)
        return z if n <= 0

        r = 2
        s = z
        r += ring20a(n - 2, 3)
        each20(n, ->(v3) { s += z })
        r %= 997
        s %= 997
        r = [r, r].max
        r %= 997
        s %= 997
        each20(n, ->(v4) { s += ring20a(n - 2, z + 1) - 4; s += z + ring20a([v4, n].min - 1, z + 1); each20(v4 & 1, ->(y4) { r += -3 }) })
        r %= 997
        s %= 997
        r = [r, z + ring20b(n - 1, r % 13)].max
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def each20(k, f)
        return if k <= 0
        f.call(k)
        each20(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring20a(k.clamp(0, 3), 3)) % 997
      end
    end
  end

  # Seed 29.
  def test_circle_game_21
    agrees("game 21", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring21a(n, z)
        return z.x if n <= 0

        r = -2
        s = z.y
        each21(n, ->(v1) { s += ring21a([v1, n].min - 1, CirclePoint.new(n, v1)) - s })
        r %= 997
        s %= 997
        r += s + n
        r %= 997
        s %= 997
        r += z.y - z.x
        r %= 997
        s %= 997
        z.y = (z.y + z.x) % 31
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def ring21b(n, z)
        return n if n <= 0

        r = 1
        s = z.x
        each21(n, ->(v2) { r = z.y })
        r %= 997
        s %= 997
        s += -2 + z.y
        r %= 997
        s %= 997
        each21(2, ->(v3) { r += ring21a([v3, n].min - 1, CirclePoint.new(v3, n + 2)) - v3; r = [s, -2].max; each21(v3 & 1, ->(y3) { r += ring21a([v3, n].min - 1, CirclePoint.new(y3, n + 2)) - v3 }) })
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def each21(k, f)
        return if k <= 0
        f.call(k)
        each21(k - 1, f)
      end
      @point = CirclePoint.new(3, 4)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring21a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 30.
  def test_circle_game_22
    agrees("game 22", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring22a(n, z)
        return n if n <= 0

        r = 2
        s = z.x
        r += ring22b(n - 1, z)
        each22(n, ->(v1) { s = ((1) % 89); each22(v1 & 1, ->(y1) { r += ((n * z.y) % 89) }) })
        r %= 997
        s %= 997
        z.x = (z.x + 1) % 31
        r %= 997
        s %= 997
        s += s + z.y
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring22b(n, z)
        return z.y if n <= 0

        r = 1
        s = n
        r += ring22a(n - 1, CirclePoint.new(n, n))
        each22(n, ->(v2) { s = z.x + z.y; each22(v2 & 1, ->(y2) { r += y2 }) })
        r %= 997
        s %= 997
        each22(n, ->(v3) { r = 0 + n; z.y = (z.y + r) % 31 })
        r %= 997
        s %= 997
        each22(n, ->(v4) { r += s; z.y = (z.y + r) % 31; r += s + ring22b([v4, n].min - 1, CirclePoint.new(r % 13, s % 13)) })
        r %= 997
        s %= 997
        each22(n, ->(v5) { r += ring22b(n - 2, CirclePoint.new(n, v5)) - z.x })
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each22(k, f)
        return if k <= 0
        f.call(k)
        each22(k - 1, f)
      end
      @point = CirclePoint.new(-3, 4)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring22a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 31.
  def test_circle_game_23
    agrees("game 23", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring23a(n, z)
        return 4 if n <= 0

        r = 3
        s = n
        each23(n, ->(v1) { s += r + z.x })
        r %= 997
        s %= 997
        s += n + n
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def ring23b(n, z)
        return 5 if n <= 0

        r = 2
        s = z.y
        r += ring23a(n - 1, CirclePoint.new(z.x + 1, z.y))
        each23(2, ->(v2) { s = v2; s = v2 })
        r %= 997
        s %= 997
        each23(n, ->(v3) { r = ring23a(n - 1, CirclePoint.new(n, v3)) + n })
        r %= 997
        s %= 997
        s = [s, n].max
        r %= 997
        s %= 997
        r = [r, z.y - 3].max
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def each23(k, f)
        return if k <= 0
        f.call(k)
        each23(k - 1, f)
      end
      @point = CirclePoint.new(-2, 2)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring23a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 32.
  def test_circle_game_24
    agrees("game 24", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring24a(n, z)
        return 5 if n <= 0

        r = 4
        s = n
        r += ring24b(n - 1, CirclePoint.new(n, n + 2))
        each24(n, ->(v1) { r += z.x })
        r %= 997
        s %= 997
        s += z.y + 1
        r %= 997
        s %= 997
        r = [r, r + -2].max
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def ring24b(n, z)
        return n if n <= 0

        r = 0
        s = 3
        r += ring24a(n - 1, z)
        each24(n, ->(v2) { r = z.y + ring24a(n - 2, CirclePoint.new(n, v2)) })
        r %= 997
        s %= 997
        each24(2, ->(v3) { s += v3 - 0 })
        r %= 997
        s %= 997
        r += 1 - ring24a(n - 1, CirclePoint.new(r % 13, s % 13))
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def each24(k, f)
        return if k <= 0
        f.call(k)
        each24(k - 1, f)
      end
      @point = CirclePoint.new(3, 4)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring24a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 33.
  def test_circle_game_25
    agrees("game 25", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring25a(n, z)
        return n if n <= 0

        r = 0
        s = z
        r += ring25b(n - 1, r % 13)
        each25(n, ->(v1) { r += r + ring25a(n - 1, v1 + 2); r = ring25a(n - 2, -1) + s; each25(v1 & 1, ->(y1) { s += ring25b(n - 2, z) + z }) })
        r %= 997
        s %= 997
        if r.odd?
          n.times do |i1|
            s += ((-3 * ring25b(n - 2, i1 + 2)) % 89)
          end
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        each25(n, ->(v2) { r += z + s; s += r - v2 })
        r %= 997
        s %= 997
        r += ring25b(n - 2, r % 13) + z
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring25b(n, z)
        return z if n <= 0

        r = 5
        s = z
        each25(n, ->(v3) { r = v3 + z })
        r %= 997
        s %= 997
        each25(n, ->(v4) { r = v4 })
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each25(k, f)
        return if k <= 0
        f.call(k)
        each25(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring25a(k.clamp(0, 3), -3)) % 997
      end
    end
  end

  # Seed 35.
  def test_circle_game_26
    agrees("game 26", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring26a(n, z)
        return z if n <= 0

        r = 5
        s = 5
        r += ring26b(n - 2, z)
        each26(2, ->(v1) { s += s; each26(v1 & 1, ->(y1) { r += y1 }) })
        r %= 997
        s %= 997
        s = [s, r].max
        r %= 997
        s %= 997
        2.times do |i0|
          r += z - s
        end
        r %= 997
        s %= 997
        each26(n, ->(v2) { s += v2; r = s; r = [s, r].max })
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring26b(n, z)
        return 2 if n <= 0

        r = -1
        s = -1
        r += ring26a(n - 1, r % 13)
        each26(n, ->(v3) { r += ((s * z) % 89); each26(v3 & 1, ->(y3) { r += ((z * z) % 89) }) })
        r %= 997
        s %= 997
        r = [r, z + ring26a(n - 2, z)].max
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each26(k, f)
        return if k <= 0
        f.call(k)
        each26(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring26a(k.clamp(0, 3), 5)) % 997
      end
    end
  end

  # Seed 37.
  def test_circle_game_27
    agrees("game 27", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring27a(n, z)
        return n if n <= 0

        r = 0
        s = z.x
        r += ring27b(n - 1, z)
        each27(n, ->(v1) { s = s - r; each27(v1 & 1, ->(y1) { r += z.y + s }) })
        r %= 997
        s %= 997
        each27(n, ->(v2) { r += r })
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring27b(n, z)
        return z.y if n <= 0

        r = 4
        s = -3
        each27(n, ->(v3) { r += ring27a(n - 1, CirclePoint.new(r % 13, s % 13)) + n })
        r %= 997
        s %= 997
        r += z.y + ring27a(n - 2, CirclePoint.new(n, n + 2))
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def each27(k, f)
        return if k <= 0
        f.call(k)
        each27(k - 1, f)
      end
      @point = CirclePoint.new(4, 1)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring27a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 42.
  def test_circle_game_28
    agrees("game 28", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring28a(n, z)
        return 4 if n <= 0

        r = 3
        s = n
        r += ring28b(n - 1, CirclePoint.new(n, n + 2))
        each28(n, ->(v1) { s += 2 - s; s = ((s) % 89); z.y = (z.y + s) % 31 })
        r %= 997
        s %= 997
        each28(2, ->(v2) { s = z.x + n; z.y = (z.y + s) % 31 })
        r %= 997
        s %= 997
        if s > 2
          r = (s + z.x) % 97
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def ring28b(n, z)
        return 4 if n <= 0

        r = 5
        s = n
        r += ring28a(n - 1, CirclePoint.new(n, n + 2))
        each28(n, ->(v3) { r = s + r; r = s })
        r %= 997
        s %= 997
        2.times do |i0|
          s += i0 + n
        end
        r %= 997
        s %= 997
        each28(2, ->(v4) { r += n + v4; s += v4 })
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def each28(k, f)
        return if k <= 0
        f.call(k)
        each28(k - 1, f)
      end
      @point = CirclePoint.new(5, 1)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring28a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 43.
  def test_circle_game_29
    agrees("game 29", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring29a(n, z)
        return 2 if n <= 0

        r = 0
        s = n
        each29(n, ->(v1) { z.x = (z.x + 1) % 31; s = ring29b([v1, n].min - 1, CirclePoint.new(v1, n + 2)) + z.y })
        r %= 997
        s %= 997
        if n > 1
          s = (r + z.y) % 97
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        r += 2
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def ring29b(n, z)
        return n if n <= 0

        r = 1
        s = n
        each29(2, ->(v2) { s += ring29b(n - 1, CirclePoint.new(v2, n + 2)) + n; r += n + z.y; s = [s, z.y].max; each29(v2 & 1, ->(y2) { r += v2 + v2 }) })
        r %= 997
        s %= 997
        each29(n, ->(v3) { r = ((v3) % 89) })
        r %= 997
        s %= 997
        s = [s, r + ring29a(n - 2, z)].max
        r %= 997
        s %= 997
        r += n + ring29a(n - 2, z)
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def each29(k, f)
        return if k <= 0
        f.call(k)
        each29(k - 1, f)
      end
      @point = CirclePoint.new(0, -3)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring29a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 44.
  def test_circle_game_30
    agrees("game 30", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring30a(n, z)
        return 0 if n <= 0

        r = 0
        s = n
        r += ring30b(n - 2, CirclePoint.new(r % 13, s % 13))
        each30(n, ->(v1) { r += z.x; r = [r, r].max })
        r %= 997
        s %= 997
        r = [r, ((z.x * r) % 89)].max
        r %= 997
        s %= 997
        each30(2, ->(v2) { s += r; r += ((2 * n) % 89) })
        r %= 997
        s %= 997
        n.times do |i0|
          r += ((s) % 89)
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring30b(n, z)
        return n if n <= 0

        r = -2
        s = n
        each30(n, ->(v3) { s = r; z.y = (z.y + z.y) % 31; each30(v3 & 1, ->(y3) { s += v3 + ring30a(n - 2, z) }) })
        r %= 997
        s %= 997
        r = [r, ring30a(n - 2, z) + n].max
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def each30(k, f)
        return if k <= 0
        f.call(k)
        each30(k - 1, f)
      end
      @point = CirclePoint.new(2, -2)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring30a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 45.
  def test_circle_game_31
    agrees("game 31", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring31a(n, z)
        return 2 if n <= 0

        r = 5
        s = z.x
        r += ring31b(n - 1, z)
        each31(2, ->(v1) { z.y = (z.y + s) % 31; r = v1; r = [r, r].max })
        r %= 997
        s %= 997
        each31(2, ->(v2) { r += r - s; each31(v2 & 1, ->(y2) { r += n - z.x }) })
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def ring31b(n, z)
        return n if n <= 0

        r = 4
        s = 1
        r += ring31a(n - 1, CirclePoint.new(n, n))
        each31(2, ->(v3) { s = ((z.x * r) % 89); z.y = (z.y + r) % 31; s = ((s * ring31b(n - 1, CirclePoint.new(z.x + 1, z.y))) % 89); r = [s, -2].max })
        r %= 997
        s %= 997
        each31(n, ->(v4) { s += ((ring31a(n - 2, z) * n) % 89); s = v4 + z.x; s = [s, r].max })
        r %= 997
        s %= 997
        r = [r, ((n * z.x) % 89)].max
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def each31(k, f)
        return if k <= 0
        f.call(k)
        each31(k - 1, f)
      end
      @point = CirclePoint.new(-1, 2)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring31a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 55.
  def test_circle_game_32
    agrees("game 32", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring32a(n, z)
        return z if n <= 0

        r = -2
        s = 3
        r += ring32b(n - 2, n)
        each32(n, ->(v1) { s += z - v1; each32(v1 & 1, ->(y1) { r += z }) })
        r %= 997
        s %= 997
        s += z + -1
        r %= 997
        s %= 997
        each32(2, ->(v2) { r = r - v2 })
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring32b(n, z)
        return -1 if n <= 0

        r = 2
        s = 1
        r += ring32c(n - 1, n + 2)
        each32(2, ->(v3) { r += ((r * z) % 89); s += ((z * v3) % 89) })
        r %= 997
        s %= 997
        r += ((ring32c(n - 1, -1) * s) % 89)
        r %= 997
        s %= 997
        r = (s + z) % 97
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring32c(n, z)
        return 1 if n <= 0

        r = 3
        s = 3
        r += ring32a(n - 2, z + 1)
        each32(n, ->(v4) { r += z + ring32b([v4, n].min - 1, r % 13) })
        r %= 997
        s %= 997
        each32(n, ->(v5) { s += v5 + z; r += ((z) % 89); each32(v5 & 1, ->(y5) { s += z + y5 }) })
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def each32(k, f)
        return if k <= 0
        f.call(k)
        each32(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring32a(k.clamp(0, 3), -3)) % 997
      end
    end
  end

  # Seed 70.
  def test_circle_game_33
    agrees("game 33", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring33a(n, z)
        return -3 if n <= 0

        r = 2
        s = n
        r += ring33b(n - 1, r % 13)
        each33(2, ->(v1) { r = v1; each33(v1 & 1, ->(y1) { s += ((y1 * r) % 89) }) })
        r %= 997
        s %= 997
        s = (s + z) % 97
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring33b(n, z)
        return n if n <= 0

        r = 2
        s = z
        r += ring33c(n - 1, n + 2)
        each33(2, ->(v2) { r = z; each33(v2 & 1, ->(y2) { s += y2 }) })
        r %= 997
        s %= 997
        r = [r, s].max
        r %= 997
        s %= 997
        s = (s + z) % 97
        r %= 997
        s %= 997
        if s > 2
          r = [r, ring33a(n - 2, z) + z].max
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring33c(n, z)
        return 4 if n <= 0

        r = 3
        s = -2
        r += ring33a(n - 1, z)
        each33(n, ->(v3) { s = ring33a([v3, n].min - 1, r % 13) + s; r += v3 + z })
        r %= 997
        s %= 997
        s += r
        r %= 997
        s %= 997
        r = [r, 1 + -1].max
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def each33(k, f)
        return if k <= 0
        f.call(k)
        each33(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring33a(k.clamp(0, 3), 2)) % 997
      end
    end
  end

  # Seed 91.
  def test_circle_game_34
    agrees("game 34", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring34a(n, z)
        return n if n <= 0

        r = 1
        s = 2
        each34(n, ->(v1) { r += ring34b([v1, n].min - 1, z) + r; s = v1 - ring34b(n - 2, z); each34(v1 & 1, ->(y1) { s += v1 }) })
        r %= 997
        s %= 997
        2.times do |i0|
          r += z.x - i0
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring34b(n, z)
        return n if n <= 0

        r = -3
        s = -1
        each34(n, ->(v2) { s += z.y })
        r %= 997
        s %= 997
        r = [r, 3].max
        r %= 997
        s %= 997
        2.times do |i0|
          s += z.x
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring34c(n, z)
        return 2 if n <= 0

        r = -1
        s = n
        r += ring34a(n - 2, CirclePoint.new(n, n))
        each34(2, ->(v3) { z.x = (z.x + 1) % 31; s = r + ring34c(n - 1, z); s = ring34b([v3, n].min - 1, CirclePoint.new(r % 13, s % 13)) + z.x; each34(v3 & 1, ->(y3) { r += r }) })
        r %= 997
        s %= 997
        2.times do |i0|
          r += ring34a(n - 1, z) - z.x
        end
        r %= 997
        s %= 997
        r += 5
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each34(k, f)
        return if k <= 0
        f.call(k)
        each34(k - 1, f)
      end
      @point = CirclePoint.new(1, 2)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring34a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 96.
  def test_circle_game_35
    agrees("game 35", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring35a(n, z)
        return z if n <= 0

        r = -2
        s = n
        each35(n, ->(v1) { s += z + z; s += ((r) % 89) })
        r %= 997
        s %= 997
        if s > 2
          s += ring35b(n - 2, z + 1) + n
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        s = [s, z + ring35b(n - 1, z)].max
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring35b(n, z)
        return z if n <= 0

        r = 5
        s = z
        each35(n, ->(v2) { r += z + ring35b(n - 2, v2 + 2) })
        r %= 997
        s %= 997
        s += z + -1
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring35c(n, z)
        return -1 if n <= 0

        r = -2
        s = z
        each35(n, ->(v3) { s += s - n; each35(v3 & 1, ->(y3) { s += r }) })
        r %= 997
        s %= 997
        if r.odd?
          s = [s, z + n].max
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def each35(k, f)
        return if k <= 0
        f.call(k)
        each35(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring35a(k.clamp(0, 3), 5)) % 997
      end
    end
  end

  # Seed 98.
  def test_circle_game_36
    agrees("game 36", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring36a(n, z)
        return n if n <= 0

        r = -1
        s = z.x
        each36(n, ->(v1) { r += z.y + z.x; r = ring36a(n - 1, CirclePoint.new(v1, n + 2)) + s })
        r %= 997
        s %= 997
        if z.y.even?
          r = (s + z.y) % 97
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring36b(n, z)
        return n if n <= 0

        r = -1
        s = -2
        r += ring36c(n - 1, CirclePoint.new(z.x + 1, z.y))
        each36(n, ->(v2) { s += s - v2; r = [r, v2].max })
        r %= 997
        s %= 997
        r += ((z.y * z.y) % 89)
        r %= 997
        s %= 997
        s += ring36a(n - 2, CirclePoint.new(r % 13, s % 13)) + n
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def ring36c(n, z)
        return z.y if n <= 0

        r = 5
        s = z.y
        r += ring36a(n - 2, CirclePoint.new(r % 13, s % 13))
        each36(n, ->(v3) { r = v3 + s; s = ((s) % 89) })
        r %= 997
        s %= 997
        2.times do |i0|
          s += ring36a(n - 2, z) - i0
        end
        r %= 997
        s %= 997
        s += z.x
        r %= 997
        s %= 997
        ((r * 3) + s + z.x) % 97
      end
      def each36(k, f)
        return if k <= 0
        f.call(k)
        each36(k - 1, f)
      end
      @point = CirclePoint.new(5, 0)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring36a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 106.
  def test_circle_game_37
    agrees("game 37", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring37a(n, z)
        return 1 if n <= 0

        r = 0
        s = z
        each37(2, ->(v1) { s += n + z; r = [s, s].max })
        r %= 997
        s %= 997
        r += 1 - z
        r %= 997
        s %= 997
        r = (s + z) % 97
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring37b(n, z)
        return z if n <= 0

        r = 2
        s = z
        r += ring37c(n - 1, z + 1)
        each37(n, ->(v2) { s = s; r += v2 + z })
        r %= 997
        s %= 997
        each37(n, ->(v3) { r += ring37c([v3, n].min - 1, z + 1) + s; r = ((s * ring37c([v3, n].min - 1, v3 + 2)) % 89) })
        r %= 997
        s %= 997
        each37(2, ->(v4) { r = ring37c(n - 1, -2) + r })
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring37c(n, z)
        return z if n <= 0

        r = 3
        s = n
        r += ring37a(n - 1, r % 13)
        each37(n, ->(v5) { s += v5; each37(v5 & 1, ->(y5) { s += z - z }) })
        r %= 997
        s %= 997
        if z.even?
          s += ring37a(n - 1, r % 13) + n
          r %= 997
          s %= 997
        end
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each37(k, f)
        return if k <= 0
        f.call(k)
        each37(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring37a(k.clamp(0, 3), 1)) % 997
      end
    end
  end

  # Seed 114.
  def test_circle_game_38
    agrees("game 38", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring38a(n, z)
        return -1 if n <= 0

        r = 0
        s = 5
        each38(n, ->(v1) { r += v1 })
        r %= 997
        s %= 997
        r += z + ring38c(n - 1, n)
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring38b(n, z)
        return 4 if n <= 0

        r = -2
        s = 0
        r += ring38c(n - 1, z + 1)
        each38(n, ->(v2) { r = s - v2; each38(v2 & 1, ->(y2) { s += z }) })
        r %= 997
        s %= 997
        n.times do |i0|
          r += i0 - ring38c(n - 1, -1)
        end
        r %= 997
        s %= 997
        each38(n, ->(v3) { s += -1 + ring38c(n - 2, z) })
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def ring38c(n, z)
        return -3 if n <= 0

        r = -3
        s = n
        each38(n, ->(v4) { r = ((s * ring38a([v4, n].min - 1, v4 + 2)) % 89) })
        r %= 997
        s %= 997
        n.times do |i0|
          s += ((s) % 89)
        end
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def each38(k, f)
        return if k <= 0
        f.call(k)
        each38(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring38a(k.clamp(0, 3), 2)) % 997
      end
    end
  end

  # Seed 119.
  def test_circle_game_39
    agrees("game 39", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring39a(n, z)
        return 3 if n <= 0

        r = 3
        s = n
        r += ring39b(n - 2, CirclePoint.new(n, n))
        each39(n, ->(v1) { s = v1 + z.y })
        r %= 997
        s %= 997
        z.x = (z.x + 1) % 31
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def ring39b(n, z)
        return -1 if n <= 0

        r = -2
        s = 4
        each39(2, ->(v2) { r += s })
        r %= 997
        s %= 997
        each39(n, ->(v3) { r += n; r = [r, n].max })
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def ring39c(n, z)
        return n if n <= 0

        r = -2
        s = 2
        each39(n, ->(v4) { s = z.x; s = [s, v4].max; each39(v4 & 1, ->(y4) { s += v4 }) })
        r %= 997
        s %= 997
        r = [r, z.x + -2].max
        r %= 997
        s %= 997
        s = (r + z.x) % 97
        r %= 997
        s %= 997
        ((r * 3) + s + z.y) % 97
      end
      def each39(k, f)
        return if k <= 0
        f.call(k)
        each39(k - 1, f)
      end
      @point = CirclePoint.new(0, 4)
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring39a(k.clamp(0, 3), @point)) % 997
      end
    end
  end

  # Seed 122.
  def test_circle_game_40
    agrees("game 40", reads: %i[a k], passes: 4, rooms: { CirclePoint => 100 }) do
      def ring40a(n, z)
        return -3 if n <= 0

        r = -1
        s = n
        r += ring40b(n - 1, n + 2)
        each40(n, ->(v1) { s += v1 + v1 })
        r %= 997
        s %= 997
        r = [r, z].max
        r %= 997
        s %= 997
        each40(n, ->(v2) { s += -1 + 1; r = [r, n].max; each40(v2 & 1, ->(y2) { s += ((3 * v2) % 89) }) })
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring40b(n, z)
        return n if n <= 0

        r = 0
        s = n
        each40(2, ->(v3) { r = ring40a([v3, n].min - 1, r % 13) - 2 })
        r %= 997
        s %= 997
        r += s + n
        r %= 997
        s %= 997
        r += ring40c(n - 1, r % 13) + z
        r %= 997
        s %= 997
        r += n
        r %= 997
        s %= 997
        ((r * 3) + s + z) % 97
      end
      def ring40c(n, z)
        return z if n <= 0

        r = -1
        s = z
        r += ring40a(n - 1, n + 2)
        each40(n, ->(v4) { r += n + v4 })
        r %= 997
        s %= 997
        r += s
        r %= 997
        s %= 997
        r += n + 2
        r %= 997
        s %= 997
        ((r * 3) + s) % 97
      end
      def each40(k, f)
        return if k <= 0
        f.call(k)
        each40(k - 1, f)
      end
      a = k = 0
      game_loop do
        k += 1
        a = ((a * 3) + ring40a(k.clamp(0, 3), 4)) % 997
      end
    end
  end
end
