# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A foe a game aims at, or at nothing.
class OperatorFoe
  def initialize(x) = @x = x
  attr_accessor :x

  def move(by) = @x += by
  def far? = @x > 12
  def near(limit) = @x < limit ? @x : nil
  def spread(by, more = 1) = @x + (by * more)
end

# A guard that counts how often its fields are asked for and given, and holds what may be nil.
class OperatorGuard
  def initialize
    @asked = 0
    @given = 0
    @level = nil
    @lit = nil
    @mode = nil
    @mark = nil
  end

  attr_accessor :level, :lit, :mode
  attr_reader :asked, :given

  def mark
    @asked += 1
    @mark
  end

  def mark=(value)
    @given += 1
    @mark = value.nil? ? nil : value + 1
  end

  def keep(step) = @level ||= step * 2
  def drop = @level = nil
  def either(one, other) = one || other || 7
  def both(one, other) = one && other && one + other
  def width(size)
    size ||= 4
    size * 2
  end
end

# A point whose members the game gives nil.
OperatorPoint = Struct.new(:x, :lit)

# A part whose `||=` is the game's only write of a field, and one read beside it.
class OperatorMaker
  def initialize = @steps = 0
  def step = @steps += 1
  def best = @best ||= @steps + 100
  def best_now = @best
  def shown = @shown ||= @steps > 2
end

# Methods that leave from inside an operator, and take what may be nil with a default.
class OperatorLeaver
  def one(n)
    return n || 5 if n

    x = n || (return 8)
    x + 1
  end

  def two(n) = n && (return 3 if n > 5; n)

  def three(n, k)
    n ||= (return 2 if k == 5; k)
    n
  end

  def opt(n = nil, m = n || 4) = (n || 1) + m
end

# A foe with a `!` of its own.
class OperatorNot
  def initialize(x) = @x = x
  attr_accessor :x

  def ! = @x > 3
end

# A part that makes a buffer the first time it runs.
class OperatorPlanner
  def tick(k)
    plan(k) unless @planned
    @buffer.move(1)
    @buffer.x
  end

  def plan(k)
    @planned = true
    @buffer = OperatorFoe.new(k)
  end
end

# The operators that choose by nil and false, on values that may be either, held to Ruby's own answers.
# Each case carries every pass's answer in its numbers.
class TestNilOperators < Minitest::Test
  include RubyAnswers

  # --- a || b and a && b kept for what they give ---

  # A block kept in a local and handed to a safe call runs where the receiver is there, not on nil.
  def test_a_block_handed_to_a_safe_call_runs_only_on_a_receiver_that_is_there
    agrees("xs&.each(&add)", reads: %i[m], passes: 6, on: COMPILER) do
      m = 0
      xs = [10, 20]
      add = proc { |item| m += item }
      game_loop do
        m += 1
        xs = nil if m > 3
        xs&.each(&add)
      end
    end
  end

  def test_a_value_or_another
    agrees("m = n || k; m = n && n + 1", reads: %i[m o p], passes: 8, on: COMPILER) do
      n = nil
      p2 = nil
      k = 0
      m = o = p = 0
      game_loop do
        k += 1
        n = k * 3 if k == 2
        n = nil if k == 5
        p2 = k if k.even?
        p2 = nil if k == 6
        m = (m * 3) % 10_007
        m += n || k
        m += n || 5
        m += 7 + (n || p2 || 1)
        x = n && (n + 1)
        m += x ? x : 100
        m += (n && p2) || 9
        y = n || p2
        m += y.nil? ? 50 : y
        o = (o * 3 + (n || (p2 && k) || 4)) % 10_007
        z = p2 && n && (p2 * n)
        p = (p * 5 + (z || -1)) % 10_007
      end
    end
  end

  def test_the_right_side_runs_only_where_ruby_runs_it
    agrees("n || (r += 1)", reads: %i[m r w], passes: 8, on: COMPILER) do
      n = nil
      k = 0
      m = r = w = 0
      game_loop do
        k += 1
        n = k.odd? ? nil : k
        m = (m * 3) % 10_007
        m += n || (r += 1)
        x = n && (r += 10)
        m += x || 3
        h = 1
        y = n || (h = 5)
        m += (y * 2) + h
        z = n && (h = 8) && nil
        m += z.nil? ? h : 77
        w = (w * 7 + r) % 10_007
        i = 0
        while i < 4
          i += 1
          v = n || (next if i == 2; i)
          t = n && (break if i == 3; i)
          m += (v || 2) + (t || 1)
        end
        m += 1
        q = n || (next)
        m += q
      end
    end
  end

  def test_true_false_and_nil_joined
    agrees("f || flag, f && flag, flag || nil", reads: %i[m], passes: 10, on: COMPILER) do
      f = nil
      n = nil
      flag = false
      k = 0
      m = 0
      game_loop do
        k += 1
        f = k % 3 == 0 ? nil : k % 3 == 1
        flag = k > 5
        n = k.even? ? k : nil
        m = (m * 3) % 100_003
        a = f || flag
        m += a ? 1 : (a.nil? ? 2 : 3)
        b = f && flag
        m += b ? 10 : (b.nil? ? 20 : 30)
        c = flag || nil
        m += c ? 100 : (c.nil? ? 200 : 300)
        d = flag && nil
        m += d.nil? ? 1 : 2
        e = flag || f
        m += e ? 1 : (e.nil? ? 2 : 3)
        g = flag && f
        m += g ? 10 : (g.nil? ? 20 : 30)
        h = n && flag
        m += h ? 100 : (h.nil? ? 200 : 300)
        i = n && n > 4
        m += i ? 1 : (i.nil? ? 2 : 3)
        j = n && f && flag
        m += j ? 10 : (j.nil? ? 20 : 30)
        l = n.nil? || n > 4
        m += l ? 1 : 2
        o = (f || nil) && (flag || f)
        m += o ? 10 : (o.nil? ? 20 : 30)
        p = n && true
        m += p ? 10 : (p.nil? ? 20 : 30)
        q = flag || true
        m += q ? 10 : 20
        r = f && false
        m += r.nil? ? 10 : 20
        s = !(n || f) && flag
        m += s ? 10 : 20
      end
    end
  end

  # The left of `||` gives a number or false, which the whole never gives.
  def test_a_test_then_a_value_or_another
    agrees("flag && n || 5; (flag || f) && k ...", reads: %i[m], passes: 10, on: COMPILER) do
      f = nil
      n = nil
      flag = false
      k = 0
      m = 0
      game_loop do
        k += 1
        f = k % 3 == 0 ? nil : k % 3 == 1
        flag = k > 4
        n = k.even? ? k : nil
        m = (m * 3) % 100_003
        m += (flag && n) || 5
        m += (flag && k) || 6
        m += flag && f && k || n || 8
        a = (n || f) && flag
        m += a ? 1 : (a.nil? ? 2 : 3)
        b = (n || k) && flag
        m += b ? 1 : (b.nil? ? 2 : 3)
        c = (f && k) && flag
        m += c ? 10 : (c.nil? ? 20 : 30)
        d = (flag && n) && (k > 3)
        m += d ? 10 : (d.nil? ? 20 : 30)
        st = (flag && :run) || (f && :jump) || :idle
        m += st == :run ? 100 : (st == :jump ? 200 : 300)
      end
    end
  end

  def test_symbols_fractions_and_objects_or_others
    agrees("st || :idle; f || 0.5; @a || @b", reads: %i[m], passes: 8, on: COMPILER) do
      st = nil
      f = nil
      @a = nil
      @b = OperatorFoe.new(3)
      @c = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        st = k.odd? ? nil : :run
        f = k % 3 == 0 ? nil : 2.5
        @a = OperatorFoe.new(k * 10) if k == 2 || k == 6
        @a = nil if k == 4
        @c = @b if k == 5
        m = (m * 3) % 100_003
        m += 1 if (st || :idle) == :idle
        m += 10 if (f || 0.5) > 1.0
        foe = @a || @b
        foe.move(1)
        m += foe.x
        other = @a || @c
        m += other ? other.x : 500
        both = @a && @c
        m += both ? both.x : 700
        m += (@c || OperatorFoe.new(k)).x
        x = @a && @a.x
        m += x || 2
        far = @a && @a.far?
        m += far ? 1 : (far.nil? ? 2 : 3)
      end
    end
  end

  def test_a_chain_given_to_methods_and_given_by_them
    agrees("guard.either(n, p) and guard.width(n)", reads: %i[m], passes: 8, on: COMPILER) do
      guard = OperatorGuard.new
      n = nil
      p = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        n = k.odd? ? nil : k
        p = k > 3 ? k * 2 : nil
        m = (m * 3) % 100_003
        m += guard.either(n, p)
        x = guard.both(n, p)
        m += x ? x : 5
        m += guard.width(n)
        m += guard.width(n || p)
        m += [n || 1, p || 2].max
      end
    end
  end

  # --- ||= and &&= ---

  def test_or_write_and_and_write_of_a_local_of_setup
    agrees("n ||= k; n &&= n + 1", reads: %i[m r], passes: 10, on: COMPILER) do
      n = nil
      f = nil
      st = nil
      k = 0
      m = r = 0
      game_loop do
        k += 1
        m = (m * 3) % 100_003
        n ||= (r += 1) + k
        m += n
        n &&= n + 1
        m += n || 50
        n = nil if k % 3 == 0
        n &&= (r += 1) * 2
        m += n ? n : 60
        f ||= k > 2
        m += f ? 1 : 2
        f &&= k.odd?
        m += f ? 1 : 2
        f = nil if k == 5
        f &&= true
        m += f.nil? ? 100 : 200
        st ||= :idle
        m += 5 if st == :idle
        st &&= k > 4 ? :run : nil
        m += 7 if st.nil?
        x = (n ||= 9)
        m += x * 2
        y = (f ||= false)
        m += y ? 1 : 2
        z = (n &&= k.even? ? nil : 4)
        m += z ? z : 11
      end
    end
  end

  def test_or_write_of_locals_of_the_pass_and_parameters
    agrees("x ||= k", reads: %i[m], passes: 8, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 100_003
        x = k if k.odd?
        x ||= 40
        m += x
        fresh ||= k + 1
        m += fresh
        y = nil
        y = 5 if k > 3
        y &&= y + k
        m += y || 70
        if k > 2
          w ||= 9
          m += w
        end
        m += w ? w : 3
        i = 0
        while i < 3
          i += 1
          t ||= i + k
          v = i if i == 2
          v &&= v + 1
          m += t + (v || 20)
        end
        m += t
        2.times do |j|
          u ||= j + 1
          u = nil if k == 3
          m += u || 13
        end
        (k % 4).times do |j|
          u ||= j + 1
          u = nil if j == 1
          m += u || 13
        end
      end
    end
  end

  def test_or_write_of_instance_variables
    agrees("@n ||= k, read and given nil elsewhere", reads: %i[m], passes: 10, on: COMPILER) do
      @n = nil
      @lit = false
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 100_003
        @n ||= k * 2
        m += @n
        @n = nil if k % 3 == 0
        m += @n ? @n : 5
        @n &&= @n + 1
        m += @n || 6
        @lit ||= k > 3
        m += @lit ? 1 : 2
        @lit &&= k.even?
        m += @lit ? 10 : 20
        @late = k if k == 6
        @late ||= 3
        m += @late
      end
    end
  end

  # The only line that sets a field, met before the lines that read it or give it nil.
  def test_a_make_once_of_a_field_other_lines_use
    agrees("@n ||= k; @n = nil if k == 3; m += @n", reads: %i[m b], passes: 8, on: COMPILER) do
      maker = OperatorMaker.new
      k = 0
      m = b = 0
      game_loop do
        k += 1
        maker.step
        m = (m * 3) % 100_003
        m += (@n ||= k + 10)
        @n = nil if k == 3
        m += (@o ||= k * 2)
        m += @o if k > 1
        m += (@flag ||= k > 2) ? 1 : 2
        m += (@late ||= (k if k > 4)) || 30
        b = (b * 3 + (maker.best_now || 1)) % 100_003
        m += maker.best
        b += maker.shown ? 5 : 6
        @foe ||= OperatorFoe.new(k)
        @foe.move(1)
        m += @foe.x
        @foe = nil if k == 4
        @two ||= k
        @two ||= k + 5
        m += @two
      end
    end
  end

  def test_or_write_of_an_object_and_its_fields
    agrees("@foe ||= OperatorFoe.new(k); @foe.x ||= ...", reads: %i[m], passes: 10, on: COMPILER) do
      @foe = nil
      @other = OperatorFoe.new(50)
      guard = OperatorGuard.new
      point = OperatorPoint.new(nil, nil)
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 100_003
        @foe ||= OperatorFoe.new(k)
        @foe.move(2)
        m += @foe.x
        @foe = nil if k % 4 == 0
        @foe &&= @other
        m += @foe ? @foe.x : 9
        guard.level ||= k
        m += guard.level
        guard.level &&= guard.level + 1
        m += guard.level
        guard.drop if k.even?
        m += guard.keep(k)
        guard.lit ||= k > 4
        m += guard.lit ? 1 : 2
        guard.mode ||= :calm
        m += 3 if guard.mode == :calm
        guard.mode = nil if k == 5
        point.x ||= k
        m += point.x
        point.x = nil if k.odd?
        point.lit &&= k > 2
        m += point.lit.nil? ? 5 : 6
        point.lit = true if k == 3
        x = (guard.level ||= 8)
        m += x
      end
    end
  end

  # The receiver once, the reader once, and the writer only where it writes; what it gives is what was
  # given, whatever the writer keeps.
  def test_or_write_through_methods_of_the_game_s_own
    agrees("guard.mark ||= k", reads: %i[m a g r], passes: 8, on: COMPILER) do
      guard = OperatorGuard.new
      one = OperatorGuard.new
      k = 0
      m = a = g = r = 0
      game_loop do
        k += 1
        m = (m * 3) % 100_003
        x = (guard.mark ||= k)
        m += x
        guard.mark &&= k > 3 ? nil : k + 1
        m += guard.mark || 5
        (r += 1; one).mark ||= k * 2
        m += one.mark
        a = (a * 5 + guard.asked + one.asked) % 10_007
        g = (g * 5 + guard.given + one.given) % 10_007
      end
    end
  end

  def test_or_write_of_flags_of_an_object_in_a_room
    agrees("@lamp.lit ||= k > 3", reads: %i[m], passes: 8, on: COMPILER) do
      @lamp = OperatorPoint.new(1, false)
      @lamp2 = OperatorPoint.new(1, true)
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 100_003
        @lamp = OperatorPoint.new(k, k.even?) if k % 3 == 0
        @lamp.lit ||= k > 4
        m += @lamp.lit ? 1 : 2
        @lamp.lit &&= k != 6
        m += @lamp.lit ? 10 : 20
        @lamp.x ||= 4
        @lamp, @lamp2 = @lamp2, @lamp
      end
    end
  end

  # --- &. ---

  def test_safe_calls_on_an_object_or_nil
    agrees("@foe&.x; @foe&.move(r += 1); @foe&.x = k", reads: %i[m r], passes: 10, on: COMPILER) do
      @foe = nil
      @two = nil
      k = 0
      m = r = 0
      game_loop do
        k += 1
        m = (m * 3) % 100_003
        @foe = OperatorFoe.new(k) if k % 4 == 2
        @foe = nil if k % 4 == 0
        @two = @foe if k.odd?
        @foe&.move(r += 1)
        m += @foe&.x || 100
        m += 1 if @foe&.far?
        m += 2 unless @foe&.far?
        m += 4 if @foe&.x == 12
        m += 8 if !@foe&.far?
        x = @foe&.x
        m += x ? x : 5
        y = @foe&.near(9)
        m += y || 6
        z = (@foe&.x = r * 2)
        m += z || 7
        z = (@foe&.x += 3)
        m += z || 8
        @foe&.x -= (r += 1)
        @foe&.x ||= (r += 100)
        w = (@two&.x &&= k)
        m += w || 9
        m += @two&.spread(k, @foe&.x || 2) || 11
        m += 16 if @foe&.far? && @two&.x == k
        m += @foe&.x.nil? ? 1 : 2
        m += 3 if @foe&.nil?.nil?
        nothing = @foe&.x&.nil?
        m += nothing.nil? ? 1 : 2
      end
    end
  end

  def test_safe_calls_one_after_another_and_with_blocks
    agrees("foe&.near(9)&.even?; n&.times { }", reads: %i[m], passes: 10, on: COMPILER) do
      @foe = OperatorFoe.new(5)
      n = nil
      f = nil
      st = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 100_003
        @foe = k % 4 == 0 ? nil : OperatorFoe.new(k + 3)
        n = k.even? ? k % 5 : nil
        f = k % 3 == 0 ? nil : k % 3 == 1
        st = k.odd? ? :run : nil
        a = @foe&.near(9)&.even?
        m += a ? 1 : (a.nil? ? 2 : 3)
        m += 20 if @foe&.near(9)&.positive?
        b = @foe&.near(9)&.+(k)
        m += b || 4
        n&.times { |i| m += i }
        c = n&.times { |i| break if i == 2 }
        m += c || 40
        d = n&.clamp(1, 3)
        m += d || 50
        e = st&.==(:run)
        m += e ? 1 : (e.nil? ? 2 : 3)
        g = f&.!
        m += g ? 10 : (g.nil? ? 20 : 30)
        @foe&.move(n&.abs || 2)
        m += @foe&.x || 8
      end
    end
  end

  # --- what is known after ---

  # A place that Ruby proves is not nil is the plain value: a verb takes it, where one that may be nil is
  # refused.
  def test_a_place_is_known_not_to_be_nil_after_it_is_given_one
    agrees("n ||= k; draw_number(n, 0, 0)", reads: %i[m], passes: 6, on: COMPILER) do
      n = nil
      @f = nil
      guard = OperatorGuard.new
      k = 0
      m = 0
      game_loop do
        k += 1
        n ||= k
        draw_number(n, 0, 0, :white)
        m += n
        n = nil if k == 3
        n = n || k
        draw_number(n, 0, 0, :white)
        n = nil if k == 4
        n = 5 if n.nil?
        draw_number(n, 0, 0, :white)
        n = nil if k == 5
        if n
          n += 1
        else
          n = 2
        end
        draw_number(n, 0, 0, :white)
        @f ||= k
        draw_number(@f, 0, 0, :white)
        @f = nil if k == 2
        guard.level ||= 3
        draw_number(guard.level, 0, 0, :white)
        guard.drop if k == 4
        x = n if k > 2
        x ||= 4
        draw_number(x, 0, 0, :white)
        m += x
        draw_number(n || 3, 0, 0, :white)
        n = nil
      end
    end
  end

  def test_what_is_known_is_not_known_where_a_path_skips_it
    agrees("(n ||= k) if flag", reads: %i[m], passes: 8, on: COMPILER) do
      n = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 10_007
        n ||= k if k.even?
        m += n ? n : 5
        n = nil if k == 4
        i = 0
        while i < 3
          i += 1
          n = nil if i == 2 && k == 6
          next if i == 2
          n ||= 9
          m += n
        end
        m += n ? 1 : 2
        n = nil if k == 5
        if k > 3
          n = 3
        else
          n ||= 8
        end
        m += n
        n = nil
      end
    end
  end

  def test_operators_where_a_routine_or_a_block_sets_the_place
    agrees("n ||= k; call :go, which gives n nil", reads: %i[m], passes: 9, on: COMPILER) do
      n = nil
      k = 0
      m = 0
      func(:go) { n = nil if k == 2 }
      game_loop do
        k += 1
        m = (m * 3) % 10_007
        n ||= k
        call :go
        m += n || 100
        n ||= 5
        m += n
        every(3) { n = nil }
        m += n || 60
        every(2) do
          n ||= 7
          m += n
        end
        n &&= n + 1
        m += n || 50
      end
    end
  end

  def test_operators_in_loops
    agrees("n ||= i in loops, and in their tests", reads: %i[m], passes: 6, on: COMPILER) do
      n = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 10_007
        3.times do |i|
          n ||= i + k
          n = nil if i == 1
          m += n || 9
        end
        i = 0
        until i > 3
          i += 1
          n &&= i == 2 ? nil : n + 1
          m += n || 8
        end
        while (n ||= 0) < 4
          n += 1
          m += n
        end
        for j in 0..2 do # rubocop:disable Style/For -- the spelling under test
          z ||= j
          z = nil if j == k
        end
        m += z || 30
        (n || 2).times { |q| m += q }
        m += 1 until m > 5 || n
        n = nil if k.odd?
      end
    end
  end

  # Where both sides of `||` show a place is not nil, the lines under the test take its number;
  # a place only one side shows may still be nil under it, and stops the game in Ruby's words.
  def test_a_place_both_sides_of_or_show_is_not_nil_is_a_number_under_the_test
    agrees("either of two numbers asked of one item", reads: %i[at total], passes: 8) do
      cells = [1, 2, 3, 4, 5, nil]
      way_of = [7, 6, 5, 4, 3, 2]
      at = total = 0
      game_loop do
        at += 1
        piece = cells[at % 6]
        total += way_of[piece] if piece == 1 || piece == 2 || piece == 4
        cells[0] = at
      end
    end
  end

  def test_a_place_one_side_of_or_shows_is_not_nil_may_still_be_nil
    stops("either of two places asked", /no implicit conversion from nil/, passes: 8, on: COMPILER) do
      cells = [1, 2, 3, 4, 5, nil]
      way_of = [7, 6, 5, 4, 3, 2]
      at = total = 0
      game_loop do
        at += 1
        piece = cells[at % 6]
        total += way_of[piece] if piece == 2 || at > 4
        cells[1] = at
      end
    end
  end

  def test_leaving_from_inside_an_operator
    agrees("x = n || (return 8)", reads: %i[m], passes: 8, on: COMPILER) do
      part = OperatorLeaver.new
      n = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 10_007
        n = k.even? ? k : nil
        m += part.one(n)
        m += part.two(n) || 4
        m += part.three(n, k)
        m += part.opt(n) + part.opt(n, 2) + part.opt
        m += (@late ||= k > 6 ? (next) : 4)
      end
    end
  end

  def test_operators_inside_operators
    agrees("a ||= (b ||= ...); y = (n = nil) || k", reads: %i[m r], passes: 9, on: COMPILER) do
      a = nil
      b = nil
      n = nil
      k = 0
      m = r = 0
      game_loop do
        k += 1
        m = (m * 3) % 10_007
        a ||= (b ||= (r += 1; k.even? ? k : nil))
        m += (a || 5) + (b || 7)
        y = (n = nil) || k
        n = 4
        z = n && (n = nil; k)
        m += y + z
        m += n || 70
        p, q = a || 1, (b && b + 1)
        m += p + (q || 2)
        p, a = (a ||= 4), (k % 3 == 0 ? nil : a)
        m += p
        n = (n || 1) + 1
        n = n && n * 2
        m += n
        m += case (a || 3) when 3 then 1 else 2 end
        b = nil if k % 4 == 0
      end
    end
  end

  def test_a_part_made_the_first_time_a_flag_is_not_set
    agrees("plan(k) unless @planned", reads: %i[m], passes: 5, on: COMPILER) do
      planner = OperatorPlanner.new
      k = 2
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 10_007
        m += planner.tick(k)
      end
    end
  end

  def test_a_call_on_a_chain_that_gives_nil_stops_with_rubys_words
    stops("(n && k) + 1", /undefined method '\+' for nil \(NoMethodError\)/, passes: 4, on: COMPILER) do
      n = 1
      k = 0
      m = 0
      game_loop do
        k += 1
        n = nil if k == 3
        m += (n && k) + 1
      end
    end
    stops("@foe&.near(9).even?", /undefined method 'even\?' for nil \(NoMethodError\)/, passes: 4, on: COMPILER) do
      @foe = OperatorFoe.new(1)
      k = 0
      m = 0
      game_loop do
        k += 1
        @foe = nil if k == 3
        m += 1 if @foe&.near(9).even?
      end
    end
  end

  # Reads a row that it changes, sometimes past its end.
  class RowAsker
    attr_reader :found

    def initialize
      @row = [3, 1, 4, 2]
      @turn = 0
      @found = 0
    end

    def high?(place)
      held = @row[place]
      held && held > @turn
    end

    def next_high?(place) = high?(@row[place])

    def raised(place)
      held = @row[place]
      held &&= held + 10
      held || 100
    end

    def step
      @row[3] = @turn
      @found += 10 if 3.times { |_round| } && high?(@turn)
      @found += 1000 if @turn < 9 && next_high?(@turn % 4)
      @found += raised(@turn)
      @turn = (@turn + 1) % 6
    end
  end

  def test_what_and_gives_of_a_read_past_the_end_of_an_array
    agrees("held && held > turn, held &&= held + 10", reads: %i[found], passes: 14, on: COMPILER) do
      asker = RowAsker.new
      found = 0
      game_loop do
        asker.step
        found = asker.found
      end
    end
  end

  # --- what is refused ---

  def test_not_of_a_chain_that_gives_an_object_with_its_own_not_is_refused
    refused("!(flag && foe)", /`!` of a chain that gives an object with its own `!`/, on: :compiled) do
      foe = OperatorNot.new(2)
      flag = false
      m = 0
      game_loop do
        foe.x += 1
        flag = !flag
        m += 1 if !(flag && foe)
      end
    end
  end

  def test_a_number_or_nil_beside_a_flag_in_one_answer
    agrees("n || false kept", reads: %i[m], passes: 6, on: COMPILER) do
      n = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        n = k if k == 3
        x = n || (k > 2)
        m += 1 if x
      end
    end
    agrees("flag && k kept", reads: %i[m], passes: 5, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        x = k > 2 && k
        m += 1 if x
      end
    end
    agrees("n ||= :idle on a number", reads: %i[k idles numbers], passes: 6, on: COMPILER) do
      n = 3
      k = idles = numbers = 0
      game_loop do
        k += 1
        n = nil if k == 3
        n = 4 if k == 5
        n ||= :idle
        idles += 1 if n == :idle
        numbers += n if n.is_a?(Integer)
      end
    end
  end

  private def answer_parts = [*super, "OperatorFoe", "OperatorGuard", "OperatorPoint", "OperatorMaker", "OperatorLeaver", "OperatorNot", "OperatorPlanner"]
end
