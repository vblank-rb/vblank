# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "forwardable"

# Parts written in plain Ruby, loaded as Ruby loads them: what the compiler reads. (A file loaded
# with VBlank.require_game_file holds methods today's front end made, which it refuses.)
# A part whose method is handed its own field and changes the field before it reads what it was
# handed: the parameter keeps the number it was given.
class CompiledArgumentChanger
  def initialize
    @x = 1
    @m = 0
  end

  attr_reader :m

  def keep(given)
    @x += 5
    @m = given
  end

  def keep_own = keep(@x)
end

# A part whose method is handed a true or false worked out from its own field: one method changes the field
# before it reads what it was handed, the other reads it first.
class CompiledFlagChanger
  def initialize
    @white = false
    @m = 0
  end

  attr_reader :m

  def flip_then_read(now:)
    @white = !@white
    read(now: now)
  end

  def read(now:)
    @m *= 2
    @m += 1 if now
  end

  def flip_own = flip_then_read(now: !@white)
  def read_own = read(now: !@white)
  def flip = @white = !@white
end

# A part whose method tests a true or false it is handed before it calls a routine of the game, which the build
# cannot prove leaves the part's numbers alone.
class CompiledRinger
  def initialize(game)
    @game = game
    @on = false
    @n = 0
  end

  def toggle = @on = !@on

  def ring(now:)
    @game.call :tick if now
  end

  def ring_own = ring(now: @on)

  attr_reader :n

  # Reads the number it is handed on one side of a test, before it calls a routine there.
  def chime(pitch)
    if @on
      @n = pitch
      @game.call :tick
    end
  end

  def chime_own = chime(@n + 1)
end

# A part whose method asks two tests of the number it is handed, the first putting an item in an Array: what a
# method that picks a picture by a state does.
class CompiledQueuer
  def initialize
    @queue = Array.new(capacity: 16)
    @lit = 0
  end

  def toggle = @lit = 1 - @lit
  def size = @queue.size
  def clear = @queue.clear

  def show(state)
    @queue << 1 if state == 0
    @queue << 2 if state == 2
  end

  def show_own = show(@lit * 2)

  # A local set on a side of a test to a number written in the program, and read on that side alone.
  def show_first
    if @lit == 1
      first = 3
      @queue << first
    end
  end

  # The same tests, of a local of the method's own.
  def show_kept
    state = @lit * 2
    @queue << 1 if state == 0
    @queue << 2 if state == 2
  end
end

class CompiledLamp
  def initialize
    @lit = 0
  end

  def switch = @lit = 1 - @lit

  attr_reader :lit
end

# A part whose methods give an answer on some paths alone, which its callers drop.
class CompiledDropper
  def initialize
    @n = 0
  end

  attr_reader :n

  def bump
    @n += 1 if @n < 3
  end

  def leave(most)
    return if @n > most

    @n += 10
  end

  def either(most)
    @n > most && (return 5)
    7
  end

  def skip(most)
    @n > most && return
    @n += 3
  end

  def <<(amount)
    @n += amount
    5 if amount > 2
  end

  def level=(amount)
    @n = amount
    amount + 100 if amount > 1
  end

  def double
    return @n * 2 if @n > 100

    case @n
    when 13 then @n + 1
    else @n - 1
    end
  end
end

# A part with a local named as a game's own often is.
class CompiledNamer
  def pick(given)
    b = given > 2 && given < 5
    b ? 10 : 1
  end
end

# A part with an index of its own, whose reader and writer change what it holds.
class CompiledIndexed
  def initialize = @n = 0
  attr_accessor :n

  def []=(at, amount)
    @n = at + amount
    77
  end

  def [](at) = @n + at
end

CompiledPoint = Struct.new(:x, :y)

CompiledMover = Struct.new(:x, :y) do
  def step = self.x += speed
  def speed = x > 5 ? 3 : 1
end

CompiledDoubler = Struct.new(:calls) do
  def twice(given)
    given += given
    given
  end
end

class CompiledGun
  def initialize
    @power = 1
  end

  attr_accessor :power

  def hit(amount = @power)
    amount += 1
    amount
  end
end

class CompiledSecret
  def initialize
    @count = 0
  end

  attr_reader :count

  def bump = @count += 1

  def bump_self = bump

  private :bump
end

CompiledReading = Data.define(:x)

# A part whose methods are made without `def`.
class CompiledMadeMethods
  extend Forwardable

  def initialize
    @items = [1, 2]
  end

  define_method(:made) { 1 }
  def_delegator :@items, :size, :items_size
end

# A part whose own methods share their names with Kernel's and BasicObject's.
class CompiledNamesake
  def initialize
    @count = 0
    @rounds = 0
  end

  attr_reader :count, :rounds

  def raise(given) = @count += given

  def loop = @rounds += 1

  def !
    @count += 100
    false
  end

  def go
    raise(5)
    loop
  end
end

# The methods of the game's own objects on the plain Ruby compiler, held to Ruby's own answers
# (RubyAnswers): a method written with `def` is walked with `self` the real object, attr methods
# and a Struct's members are its fields, and a field per-frame code writes is a place the game
# plays on that object alone.
# A part whose methods leave early on a test of a number the game works out.
class CompiledGuard
  def initialize = @steps = 0
  attr_reader :steps

  def held(number)
    return 0 if number.negative?
    return 100 if number > 100

    number * 2
  end

  def step(number)
    @steps += 1
    return @steps if number.odd?

    @steps += 10
    @steps
  end
end

# A part whose methods leave from inside loops, on tests of numbers the game works out.
class CompiledSearch
  def initialize = @walked = 0
  attr_reader :walked

  # The first step from +start+ whose number divides by +by+, or -1 past ten steps.
  def first_multiple(start, by)
    step = 0
    while step < 10
      @walked += 1
      return step if ((start + step) % by).zero?

      step += 1
    end
    -1
  end

  # The first pair of rounds whose sum reaches +goal+, as one number, from a loop in a loop.
  def pair_reaching(goal)
    3.times do |i|
      4.times do |j|
        @walked += 1
        return (i * 10) + j if i + j + goal > 6
      end
      @walked += 100
    end
    99
  end

  # A return on a known test in a known loop, inside a loop the game runs.
  def known_in_played(limit)
    i = 0
    while i < limit
      @walked += 1
      3.times { |k| return (i * 10) + k if k == 1 }
      i += 1
    end
    -1
  end

  # A return inside `loop do`, which ends no other way.
  def past(goal)
    i = 0
    loop do
      i += 1
      @walked += 1
      return i if i > goal
    end
  end
end

# A rank whose `<=>` gives nil for one number: Comparable's test of it raises ArgumentError there.
CompiledOddRank = Struct.new(:n) do
  include Comparable

  def <=>(other) = n == 99 ? nil : n <=> other.n
end

# An object with no `==` of its own, a Struct, and one whose `==` takes a number.
class MethodPlain
  def initialize(at) = @at = at
end

MethodPair = Struct.new(:a, :b)

class MethodNear
  def initialize(at) = @at = at
  attr_accessor :at

  def ==(other) = @at == other
end

# A part holding one that the game gives another.
class MethodHolder
  def initialize(near) = @near = near
  attr_accessor :near
end

class MethodFirstOnLine; def worth = 3; def same = 1; end; class MethodSecondOnLine; def worth = 4; def same = 2; end # rubocop:disable Style/Semicolon,Layout -- two methods of one name on one line

# Members by another name, and one whose name is another member's code.
MethodAliased = Struct.new(:a, :b, :c) do
  alias_method :b, :a
  alias_method :c=, :a=
  alias_method :first, :c
end
MethodAliasedData = Data.define(:x, :y) do
  alias_method :y, :x
end

# A part whose methods take keywords: some with a default, one reading a parameter before it, and one
# that must be given.
class MethodKeywords
  def initialize(base, step: 1, more: step * 2)
    @n = base
    @step = step
    @more = more
  end

  attr_reader :n, :step, :more

  def show(amount, now: false, by: amount + @step)
    @n += now ? by : amount
  end

  def need(amount:, twice: false) = @n += twice ? amount * 2 : amount

  def plain(amount) = @n += amount
end

# Parts that read a constant and a method of their own class through `self.class`, a kind of them with a
# constant of its own, and one that takes its parent's.
class MethodClassy
  STEP = 3

  def self.shown(number) = number * 2

  def initialize = @n = 0
  attr_reader :n

  def step = @n += self.class::STEP
  def shown = self.class.shown(@n)
end

class MethodClassyOwnStep < MethodClassy
  STEP = 5
end

class MethodClassyParentStep < MethodClassy; end

# A part whose methods put a field back in an `ensure`, however they leave.
class MethodEnsured
  def initialize
    @n = 0
    @now = 0
  end

  attr_reader :n, :now

  def guarded(limit)
    @now = 1
    @n += 1
    return @n * 100 if @n > limit

    @n += 10
    @n + 1
  ensure
    @now = 2
  end

  def either(limit)
    @now = 4
    if @n > limit
      return 1
    else
      return 2
    end
  ensure
    @now = 3
  end

  def kept
    return @n
  ensure
    @n = 0
  end

  def stopped(given)
    @now = 5
    raise "too far" if given > 2

    given
  ensure
    @now = 7
  end

  def counted
    @now += 1
  ensure
    @n += 1
  end

  def refused_inside
    @now = @n.frozen? ? 1 : 0
  ensure
    @now = 0
  end

  def emptied
    @n += 1
  ensure # rubocop:disable Lint/EmptyEnsure -- an ensure with nothing in it
  end

  def rescued
    @n += 1
  rescue StandardError
    0
  end
end

# A part whose method hands on to the one of its parent's: with arguments written, with none (its own handed on), and
# one whose answer the child adds to.
class CompiledSuperParent
  def initialize
    @m = 0
  end

  attr_reader :m

  def add(amount)
    @m += amount
  end

  def worth(base, extra: 0) = base + extra
end

class CompiledSuperChild < CompiledSuperParent
  def add(amount)
    super(amount * 2)
    @m += 1
  end

  def worth(base, extra: 0) = super + 100
end

class TestMethods < Minitest::Test
  include RubyAnswers

  def test_super_reaches_the_method_of_the_parent_class
    agrees("super(amount * 2), and super handing on its own", reads: %i[m n], passes: 3, on: COMPILER) do
      part = CompiledSuperChild.new
      m = 0
      n = 0
      game_loop do
        part.add(3)
        m = part.m
        n = part.worth(n, extra: 2)
      end
    end
  end

  def test_two_methods_of_one_name_on_one_line
    agrees("First#worth and Second#worth", reads: %i[m], passes: 2, on: COMPILER) do
      one = MethodFirstOnLine.new
      two = MethodSecondOnLine.new
      m = 0
      game_loop { m = (m * 2) + (one.worth * 100) + (two.worth * 10) + one.same + two.same }
    end
  end

  def test_a_member_whose_name_is_an_alias_of_another
    agrees("alias b a, of a Struct and a Data", reads: %i[m n], passes: 3, on: COMPILER) do
      pair = MethodAliased.new(1, 7, 9)
      point = MethodAliasedData.new(3, 4)
      m = 0
      n = 0
      game_loop do
        pair.a += 1
        pair.b += 10
        pair.c = pair.a + pair.b
        m = (pair.a * 100) + (pair.b * 10) + pair.c + pair.first
        made = MethodAliased.new(m % 5, 8, 2)
        n = made.b + made.first + point.y + MethodAliasedData.new(m % 7, 1).y
      end
    end
  end

  def test_a_method_that_changes_an_instance_variable
    agrees("lamp.switch", reads: %i[m], passes: 3, on: COMPILER) do
      lamp = CompiledLamp.new
      m = 0
      game_loop do
        lamp.switch
        m += lamp.lit
      end
    end
  end

  def test_two_objects_of_one_class_are_two_places
    agrees("two lamps, one switched", reads: %i[m n], passes: 3, on: COMPILER) do
      one = CompiledLamp.new
      other = CompiledLamp.new
      m = n = 0
      game_loop do
        one.switch
        m += one.lit
        n += other.lit
      end
    end
  end

  def test_a_struct_field_changed_through_its_writer
    agrees("point.x += 1 and point.y = point.x * 2", reads: %i[m], passes: 3, on: COMPILER) do
      point = CompiledPoint.new(1, 2)
      m = 0
      game_loop do
        point.x += 1
        point.y = point.x * 2
        m += point.y
      end
    end
  end

  def test_a_struct_method_that_calls_another
    agrees("mover.step, its speed a test on x", reads: %i[m], passes: 5, on: COMPILER) do
      mover = CompiledMover.new(0, 0)
      m = 0
      game_loop do
        mover.step
        m = mover.x
      end
    end
  end

  def test_a_method_given_arguments_with_a_default_and_a_return
    agrees("a method of the game's own with a default and return", reads: %i[m], passes: 3, on: COMPILER) do
      helper = Object.new
      def helper.bigger(a, b = 10)
        return 0 if b.zero?

        b + 1
      end
      n = 8
      m = 0
      game_loop do
        n += 2
        m += helper.bigger(n)
      end
    end
  end

  # Ruby writes some of its own core methods in Ruby (`Kernel#frozen?` is at `<internal:kernel>`),
  # which is no game's file to read: such a method is Ruby's core, never walked as the game's.
  def test_a_core_method_ruby_writes_in_ruby_is_not_walked_as_the_game_s
    refused("lamp.frozen?", /`frozen\?` on CompiledLamp cannot run on the console yet/, on: :compiled) do
      lamp = CompiledLamp.new
      m = 0
      game_loop do
        lamp.switch
        m = lamp.frozen? ? 1 : 0
      end
    end
  end

  def test_a_method_that_calls_itself_is_refused_for_now
    game = VBlank.game("ITSELF", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      looper = Object.new
      def looper.down(n) = n.zero? ? 0 : down(n - 1)
      k = 0
      game_loop do
        k += 1
        looper.down(k)
      end
    end

    error = assert_raises(VBlank::RubyCompiler::Refused) { game.program }
    assert_match(/A method that calls itself/, error.message)
  end

  # --- parameters are locals of the method's own ---

  def test_a_parameter_the_method_changes_leaves_the_callers_local
    agrees("doubler.twice(k)", reads: %i[k m], passes: 3, on: COMPILER) do
      doubler = CompiledDoubler.new(0)
      k = 0
      m = 0
      game_loop do
        k += 1
        m = doubler.twice(k)
      end
    end
  end

  def test_a_parameter_given_a_local_of_the_pass_leaves_it
    agrees("x = a, doubler.twice(x) + x", reads: %i[m], passes: 2, on: COMPILER) do
      doubler = CompiledDoubler.new(0)
      a = 1
      m = 0
      game_loop do
        a += 1
        x = a
        m = doubler.twice(x) + x
      end
    end
  end

  def test_a_default_read_from_a_field_leaves_the_field
    agrees("gun.hit, amount = @power", reads: %i[m p], passes: 3, on: COMPILER) do
      gun = CompiledGun.new
      m = 0
      p = 0
      game_loop do
        gun.power += 1
        m = gun.hit
        p = gun.power
      end
    end
  end

  # --- private methods ---

  def test_a_private_method_called_with_a_receiver_stops_as_ruby_raises
    stops("secret.bump, bump private", /private method 'bump' called for an instance of CompiledSecret \(NoMethodError\)/,
          passes: 2, on: COMPILER) do
      secret = CompiledSecret.new
      n = 0
      game_loop do
        n += 1
        secret.bump if n > 1
      end
    end
  end

  def test_a_private_method_called_inside_its_object_runs
    agrees("secret.bump_self", reads: %i[m], passes: 3, on: COMPILER) do
      secret = CompiledSecret.new
      m = 0
      game_loop do
        secret.bump_self
        m = secret.count
      end
    end
  end

  # --- which method a name reaches ---

  def test_a_part_s_own_raise_loop_and_not_are_its_methods
    agrees("namesake.go and !namesake", reads: %i[m r], passes: 2, on: COMPILER) do
      namesake = CompiledNamesake.new
      m = r = 0
      game_loop do
        namesake.go
        r = !namesake ? 1 : 2
        m = namesake.count
        r += namesake.rounds * 10
      end
    end
  end

  def test_a_method_made_by_define_method_is_built_and_one_made_by_forwardable_is_run_while_building
    # `made` is one. Ruby is not asked: a test's Ractor cannot call a class's `define_method`.
    played = played_game(3, :compiled) do
      made = CompiledMadeMethods.new
      m = 0
      game_loop { m += made.made }
    end

    assert_equal 3, played[:m]
    # One made by `forwardable` is run while the game builds, since it reads only what setup holds
    # (SetupHelpers).
    forwarded = played_game(3, :compiled) do
      made = CompiledMadeMethods.new
      m = 0
      game_loop { m += made.items_size }
    end

    assert_equal 6, forwarded[:m]
  end

  def test_a_comparable_order_of_nil_on_a_played_test_stops_the_game
    stops("<=> giving nil under a test the game makes", /comparison of CompiledOddRank with CompiledOddRank failed/, passes: 3, on: COMPILER) do
      rank = CompiledOddRank.new(1)
      other = CompiledOddRank.new(3)
      m = 0
      game_loop do
        rank.n += 49
        m += 1 if rank < other
      end
    end
  end

  def test_a_return_under_a_test_the_game_makes
    agrees("return 0 if number.negative?", reads: %i[a b c d], passes: 4, on: COMPILER) do
      guard = CompiledGuard.new
      x = -2
      a = b = c = d = 0
      game_loop do
        x += 37
        a = guard.held(x)
        b = guard.held(x - 80)
        c = guard.step(x)
        d = guard.steps
      end
    end
  end

  def test_a_return_inside_a_loop_of_the_method
    agrees("return step if ... inside while", reads: %i[a b w], passes: 5, on: COMPILER) do
      search = CompiledSearch.new
      x = 0
      a = b = w = 0
      game_loop do
        x += 3
        a = search.first_multiple(x, 4)
        b = search.first_multiple(x, 13)
        w = search.walked
      end
    end
  end

  def test_a_return_inside_a_loop_in_a_loop_of_the_method
    agrees("return inside 3.times { 4.times { ... } }", reads: %i[a w], passes: 6, on: COMPILER) do
      search = CompiledSearch.new
      g = 0
      a = w = 0
      game_loop do
        g += 1
        a = search.pair_reaching(g)
        w = search.walked
      end
    end
  end

  def test_a_return_in_a_known_loop_inside_a_loop_the_game_runs
    agrees("return in 3.times in a while", reads: %i[a w], passes: 3, on: COMPILER) do
      search = CompiledSearch.new
      n = 0
      a = w = 0
      game_loop do
        n += 1
        a = search.known_in_played(n)
        w = search.walked
      end
    end
  end

  def test_a_method_ending_in_a_loop_left_by_return
    agrees("loop do ... return i if ... end", reads: %i[a w], passes: 3, on: COMPILER) do
      search = CompiledSearch.new
      n = 0
      a = w = 0
      game_loop do
        n += 1
        a = search.past(n) + search.past(n + 1)
        w = search.walked
      end
    end
  end

  def test_next_in_a_game_block_ends_the_pass
    agrees("next if n.odd?", reads: %i[m n k], passes: 5, on: COMPILER) do
      n = 0
      m = 0
      k = 0
      game_loop do
        n += 1
        next if n.odd?

        m += 1
        next unless n > 2

        k += m
      end
    end
  end

  def test_a_data_member_read_each_pass
    agrees("reading.x", reads: %i[m], passes: 2, on: COMPILER) do
      reading = CompiledReading.new(x: 5)
      m = 0
      game_loop { m += reading.x }
    end
  end

  # A part only the game block's instance variable holds: no local of setup reaches it, so no
  # write of its fields can be kept, and a read is what setup left.
  def test_a_field_of_a_part_only_an_instance_variable_holds_is_read
    agrees("@reading.x", reads: %i[m], passes: 2, on: COMPILER) do
      @reading = CompiledReading.new(x: 5)
      m = 0
      game_loop { m += @reading.x }
    end
  end

  # A routine's locals are one set for the game, so a `call` back into the routine while one of
  # them still holds a number the game works out would overwrite it; Ruby gives each call its own.
  def test_a_call_back_into_a_routine_whose_local_lives_across_it_is_refused_for_now
    refused("n = d * 10 + 1; call :deeper; m = m * 100 + n", /`call` that can come back to the routine it is in/, on: :compiled) do
      d = 0
      m = 0
      func :deeper do
        n = (d * 10) + 1
        if d < 2
          d += 1
          call :deeper
        end
        m = (m * 100) + n
      end
      game_loop do
        d = 0
        m = 0
        call :deeper
      end
    end
  end

  def test_a_call_back_through_another_routine_with_an_object_living_across_it_is_refused_for_now
    refused("c = CompiledPoint.new(d, 0); c.x += 1; call :other", /`call` that can come back to the routine it is in/, on: :compiled) do
      d = 0
      m = 0
      func :first do
        c = CompiledPoint.new(d, 0)
        c.x += 1
        call :other
        m += c.x
      end
      func :other do
        if d < 2
          d += 1
          call :first
        end
      end
      game_loop do
        d = 0
        m = 0
        call :first
      end
    end
  end

  def test_a_routine_called_twice_in_a_pass_with_a_local_of_its_own
    agrees("call :count; call :count", reads: %i[m], passes: 2, on: COMPILER) do
      k = 0
      m = 0
      func :count do
        c = CompiledPoint.new(k, 0)
        c.x += 1
        m += c.x
      end
      game_loop do
        k += 1
        call :count
        call :count
      end
    end
  end

  # `&.` on nil is nil, and asks nothing: its arguments are not worked out either.
  def test_safe_navigation_on_nil_and_on_an_object
    agrees("prev&.x || 0, and &. on a part", reads: %i[m n k], passes: 3, on: COMPILER) do
      lamp = CompiledLamp.new
      point = CompiledPoint.new(4, 0)
      gone = nil
      k = 0
      m = n = 0
      game_loop do
        prev = nil
        m += prev&.x || 0
        m += point&.x || 100
        gone&.switch(k += 1)
        lamp&.switch
        n = lamp.lit
        k += 1
      end
    end
  end

  def test_safe_navigation_on_a_struct_made_each_pass
    agrees("v = CompiledPoint.new(k, 1); v&.x += 2", reads: %i[m], passes: 3, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = CompiledPoint.new(k, 1)
        prev = nil
        prev&.x += 5
        v&.x += 2
        m += v.x + (prev&.y || 0)
      end
    end
  end

  # The copy a parameter keeps is left out only where the method reads it before what it was given
  # from can change (IR::UnneededCopies); here the method changes it first.
  def test_a_parameter_keeps_its_number_when_the_method_changes_what_it_was_given_from
    agrees("keep(@x) where keep does @x += 5, then reads its parameter", reads: %i[m], passes: 3, on: COMPILER) do
      part = CompiledArgumentChanger.new
      m = 0
      game_loop do
        part.keep_own
        m = (m * 10) + part.m
      end
    end
  end

  # A true or false handed to a parameter is kept as Ruby keeps it, where the method changes what it was worked out
  # from before it reads it, and where it does not.
  def test_a_flag_parameter_keeps_its_answer_when_the_method_changes_what_it_was_given_from
    agrees("flip_then_read(now: !@white), read(now: !@white)", reads: %i[m], passes: 4, on: COMPILER) do
      part = CompiledFlagChanger.new
      m = 0
      game_loop do
        part.flip_own
        part.read_own
        part.flip
        part.read_own
        m = part.m
      end
    end
  end

  # A true or false handed to a parameter at many calls needs no variable for each call where the method reads it
  # before what it was worked out from can change, as a number handed to one needs none (IR::UnneededCopies): a game
  # that hands one to a method it calls many times would otherwise fill the console's memory.
  def test_a_flag_parameter_read_at_once_keeps_no_variable_for_each_call
    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    one = variable_count do
      part = CompiledFlagChanger.new
      game_loop do
        part.flip
        part.read_own
      end
    end
    eight = variable_count do
      part = CompiledFlagChanger.new
      game_loop do
        part.flip
        part.read_own
        part.read_own
        part.read_own
        part.read_own
        part.read_own
        part.read_own
        part.read_own
        part.read_own
      end
    end
    assert_equal one, eight, "8 calls kept #{eight - one} more variables than 1"
  end

  # A side of a test that reads the parameter in its first lines reads it before anything the side goes on to do.
  def test_a_parameter_read_first_on_a_side_of_a_test_keeps_no_variable_for_each_call
    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    one = variable_count do
      ticks = 0
      func(:tick) { ticks += 1 }
      part = CompiledRinger.new(self)
      game_loop do
        part.toggle
        part.chime_own
      end
    end
    four = variable_count do
      ticks = 0
      func(:tick) { ticks += 1 }
      part = CompiledRinger.new(self)
      game_loop do
        part.toggle
        part.chime_own
        part.chime_own
        part.chime_own
        part.chime_own
      end
    end
    assert_equal one, four, "4 calls kept #{four - one} more variables than 1"
  end

  def test_a_parameter_read_first_on_a_side_of_a_test_answers_as_ruby_does
    agrees("chime(@n + 1) twice, on every other pass", reads: %i[m], passes: 5, on: COMPILER) do
      ticks = 0
      func(:tick) { ticks += 1 }
      part = CompiledRinger.new(self)
      m = 0
      game_loop do
        part.toggle
        part.chime_own
        part.chime_own
        m = part.n
      end
    end
  end

  # An item put in an Array changes no number, so a parameter read by a test after one needs no variable either.
  def test_a_parameter_read_after_an_item_is_put_in_an_array_keeps_no_variable_for_each_call
    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    one = variable_count do
      part = CompiledQueuer.new
      game_loop do
        part.clear
        part.toggle
        part.show_own
      end
    end
    four = variable_count do
      part = CompiledQueuer.new
      game_loop do
        part.clear
        part.toggle
        part.show_own
        part.show_own
        part.show_own
        part.show_own
      end
    end
    assert_equal one, four, "4 calls kept #{four - one} more variables than 1"
  end

  # A local given a number keeps it in a copy as a parameter does. The copy is left out only where one `set` writes it,
  # and calls of a method share one variable for the local (Builder#local_copy_for), set once for each call: it is kept,
  # one variable for all the calls, where alone it would be worked out in place. A drop pass that judged each `set` of
  # a variable apart would bring that back.
  def test_calls_of_a_method_whose_local_is_read_at_once_share_one_variable_for_it
    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    one = variable_count do
      part = CompiledQueuer.new
      game_loop do
        part.clear
        part.toggle
        part.show_kept
      end
    end
    four = variable_count do
      part = CompiledQueuer.new
      game_loop do
        part.clear
        part.toggle
        part.show_kept
        part.show_kept
        part.show_kept
        part.show_kept
      end
    end
    # The calls share one variable for the local (Builder#local_copy_for), so what each call's copy could not
    # leave out is one variable, never one for each call.
    assert_operator four, :<=, one + 1, "4 calls kept #{four - one} more variables than 1"
  end

  # A local set on a side of a test is a variable for the code after the side, which reads nothing of it here: no
  # variable is kept for it.
  def test_a_local_set_on_a_side_and_never_read_after_it_keeps_no_variable
    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    none = variable_count do
      part = CompiledQueuer.new
      game_loop do
        part.clear
        part.toggle
      end
    end
    four = variable_count do
      part = CompiledQueuer.new
      game_loop do
        part.clear
        part.toggle
        part.show_first
        part.show_first
        part.show_first
        part.show_first
      end
    end
    assert_equal none, four, "4 calls kept #{four - none} more variables than none"
  end

  # A variable left out is left out of everything the program says of its variables: a fraction's place among them.
  def test_a_fraction_left_out_is_no_fraction_of_the_program
    program = built_program(:compiled) do
      m = 0
      game_loop do
        m += 1
        if m > 3
          f = 1.5
          g = m
        end
        k = m * 0.5
        m += 1 if k > 100
      end
    end
    named = Set.new
    program.walk do |node|
      case node.kind
      when :set then named << node.var
      when :var_ref then named << node.name
      end
    end
    assert_empty program.fraction_vars.to_a.map(&:first).reject { |name| named.include?(name) }, "a fraction no node names: #{program.fraction_vars.inspect}"
  end

  # A local's copy handed to a status bar and to a sprite, which the build places after the game's lines are recorded,
  # shows what the same numbers handed straight show, pass by pass.
  def test_a_local_handed_to_a_status_bar_and_a_sprite_shows_as_the_number_handed_straight
    kept = passes_seen do
      bar, ship, top = TestMethods.bar_and_ship(self)
      k = 0
      game_loop do
        k += 1
        row = top - (k % 8)
        bar.move_to(row)
        x = (k * 3) % 100
        ship.x = x
        ship.y = x / 2
      end
    end
    straight = passes_seen do
      bar, ship, top = TestMethods.bar_and_ship(self)
      k = 0
      game_loop do
        k += 1
        bar.move_to(top - (k % 8))
        ship.x = (k * 3) % 100
        ship.y = ((k * 3) % 100) / 2
      end
    end
    assert_operator straight.uniq.size, :>, 2, "the picture must change as the game plays"
    assert_equal straight, kept
  end

  def test_a_parameter_read_after_an_item_is_put_in_an_array_answers_as_ruby_does
    agrees("show(@lit * 2) twice a pass", reads: %i[m], passes: 5, on: COMPILER) do
      part = CompiledQueuer.new
      m = 0
      game_loop do
        part.toggle
        part.show_own
        part.show_own
        m = (m * 10) + part.size
      end
    end
  end

  # A test that reads the parameter works it out before either side runs, so what a side does cannot change the
  # answer, and the parameter needs no variable for each call either.
  def test_a_flag_parameter_read_by_a_test_keeps_no_variable_for_each_call
    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    one = variable_count do
      ticks = 0
      func(:tick) { ticks += 1 }
      part = CompiledRinger.new(self)
      game_loop do
        part.toggle
        part.ring_own
      end
    end
    eight = variable_count do
      ticks = 0
      func(:tick) { ticks += 1 }
      part = CompiledRinger.new(self)
      game_loop do
        part.toggle
        part.ring_own
        part.ring_own
        part.ring_own
        part.ring_own
        part.ring_own
        part.ring_own
        part.ring_own
        part.ring_own
      end
    end
    assert_equal one, eight, "8 calls kept #{eight - one} more variables than 1"
  end

  # Ruby's number asks the object, which may have an `==` of its own; a flag, a Symbol and nil never do.
  def test_numbers_compared_with_objects
    agrees("k == plain; near == k; k == near; 2 == near; k != near; case k when near", reads: %i[e f], passes: 4, on: COMPILER) do
      plain = MethodPlain.new(1)
      pair = MethodPair.new(1, 2)
      near = MethodNear.new(2)
      holder = MethodHolder.new(MethodNear.new(3))
      k = 0
      e = f = 0
      flag = false
      game_loop do
        k += 1
        flag = !flag
        e += 1 if k == plain
        e += 2 if plain == k
        e += 4 if k != plain
        e += 8 if k == pair
        e += 16 if flag == plain
        e += 32 if flag != plain
        e += 64 if nil == plain || :a == plain
        e += 128 if k.eql?(plain) || k.equal?(plain)
        e += 256 if plain != k
        e += 512 if k == holder.near
        f += 1 if k == near
        f += 10 if near == k
        f += 100 if k != near
        f += 1000 if 2 == near
        near.at += 1 if k == 3
        f += 10_000 if 3 == near
        holder.near = MethodNear.new(k)
        f += 100_000 if MethodNear.new(k) == k
        f += 1_000_000 if k == MethodNear.new(k)
      end
    end
  end

  # A method's last line with no `else`, a `return` with no value and an answer worked out are nothing
  # where no caller reads what the method gives.
  def test_a_method_whose_answer_no_caller_reads
    agrees("dropper.bump", reads: %i[a b], passes: 6, on: COMPILER) do
      dropper = CompiledDropper.new
      a = 0
      b = 0
      game_loop do
        dropper.bump
        dropper.leave(2)
        dropper.double
        a = dropper.n
        b = dropper.double
      end
    end
  end

  # `return` on the right of `&&` leaves the method only where the left holds, and an operator's and a
  # writer's answers are read by nothing.
  def test_a_return_on_the_right_of_and_and_answers_ruby_ignores
    agrees("dropper << a", reads: %i[a b c d], passes: 5, on: COMPILER) do
      dropper = CompiledDropper.new
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        dropper << a
        dropper.skip(6)
        b = (b * 10) + dropper.either(4)
        c = dropper.n
        d += (dropper.level = a)
        d += dropper.n
      end
    end
  end

  # `part[0] += 1` gives what it assigned, not what the part gives at that place after.
  def test_an_assignment_by_an_operator_gives_what_it_assigned
    agrees("x = (part[0] += 1)", reads: %i[a b c], passes: 5, on: COMPILER) do
      part = CompiledIndexed.new
      a = 0
      b = 0
      c = 0
      game_loop do
        x = (part[0] += 1)
        a += x
        b += (part[2] = a)
        y = (part.n += 3)
        c += y + part.n
      end
    end
  end

  # A test, a profile and a save read a setup local's number by its name, so a local of the same name in
  # a method, met first, does not take it.
  def test_a_local_of_a_method_leaves_a_setup_local_its_name
    agrees("b = given > 2", reads: %i[a b], passes: 5, on: COMPILER) do
      namer = CompiledNamer.new
      a = 0
      b = 0
      game_loop do
        a += 1
        picked = namer.pick(a)
        b += picked
      end
    end
  end

  # --- keywords ---

  def test_keywords_given_left_out_and_a_default_reading_another_parameter
    agrees("part.show(2), show(3, now: true), show(a, now: m.odd?, by: 7)", reads: %i[a m], passes: 4, on: COMPILER) do
      part = MethodKeywords.new(1, step: 4)
      a = 0
      m = 0
      game_loop do
        a += 1
        m += part.show(2)
        m += part.show(3, now: true)
        m += part.show(a, by: a * 3, now: m.odd?)
        m += part.need(amount: a) + part.need(twice: a > 2, amount: 1)
      end
    end
  end

  # A Hash of Symbols the game keeps as setup left it, given as `**settings`, is the keywords written out.
  def test_keywords_given_from_a_hash_of_setup_with_a_double_splat
    agrees("part.show(a, **settings), show(2, **none), show(3, by: 1, **settings)", reads: %i[a m], passes: 4, on: COMPILER) do
      part = MethodKeywords.new(1, step: 4)
      settings = { now: true, by: 7 }
      none = {}
      a = 0
      m = 0
      game_loop do
        a += 1
        m += part.show(a, **settings)
        m += part.show(2, **none)
        m += part.show(3, by: 1, **settings)
      end
    end
  end

  def test_new_given_keywords_with_a_default_reading_another
    agrees("MethodKeywords.new(m, step: 3)", reads: %i[m], passes: 3, on: COMPILER) do
      m = 1
      game_loop do
        made = MethodKeywords.new(m, step: m % 4)
        other = MethodKeywords.new(2, more: m)
        m += made.n + made.step + made.more + other.more + other.step
      end
    end
  end

  def test_a_keyword_the_method_does_not_take_stops_as_ruby_raises
    stops("part.show(1, later: 2, sooner: 3)", /unknown keywords: :later, :sooner \(ArgumentError\)/, passes: 3, on: COMPILER) do
      part = MethodKeywords.new(0)
      n = 0
      game_loop do
        n += 1
        part.show(1, later: 2, now: true, sooner: 3) if n > 1
      end
    end
  end

  def test_a_keyword_left_out_that_the_method_needs_stops_as_ruby_raises
    stops("part.need(twice: true)", /missing keyword: :amount \(ArgumentError\)/, passes: 3, on: COMPILER) do
      part = MethodKeywords.new(0)
      n = 0
      game_loop do
        n += 1
        part.need(twice: true) if n > 1
      end
    end
  end

  # --- a part's class ---

  def test_a_constant_and_a_method_of_a_part_s_class
    agrees("self.class::STEP and self.class.shown", reads: %i[m k], passes: 3, on: COMPILER) do
      one = MethodClassy.new
      two = MethodClassyOwnStep.new
      three = MethodClassyParentStep.new
      m = 0
      k = 0
      game_loop do
        [one, two, three].each(&:step)
        m = (one.n * 10_000) + (two.n * 100) + three.n + one.shown + two.shown
        k = (two.class::STEP * 10) + three.class::STEP
      end
    end
  end

  # --- ensure ---

  def test_an_ensure_runs_after_the_last_line_and_after_return
    agrees("part.guarded(a), its ensure after either", reads: %i[a k m], passes: 5, on: COMPILER) do
      part = MethodEnsured.new
      a = 0
      k = 0
      m = 0
      game_loop do
        a += 2
        m += part.guarded(a % 7)
        k = part.now
        part.guarded(1)
        k += part.now * 10
        m += part.either(a % 5) * 1000
        k += part.now * 100
      end
    end
  end

  def test_the_answer_of_return_is_read_before_the_ensure_changes_it
    agrees("return @n; ensure @n = 0", reads: %i[m], passes: 3, on: COMPILER) do
      part = MethodEnsured.new
      m = 0
      game_loop do
        part.guarded(9)
        m += part.kept + part.n + part.emptied
      end
    end
  end

  def test_an_ensure_after_a_stop_stops_as_ruby_raises
    stops("part.stopped(a)", /too far/, passes: 4, on: COMPILER) do
      part = MethodEnsured.new
      a = 0
      game_loop do
        a += 1
        part.stopped(a)
      end
    end
  end

  def test_an_ensure_that_does_more_than_set_a_variable_is_refused
    refused("ensure @n += 1", /An `ensure` that does more than set a variable to a value/, on: :compiled) do
      part = MethodEnsured.new
      m = 0
      game_loop { m += part.counted }
    end
    refused("a line of the body refused", /`frozen\?` on Integer cannot run|cannot run on the console yet/, on: :compiled) do
      part = MethodEnsured.new
      m = 0
      game_loop { m += part.guarded(9); part.refused_inside }
    end
    refused("rescue in a method", /`rescue` in a method/, on: :compiled) do
      part = MethodEnsured.new
      m = 0
      game_loop { m += part.rescued }
    end
  end

  # Ruby hands keywords to a method that takes none as a Hash, which the compiler does not build.
  def test_keywords_given_to_a_method_that_takes_none_are_refused
    refused("part.plain(1, now: true)", /Keywords given to `plain`, which takes none,/, on: :compiled) do
      part = MethodKeywords.new(0)
      m = 0
      game_loop { m += part.plain(1, now: true) }
    end
    refused("part.show(1, \"now\" => true)", /A keyword that is not a Symbol, given to `show`,/, on: :compiled) do
      part = MethodKeywords.new(0)
      m = 0
      game_loop { m += part.show(1, "now" => true) }
    end
  end

  # A tiled screen of red under a green status bar two rows tall and a white sprite, set up by +game+: the bar, the
  # sprite and the bar's lowest top.
  def self.bar_and_ship(game)
    game.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      image(:ship, "#" => :white) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      top = screen_height - 16
      [status_bar(:score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: top), sprite(:ship, at: [10, 10]), top]
    end
  end

  # The picture of each of 20 passes of +game+, built on the compiler.
  private def passes_seen(&game)
    program = built_program(:compiled, &game)
    seen = []
    player = game_player
    player.each_vblank { seen << player.screen.shown.hash }
    player.run(program, frames: 20)
    seen
  end

  # How many variables +game+, built on the compiler, keeps: each name the program reads or writes, as the build's
  # memory check counts them.
  private def variable_count(&game)
    names = Set.new
    built_program(:compiled, &game).walk do |node|
      case node.kind
      when :set then names << node.var
      when :var_ref then names << node.name
      end
    end
    names.size
  end
end
