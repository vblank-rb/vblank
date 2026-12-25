# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A foe a game aims at, and aims at nothing.
class NilFoe
  def initialize(x) = @x = x
  attr_accessor :x

  def move(by) = @x += by
  def far? = @x > 12
end

# A foe whose `==` is its own.
class NilPeer
  def initialize(x) = @x = x
  attr_reader :x

  def ==(other) = !other.nil? && x == other.x
end

# A guard holding the foe it watches.
class NilGuard
  def initialize(foe) = @foe = foe
  attr_accessor :foe
end

# A small value a game makes as it plays.
NilSpot = Struct.new(:x, :y)

# A point setup makes, whose members the game gives nil.
NilPoint = Struct.new(:x, :y, :vy)

# A part whose fields may hold nil, and whose methods give it, take it and leave with it.
class NilAimer
  def initialize
    @target = nil
    @best = nil
    @state = nil
    @lit = nil
    @seen = 0
  end

  attr_reader :target, :best, :seen

  def aim(foe) = @target = foe
  def drop = @target = nil
  def shown(step) = step > 2 ? step : nil
  def early(step)
    return if step == 2
    return 9 if step == 3

    step + 10
  end

  def early_nil(step)
    return nil unless step > 1

    step
  end

  def width(size)
    size = 4 if size.nil?
    size * 2
  end

  def cleared(size, step)
    size = nil if step == 2
    size ? size : -1
  end

  def score(step)
    @best = step if step.even?
    @best = nil if step == 3
    return 100 unless @best

    @best + 1
  end

  def clear_and_add(step)
    @best = step
    @best += cleared_best if @best
    @best ? @best : 100
  end

  def cleared_best
    @best = nil
    1
  end

  def clears
    @best = nil
    true
  end

  def keep(step) = @best = step

  def cleared_in_test
    return 1 if @best && clears && @best.nil?

    2
  end

  def learn(step)
    @state = :hot if step == 2
    @state = nil if step == 4
    @lit = step > 2 if step.odd?
    @seen += @state == :hot ? 1 : 10
    @seen += 100 if @lit
    @seen += 1000 if @lit.nil?
    @seen += 10_000 if @lit == false
  end
end

# An order whose `<=>` gives nil for one number.
class NilRank
  include Comparable
  def initialize(n) = @n = n
  attr_accessor :n

  def <=>(other) = n == 3 || other.nil? ? nil : n <=> other.n
end

# nil in the places of a game on the plain Ruby compiler, held to Ruby's own answers.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or
# about its handle.
class TestNilPlaces < Minitest::Test
  include RubyAnswers

  # --- objects ---

  def test_an_object_or_nil_in_a_field_of_the_game
    agrees("@target = nil; @target = foe; if @target", reads: %i[m k], passes: 7, on: COMPILER) do
      @target = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        m += 3 if @target
        @target = NilFoe.new(k * 10) if k == 2 || k == 5
        if @target
          @target.move(1)
          m += @target.x
        else
          m += 1000
        end
        @target = nil if k == 4
        m += 7 if @target.nil?
        m += 70 unless @target
        m += 700 if !@target
        m += 7000 if @target == nil # rubocop:disable Style/NilComparison -- the case
        m += 11 if @target != nil # rubocop:disable Style/NonNilCheck -- the case
        m += 13 if nil == @target # rubocop:disable Style/YodaCondition -- the case
        m += 17 if @target.is_a?(NilFoe)
        m += 19 if NilClass === @target # rubocop:disable Style/CaseEquality -- the case
        m += 23 if @target && @target.far?
        m += 29 if @target.nil? || @target.x.even?
      end
    end
  end

  def test_an_object_place_given_nil_that_starts_with_one
    agrees("@foe starts as a foe", reads: %i[m], passes: 6, on: COMPILER) do
      @foe = NilFoe.new(4)
      k = 0
      m = 0
      game_loop do
        k += 1
        other = @foe
        @foe = nil if k == 2
        m += other.nil? ? 1 : other.x
        m += @foe ? 10 : 100
        @foe = other if k == 3
        @foe = NilFoe.new(k) if k == 5
        m += 1000 if other == @foe
        m += 10_000 if other.equal?(@foe)
        m += 100_000 if other != @foe
      end
    end
  end

  # A foe let go of by nil gives its slot back, so the room is never full.
  def test_a_place_given_nil_lets_go_of_its_object
    agrees("a new foe each pass, dropped the next", reads: %i[m], passes: 30, on: COMPILER, rooms: { NilFoe => 3 }) do
      @foe = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @foe = NilFoe.new(k)
        m += @foe.x
        @foe = nil
        m += 1 unless @foe
        @foe = NilFoe.new(2) if k % 3 == 0
        @foe = @foe
        m += 1000 if @foe
      end
    end
  end

  # Every way a place that may hold nil takes and lets go of a foe, in a room with one to spare.
  def test_foes_passed_between_places_that_may_hold_nil_give_back_their_slots
    agrees("@a = b, b = @a, swaps and nils", reads: %i[m], passes: 60, on: COMPILER, rooms: { NilFoe => 5 }) do
      @a = nil
      b = nil
      aimer = NilAimer.new
      k = 0
      m = 0
      game_loop do
        k += 1
        @a = NilFoe.new(k) if k % 3 == 0
        b = @a if k % 4 == 1
        aimer.aim(b) if k % 5 == 2
        @a, b = b, @a if k % 7 == 3
        b = nil if k % 6 == 5
        aimer.drop if k % 8 == 6
        @a = @a
        b = aimer.target if k % 11 == 4
        held = k.even? ? @a : aimer.target
        held.move(1) if held
        m = (m * 3) % 100_000
        m += (@a ? @a.x : 1) + (b ? b.x * 5 : 2) + (aimer.target ? aimer.target.x * 7 : 3)
      end
    end
  end

  def test_objects_that_setup_made_or_nil
    agrees("two foes of setup's and nil", reads: %i[m], passes: 6, on: COMPILER) do
      one = NilFoe.new(1)
      two = NilFoe.new(2)
      aimed = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        aimed = one if k == 2
        aimed = two if k == 3
        aimed = nil if k == 5
        aimed.move(10) if aimed
        m = (m * 2) + one.x + (two.x * 3)
        m += 5 if aimed.equal?(two)
        m += 7 if aimed == one
        m += 9 if aimed != two
        case aimed
        when nil then m += 100
        when one then m += 200
        else m += 300
        end
      end
    end
  end

  def test_two_places_that_may_hold_nil
    agrees("a, b = b, nil", reads: %i[m], passes: 7, on: COMPILER) do
      @a = NilFoe.new(1)
      @b = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @b, @a = @a, nil if k.even?
        @a = NilFoe.new(k) if k == 3
        @a = @b if k == 5
        m = (m * 3) + (@a ? 1 : 2) + (@b.nil? ? 10 : 20)
        m += 100 if @a == @b
        m += 1000 if @a.equal?(@b)
      end
    end
  end

  def test_an_object_kept_by_value_or_nil
    agrees("@spot = nil; @spot = NilSpot.new", reads: %i[m], passes: 6, on: COMPILER) do
      @spot = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @spot = NilSpot.new(k, 2) if k == 2
        @spot = nil if k == 4
        m += @spot ? @spot.x + @spot.y : 100
        m += 1000 if @spot == NilSpot.new(2, 2)
      end
    end
  end

  def test_an_object_with_its_own_equality_or_nil
    agrees("own == asked of an object or nil", reads: %i[m], passes: 6, on: COMPILER) do
      @peer = nil
      like = NilPeer.new(3)
      k = 0
      m = 0
      game_loop do
        k += 1
        @peer = NilPeer.new(k) if k > 1
        @peer = nil if k == 5
        m += 1 if @peer == like
        m += 10 if @peer != like
        m += 100 if like == @peer
        m += 1000 if @peer == nil # rubocop:disable Style/NilComparison -- the case
      end
    end
  end

  def test_an_object_or_nil_in_a_value_s_field
    agrees("NilSpot.new(foe or nil, number or nil)", reads: %i[m], passes: 7, on: COMPILER) do
      @spot = NilSpot.new(nil, 3)
      foe = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        foe = NilFoe.new(k) if k == 2
        foe = nil if k == 5
        @spot = NilSpot.new(foe, k > 3 ? k : nil)
        foe.move(2) if foe
        kept = NilSpot.new(foe, nil)
        m = (m * 2) % 100_000
        m += @spot.x ? @spot.x.x : 10
        m += @spot.y.nil? ? 100 : @spot.y
        m += 1000 if kept.x == @spot.x
        m += 2000 if kept.y == @spot.y
        m += 4000 if kept == @spot
      end
    end
  end

  # --- numbers, fractions, flags and Symbols ---

  def test_a_number_or_nil
    agrees("@best = nil, then numbers", reads: %i[m], passes: 8, on: COMPILER) do
      best = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        best = k if best.nil? || k == 4
        best = nil if k == 3
        best = 0 if k == 6
        best += 5 if best && k == 7
        m = (m * 2) + (best ? best + 1 : 50)
        m += 100 if best == 4
        m += 200 if 4 == best # rubocop:disable Style/YodaCondition -- the case
        m += 400 if best != 0
        m += 800 if best.is_a?(Integer)
        case best
        when nil then m += 1
        when 0..3 then m += 2
        when 4, 5 then m += 3
        else m += 4
        end
        case best
        when Integer then m += 5
        else m += 6
        end
      end
    end
  end

  def test_a_fraction_or_nil
    agrees("@f = nil; @f = 1.5", reads: %i[m], passes: 6, on: COMPILER) do
      @f = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @f = 1.5 if k == 2
        @f = nil if k == 5
        @f += 0.5 if @f
        m += @f ? (@f > 2.2 ? 1 : 2) : 100
      end
    end
  end

  def test_a_flag_or_nil
    agrees("flag nil, true, false", reads: %i[m], passes: 9, on: COMPILER) do
      flag = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        flag = k > 3 if k.even?
        flag = nil if k % 5 == 0
        m = (m * 2) % 100_000
        m += 1 if flag
        m += 2 unless flag
        m += 4 if flag.nil?
        m += 8 if flag == false
        m += 16 if flag == true
        m += 32 if flag != nil # rubocop:disable Style/NonNilCheck -- the case
        m += 64 if !flag
        kept = flag
        m += 128 if kept.nil?
        m += 256 if kept == flag
        m += 512 if flag.is_a?(TrueClass)
        m += case flag when nil then 1000 when true then 2000 else 3000 end
      end
    end
  end

  def test_a_symbol_or_nil
    agrees("state nil, :idle, :run", reads: %i[m], passes: 8, on: COMPILER) do
      state = nil
      last = :idle
      k = 0
      m = 0
      game_loop do
        k += 1
        last = state
        state = k > 4 ? :run : :idle if k.even?
        state = nil if k == 5
        m = (m * 2) % 100_000
        m += 1 if state
        m += 2 if state == :idle
        m += 4 if state != :run
        m += 8 if last == state
        m += 16 if last.nil?
        m += 32 if state.is_a?(Symbol)
        m += 64 if :run == state # rubocop:disable Style/YodaCondition -- the case
        m += case state when nil then 1000 when :idle then 2000 when Symbol then 3000 end
      end
    end
  end

  def test_known_nil_compared_with_what_the_game_works_out
    agrees("gone == k, st, flag", reads: %i[m], passes: 3, on: COMPILER) do
      gone = nil
      st = :idle
      flag = true
      k = 0
      m = 0
      game_loop do
        k += 1
        st = :run if k == 2
        flag = !flag
        m += 1 if gone == k
        m += 2 if gone != st
        m += 4 if gone == flag
        m += 8 if gone.equal?(k)
        m += 16 unless gone == st
      end
    end
  end

  def test_two_numbers_that_may_be_nil
    agrees("a == b, both may be nil", reads: %i[m], passes: 8, on: COMPILER) do
      a = nil
      b = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        a = k / 2 if k.odd?
        b = 1 if k == 2
        b = nil if k == 5
        a = nil if k == 6
        m = (m * 2) % 100_000
        m += 1 if a == b
        m += 2 if a != b
        m += 4 if b == a
        a, b = b, a if k == 7
        m += 8 if a.nil?
        m += 16 if b && b > 0
      end
    end
  end

  # --- locals, parameters and answers ---

  def test_a_local_set_on_some_paths_is_nil_on_the_others
    agrees("x = 5 if k > 1; x", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        x = k if k.even?
        m = (m * 2) % 100_000
        m += x.nil? ? 1 : x
        m += 100 if x
        if k > 3
          s = :far
        else
          t = true
        end
        m += 1000 if s == :far
        m += 2000 if t
        m += 4000 if s.nil?
        x = 9 if k == 3
        m += 8000 if x
        foe = NilFoe.new(k) if k == 2
        m += foe ? foe.x : 10_000
      end
    end
  end

  def test_a_local_unset_in_a_loop_the_game_runs_is_fresh_each_round
    agrees("3.times with a break; x = i if i == 1; x", reads: %i[m], passes: 5, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        (k + 1).times do |i|
          x = i + k if i == 1
          m += x ? x * 10 : 1
        end
        i = 0
        while i < k
          y = i if i == 2
          m += y ? 100 + y : 7
          i += 1
        end
        z = nil
        3.times do |j|
          z = j if j > k - 2 && z.nil?
        end
        m += z ? z * 1000 : 5000
      end
    end
  end

  # A local set only under a test known to fail, or further on in a loop's rounds, is nil till then.
  def test_a_local_no_path_before_sets
    agrees("x = 5 if false; x; then x set later in the loop", reads: %i[m], passes: 4, on: COMPILER) do
      off = false
      k = 0
      m = 0
      game_loop do
        k += 1
        x = 5 if off
        m += x.nil? ? 1 : 100
        i = 0
        while i < k
          i += 1
          y = 3 if off
          m += y ? y * 10 : 2
          y = i if i > 1
          z = :far if off
          m += 1000 if z == :near
          z = k > 2 ? :near : nil
        end
        m += y.nil? ? 5 : 7
        w = 1 if off
        if k > 2
          m += w ? 3 : 10_000
          w = 4
        end
        m += w ? w * 50_000 : 9
      end
    end
  end

  def test_a_test_with_no_else_kept_for_its_value
    agrees("x = if ... end; case with no else", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        x = if k.even? then k end
        y = case k when 1 then 5 when 4..5 then 6 end
        z = (k > 3 ? nil : :near)
        w = unless k == 2 then k < 4 end
        m = (m * 2) % 100_000
        m += x || y ? 1 : 2
        m += x ? x : 100
        m += y ? y : 200
        m += z ? 400 : 800
        m += w.nil? ? 1600 : (w ? 3200 : 6400)
      end
    end
  end

  def test_methods_that_give_and_take_nil
    agrees("a part's methods with nil", reads: %i[m], passes: 6, on: COMPILER) do
      aimer = NilAimer.new
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 2) % 100_000
        m += aimer.shown(k) ? aimer.shown(k) : 50
        shown = aimer.shown(k)
        m += aimer.width(shown)
        m += aimer.width(nil) + aimer.width(k)
        m += aimer.cleared(shown, k) + aimer.cleared(k, k)
        e = aimer.early(k)
        m += e.nil? ? 1000 : e
        n = aimer.early_nil(k)
        m += n ? n : 300
        m += aimer.score(k)
        aimer.learn(k)
        m += aimer.seen
        m += 10_000 if aimer.best.nil?
      end
    end
  end

  def test_a_part_s_target_aimed_and_dropped
    agrees("aimer.aim(foe), aimer.drop, aimer.target", reads: %i[m], passes: 7, on: COMPILER) do
      aimer = NilAimer.new
      foe = NilFoe.new(10)
      k = 0
      m = 0
      game_loop do
        k += 1
        aimer.aim(foe) if k == 2
        aimer.aim(NilFoe.new(k)) if k == 5
        aimer.drop if k == 4
        target = aimer.target
        target.move(1) if target
        m = (m * 2) % 100_000
        m += target ? target.x : 500
        m += foe.x
        m += 1000 if aimer.target == foe
        aimer.target.x += 1 unless aimer.target.nil?
        aimer.target.move(2) if !aimer.target.nil?
      end
    end
  end

  def test_an_order_that_may_give_nil
    agrees("<=> giving nil, ==", reads: %i[m], passes: 5, on: COMPILER) do
      rank = NilRank.new(1)
      other = NilRank.new(2)
      m = 0
      game_loop do
        rank.n += 1
        m += rank == other ? 10 : 1
      end
    end
  end

  # What tested a place may have been written since, so the test is not trusted past a write.
  def test_a_tested_place_written_after_the_test
    agrees("if @t, then @t = nil and a test again", reads: %i[m], passes: 6, on: COMPILER) do
      @t = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @t = NilFoe.new(k) if k.even?
        if @t
          m += @t.x
          @t = nil if k == 4
          m += @t ? 10 : 100
        end
        if @t.nil?
          m += 1000
        else
          2.times do
            m += @t ? 3 : 5
            @t = nil
          end
        end
        n = 4 if k > 2
        while n
          m += n
          n -= 1
          n = nil if n < 2
        end
        next unless @t

        m += @t.x
      end
    end
  end

  def test_a_tested_place_written_by_the_rest_of_the_test
    agrees("@best && clears && @best.nil?", reads: %i[m s], passes: 3, on: COMPILER) do
      aimer = NilAimer.new
      n = nil
      m = s = 0
      game_loop do
        m += 1
        aimer.keep(m) if m.odd?
        s = aimer.cleared_in_test
        n = m if m.even?
        unless n.nil? || (n = nil)
          s += n.nil? ? 10 : 100
        end
      end
    end
  end

  # What a test says where it does not hold is what its opposite says where that does.
  def test_the_opposite_of_a_test_of_nil
    agrees("if !n.nil? ... else n.nil?", reads: %i[m], passes: 4, on: COMPILER) do
      n = nil
      k = m = 0
      game_loop do
        k += 1
        if !n.nil? # rubocop:disable Style/IfUnlessModifier, Style/NegatedIfElseCondition -- the opposite is the case
          m += n
        else
          m += n.nil? ? 70 : 2
        end
        n = k.even? ? nil : k
      end
    end
  end

  # A test is trusted after a branch only where the side that goes on left the place alone.
  def test_a_place_written_on_the_side_that_goes_on
    agrees("next if @t.nil?; the other side sets it nil", reads: %i[m], passes: 8, on: COMPILER) do
      @t = nil
      n = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @t = NilFoe.new(k) unless k == 3
        n = k if k.odd?
        if @t.nil?
          next
        elsif k == 5
          @t = nil
        end
        m += @t ? @t.x : 100
        was = n.nil?
        n = nil if k == 7
        m += n ? n : 1000 unless was
        n = nil if k == 4
        next unless n

        m += n
        func_free = n
        n = nil if k == 5
        m += n.nil? ? 10_000 : func_free
      end
    end
  end

  def test_what_is_known_of_a_place_does_not_outlive_a_routine_that_sets_it
    agrees("if @t; call :drop; @t", reads: %i[m], passes: 5, on: COMPILER) do
      @t = nil
      k = 0
      m = 0
      func(:drop) { @t = nil if k == 3 }
      game_loop do
        k += 1
        @t = NilFoe.new(k) if k != 1
        if @t
          call :drop
          m += @t ? @t.x : 100
        end
        m += 1000 if @t && @t.x > 1 && k > 1
        m += 5000 unless @t && @t.x > 4
      end
    end
  end

  # Two values compared member by member, or by their own `<=>`, nil among them.
  def test_values_and_orders_that_may_be_nil_compared
    agrees("@a == @b of Structs and Datas, or nil", reads: %i[m], passes: 8, on: COMPILER, rooms: { NilSpot => 16, NilRank => 16 }) do
      @a = nil
      @b = nil
      @one = nil
      @two = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @a = NilSpot.new(k / 2, 1) if k != 4
        @b = NilSpot.new(1, 1) if k == 2
        @b = nil if k == 6
        @a = nil if k == 7
        @one = NilRank.new(4) if k == 2
        @two = NilRank.new(k > 4 ? 4 : 5) if k == 3 || k == 5
        @one = nil if k == 6
        m = (m * 2) % 100_000
        m += 1 if @a == @b
        m += 2 if @a != @b
        m += 4 if @a.equal?(@b)
        m += 8 if @one == @two
        m += 16 if @two == @one
        m += 32 if @one != @two
      end
    end
  end

  def test_a_place_only_ever_nil
    agrees("@gone = nil and nothing else", reads: %i[m], passes: 3, on: COMPILER) do
      @gone = nil
      m = 0
      game_loop do
        m += 1
        @gone = nil if m == 2
        m += @gone ? 100 : 10
        kept = nil
        kept = nil if m > 20
        m += 1000 if kept.nil?
      end
    end
  end

  def test_a_place_read_in_a_scene_before_the_one_that_sets_it
    agrees("func :show reads what func :take sets", reads: %i[m], passes: 5, on: COMPILER) do
      prize = nil
      foe = nil
      k = 0
      m = 0
      func(:show) do
        m += prize ? prize : 1
        m += foe.x if foe
        m += 1 + prize if k == 4
      end
      func(:take) do
        prize = k * 10 if k > 1
        foe = NilFoe.new(k) if k == 3
        foe = nil if k == 4
      end
      game_loop do
        k += 1
        call :show
        call :take
      end
    end
  end

  # Reads before the line that gives the place its first object, whose fields hold objects too.
  def test_a_place_read_first_whose_objects_hold_others
    agrees("func :show reads @guard.foe.x before any guard is made", reads: %i[m], passes: 6, on: COMPILER) do
      @guard = nil
      k = 0
      m = 0
      func(:show) do
        m += @guard ? @guard.foe.x : 1
        @guard.foe.move(2) if @guard
      end
      func(:take) do
        @guard = NilGuard.new(NilFoe.new(k)) if k == 2 || k == 5
        @guard.foe = NilFoe.new(50) if k == 3
        @guard = nil if k == 4
      end
      game_loop do
        k += 1
        call :show
        call :take
      end
    end
  end

  def test_loops_whose_tests_and_jumps_hold_nil
    agrees("while (n = part.shown(i)); break nil", reads: %i[m], passes: 6, on: COMPILER) do
      aimer = NilAimer.new
      k = 0
      m = 0
      game_loop do
        k += 1
        i = k + 2
        while (n = aimer.shown(i))
          m += n
          i -= 1
        end
        m += n.nil? ? 10 : 20
        left = loop do
          i += 1
          break aimer.shown(i) if i > k
          break i if i > 4
        end
        m += left ? left * 100 : 1000
        f = aimer.shown(k)
        until f.nil?
          f = f > 4 ? f - 1 : nil
          m += 1
        end
        (k % 3).times do |j|
          f = f ? f + j : (j == 1 ? 3 : nil)
        end
        m += f ? f : 10_000
        3.times do |j|
          next unless (g = aimer.shown(j + k - 1))

          m += g * 3
        end
      end
    end
  end

  def test_fields_of_structs_given_nil
    agrees("pt.x = nil; v.y = nil", reads: %i[m], passes: 6, on: COMPILER) do
      pt = NilPoint.new(1, 2, true)
      both = pt
      k = 0
      m = 0
      game_loop do
        k += 1
        pt.x = k == 3 ? nil : k
        both.y = nil if k == 4
        both.vy = nil if k == 2
        both.vy = k > 4 if k == 5
        m = (m * 2) % 100_000
        m += both.x ? both.x : 100
        m += pt.y.nil? ? 1000 : pt.y
        m += pt.vy ? 5 : (pt.vy.nil? ? 6 : 7)
        pt.x += 1 if pt.x
        v = NilSpot.new(k, nil)
        v.x = nil if k.even?
        v.y = 4 if k > 3
        m += (v.x || false ? 1 : 2) + (v.y ? v.y : 30)
      end
    end
  end

  # Arguments are worked out, and a place read, before what the line does after changes them.
  def test_the_order_of_reads_and_writes_of_nil
    agrees("was = n; n = nil in an argument", reads: %i[m], passes: 6, on: COMPILER) do
      aimer = NilAimer.new
      n = nil
      @t = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        n = k if k != 3
        @t = NilFoe.new(k) if k.odd?
        m += aimer.cleared(n, (n = nil; k))
        n, was = k, n
        m += was.nil? ? 100 : 200
        if n && @t
          same = n == (n = nil; 4)
          m += 1000 if same
          m += n ? 1 : 2
          gone = @t
          m += @t.x + (@t = nil; k)
          m += gone.x
        end
        m += @t.nil? ? 5 : 6
        a = (b = n) ? 1 : 2
        m += a + (b.nil? ? 10 : 20)
      end
    end
  end

  # What a test proved on the right of `&&` or `||` holds there alone, however the right side is walked:
  # one that stops the game is walked twice.
  def test_what_a_stopping_right_side_proved_does_not_outlive_it
    agrees("k > 50 && (n.nil? ? 1 / 0 : n) > 2, then n", reads: %i[m], passes: 7, on: COMPILER) do
      n = nil
      k = 0
      m = 0
      y = 0
      game_loop do
        k += 1
        n = k if k == 4
        y = 1 if k > 50 && (n.nil? ? 1 / 0 : n) > 2
        m += n ? n : 7
      end
    end
    agrees("an unless, an || and a kept value", reads: %i[m], passes: 7, on: COMPILER) do
      n = nil
      p = nil
      q = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        n = p = q = k if k == 4
        m += 1 unless k < 50 || (n.nil? ? 1 / 0 : n) > 2
        m += n ? n : 70
        ok = k > 50 && (p ? 5 + p : 5 + nil) > 3
        m += ok ? 1 : 2
        m += p ? p : 700
        i = 0
        i += 1 while i < k - 50 && (q.nil? ? 1 / 0 : q) > 2
        m += q ? q : 7000
      end
    end
    agrees("an object, then its test", reads: %i[m], passes: 7, on: COMPILER) do
      o = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        o = NilFoe.new(k) if k == 4
        m += 9 if k > 50 && (o.nil? ? nil.x : o.x) > 2
        m += o ? o.x : 7
      end
    end
  end

  # `n += value` reads n, works the value out, and gives n a number, nil or not between.
  def test_a_sum_whose_right_side_sets_its_place_to_nil
    agrees("@n += (@n = nil; 1) if @n", reads: %i[m], passes: 6, on: COMPILER) do
      @n = nil
      a = nil
      f = nil
      pt = NilPoint.new(nil, 1, 2)
      aimer = NilAimer.new
      k = 0
      m = 0
      game_loop do
        k += 1
        @n = k
        @n += (@n = nil; 1) if @n
        m = (m * 2) % 100_000
        m += @n ? @n : 100
        a = k > 2 ? k : nil
        a -= (a = nil; 1) unless a.nil?
        m += a ? a : 200
        f = 1.5 if k == 2
        f += (f = nil; 1.0) if f
        m += f ? (f > 3.0 ? 1 : 2) : 400
        pt.x = k.even? ? k : nil
        pt.x += (pt.x = nil; 1) if pt.x
        m += pt.x ? pt.x : 800
        m += aimer.clear_and_add(k)
      end
    end
  end

  # --- loops left by `break` ---

  # A walk a `break` leaves gives nil, and one that ends on its own gives what it walked.
  def test_a_walk_left_by_break_gives_nil
    agrees("x = 3.times { break if i == k }", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        x = 3.times { |i| break if i == k }
        y = k.times { |i| break if i > 2 }
        z = 3.upto(6) { |i| break if i == k }
        m = (m * 2) % 100_000
        m += (x ? x : 100) + (y.nil? ? 200 : y) + (z ? 1 : 2)
        n = 3
        w = n.times { n += 1 }
        m += (w * 10) + n
        m += 1000 if 100.times { |i| break if i == k * 30 }.nil?
      end
    end
  end

  def test_a_walk_s_value_the_game_cannot_keep_yet_is_refused
    refused("x = (1..3).each { break if i == k }", /`break` out of a walk of a Range/, on: :compiled) do
      k = 0
      m = 0
      game_loop do
        k += 1
        x = (1..3).each { |i| break if i == k }
        m += x ? 1 : 2
      end
    end
    refused("x = xs.each { break if i == k }", /`break` out of a walk of an Array/, on: :compiled) do
      xs = [1, 2]
      k = 0
      m = 0
      game_loop do
        k += 1
        xs << 3 if k == 1
        x = xs.each { |i| break if i == k }
        m += x ? 1 : 2
      end
    end
    refused("x = (for i in 0..2 ... break)", /`break` out of a walk of a Range/, on: :compiled) do
      k = 0
      m = 0
      game_loop do
        k += 1
        x = (for i in 0..2 do break if i == k end) # rubocop:disable Style/For -- the spelling under test
        m += x ? 1 : 2
      end
    end
  end

  # --- true, false and nil joined and compared ---

  def test_true_and_false_joined_with_and_compared_to_anything
    agrees("(k > 2) & nil, flag == (k > 2), nil.equal?(3)", reads: %i[m], passes: 5, on: COMPILER) do
      flag = false
      gone = nil
      st = :idle
      k = 0
      m = 0
      game_loop do
        k += 1
        flag = !flag
        m = (m * 2) % 100_000
        m += 1 if (k > 2) & nil
        m += 2 if (k > 2) | nil
        m += 4 if (k > 2) ^ nil
        m += 8 if (k > 2) & k
        m += 16 if flag | 3
        m += 32 if flag ^ st
        m += 64 if nil & flag
        m += 128 if nil | flag
        m += 256 if true & flag
        m += 512 if false ^ flag
        m += 1024 if true ^ (k > 2)
        m += 2048 if flag == (k > 2)
        m += 4096 if flag != (k > 2)
        m += 8192 if (k > 2).equal?(flag)
        m += 16_384 if gone.equal?(3)
        m += 32_768 if gone.equal?(nil)
        m += 1 if flag.equal?(true)
        m += 2 if true === flag # rubocop:disable Style/CaseEquality -- the case
      end
    end
  end

  # --- what Ruby raises on nil stops the game ---

  def test_a_method_on_nil_stops_with_rubys_words
    stops("@foe.x on nil", /undefined method 'x' for nil \(NoMethodError\)/, passes: 4, on: COMPILER) do
      @foe = NilFoe.new(1)
      k = 0
      m = 0
      game_loop do
        k += 1
        @foe = nil if k == 3
        m += @foe.x
      end
    end
    stops("n += 1 on nil", /undefined method '\+' for nil \(NoMethodError\)/, passes: 4, on: COMPILER) do
      n = 1
      k = 0
      game_loop do
        k += 1
        n = nil if k == 3
        n += 1
      end
    end
    stops("state after nil flag", /undefined method 'times' for nil/, passes: 4, on: COMPILER) do
      n = 2
      k = 0
      game_loop do
        k += 1
        n = nil if k == 3
        n.times { k += 0 }
      end
    end
  end

  def test_a_number_worked_out_with_nil_stops_with_rubys_words
    stops("k + n", /nil can't be coerced into Integer \(TypeError\)/, passes: 4, on: COMPILER) do
      n = 1
      k = 0
      game_loop do
        k += 1
        n = nil if k == 3
        k = k + n - 1
      end
    end
    stops("5 + n", /nil can't be coerced into Integer \(TypeError\)/, passes: 4, on: COMPILER) do
      n = 1
      k = 0
      game_loop do
        k += 1
        n = nil if k == 3
        _m = 5 + n
      end
    end
    stops("k < n", /comparison of Integer with nil failed \(ArgumentError\)/, passes: 4, on: COMPILER) do
      n = 1
      k = 0
      game_loop do
        k += 1
        n = nil if k == 3
        k += 1 if k < n
      end
    end
    stops("rank < other", /comparison of NilRank with NilRank failed \(ArgumentError\)/, passes: 4, on: COMPILER) do
      rank = NilRank.new(1)
      other = NilRank.new(2)
      m = 0
      game_loop do
        rank.n += 1
        m += 1 if rank < other
      end
    end
  end

  # A verb takes no nil for a number, so the game stops there where it is.
  def test_a_verb_given_nil_stops_the_game
    stops("draw_number n, n nil", /`draw_number` is given nil, and it needs a number/, passes: 6, on: COMPILER) do
      n = 1
      k = 0
      game_loop do
        k += 1
        n = nil if k == 3
        draw_number n, 0, 0, :white
      end
    end
  end

  def test_a_place_that_holds_nil_then_a_number_then_a_symbol
    agrees("nil, a number, a Symbol, nil", reads: %i[k nils numbers idles truths], passes: 7, on: COMPILER) do
      n = nil
      k = nils = numbers = idles = truths = 0
      game_loop do
        k += 1
        n = k if k == 2
        n = :idle if k == 3
        n = nil if k == 5
        nils += 1 if n.nil?
        numbers += 1 if n == 2
        idles += 1 if n == :idle
        truths += 1 if n
      end
    end
  end

  # --- what is refused for now ---

  def test_what_may_be_nil_where_the_console_has_no_answer_yet_is_refused
    refused("to_i of what may be nil", /`to_i` on a value that may be nil/, on: :compiled) do
      n = nil
      k = 0
      game_loop do
        k += 1
        n = k if k == 2
        k += n.to_i
      end
    end
    refused("a Range to what may be nil", /Range/, on: :compiled) do
      n = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        n = 4 if k == 2
        m += 1 if (0..n) == 3
      end
    end
    refused("a var line's number given nil", /`var` line's number, then given nil/, on: :compiled) do
      n = var :n, 3
      k = 0
      game_loop do
        k += 1
        n = nil if k == 2
      end
    end
  end

  private def answer_parts = [*super, "NilFoe", "NilPeer", "NilSpot", "NilGuard", "NilPoint", "NilAimer", "NilRank"]
end
