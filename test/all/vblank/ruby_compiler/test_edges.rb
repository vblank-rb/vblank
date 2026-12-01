# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part for the programs about calls, blocks and constants.
class EdgeLineP
  def initialize(n) = @n = n
  attr_accessor :n
  def peek; @n + 1; end
  def peek_if(v); if v > 2 then @n + 1 else @n - 1 end; end
  def peek_st(v) = v > 2 ? :a : :b
  def both(a, b) = a + b
  def kw(a:) = a
end

# A value for the programs about calls, blocks and constants.
EdgeLinePt = Struct.new(:x, :y)

# A module for the programs about calls, blocks and constants.
module EdgeLineMod
  ARR = [3, 1, 4]
  PART = EdgeLineP.new(5)
  class Inner; def initialize = @z = 1; attr_accessor :z; end
end

# A part for the programs about tests.
class EdgeTestP
  def initialize(n) = @n = n
  attr_accessor :n
  def ==(o) = o.is_a?(EdgeTestP) && o.n == n
end

# A value for the programs about tests.
EdgeTestPt = Struct.new(:x, :y)

# A part for the programs about branches.
class EdgeBranchP
  def initialize(n) = @n = n
  attr_accessor :n
  def ends(v)
    x = if v > 2 then (loop { v += 1; return v if v > 9 }) else 3 end
    x + 1
  end
  def guard(v)
    return 5 if v > 4
    v > 2 ? 3 : (loop { v += 1; return v if v > 2 })
  end
  def guard2(v)
    v > 4 && (return 5)
    loop { v += 1; return v if v > 2 }
  end
  def guard3(v)
    x = (return 5 if v > 4; loop { v += 1; return v if v > 2 })
    x
  end
end

# A part for the programs about objects made as the game plays.
class EdgeMadeP
  def initialize(n) = @n = n
  attr_accessor :n
  def go(a, b = 2) = @n + a + b
  def none = 4
  def unless_answer(v)
    unless v > 2 then @n + 1 else @n + 2 end
  end
  def empty; end
  def uses_empty(v) = v > 2 ? (return 4) : empty
  def ret_top(v)
    return v + 1
  end
  def secret = 5
  private :secret
  def guarded = 6
  protected :guarded
  def ask(other) = other.guarded + self.secret
end

# A part for the programs about objects made as the game plays.
class EdgeMadeNoInit; attr_accessor :a; end

# A part for the programs about objects made as the game plays.
class EdgeMadeRank; include Comparable; def initialize(n) = @n = n; attr_accessor :n; def <=>(o) = o.is_a?(EdgeMadeRank) ? n <=> o.n : nil; end

# A value for the programs about objects made as the game plays.
EdgeMadePt = Struct.new(:x, :y)

# A value for the programs about objects made as the game plays.
EdgeMadeKpt = Struct.new(:x, :y, keyword_init: true)

# A value for the programs about objects made as the game plays.
EdgeMadeDt = Data.define(:x, :y)

# A part for the programs about one of several objects.
class EdgeChosenA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
  def label = :a
  def game(g) = g
  def maybe = @n > 3 ? @n : nil
end

# A part for the programs about one of several objects.
class EdgeChosenB
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 2
  def label = :b
  def game(g) = g
  def maybe = nil
end

# A part for the programs about one of several objects.
class EdgeChosenHold; def initialize(x) = @x = x; attr_accessor :x; end

# A value for the programs about one of several objects.
EdgeChosenV = Struct.new(:x)

# A value for the programs about one of several objects.
EdgeChosenDt = Data.define(:x)

# A module for the programs about one of several objects.
module EdgeChosenParts; ONE = EdgeChosenB.new(4); end

# A part for the programs about values that may be nil.
class EdgeMaybeA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
  def noise(v) = v > 2 ? @n : nil
end

# A part for the programs about values that may be nil.
class EdgeMaybeOwnEq
  def initialize(n) = @n = n
  attr_accessor :n
  def ==(o) = !o.nil? && n == o.n
end

# A part for the programs about once and make-once.
class EdgeOnceC; def initialize(n) = @n = n; attr_accessor :n; def up = @n += 1; def once_here(g) = g.once { 3 };  def late = @late ||= 4; end

# A part for the programs about objects kept in places.
class EdgeHeldA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
end

# A part for the programs about objects kept in places.
class EdgeHeldLate; def initialize(n) = (@n = n; @o = nil); attr_accessor :n, :o; def set(x) = @o = x; end

# A part for the programs about objects kept in places.
class EdgeHeldHold; def initialize(x) = @x = x; attr_accessor :x; end

# A value for the programs about objects kept in places.
EdgeHeldPt = Struct.new(:x, :y)

# A value for the programs about objects kept in places.
EdgeHeldV = Struct.new(:x)

# A part for the programs about choices and rows.
class EdgeMixedA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
  def game(g) = g
  def arr = [1, 2]
  def str = "s"
  def rec(v) = v > 0 ? rec(v - 1) : 0
  def guard2(v)
    v > 4 && (return 5)
    loop { v += 1; return v if v > 2 }
  end
end

# A part for the programs about choices and rows.
class EdgeMixedB
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 2
  def game(g) = g
  def arr = [3]
  def str = "t"
  def rec(v) = 3
end

# A part for the programs about choices and rows.
class EdgeMixedRank; include Comparable; def initialize(n) = @n = n; attr_accessor :n; def <=>(o) = o.n <=> n; end

# A part for the programs about choices and rows.
class EdgeMixedHold; def initialize(x) = @x = x; attr_accessor :x; end

# A value for the programs about choices and rows.
EdgeMixedPt = Struct.new(:x, :y)

# A value for the programs about choices and rows.
EdgeMixedV = Struct.new(:x)

# A part for the programs about defaults and endings.
class EdgeRestA
  def initialize(n) = @n = n
  attr_accessor :n
  def go(a, b = (a += 1; a * 2)) = a + b
  def lo(a, b = loop { a += 1; break 5 if a > 3 }) = a + b
  def lo2(a, b = [1, 2].each { |x| a += x }) = a + b.size
  def both(v)
    if v > 2 then loop { v += 1; return v if v > 9 } else loop { v += 1; return v if v > 2 } end
  end
  def both2(v)
    if v > 2 && v < 6 then loop { v += 1; return v if v > 9 } else loop { v += 1; return v if v > 12 } end
  end
  def ended(v)
    return 5 if v > 4
    v > 2 ? (return 3) : (loop { v += 1; return v if v > 2 })
  end
  def hold_int(v)
    return 5 if v > 4
    loop { v += 1; return v if v > 2 }
  end
  def named(v) = v.zero? ? 0 : 4
end

# A part for the programs about numbers.
class EdgeNumberLeaves
  def initialize = @n = 1
  attr_accessor :n
  def kept(v)
    return 5 if v > 4
    x = loop { v += 1; return v if v > 2 }
    x
  end
  def field(v)
    @n = loop { v += 1; return v if v > 2 }
    3
  end
  def given(v) = two(loop { v += 1; return v if v > 2 }, 4)
  def called(v) = loop { v += 1; return v if v > 2 }.n
  def two(a, b) = a + b
end

# A part for the programs about objects, rooms and Arrays.
class EdgeSecondA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
  def mk = @mk ||= EdgeSecondB.new(1)
end

# A part for the programs about objects, rooms and Arrays.
class EdgeSecondB
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 2
end

# A part for the programs about objects, rooms and Arrays.
class EdgeSecondList < Array; end

# A part for the programs about objects, rooms and Arrays.
class EdgeSecondOwn
  def initialize(n) = @n = n
  attr_accessor :n
  def ==(o) = !o.nil? && o != 5 && n == o.n
end

# A value for the programs about objects, rooms and Arrays.
EdgeSecondPt = Struct.new(:x, :y)

# A value for the programs about objects, rooms and Arrays.
EdgeSecondV = Struct.new(:x)

# A part for the programs about objects, rooms and Arrays.
class EdgeSecondLateF; def initialize(n) = @n = n; attr_reader :n, :later; end

# A part for the programs about symbols and ends.
class EdgeThirdA
  def initialize(n) = (@n = n; @st = :a)
  attr_accessor :n
  def turn = @st = @n > 3 ? :b : :a
  def look = @st
  def look_if(v) = v > 2 ? @st : :c
  def clear = (@n = nil; true)
  def both(v)
    return 1 if @n && clear && @n.nil?
    v
  end
end

# A part for the programs about symbols and ends.
class EdgeThirdB
  def initialize(n) = (@n = n; @st = :c)
  attr_accessor :n
  def turn = @st = :d
  def look = @st
end

# A part for the programs about symbols and ends.
class EdgeThirdRun; def initialize = @k = 0; def run(v) = (v.times { |i| return i if i > 2 }; loop { @k += 1; return 9 if @k > 2 }); end

# A module for the programs about symbols and ends.
module EdgeThirdMod; ARR = [3, 1, 4]; end

# A part for the programs about symbols and ends.
class EdgeThirdTwo; def initialize = @z = 1; def two(a, b) = (a ? a.n : 7) + b; end

# A part for the programs about onces and rooms.
class EdgeFourthA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
  def two(g, v) = g.once { v > 0 ? EdgeFourthC.new(v) : nil }
  def mk(v) = @mk ||= EdgeFourthC.new(v)
  def whole(g) = g.once { copy_of(self) }
  def copy_of(a) = a.n + 1
end

# A part for the programs about onces and rooms.
class EdgeFourthC; def initialize(n) = @n = n; attr_accessor :n; def up = @n += 1; def lazy5 = @l ||= 5; end

# A part for the programs about onces and rooms.
class EdgeFourthD; def initialize(n, o) = (@n = n; @o = o); attr_accessor :n, :o; end

# Programs that meet a branch of the plain Ruby compiler that no other test does, held to Ruby's answers.
class TestEdges < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, *Object.constants.grep(/\AEdge/).map(&:to_s)]

  def test_a_method_s_answer_that_nothing_reads
    agrees("discard", reads: %i[m], passes: 4, on: COMPILER) do
      pr = EdgeLineP.new(2)
      m = 0
      game_loop do
        m += 1
        pr.peek
        pr.peek_if(m)
        pr.peek_st(m)
        m
      end
    end
  end

  def test_a_block_with_empty_bars
    agrees("block ||", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        3.times { || m += 1 }
      end
    end
  end

  def test_an_object_of_a_class_in_a_module
    agrees("Mod::Inner.new", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        i = EdgeLineMod::Inner.new
        i.z += m
        m += i.z
      end
    end
  end

  def test_a_clamp_by_a_range_in_a_local
    agrees("clamp r2", reads: %i[m n], passes: 4, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        m += 1
        r = ((m-1)..(m+1))
        n = (m * 2).clamp(r)
        m += n
      end
    end
  end

  def test_a_flag_and_a_symbol_are_never_equal
    agrees("flag == state", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      st = :a
      f = false
      game_loop do
        m += 1
        st = :b if m > 2
        f = m > 1
        m += 10 if f == st
        m += 100 if st != f
        m += 1000 if st == 3
        m += 10000 if f != 3
      end
    end
  end

  def test_the_opposite_of_what_is_no_flag
    agrees("!st", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      st = :a
      n = nil
      game_loop do
        m += 1
        st = :b if m > 2
        n = m if m == 2
        m += 1 if !st
        m += 10 if n.!
        m += 100 unless n.!
        t = !n
        m += 1000 if t
        m += 1 if !m
        u = !m
        m += 5 if u
      end
    end
  end

  def test_the_opposite_of_one_of_several_objects
    agrees("!choice", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeLineP.new(1)
      b = EdgeLinePt.new(1, 2)
      @c = a
      game_loop do
        m += 1
        @c = m.even? ? a : b
        m += 10 if !@c
        t = !@c
        m += 5 if t
      end
    end
  end

  def test_a_whole_number_compared_with_a_known_fraction
    agrees("m == 1.5 etc", reads: %i[n], passes: 4, on: COMPILER) do
      m = n = 0
      game_loop do
        m += 1
        n += 1 if m == 1.5
        n += 10 if m != 1.5
        n += 100 if m == 2.0
        n += 1000 if m != 3.0
        n += 10_000 if 2.5 != m
      end
    end
  end

  def test_an_order_with_what_is_no_number
    agrees("m <=> 'a'", reads: %i[n], passes: 4, on: COMPILER) do
      m = n = 0
      game_loop do
        m += 1
        n += 1 if (m <=> :a).nil?
        n += 10 if (m <=> nil).nil?
      end
    end
  end

  def test_the_biggest_of_known_and_played_numbers
    agrees("[3,m,4].max", reads: %i[n k], passes: 4, on: COMPILER) do
      m = n = k = 0
      game_loop do
        m += 1
        n = [3, 2, m].max
        k = [m, 5, 1].min
        n += [5, 4, m].min * 100
        k += [1, 2, m].max * 100
      end
    end
  end

  def test_the_opposite_of_a_chain_of_several_objects
    agrees("not choice plain", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeTestP.new(1)
      b = EdgeTestPt.new(1, 2)
      @c = a
      @d = nil
      game_loop do
        m += 1
        @c = m.even? ? a : b
        @d = @c if m > 2
        m += 1 if !(@d || @c)
        m += 3 unless !(@d && @c)
      end
    end
  end

  def test_the_opposite_of_a_chain_with_a_part
    agrees("not part chain", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeTestP.new(1)
      @d = nil
      f = true
      game_loop do
        m += 1
        m += 1 if !(a && m > 2)
        m += 10 if !(m > 2 && a)
        m += 100 if !(m > 3 || a)
      end
    end
  end

  def test_empty_parentheses_in_a_test
    agrees("() in tests", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        if (() && m > 2) then m += 10 end
        if (m > 1) && () then m += 100 end
        x = (m > 1 && m < 5) && (m += 1; m > 2)
        m += 1 if x
      end
    end
  end

  def test_a_part_is_in_no_range
    agrees("part in range", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      pr = EdgeTestP.new(1)
      game_loop do
        m += 1
        pr.n += 1
        case pr when 1..3 then m += 10 when (m..5) then m += 20 else m += 2 end
      end
    end
  end

  def test_a_statement_whose_left_side_is_known
    agrees("stmt &&", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = 1
      n = nil
      game_loop do
        m += 1
        a && m += 1
        a || m += 10
        n && m += 100
        n || m += 1000
        nil || m += 3
        false && m += 4
        b = 2
        b && m += 2
        b or m += 9
        c = nil
        c and m += 2
        c or m += 1
      end
    end
  end

  def test_a_next_in_the_test_of_a_known_loop
    agrees("while next in test", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        k = 0
        while (k += 1; next if k == 2; k < 4) do m += 1 end
      end
    end
  end

  def test_loops_on_a_written_true_or_false
    agrees("while true known", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        while true do m += 1; break if m > 5 end; until false do m += 1; break if m > 8 end; while nil do m += 1 end
      end
    end
  end

  def test_a_break_out_of_a_known_while
    agrees("known while break", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        k = 0
        while k < 5 do k += 1; m += 1; break if k == 3 end
      end
    end
  end

  def test_a_walk_between_two_played_numbers
    agrees("m.upto(n)", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      n = 3
      game_loop do
        n += 1
        m.upto(n) { |x| m += 1 }
        n.downto(m) { |x| m -= 1 }
        m = m.clamp(0, 9)
        9.downto(m) { |x| m += 1 }
        m = 2
      end
    end
  end

  def test_a_break_out_of_a_known_for
    agrees("for break", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        for i in 1..5 do m += 1; break if i == 3 end; m += i; x = for j in [1, 2] do break 7 if j == 2 end; m += x; y = (for j in [4, 5] do m += 1 end); m += y.size
      end
    end
  end

  def test_questions_of_an_array_that_changes
    agrees("asked of changing", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [1]
      ys = xs
      game_loop do
        m += 1
        xs[0] = m
        m += 10 if xs != nil
        m += 20 if xs == nil
        m += 100 if xs.is_a?(Array)
        m += 1000 if xs.kind_of?(Integer)
        m += 2000 if xs.instance_of?(Array)
        m += xs.itself[0]
        m += 3 if xs.equal?(ys)
        m += 4 if xs.frozen?
        m += 1 if xs.nil?
        m += 2 if !xs
      end
    end
  end

  def test_questions_of_an_array_that_never_changes
    agrees("asked of known", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [1]
      ys = xs
      st = :a
      game_loop do
        m += 1
        st = :b if m > 1
        m += 10 if xs != nil
        m += 20 if xs == nil
        m += 100 if xs.equal?(ys)
        m += 200 if xs.equal?(st)
        m += 300 if xs.equal?(m)
        m += 5 if !xs
        m += 3 if xs.nil?
        m += xs.first
      end
    end
  end

  def test_made_arrays_are_one_only_where_they_are
    agrees("made equal made", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        q = [m]
        r = [m]
        s = q
        m += 10 if q.equal?(r)
        m += 20 if s.equal?(q)
        t = [1, m]
        m += 5 if t.equal?([1, m])
        m += 7 if [1].equal?(q)
      end
    end
  end

  def test_which_of_several_arrays_a_place_holds
    agrees("pools equal", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @a = [1]
      @b = [2]
      @c = [3]
      @d = [4]
      game_loop do
        m += 1
        if m.even? then @a = @b else @a = [m] end
        if m > 2 then @c = @d else @c = [m, 1] end
        m += 10 if @a.equal?(@c)
        m += 20 if @a.equal?(@b)
        m += 1 if @a.equal?(5)
        m += 2 if @a.equal?([1])
        @b << 1 if @b.size < 3
        @d << 1 if @d.size < 3
      end
    end
  end

  def test_no_made_array_is_frozen
    agrees("pool frozen?", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @a = [1]
      game_loop do
        m += 1
        @a = [m]
        m += 1 if @a.frozen?
        @a << 2
      end
    end
  end

  def test_a_fetch_from_an_empty_array
    agrees("fetch empty", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = []
      n = nil
      game_loop do
        m += 1
        n = m if m == 2
        m += xs.fetch(m, 3)
        m += xs[m] || 2
        m += xs.fetch(0, 4)
      end
    end
  end

  def test_a_fetch_with_an_answer_it_does_not_need
    agrees("fetch known or", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [4, 5]
      st = :a
      ys = [:a, :b]
      game_loop do
        m += 1
        st = :b if m > 1
        m += xs.fetch(0, m)
        m += xs.fetch(9, m)
        m += 1 if ys.fetch(1, st) == :b
        m += xs.fetch(-1, 7)
      end
    end
  end

  def test_a_long_walk_of_nothing_but_nil
    agrees("walk nils", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = Array.new(80)
      game_loop do
        m += 1
        xs.each { |x| m += x.nil? ? 1 : 2; break if m > 30 }
        m = m % 20
      end
    end
  end

  def test_include_of_a_symbol_no_item_is
    agrees("include none state", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [1, 2]
      st = :a
      game_loop do
        m += 1
        st = :b if m > 1
        m += 10 if xs.include?(st)
        m += 20 if [:a, :c].include?(st)
        m += 30 if [:d].include?(st)
        m += 40 if [1.5].include?(m)
      end
    end
  end

  def test_include_of_what_may_be_nil
    agrees("include or nil", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [1, 2]
      ys = [1, nil]
      n = nil
      game_loop do
        m += 1
        n = m if m.odd?
        n = nil if m == 4
        m += 10 if xs.include?(n)
        m += 20 if ys.include?(n)
      end
    end
  end

  def test_include_of_a_flag
    agrees("flags include", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [true, false]
      ys = [true]
      zs = [false, nil]
      f = false
      game_loop do
        m += 1
        f = m > 2
        m += 10 if xs.include?(f)
        m += 20 if ys.include?(f)
        m += 40 if zs.include?(f)
        m += 5 if xs.include?(m > 1)
      end
    end
  end

  def test_include_of_a_symbol_among_many
    agrees("found in table state", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [:a, :c, :e, :g, :i, :k, :m]
      st = :a
      game_loop do
        m += 1
        st = :e if m > 1
        st = :z if m > 2
        m += 10 if xs.include?(st)
        ys = [1, 5, 9, 11, 20, 30, 41]
        m += 100 if ys.include?(m)
      end
    end
  end

  def test_an_array_that_is_always_empty
    agrees("empty for good", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = []
      n = nil
      game_loop do
        m += 1
        n = m if m == 2
        n = nil if m == 3
        xs.clear
        m += xs[0] || 3
        m += xs.fetch(m, 2)
        m += xs.sum
        m += 1 if xs.max.nil?
        m += 10 if xs.include?(n)
        m += 10 if xs.include?(m)
        m += 5 if xs.include?(:a)
        xs.compact!
        m += xs.size
        m += 1 if xs.first.nil?
        xs.each { |x| m += 100 }
      end
    end
  end

  def test_a_fetch_whose_other_answer_may_be_nil
    agrees("fetch or may be nil", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [1]
      n = nil
      game_loop do
        m += 1
        n = m if m == 2
        n = nil if m == 3
        xs[0] = m
        m += xs.fetch(m, n) || 5
      end
    end
  end

  def test_reads_past_an_end_held_against_a_number
    agrees("held against 0", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [1, 0]
      game_loop do
        m += 1
        xs[0] = m & 1
        xs.shift if m == 3
        m += 10 if xs[m] == 0
        m += 20 if xs[m - 1] == 3
        m += 40 if xs.last == 0
        m += 70 if xs.first != 0
      end
    end
  end

  def test_a_flag_of_a_var_line
    agrees("var flag", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      f = var(:f, true)
      game_loop do
        m += 1
        m += 10 if f
        m += 100 if !f
        t = !f
        m += 1 if t
        m += 5 unless f
        m += 2 if f.is_a?(TrueClass)
        m += 3 if f == true
        g = f
        m += 1 if g && m > 2
      end
    end
  end

  def test_a_last_line_that_ends_by_leaving
    agrees("guard", reads: %i[n k], passes: 8, on: COMPILER) do
      m = n = k = 0
      pr = EdgeBranchP.new(1)
      game_loop do
        m += 1
        n = pr.guard(m)
        n += pr.guard2(m) * 100
        k = pr.guard3(m)
      end
    end
  end

  def test_a_when_of_a_range_in_a_local
    agrees("when local range", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        r = (m - 1)..(m + 1)
        case m when r then m += 10 end
        s = ((m + 1)..)
        case m when s then m += 1 end
        case m when (..m) then m += 100 end
        case m when 2.. then m += 3 end
        case m when 1...m then m += 5 end
      end
    end
  end

  def test_the_class_of_a_fraction
    agrees("class of fraction", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      f = 1.5
      game_loop do
        m += 1
        f += 0.5
        m += 10 if f.is_a?(Float)
        m += 20 if Integer === f
        case f when Integer then m += 1 when Float then m += 2 end
      end
    end
  end

  def test_known_and_played_sides_of_a_test
    agrees("known and played &&", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        a = 5
        case 3 when a..m then m += 4 end
        case 3 when 4..m then m += 6 end
        case 6 when 4..m then m += 60 end
        case m when 1...4 then m += 1 end
        x = (a && m > 2)
        m += 1 if x
        y = (nil || m > 3)
        m += 10 if y
        z = (a || m > 2)
        m += 4 if z
        w = (nil && m > 2)
        m += 6 if w
        if (a ? true : false) && m > 3 then m += 2 end
      end
    end
  end

  def test_a_next_under_no_test
    agrees("next unconditional", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        next
        m += 100
      end
    end
  end

  def test_a_break_with_a_symbol_nothing_reads
    agrees("break st unused", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      st = :a
      game_loop do
        m += 1
        st = :b if m > 1
        m.times { |i| break st if i > 1; m += 1 }
        m.times { |i| next; m += 5 }
        m.times { |i| break; m += 5 }
        m.times { |i| if i > 1 then raise "x" if m > 100 ; next; end; m += 1 }
      end
    end
  end

  def test_a_symbol_and_an_array_are_never_equal
    agrees("st == [m,1]", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      st = :a
      xs = [1]
      n = nil
      game_loop do
        m += 1
        xs[0] = m
        st = :b if m > 1
        m += 10 if st == [m, 1]
        m += 20 if st != [m, 1]
        m += 3 if st == xs
        m += 5 if st.equal?(xs)
        m += 6 if st.eql?(xs)
        m += 7 if st === xs
        m += 8 if (m > 2) == xs
        m += 1 if (m > 2) == [m]
      end
    end
  end

  def test_a_for_over_a_long_array
    agrees("for long", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = Array.new(70) { |i| i }
      game_loop do
        for x in xs do m += x; break if m > 20 end; m = m % 13
      end
    end
  end

  def test_include_of_the_other_kind_of_number
    agrees("includes", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [1, nil]
      n = nil
      ys = [1.5]
      zs = [2]
      game_loop do
        m += 1
        n = m if m == 2
        n = nil if m == 3
        xs[0] = m
        ys[0] += 0.5
        zs[0] = m
        m += 10 if xs.include?(n)
        m += 20 if zs.include?(n)
        m += 40 if xs.include?(nil)
        m += 3 if ys.include?(2)
        m += 1 if zs.include?(2.0)
        m += 2 if zs.include?(2.5)
        m += 5 if zs.include?(Float::INFINITY)
        m += 6 if zs.include?(:a)
        m += 7 if zs.include?("a")
        m += 8 if zs.include?(nil)
      end
    end
  end

  def test_questions_of_an_array_of_played_numbers
    agrees("played items", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        q = [m, 1]
        m += 1 if q.nil?
        m += 2 if q == nil
        m += 4 if q != nil
        m += 8 unless !q
        m += q.first + q.last + q.at(0)
      end
    end
  end

  def test_an_array_of_played_numbers_repeated
    agrees("[m] * 3", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        q = [m, 1] * 2
        m += q.sum
        m = m % 50
        r = [m] * 2
        r << 1
        m += r.sum
        m = m % 40
      end
    end
  end

  def test_rows_of_nil_that_learn_their_kind
    agrees("pool nil learns", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @a = [nil]
      @b = []
      game_loop do
        m += 1
        @a = @b if m == 2
        @a = [m] if m == 3; @a << m if @a.size < 3; m += @a[0] || 4; m += @a.size; m = m % 60
      end
    end
  end

  def test_the_biggest_and_smallest_of_a_row
    agrees("pool extreme", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @a = [1, 5]
      game_loop do
        m += 1
        @a = [m, 3] if m > 2; m += @a.max + @a.min * 10 ; m = m % 30; @a << 2 if @a.size < 4
      end
    end
  end

  def test_a_row_made_with_what_may_be_nil
    agrees("pool kept or nil", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      n = nil
      @a = nil
      game_loop do
        m += 1
        n = m if m == 2
        n = nil if m == 3
        @a = [n, m] if m == 3; m += @a ? @a.size : 5; m += (@a ? (@a[0] || 2) : 1)
      end
    end
  end

  def test_items_added_by_routines
    agrees("add in func", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @a = [1]
      func(:add) do
        @q << 1 if @q.size < 20
      end
      func(:add2) do
        call :add
        call :add
      end
      game_loop do
        m += 1
        @q = [m]
        call :add
        call :add2
        @q = @a if m == 3
        m += @q.size
      end
    end
  end

  def test_two_symbols_swapped_and_called
    agrees("state loop", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @st = :a1
      @su = :b1
      scene(:a1) do
        m += 10
      end
      scene(:b1) do
        m += 20
      end
      game_loop do
        m += 1
        @st, @su = @su, @st
        call @st
      end
    end
  end

  def test_a_struct_made_with_keywords
    agrees("Struct kw", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        d = EdgeMadePt.new(x: m, y: 2)
        m += d.x
        e = EdgeMadeKpt.new(x: m)
        m += e.x
        m += e.y.nil? ? 1 : 2
        m = m % 100
      end
    end
  end

  def test_an_object_with_no_initialize
    agrees("NoInit", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        d = EdgeMadeNoInit.new
        m += 1
      end
    end
  end

  def test_a_data_with_nothing_changed
    agrees("with()", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        d = EdgeMadeDt.new(m, 2)
        e = d.with
        m += e.x
        f = d.with(y: 5)
        m += f.y
        m = m % 60
      end
    end
  end

  def test_questions_of_an_object_just_made
    agrees("made asked", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        d = EdgeMadeP.new(m)
        m += 1 if d.itself.n == m
        m += 2 if d.instance_of?(EdgeMadeP)
        m += 4 if d.is_a?(EdgeMadePt)
        m += 8 if EdgeMadeDt.new(m, 1).frozen?
        m += 16 if d.nil?
        m += 32 if !d
      end
    end
  end

  def test_the_class_of_a_setup_part
    agrees("setup instance_of", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      pr = EdgeMadeP.new(1)
      game_loop do
        m += 1
        pr.n += 1
        m += 1 if pr.instance_of?(EdgeMadeP)
        m += 10 if pr.is_a?(EdgeMadePt)
        m += 100 if pr.instance_of?(EdgeMadePt)
      end
    end
  end

  def test_a_protected_method_of_the_same_class
    agrees("protected ok", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      pr = EdgeMadeP.new(1)
      game_loop do
        m += 1
        m += pr.ask(pr)
        d = EdgeMadeP.new(m)
        m += d.ask(pr)
        m = m % 70
      end
    end
  end

  def test_an_order_that_gives_nil_is_never_equal
    agrees("comparable", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeMadeRank.new(1)
      b = EdgeMadeRank.new(3)
      game_loop do
        m += 1
        a.n = m
        m += 1 if a < b
        m += 2 if a == b
        m += 4 if a.between?(a, b)
        m += 8 if a == 5
        m += 16 if a == a
        m += 32 if a > b
      end
    end
  end

  def test_answers_of_methods_that_nothing_reads
    agrees("unless answer", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeMadeP.new(1)
      game_loop do
        m += 1
        a.unless_answer(m)
        m += a.unless_answer(m)
        a.empty
        a.uses_empty(m)
        m += a.ret_top(m) % 7
        a.ret_top(3)
      end
    end
  end

  def test_answers_of_one_of_several_objects_that_nothing_reads
    agrees("answers thrown", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeChosenA.new(1)
      b = EdgeChosenB.new(2)
      @c = a
      game_loop do
        m += 1
        @c = m.even? ? a : b
        @c.hit
        @c.n
        @c.label
        @c.maybe
        m += @c.n
        m = m % 50
      end
    end
  end

  def test_one_of_several_objects_or_nil_tested_by_class
    agrees("nil or choice asked", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeChosenA.new(1)
      b = EdgeChosenB.new(2)
      @c = nil
      game_loop do
        m += 1
        @c = m.even? ? a : b
        @c = nil if m == 3
        m += 1 if @c.is_a?(NilClass)
        m += 2 if NilClass === @c
        m += 4 if @c.is_a?(EdgeChosenA)
        case @c when EdgeChosenA then m += 8 when nil then m += 16 when EdgeChosenB then m += 32; when EdgeChosenA then m += 64 end
        m += 3 if @c.nil? && @c.is_a?(EdgeChosenA)
        m = m % 90
      end
    end
  end

  def test_one_of_several_objects_compared_with_anything
    agrees("compare choice", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeChosenA.new(1)
      b = EdgeChosenB.new(2)
      d = EdgeChosenHold.new(1)
      st = :a
      @c = a
      @d = b
      @e = d
      @n = nil
      @f = d
      game_loop do
        m += 1
        st = :b if m > 2
        @c = m.even? ? a : b
        @d = m > 2 ? b : a
        @n = @c if m == 2
        @n = nil if m == 4
        @e = m > 2 ? d : EdgeChosenHold.new(3)
        @f = m > 3 ? d : st == :a ? EdgeChosenV.new(2) : d
        m += 1 if @c == @d
        m += 2 if @c != @d
        m += 4 if @c == 5
        m += 8 if @c == st
        m += 16 if @c == m
        m += 32 if @c == @n
        m += 64 if @c != @n
        m += 100 if @c != 7
        m += 200 if @c.equal?(a)
        m += 400 if @c == d
        m += 800 if @e == @c
        m += 3 if @c == nil
        m += 5 if @c == "x"
        m += 1600 if @c.equal?(@n)
        m = m % 1000
      end
    end
  end

  def test_one_of_several_objects_in_rooms_compared
    agrees("compare rooms", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeChosenA => 20, EdgeChosenB => 20, EdgeChosenHold => 20 }) do
      m = 0
      a = EdgeChosenA.new(1)
      @c = a
      @h = nil
      @v = EdgeChosenV.new(1)
      @o = EdgeChosenHold.new(2)
      game_loop do
        m += 1
        @c = m.even? ? EdgeChosenA.new(m) : EdgeChosenB.new(m)
        @c.hit
        @h = @c if m == 2
        @h = nil if m == 4
        @o = EdgeChosenHold.new(m)
        @o.x += 1
        @v = EdgeChosenV.new(m)
        m += 1 if @c == @h
        m += 2 if @c == @o
        m += 4 if @c == @v
        m += 8 if @o == @c
        m += 16 if @v == @c
        m += 32 if @c != @o
        m += 64 if @h == @c
        q = EdgeChosenA.new(3)
        q.n += 1
        m += 100 if @c == q
        m += 200 if q == @c
        r = EdgeChosenDt.new(m)
        m += 300 if @c == r
        m = m % 500
      end
    end
  end

  def test_an_object_made_holding_one_of_several
    agrees("made with choice", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeChosenA.new(1)
      b = EdgeChosenB.new(2)
      @c = a
      game_loop do
        m += 1
        @c = m.even? ? a : b
        h = EdgeChosenHold.new(@c)
        m += h.x.n
        d = EdgeChosenDt.new(@c)
        e = d.with(x: @c)
        m += e.x.n
        m += 1 if EdgeChosenA === @c
        m += 2 if d == EdgeChosenDt.new(@c)
        m = m % 70
      end
    end
  end

  def test_members_that_are_one_of_several_objects_or_nil
    agrees("members or nil choice", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeChosenA.new(1)
      b = EdgeChosenB.new(2)
      @c = nil
      @d = nil
      game_loop do
        m += 1
        @c = m.even? ? a : b
        @c = nil if m == 3
        @d = a if m == 2
        p1 = EdgeChosenDt.new(@c)
        p2 = EdgeChosenDt.new(@d)
        m += 1 if p1 == p2
        m += 2 if p1 != p2
        m += 4 if p1 == EdgeChosenDt.new(a)
        m += 8 if EdgeChosenDt.new(nil) == p1
        m += 16 if p1.eql?(EdgeChosenDt.new(b))
      end
    end
  end

  def test_a_part_in_a_constant_is_one_of_several
    agrees("const part", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeChosenA.new(1)
      @c = a
      game_loop do
        m += 1
        @c = m > 2 ? EdgeChosenParts::ONE : a
        m += @c.n
      end
    end
  end

  def test_orders_of_what_may_be_nil
    agrees("orders", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      n = nil
      k = nil
      game_loop do
        m += 1
        n = m if m == 2
        n = nil if m == 3
        k = 3 if m > 1
        k = nil if m == 4
        a = n <=> k
        m += 10 if a.nil?
        b = n <=> 3
        m += 100 if b.nil?
        c = 3 <=> n
        m += 200 if c.nil?
        d = n <=> nil
        m += 400 if d.nil?
        e = m <=> k
        m += 50 if e.nil?
        m = m % 900
        m += 1 if (n <=> m) == -1
      end
    end
  end

  def test_whether_two_places_hold_one_array_or_nil
    agrees("arr or nil equal?", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @a = nil
      @b = nil
      @n = nil
      xs = [3]
      game_loop do
        m += 1
        @a = [m] if m == 2; @b = [m]; @b = nil if m == 4; @n = m if m == 1; @n = nil if m == 5; m += 1 if @a.equal?(@b); @b = @a if m == 3; m += 2 if @a.equal?(@b); m += 4 if xs.equal?(@a); m += 8 if @a.equal?(xs); m += 16 if @a.equal?(nil); q = [m]; q << 1; m += 32 if q.equal?(@a); m += 64 if @a.equal?(@n) ; m += 5 if xs.equal?(@n); m = m % 30
      end
    end
  end

  def test_two_places_of_two_classes_or_nil_compared
    agrees("two objs", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeMaybeA => 20, EdgeMaybeOwnEq => 20 }) do
      m = 0
      @a = nil
      @b = nil
      @c = nil
      game_loop do
        m += 1
        @a = EdgeMaybeA.new(m) if m.odd?; @a = nil if m == 4; @b = EdgeMaybeOwnEq.new(m) if m > 1; @b = nil if m == 3; @c = EdgeMaybeOwnEq.new(m) if m == 2; m += 1 if @a == @b; m += 2 if @b == @a ; m += 4 if @a != @b; m += 8 if @b == @c; m += 16 if @b != @c; m += 32 if @b != @a; m = m % 60
      end
    end
  end

  def test_a_chain_read_only_where_it_is_true
    agrees("chain where true", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      n = nil
      k = nil
      f = false
      game_loop do
        m += 1
        n = m if m == 2
        n = nil if m == 3
        k = m if m > 2
        f = m > 2
        x = (f && (m += 1; false)) || m
        m += x
        y = (f && (m += 1; k)) || 4
        m += y
        z = (f && (m += 1; f)) || m > 4
        m += 1 if z
        w = (n && (m += 1; f)) || false
        m += 1 if w
        v = (n && (m += 1; nil)) || 3
        m += v
        m = m % 60
      end
    end
  end

  def test_a_safe_call_on_what_is_never_nil
    agrees("&. known", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeMaybeA.new(1)
      @b = nil
      game_loop do
        m += 1
        if a&.n then m += 1 end
        m += 2 if a&.hit
        m += 4 if 5&.even?
        @b = a if m == 5
        m += 3 if @b&.n && @b&.noise(m += 1)
        m += 4 unless @b&.noise(m)
        m = m % 60
      end
    end
  end

  def test_a_once_with_an_empty_block
    agrees("once empty", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        x = once { }
        m += 1 unless x
        y = once { m > 0 ? nil : nil }
        m += 2 unless y
      end
    end
  end

  def test_a_once_that_sets_a_field_of_the_game
    agrees("once @x set", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        x = once { @fresh = 4; @fresh + 1 }
        m += x
        m += @fresh || 100
        m = m % 50
      end
    end
  end

  def test_places_worked_out_by_shifts_and_bits
    agrees("xs[m >> k]", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [1,2,3,4,5,6,7,8]
      k = 1
      game_loop do
        m += 1
        k = m & 3
        m += xs[(m & 7) >> k]
        m += xs[(m & 7) >> 1]
        m += xs[(m & 3) ^ 1]
        m += xs[(m & 3) | 4]
        m += xs[(m & 3) + (m & 1)]
        m += xs[(m & 1) * (m & 3)]
        m += xs[m % k] if k > 0; m += xs[m % -5]; m = m % 40; m += xs[(m & 3) - (m & 3)]; m += xs[((m & 3) << 1) & 7]
      end
    end
  end

  def test_a_call_of_a_symbol_in_a_loop_taken_back
    agrees("scene by name undone", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @st = :a1
      scene(:a1) do
        m += 1
      end
      scene(:b1) do
        m += 2
      end
      game_loop do
        m += 1
        @st = m > 2 ? :a1 : :b1
        2.times { |i| call @st; break if m > 5 }
      end
    end
  end

  def test_a_routine_that_reads_a_field_made_once
    agrees("func read before", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      func(:z) do
        m += @f.n
        call :zz
      end
      func(:zz) do
        m += @f.n
      end
      game_loop do
        m += 1
        @f ||= EdgeOnceC.new(4)
        call :z
        m = m % 40
      end
    end
  end

  def test_a_new_object_s_local_given_nil
    agrees("slot local = nil", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeHeldA => 9 }) do
      m = 0
      game_loop do
        m += 1
        x = EdgeHeldA.new(m)
        x.hit
        x = nil if m == 3
        m += x ? x.n : 1
        m = m % 50
      end
    end
  end

  def test_a_struct_in_a_room_compared_with_one_setup_made
    agrees("room struct compare", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeHeldPt => 9, EdgeHeldV => 9, EdgeHeldHold => 9 }) do
      m = 0
      v = EdgeHeldV.new(1)
      @p = EdgeHeldPt.new(v, 2)
      q = EdgeHeldPt.new(v, 2)
      game_loop do
        m += 1
        @p = EdgeHeldPt.new(EdgeHeldV.new(m), 2) if m == 2; @p.x.x += 1; m += 1 if @p == q; m += 2 if q == @p; m += 4 if @p == EdgeHeldPt.new(v, 2) ; m = m % 60
      end
    end
  end

  def test_a_once_s_object_in_another_once
    agrees("once holding once", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        x = once { EdgeHeldHold.new(m) }
        x.x += 1
        y = once { EdgeHeldPt.new(3, m) }
        m += y.y + x.x
        m = m % 50
        2.times { |i| z = once { EdgeHeldHold.new(m + i) }; z.x += 1; m += z.x }
        m = m % 40
      end
    end
  end

  def test_a_field_given_an_object_or_nil
    agrees("field or nil value", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeHeldLate => 9, EdgeHeldV => 9 }) do
      m = 0
      @v = nil
      @a = EdgeHeldLate.new(1)
      game_loop do
        m += 1
        @v = EdgeHeldV.new(m) if m == 2; @v = nil if m == 4; @a = EdgeHeldLate.new(m) if m == 2; @a.o = @v; m += @a.o ? @a.o.x : 3; m = m % 60
      end
    end
  end

  def test_a_known_side_among_played_ones
    agrees("known first in &&", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = 1
      game_loop do
        m += 1
        if m > 1 && a && m > 2 then m += 10 end
        if m > 2 && nil && m > 3 then m += 7 else m += 1 end
        if a && m > 4 && a then m += 3 end
        x = (m > 1 && a && m > 3) ? 1 : 2
        m += x
        if nil && m > 1 && m > 2 then m += 5 end
        if m > 3 && a then m += 1 end
      end
    end
  end

  def test_a_when_of_a_hash_a_set_or_an_array
    agrees("setup hash when", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      h = { a: 1 }
      g = { a: 1 }
      s = Set[1, 2]
      k = [1, 2]
      pr = EdgeMixedA.new(1)
      game_loop do
        m += 1
        case h when g then m += 10 end
        case k when g then m += 3 end
        case 5 when g then m += 1 end
        case pr when k then m += 4 end
        case m when g then m += 6 end
        case 1 when s then m += 2 end
        case m when k then m += 5 end
      end
    end
  end

  def test_a_when_of_known_and_played_values
    agrees("joined known", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = 5
      game_loop do
        m += 1
        x = a && m > 2
        m += 1 if x
        y = nil || m > 3
        m += 10 if y
        case m when 1, 2 then m += 5 end
        z = (a == 5 && (m > 2)) ? 1 : 2
        m += z
        case 4 when 4, m then m += 2 end
      end
    end
  end

  def test_each_of_several_objects_gives_the_game
    agrees("one answer game", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeMixedA.new(1)
      b = EdgeMixedB.new(2)
      @c = a
      func(:z) do
        m += 1
      end
      game_loop do
        m += 1
        @c = m.even? ? a : b
        g = @c.game(self)
        g.call(:z) if m > 90; m += 1 if g
      end
    end
  end

  def test_one_of_several_objects_and_none_of_them
    agrees("choice == others", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeMixedHold => 12, EdgeMixedPt => 12 }) do
      m = 0
      a = EdgeMixedA.new(1)
      b = EdgeMixedB.new(2)
      d = EdgeMixedHold.new(1)
      e = EdgeMixedRank.new(1)
      @c = a
      @d = d
      @n = nil
      game_loop do
        m += 1
        @c = m.even? ? a : b
        @d = m > 2 ? d : e
        @n = m if m == 2
        @n = nil if m == 4
        m += 1 if @c == @d
        m += 2 if @c != @d
        m += 4 if @c == @n
        m += 8 if @c.equal?(@d)
        @h = EdgeMixedHold.new(m) if m > 1; @h = nil if m == 3; m += 16 if @c == @h; m += 32 if @c.equal?(@h); m = m % 90
      end
    end
  end

  def test_one_of_several_objects_and_a_value_s_copy
    agrees("choice may be value", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeMixedV => 12 }) do
      m = 0
      v = EdgeMixedV.new(1)
      a = EdgeMixedA.new(1)
      @c = v
      @w = EdgeMixedV.new(2)
      game_loop do
        m += 1
        @c = m.even? ? v : a
        @w = EdgeMixedV.new(m) if m > 1; m += 1 if @c.equal?(@w); m += 2 if @c.equal?(EdgeMixedV.new(1)); m = m % 60
      end
    end
  end

  def test_a_row_named_by_a_test_and_its_lines
    agrees("row tested", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @o = nil
      func(:more) do
        was = @zs
        @it = [m % 5]
        @mb = was
        m += was.sum
      end
      @zs = [1]
      @it = [3]
      @mb = [4]
      game_loop do
        m += 1
        call :more
        if @mb && @mb.include?(1) && @mb.size < 4 then m += 3 if @it.size > 0 end; @zs = [m] if m > 9; m = m % 40
      end
    end
  end

  def test_rows_filled_by_a_count_the_game_works_out
    agrees("pool count fills", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        best = nil
        w = 0
        while w < (m & 3) do w += 1; q = Array.new(w + (m * 1 % 3), 2); best = q if w != 2 end; m += best ? best.sum : 1; m = m % 50
      end
    end
  end

  def test_a_local_s_array_given_another_or_nil
    agrees("local arr given or nil", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @mb = [6]
      game_loop do
        m += 1
        p = [m, 1]
        p << 2
        p = @mb if @mb && m > 2
        @mb = nil if m == 4
        @mb = [m] if m == 5; m += p.sum; p = @mb; m += p ? p.size : 9; m = m % 60
      end
    end
  end

  def test_rows_with_nil_items_shifted
    agrees("pool drop with nil", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      n = nil
      @a = [1, nil, 3]
      game_loop do
        m += 1
        n = m if m.odd?
        n = nil if m == 4
        @a = [n, m, nil] if m > 2; @a.shift; m += @a.shift || 7; @a << 1; @a.shift; m += @a[0] || 2; @a << nil << 5; m = m % 50
      end
    end
  end

  def test_an_array_made_of_nothing_but_nil
    agrees("made only nil", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        q = [nil]
        m += q.size
        q[0] = nil
        m += 1 if q[0].nil?
        q << nil
        m += q.size
        m = m % 40
      end
    end
  end

  def test_a_row_added_to_by_routines_that_call_each_other
    agrees("rounds recursive func", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      func(:a) do
        @q << 1 if @q.size < 9
        m += 1
        call :b if m < 20
      end
      func(:b) do
        @q << 2 if @q.size < 9
        call :a if m < 12
      end
      @q = [1]
      game_loop do
        m += 1
        @r = [m]
        @q = @r if m.even?
        call :a
        m += @q.size
        m = m % 25
      end
    end
  end

  def test_an_array_made_by_a_count_that_may_be_nil
    agrees("[0] * count proven", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      n = nil
      game_loop do
        m += 1
        n = m if m == 2
        n = nil if m == 5
        q = [0] * (m - 1)
        q << 1 if q.size < 9
        m += q.size
        s = [n] * (m & 3)
        s << 1
        m += s.size + (s[0] || 4)
        m = m % 6
      end
    end
  end

  def test_the_class_of_a_symbol
    agrees("state.is_a?", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      st = :a
      game_loop do
        m += 1
        st = :b if m > 2
        m += 1 if st.is_a?(Symbol)
        m += 2 if st.kind_of?(Integer)
        m += 4 if st.instance_of?(Symbol)
        m += 8 if st.instance_of?(Integer)
        m += 16 if st.nil?
        m += 32 if st.frozen?
        k = st.class
        m += 1 if k
      end
    end
  end

  def test_a_walk_with_an_empty_block
    agrees("no body with item", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [1, 2]
      game_loop do
        m += 1
        xs.each { |x| }
        xs[0] = m
        [m, 2].each { |x| }
      end
    end
  end

  def test_defaults_of_several_lines_and_loops
    agrees("defaults", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      pr = EdgeRestA.new(1)
      game_loop do
        m += 1
        m += pr.go(m)
        m = m % 40
        m += pr.lo(m % 3)
        m += pr.lo2(m)
        m = m % 40
      end
    end
  end

  def test_two_sides_that_end_by_leaving
    agrees("both ends", reads: %i[m], passes: 8, on: COMPILER) do
      m = 0
      pr = EdgeRestA.new(1)
      game_loop do
        m += 1
        m += pr.both(m) + pr.both2(m) * 10
        m = m % 9
        m += pr.ended(m)
        m = m % 8
        m += pr.hold_int(m)
        m = m % 11
      end
    end
  end

  def test_the_class_of_a_flag_and_of_a_range
    agrees("class of flags", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        r = 1..m
        case r when Range then m += 1 end
        m += 2 if (m > 2).is_a?(Comparable)
        m += 3 if (m > 2).is_a?(Integer)
        m += 4 if TrueClass === (m > 5)
        m += 7 if FalseClass === (m > 5)
      end
    end
  end

  def test_a_safe_call_in_a_test_whose_arguments_act
    agrees("&. test call with args", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      @b = nil
      game_loop do
        m += 1
        @b = EdgeRestA.new(m) if m == 2; @b = nil if m == 4; if @b&.named(m += 1) then m += 3 end; m += 4 unless @b&.named(m); m = m % 60
      end
    end
  end

  def test_a_loop_that_ends_by_leaving_inside_a_line
    agrees("a loop that ends by leaving, in a line", reads: %i[a b c d], passes: 4, on: COMPILER) do
      m = a = b = c = d = 0
      pr = EdgeNumberLeaves.new
      game_loop do
        m += 1
        a = pr.kept(m)
        b = pr.field(m)
        c = pr.given(m)
        d = pr.called(m)
      end
    end
  end

  def test_a_known_number_in_a_range_the_game_works_out
    agrees("case 6 when 4..m", reads: %i[n], passes: 4, on: COMPILER) do
      m = n = 0
      game_loop do
        m += 2
        case 6 when 4..m then n += 1 else n += 10 end
        case 3 when (m + 1).. then n += 100 end
      end
    end
  end

  def test_a_number_is_equal_to_nothing_but_a_number
    agrees("m == what is no number", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        m += 1 if m == [1]
        m += 2 if m != (1..2)
        m += 4 if m == (1..m)
        m += 8 if [1] == m
        m += 16 if m == :m
        m += 32 if m != "m"
        case m when :a..:c then m += 64 end
      end
    end
  end

  def test_a_class_of_setup_s_own_that_is_an_array
    agrees("Array subclass", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      l = EdgeSecondList.new(3, 1)
      k = l.size
      game_loop do
        m += k
      end
    end
  end

  def test_a_local_given_the_object_it_holds
    agrees("HeldObject same", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        x = EdgeSecondA.new(m)
        x.hit
        y = x if m > 1
        y = x if m > 2
        m += y ? y.n : 1
        m = m % 40
      end
    end
  end

  def test_an_object_kept_by_value_whose_fields_may_be_nil
    agrees("flag beside or nil value", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      n = nil
      @v = nil
      game_loop do
        m += 1
        n = m if m == 2
        n = nil if m == 3
        @v = EdgeSecondPt.new(n, m > 2) if m > 1; @v = nil if m == 5; m += @v ? (@v.x || 3) : 1; m += 1 if @v && @v.y; m = m % 40
      end
    end
  end

  def test_a_known_range_walked_with_its_index
    agrees("known range each_with_index", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        (2..4).each_with_index { |x, i| m += x * i }
        m = m % 50
      end
    end
  end

  def test_a_known_range_walked_by_steps
    agrees("known range step", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        (1..9).step(3) { |x| m += x }
        m = m % 50
      end
    end
  end

  def test_an_array_made_from_its_own_items
    agrees("items of itself", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      n = nil
      game_loop do
        m += 1
        n = m if m.odd?
        n = nil if m == 4
        q = [1, nil]
        3.times { |i| q = [q[1], n, q[0]]; q << i }
        m += q.size + (q[0] || 2)
        r = [m]
        (m & 3).times { r = [r[0] + 1, r.size]; r << 1 }
        m += r.sum
        m = m % 30
      end
    end
  end

  def test_items_added_in_a_verb_s_block
    agrees("pushes in verbs", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        best = nil
        w = 0
        while w < (m & 3) do w += 1; q = [w]; best = q if w != 2; k = 0; while k < w do k += 1; q << k if q.size < 5 end; every(2) { best << 1 if best.size < 5 } end; m += best ? best.sum : 1; m = m % 50
      end
    end
  end

  def test_a_row_that_nothing_holds_where_another_is_made
    agrees("rows freed", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        (m & 1).times { best = nil; (m & 3).times { |i| q = [m]; q[0] = i + 5; best = q }; m += best ? best.sum : 2 }
        if m > 3 then 2.times { |j| last = nil; (m & 3).times { |i| q = [i]; q << 1; last = q }; m += 1 if last } else m += 2 end; m = m % 60
      end
    end
  end

  def test_members_with_an_equality_of_their_own_or_nil
    agrees("own or nil members", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeSecondOwn => 12 }) do
      m = 0
      @o = nil
      o2 = EdgeSecondOwn.new(2)
      @q = EdgeSecondOwn.new(1)
      game_loop do
        m += 1
        @o = EdgeSecondOwn.new(m) if m == 2; @o = nil if m == 4; @q = EdgeSecondOwn.new(m); @q.n += 0; a = EdgeSecondPt.new(@o, 1); b = EdgeSecondPt.new(@q, 1); c = EdgeSecondPt.new(nil, 1); d = EdgeSecondPt.new(o2, 1); m += 1 if a == b; m += 2 if a == c; m += 4 if c == a; m += 8 if a == d; m += 16 if d == a; m += 32 if b == d; m += 64 if a == EdgeSecondPt.new(@o, 1); m = m % 90
      end
    end
  end

  def test_members_kept_by_value_or_nil_beside_others
    agrees("own or nil value members", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeSecondOwn => 12 }) do
      m = 0
      @o = nil
      @v = nil
      game_loop do
        m += 1
        @o = EdgeSecondOwn.new(m) if m == 2; @o = nil if m == 4; @v = EdgeSecondV.new(m) if m == 2; @v = nil if m == 5; a = EdgeSecondPt.new(@o, 1); b = EdgeSecondPt.new(@v, 1); m += 1 if a == b; m = m % 90
      end
    end
  end

  def test_structs_that_hold_one_room_twice
    agrees("struct of rooms twice", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeSecondPt => 9, EdgeSecondA => 9, EdgeSecondV => 9 }) do
      m = 0
      a = EdgeSecondA.new(1)
      @p = EdgeSecondPt.new(a, EdgeSecondV.new(a))
      q = EdgeSecondPt.new(a, EdgeSecondV.new(a))
      game_loop do
        m += 1
        a.hit
        @p = EdgeSecondPt.new(EdgeSecondA.new(m), EdgeSecondV.new(a)) if m == 2; @p.x.hit; @p.y.x = a if m == 3; m += 1 if @p == q; m += 2 if q == @p; m = m % 60
      end
    end
  end

  def test_a_field_that_initialize_never_sets
    agrees("made field never set", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        a = EdgeSecondLateF.new(m)
        m += 1 if a.later.nil?
        m = m % 40
      end
    end
  end

  def test_a_when_of_what_may_be_nil
    agrees("when n", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      n = nil
      game_loop do
        m += 1
        n = m if m == 2
        n = nil if m == 3
        case 2 when n then m += 10 end
        case nil when n then m += 20 end
        case m when n then m += 40 end
        case :a when n then m += 80 end
      end
    end
  end

  def test_a_symbol_that_a_method_gives_and_nothing_reads
    agrees("state answers thrown", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeThirdA.new(1)
      b = EdgeThirdB.new(2)
      @c = a
      game_loop do
        m += 1
        @c = m.even? ? a : b
        a.n = m
        @c.turn
        @c.look
        a.look
        a.look_if(m)
        m += 1 if @c.look == :b
      end
    end
  end

  def test_a_side_of_a_test_that_acts_and_is_known
    agrees("test side that acts", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      n = nil
      game_loop do
        m += 1
        if n && (n = nil; true) && m > 2 then m += 10 end
        if m > 1 && (m += 1; false) then m += 3 else m += 1 end
        x = (m > 2 && (m += 1; true)) ? 4 : 5
        m += x
        x = if m > 3 && (m += 1; true) && m > 9 then 2 else 3 end
        m += x
        n = m if m.odd?
        m = m % 40
      end
    end
  end

  def test_a_known_item_taken_apart_into_names
    agrees("taken apart", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        [[1, 2], [3, 4]].each { |a, b| m += a * b }
        m = m % 50
      end
    end
  end

  def test_a_constant_named_from_the_top
    agrees("::X", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        m += ::EdgeThirdMod::ARR[0]
      end
    end
  end

  def test_one_of_several_objects_or_nil_kept_over_a_write
    agrees("choice or nil kept over a write", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      pr = EdgeThirdTwo.new
      a = EdgeThirdA.new(1)
      b = EdgeThirdB.new(2)
      @c = nil
      game_loop do
        m += 1
        @c = m.even? ? a : b
        @c = nil if m == 3
        m += pr.two(@c, (@c = a; 4))
        m += pr.two((@c = b), (@c = nil; 4))
        m = m % 50
      end
    end
  end

  def test_a_loop_that_ends_by_leaving_beside_a_return
    agrees("ENDS beside", reads: %i[m], passes: 8, on: COMPILER) do
      m = 0
      pr = EdgeThirdRun.new
      game_loop do
        m += 1
        m += pr.run(m)
        m = m % 12
      end
    end
  end

  def test_a_once_in_setup
    agrees("once in setup", reads: %i[m], passes: 4, on: COMPILER) do
      m = once { 3 }
      game_loop do
        m += 1
      end
    end
  end

  def test_a_place_shifted_by_a_played_number
    agrees("xs[>> played]", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      xs = [1,2,3,4,5,6,7,8]
      game_loop do
        m += 1
        m += xs[(m & 7) >> (m & 1)]
        m += xs[((m & 7) >> 1) ^ 1]
        m += xs[((m & 1) + 1) << 1]
        m = m % 40
      end
    end
  end

  def test_routines_that_call_one_another_and_never_come_back
    agrees("call cycle fine", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      func(:a) do
        x = m + 1
        call :b
        call :c
        m += x
      end
      func(:b) do
        m += 1
        call :c
        call :d
      end
      func(:c) do
        call :d
      end
      func(:d) do
        m += 1
      end
      game_loop do
        m += 1
        call :a
        m = m % 40
      end
    end
  end

  def test_a_once_that_hands_itself_on
    agrees("once self", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      a = EdgeFourthA.new(1)
      game_loop do
        m += 1
        m += a.whole(self)
        m = m % 40
      end
    end
  end

  def test_a_scene_that_reads_what_another_makes_once
    agrees("scene reads mk", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      st = 0
      scene(:s) do
        @f ||= EdgeFourthC.new(4)
        m += @f.n
        st = 1
      end
      scene(:t) do
        m += @f ? @f.n : 2
        st = 0
      end
      game_loop do
        m += 1
        case st when 0 then call :s when 1 then call :t end
      end
    end
  end

  def test_a_setup_object_s_field_that_holds_another_class
    agrees("setup field other", reads: %i[m], passes: 4, on: COMPILER, rooms: { EdgeFourthD => 9, EdgeFourthA => 9, EdgeFourthC => 9 }) do
      m = 0
      a = EdgeFourthD.new(1, EdgeFourthA.new(2))
      b = EdgeFourthD.new(2, EdgeFourthC.new(3))
      @k = a
      game_loop do
        m += 1
        @k = EdgeFourthD.new(m, EdgeFourthA.new(m)) if m == 3; @k = b if m == 5; @k.n += 1; m += @k.o.n + b.o.n; m = m % 60
      end
    end
  end

  def test_a_row_that_nothing_reads_again
    agrees("row never read", reads: %i[b], passes: 4, on: COMPILER) do
      a = 0
      b = 3
      game_loop do
        a += 1
        b.clamp(0, 2).times { |i1| o2 = nil; (a & 3).times { |i4| n3 = [b]; n3[0] = i4 + 5 unless n3.empty?; o2 = n3 } }
        b = (b + a) % 7
      end
    end
  end

  def test_rows_on_both_sides_that_nothing_reads_again
    agrees("row never read else", reads: %i[b], passes: 4, on: COMPILER) do
      a = 0
      b = 3
      game_loop do
        a += 1
        b.clamp(0, 2).times { |i1| o2 = nil; (a & 3).times { |i4| if i4 > 1 then n3 = [b]; n3[0] = i4; o2 = n3 else b += 1; n3 = [4]; n3[0] += 1; o2 = n3 end } }
        b = (b + a) % 7
      end
    end
  end
end
