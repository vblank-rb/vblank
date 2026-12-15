# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part for the programs about calls, blocks and constants.
class RefusedLineP
  def initialize(n) = @n = n
  attr_accessor :n
  def both(a, b) = a + b
  def kw(a:) = a
end

# A value for the programs about calls, blocks and constants.
RefusedLinePt = Struct.new(:x, :y)

# A part for the programs about tests.
class RefusedTestCoerce
  def coerce(o) = [o, 3]
  def initialize = @n = 1
  attr_accessor :n
end

# A value for the programs about tests.
RefusedTestPt = Struct.new(:x, :y)

# A part for the programs about loops and jumps.
class RefusedJumpP
  def initialize(n) = @n = n
  attr_accessor :n
  def verb_leave(game, v); game.every(2) { return 5 if v > 2; @n += 1 }; 3; end
  def two(v); if v > 2 then return; end; 5; end
  def many(v); return 1, 2 if v > 2; 3; end
end

# A part for the programs about reads of Arrays.
class RefusedReadP
  def initialize(n) = @n = n
  attr_accessor :n
  def takes(xs) = xs.size
  def coerce(o) = [o, 1]
end

# A part for the programs about branches.
class RefusedBranchP
  def initialize(n) = @n = n
  attr_accessor :n
end

# A part for the programs about branches.
class RefusedBranchNot
  def initialize(n) = @n = n
  attr_accessor :n
  def ! = true
end

# A value for the programs about branches.
RefusedBranchPt = Struct.new(:x, :y)

# A part for the programs about Arrays in places.
class RefusedRowP
  def initialize(n) = @n = n
  attr_accessor :n
  def items = @n
  define_method(:made_by) { 3 }
end

# A part for the programs about objects made as the game plays.
class RefusedMadeP
  def initialize(n) = @n = n
  attr_accessor :n
  def go(a, b = 2) = @n + a + b
  def rest(*a) = 3
  def none = 4
  def empty; end
  def secret = 5
  private :secret
  def guarded = 6
  protected :guarded
  def ask(other) = other.guarded + self.secret
end

# A part for the programs about objects made as the game plays.
class RefusedMadeOuter
  def ask(o) = o.guarded
  def initialize = @z = 1
end

# A part for the programs about objects made as the game plays.
class RefusedMadeNoInit; attr_accessor :a; end

# A part for the programs about objects made as the game plays.

# A part for the programs about objects made as the game plays.
class RefusedMadeHand; def initialize(o) = (@o = 1; o.take(self)); attr_reader :o; end

# A part for the programs about objects made as the game plays.
class RefusedMadeTaker; def initialize = @t = 1; def take(x) = @t += 1; attr_reader :t; end

# A part for the programs about objects made as the game plays.
class RefusedMadeEx < ArgumentError; end

# A part for the programs about objects made as the game plays.
class RefusedMadeSelfCopy; def initialize(n) = (@n = n; @c = dup); attr_reader :n; end

# A part for the programs about objects made as the game plays.
class RefusedMadeNewField; def initialize(n) = @n = n; def late = @late = 3; attr_reader :n; end

# A part for the programs about objects made as the game plays.
class RefusedMadeRank; include Comparable; def initialize(n) = @n = n; attr_accessor :n; def <=>(o) = o.is_a?(RefusedMadeRank) ? n <=> o.n : nil; end

# A part for the programs about objects made as the game plays.
class RefusedMadeCNil; include Comparable; def initialize(n) = @n = n; attr_accessor :n; def <=>(o) = nil; end

# A value for the programs about objects made as the game plays.
RefusedMadePt = Struct.new(:x, :y)

# A value for the programs about objects made as the game plays.
RefusedMadeKpt = Struct.new(:x, :y, keyword_init: true)

# A value for the programs about objects made as the game plays.
class RefusedMadeInitPt < Struct.new(:x); def initialize(a) = super(a + 1); end

# A value for the programs about objects made as the game plays.
RefusedMadeDt = Data.define(:x, :y)

# A value for the programs about objects made as the game plays.
class RefusedMadeInitDt < Data.define(:x); def initialize(x:) = super(x: x + 1); end

# A part for the programs about one of several objects.
class RefusedChosenA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
  def kind_of_thing = "str"
  def game(g) = g
end

# A part for the programs about one of several objects.
class RefusedChosenB
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 2
  def kind_of_thing = "other"
  def game(g) = g
end

# A part for the programs about one of several objects.
class RefusedChosenSelf; def initialize(g) = (@g = 1; @me = self); attr_reader :g; end

# A module for the programs about one of several objects.
module RefusedChosenKeptParts; LIST = [RefusedChosenB.new(3)].freeze; end

# A part for the programs about values that may be nil.
class RefusedMaybeA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
end

# A part for the programs about values that may be nil.
class RefusedMaybeMM
  def initialize(n) = @n = n
  attr_accessor :n
  def method_missing(name, *a) = name == :hit ? 3 : super
end

# A part for the programs about values that may be nil.
class RefusedMaybeOwnCase
  def self.===(o) = true
end

# A part for the programs about once and make-once.
class RefusedOnceA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
  def mk = @mk ||= RefusedOnceC.new(@n)
  def mk5 = @mk5 ||= 5
  def lazy(g, v) = g.once { v }
end

# A part for the programs about once and make-once.
class RefusedOnceC; def initialize(n) = @n = n; attr_accessor :n; def up = @n += 1; def once_here(g) = g.once { 3 };  def late = @late ||= 4; end

# A part for the programs about objects kept in places.
class RefusedHeldA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
end

# A part for the programs about objects kept in places.
class RefusedHeldB
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 2
end

# A part for the programs about objects kept in places.
class RefusedHeldVar; def initialize(k) = (@k = k; @x = 1 if k > 1); attr_accessor :k, :x; end

# A part for the programs about objects kept in places.
class RefusedHeldIn; def initialize(o) = @o = o; attr_reader :o; end

# A part for the programs about objects kept in places.
class RefusedHeldSelfNew; def initialize(n) = (@n = n; @in = RefusedHeldIn.new(self)); attr_reader :n; end

# A part for the programs about objects kept in places.
class RefusedHeldUndef; def initialize(n) = @n = n; attr_accessor :n; undef_method :dup, :==; end

# A part for the programs about objects kept in places.
class RefusedHeldLate; def initialize(n) = (@n = n; @o = nil); attr_accessor :n, :o; def set(x) = @o = x; end

# A part for the programs about objects kept in places.
class RefusedHeldArrF; def initialize(n) = (@q = [n]; @q << 1; @n = n); attr_reader :q; end

# A value for the programs about objects kept in places.
RefusedHeldPt = Struct.new(:x, :y)

# A value for the programs about objects kept in places.
RefusedHeldV = Struct.new(:x)

# A part for the programs about choices and rows.
class RefusedMixedMatch; def self.===(o) = o > 3; end

# A part for the programs about defaults and endings.
class RefusedRestRecEq; def initialize(n) = @n = n; attr_accessor :n; def ==(o) = o == self; end

# A part for the programs about defaults and endings.
class RefusedRestUEq; def initialize(n) = @n = n; attr_accessor :n; undef_method :==; end

# A part for the programs about defaults and endings.
class RefusedRestB; def initialize(n) = @n = n; attr_accessor :n; end

# A part for the programs about numbers.
class RefusedNumberLeaves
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
class RefusedSecondA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
  def mk = @mk ||= RefusedSecondB.new(1)
end

# A part for the programs about objects, rooms and Arrays.
class RefusedSecondB
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 2
end

# A part for the programs about objects, rooms and Arrays.
class RefusedSecondHold; def initialize(x) = @x = x; attr_accessor :x; end

# A value for the programs about objects, rooms and Arrays.
RefusedSecondPt = Struct.new(:x, :y)

# A part for the programs about symbols and ends.
class RefusedThirdUndef; def initialize(n) = @n = n; attr_accessor :n; undef_method :raise; def rs(v) = v > 2 ? raise("x") : 3; end

# A part for the programs about onces and rooms.
class RefusedFourthA
  def initialize(n) = @n = n
  attr_accessor :n
  def hit = @n += 1
  def lazy(g, v) = g.once { v }
  def two(g, v) = g.once { v > 0 ? RefusedFourthC.new(v) : nil }
  def mk(v) = @mk ||= RefusedFourthC.new(v)
  def whole(g) = g.once { copy_of(self) }
  def copy_of(a) = a.n + 1
end

# A part for the programs about onces and rooms.
class RefusedFourthC; def initialize(n) = @n = n; attr_accessor :n; def up = @n += 1; def lazy5 = @l ||= 5; end

# A part for the programs about onces and rooms.
class RefusedFourthD; def initialize(n, o) = (@n = n; @o = o); attr_accessor :n, :o; end

# A value for the programs about onces and rooms.
RefusedFourthV = Struct.new(:x)

# What the plain Ruby compiler does not build, refused in words that name it, and Ruby's own errors,
# which stop the game with Ruby's words. One program for each refusal or stop that no other test
# meets.
class TestRefusals < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, *Object.constants.grep(/\ARefused/).map(&:to_s)]

  def test_lines_blocks_and_arguments
    refused("block opt", /A block that takes `\|i = 2\|`/, on: :compiled) { m = 0; game_loop { m += 1; 3.times { |i = 2| m += i } } }
    refused("a,b of changing", /An Array that the game changes, taken apart into a block's names,/, on: :compiled) { m = 0; xs = [1,2]; game_loop { m += 1; xs[0] = m; [xs].each { |a, b| m += a } } }
    refused("expr::X", /`pr::ARR`/, on: :compiled) { m = 0; pr = RefusedLineP.new(1); game_loop { m += pr::ARR } }
    refused("[*m]", /`\*m`/, on: :compiled) { m = 0; game_loop { m += 1; m += [*m, 1].size } }
    refused("[choice]", /One of several objects, in a written-out Array,/, on: :compiled) { m = 0; a = RefusedLineP.new(1); b = RefusedLinePt.new(1, 2); @c = a; game_loop { m += 1; @c = m.even? ? a : b; [@c, 1].each { |x| m += 1 } } }
    refused("&blk", /`&blk` given to `each_with_index`/, on: :compiled) { m = 0; blk = proc { |x| m += x }; game_loop { m += 1; [1].each_with_index(&blk) } }
    refused("clamp 1 arg", /`clamp` given 1 arguments/, on: :compiled) { m = 0; n = 0; game_loop { m += 1; n = m.clamp(3) } }
    refused("2 < flag", /`>` on TrueClass/, on: :compiled) { m = 0; game_loop { m += 1; m += 1 if 2 < (m > 1) } }
    refused("raise m", /`raise` of words the game works out/, on: :compiled) { m = 0; game_loop { m += 1; raise m if m > 4 } }
    stops("raise", /unhandled exception \(RuntimeError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; raise if m > 2 } }
    stops("raise K", /ArgumentError \(ArgumentError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; raise ArgumentError if m > 2 } }
    refused("raise K.new", /`raise` given `ArgumentError, "x", \[\]`/, on: :compiled) { m = 0; game_loop { m += 1; raise ArgumentError, "x", [] if m > 2 } }
    refused("state.is_a 3", /`is_a\?` given 3/, on: :compiled) { m = 0; st = :a; game_loop { m += 1; st = :b if m > 2; m += 1 if st.is_a?(3) } }
    refused("state.size", /`size` on a Symbol the game works out/, on: :compiled) { m = 0; st = :a; game_loop { m += 1; st = :b if m > 2; m += st.size } }
    refused("state.==(1,2)", /`==` given 2 arguments/, on: :compiled) { m = 0; st = :a; game_loop { m += 1; st = :b if m > 2; m += 1 if st.==(:a, :b) } }
    refused("f(*xs)", /`\*xs`/, on: :compiled) { m = 0; pr = RefusedLineP.new(1); xs = [1, 2]; game_loop { m += 1; xs[0] = m; m += pr.both(*xs) } }
    refused("f(**h)", /`\*\*h`/, on: :compiled) { m = 0; pr = RefusedLineP.new(1); h = { "a" => 1 }; game_loop { m += pr.kw(**h) } }
    refused("instance_eval", /`instance_eval`/, on: :compiled) { m = 0; game_loop { m += 1; instance_eval { m += 1 } } }
    refused("call m, table", /wrong number of arguments \(given 2, expected 1\)/, on: :compiled) { m = 0; func(:a) { m += 1 }; game_loop { m += 1; call m, [:a, :a] } }
  end

  def test_numbers_tests_and_cases
    refused("x.nil?(1)", /`nil\?` on Integer/, on: :compiled) { m = 0; game_loop { m += 1; m += 1 if m.nil?(1) } }
    refused("<=>()", /wrong number of arguments \(given 2, expected 1\)/, on: :compiled) { m = 0; game_loop { m += 1; m += m.<=>(1, 2) } }
    refused("m < Infinity", /`<` between a whole number and a fraction, one of them worked out as the game plays \(write both as fractions with `.to_f`/, on: :compiled) { m = 0; game_loop { m += 1; m += 1 if m < Float::INFINITY } }
    stops("m / 0", /divided by 0 \(ZeroDivisionError\)/, passes: 4, on: COMPILER) { m = n = k = 0; game_loop { m += 1; n = m / 0 if m > 2 } }
    refused("scene case no subject", /This `case` cannot run a scene, because it has no number to pick by\. A `case` that runs sc/, on: :compiled) { m = 0; scene(:a) { m += 1 }; scene(:b) { m += 2 }; game_loop { m += 1; case when m > 2 then call :a; when m > 1 then call :b; end } }
    refused("scene case func", /This `case` cannot run a scene, because `call :b` on the `when 2` side calls no scene\. A `/, on: :compiled) { m = 0; scene(:a) { m += 1 }; func(:b) { m += 2 }; game_loop { m += 1;  case m when 1 then call :a; when 2 then call :b; end } }
    refused("scene case fn3", /This `case` cannot run a scene, because the `when 2` side is not one `call` and nothing el/, on: :compiled) { m = 0; scene(:a) { m += 1 };  game_loop { m += 1;  case m when 1 then call :a; when 2 then call(m > 2 ? :a : :a); end } }
    refused("scene case when :a", /This `case` cannot run a scene, because `when :x` is not a whole number, and it picks by o/, on: :compiled) { m = 0; scene(:a) { m += 1 }; scene(:b) { m += 2 }; game_loop { m += 1;  case m when 1 then call :a; when :x then call :b; end } }
    refused("when xs", /`==` on an Array that the game changes, written this way,/, on: :compiled) { m = 0; xs = [1]; game_loop { m += 1; xs[0] = m; case m when xs then m += 10 else m += 1 end; case xs when [1] then m += 2 end } }
    refused("part coerce in range", /A Range in a `when` on a RefusedTestCoerce/, on: :compiled) { m = 0; pr = RefusedTestCoerce.new; game_loop { m += 1; pr.n += 1; case pr when 1..3 then m += 10 else m += 2 end } }
    refused("made in range", /A Range in a `when` on an object made as the game plays/, on: :compiled) { m = 0; game_loop { m += 1; pr = RefusedTestPt.new(m, 1); pr.x += 1; case pr when 1..3 then m += 10 else m += 2 end } }
    refused("st in sym range", /A Range of names tested on a Symbol the game works out/, on: :compiled) { m = 0; st = :a; game_loop { m += 1; st = :b if m > 2; case st when :a..:c then m += 10 else m += 1 end } }
  end

  def test_the_square_root_of_a_negative_number_stops_the_game_naming_the_line
    stops("Math.sqrt(-4)", /Numerical argument is out of domain - sqrt \(Math::DomainError\)/, passes: 4, on: COMPILER) do
      m = n = k = 0
      game_loop do
        m += 1
        n = Math.sqrt(-4).to_i if m > 2
      end
    end
  end

  def test_jumps_and_loops
    refused("next 1,2", /`next` with more than one value/, on: :compiled) { m = 0; game_loop { m += 1; 3.times { |i| next 1, 2 if m > 2 } } }
    refused("break top", /`break` out of a game block/, on: :compiled) { m = 0; game_loop { m += 1; break if m > 2 } }
    refused("loop break mixed", /A loop whose `break` gives a value on one path and none on another/, on: :compiled) { m = 0; game_loop { m += 1; x = loop { m += 1; break if m > 100; break 5 if m > 3 } ; m += x} }
    refused("begin while", /`begin \.\.\. end while` with a jump in it/, on: :compiled) { m = 0; game_loop { begin m += 1; break if m > 1 end while m < 3 } }
    refused("times given nil", /`step` given a value that may be nil/, on: :compiled) { m = 0; n = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; 10.step(20, n) { |x| m += x } } }
    stops("every n or nil", /`repeat` is given nil, and it needs a number\./, passes: 4, on: COMPILER) { m = 0; n = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; repeat(n) { |x| m += 1 } if m > 2 } }
    refused("every obj or nil", /`repeat` given a value that may be nil/, on: :compiled) { m = 0; n = nil; pr = RefusedJumpP.new(1); game_loop { m += 1; n = pr if m == 2; n = nil if m == 3; repeat(n) { |x| m += 1 } if m > 2 } }
    refused("f.times", /A block given to `times`/, on: :compiled) { m = 0; f = 1.5; game_loop { m += 1; f += 1.0; f.times { m += 1 } } }
    refused("step 0", /A step of 0/, on: :compiled) { m = 0; game_loop { m += 1; 1.step(9, 0) { |x| m += 1 } } }
    refused("step 0.5", /A step of a fraction/, on: :compiled) { m = 0; game_loop { m += 1; 1.step(9, 0.5) { |x| m += 1 } } }
    refused("(1..).each", /A walk of a Range with no end/, on: :compiled) { m = 0; game_loop { m += 1; (1..).each { |x| m += x; break if x > m } } }
    refused("(m..).each", /A walk of a Range with no end/, on: :compiled) { m = 0; game_loop { (m..).each { |i| break if i > m + 3 }; m += 1 } }
    refused("(m..nil).each", /A walk of a Range with no end/, on: :compiled) { m = 0; game_loop { (m..nil).each { |i| break if i > m + 3 }; m += 1 } }
    refused("(..m).each", /A walk of a Range with no start/, on: :compiled) { m = 0; game_loop { (..m).each { |i| break if i > m + 3 }; m += 1 } }
    refused("(m..).each_with_index", /A walk of a Range with no end/, on: :compiled) { m = 0; game_loop { (m..).each_with_index { |i, at| break if at > 3 }; m += 1 } }
    refused("for a, b", /`for` over more than one name/, on: :compiled) { m = 0; game_loop { for a, b in [[1, 2]] do m += a end } }
    refused("every leave", /`return` inside a verb's block, under a test the game makes,/, on: :compiled) { m = 0; pr = RefusedJumpP.new(1); game_loop { m += 1; m += pr.verb_leave(self, m) } }
    refused("return 1,2", /`return` of more than one value/, on: :compiled) { m = 0; pr = RefusedJumpP.new(1); game_loop { m += 1; m += pr.many(m) } }
  end

  def test_questions_of_arrays
    refused("f.foo(xs)", /An Array that the game changes, handed to `clamp`,/, on: :compiled) { m = 0; xs = [1]; game_loop { m += 1; xs[0] = m; m += m.clamp(xs) } }
    refused("xs.push k:", /`push` on an Array that the game changes, written this way,/, on: :compiled) { m = 0; xs = [1]; game_loop { m += 1; xs.push(a: 1) } }
    refused("xs.first k:", /`first` on an Array that the game changes, written this way,/, on: :compiled) { m = 0; xs = [1]; game_loop { m += 1; xs[0] = m; xs.first(a: 1) } }
    agrees("xs.class", reads: %i[m], passes: 3) { m = 0; xs = [1]; game_loop { m += 1; xs[0] = m; m += 1 if xs.class == Array } }
    refused("pool frozen2?", /`frozen\?` of one of several Arrays/, on: :compiled) { m = 0; @a = [1].freeze; game_loop { m += 1; @a = [m]; m += 1 if @a.frozen? } }
    refused("written frozen?", /`frozen\?` of an Array that no local of setup holds/, on: :compiled) { m = 0; game_loop { m += 1; m += 1 if [1, 2].frozen? } }
    stops("fetch empty stop m", /index outside of array bounds: -0\.\.\.0 \(IndexError\)/, passes: 4, on: COMPILER) { m = 0; xs = []; game_loop { m += 1; m += xs.fetch(m) if m > 2 } }
    refused("include obj", /`include\?` given an Integer, on an Array that holds a RefusedReadP,/, on: :compiled) { m = 0; xs = [1, RefusedReadP.new(1)]; game_loop { m += 1; m += 1 if xs.include?(m) } }
    stops("empty fetch", /index 0 outside of array bounds: -0\.\.\.0 \(IndexError\)/, passes: 4, on: COMPILER) { m = 0; xs = []; game_loop { m += 1; xs.clear; m += xs.fetch(0) if m > 1 } }
    refused("fetch or other kind", /`fetch` given a Symbol, on an Array of whole numbers,/, on: :compiled) { m = 0; xs = [1]; game_loop { m += 1; xs[0] = m; m += 1 if xs.fetch(m, :a) == :a } }
    refused("xs[:a]", /An Array's place that is a Symbol,/, on: :compiled) { m = 0; xs = [1]; game_loop { m += 1; xs[0] = m; m += xs[:a] } }
    stops("extreme nils", /comparison of Float with nil failed \(ArgumentError\)/, passes: 4, on: COMPILER) { m = 0; xs = [1.5, nil]; game_loop { m += 1; xs[1] = nil if m == 3; xs[1] = 2.5 if m == 1; m += 1 if xs.max > 1.0 } }
    refused("includes state", /`include\?` given a Symbol, on an Array of whole numbers that the game changes,/, on: :compiled) { m = 0; zs = [2]; st = :a; game_loop { m += 1; st = :b if m > 2;  zs[0] = m; m += 10 if zs.include?(st) } }
    refused("includes f", /`include\?` given a Float, on an Array of whole numbers that the game changes,/, on: :compiled) { m = 0; zs = [2]; f = 1.5; game_loop { m += 1; f += 0.5;  zs[0] = m; m += 10 if zs.include?(f) } }
    refused("xs << 1, 2 / insert", /`push` on an Array that the game changes, written this way,/, on: :compiled) { m = 0; xs = [1]; game_loop { m += 1; xs.push } }
    refused("compact! used", /The answer of `compact!`/, on: :compiled) { m = 0; xs = [1, nil]; game_loop { m += 1; xs[0] = m; m += 1 if xs.compact! } }
    refused("xs[0, 1] ||= ", /`xs\[0, 1\] \|\|= m`/, on: :compiled) { m = 0; xs = [1, nil]; game_loop { m += 1; xs[0, 1] ||= m } }
    refused("xs[0, 1] += ", /`xs\[0, 1\] \+= \[m\]`/, on: :compiled) { m = 0; xs = [1, nil]; game_loop { m += 1; xs[0, 1] += [m] } }
  end

  def test_a_call_of_a_symbol_from_a_table
    skip_when_shortcut_is_off(:place_checks, "it holds a refusal that rests on a place proven in range")
    skip_when_shortcut_is_off(:copies_left_out, "it holds a refusal that rests on no copy: a copy of the Symbol is a place the game keeps")
    refused("call TABLE[m]", /`call` of a Symbol that no place of the game keeps/, on: :compiled) { m = 0; ss = [:a, :b]; scene(:a) { m += 1 }; scene(:b) { m += 2 }; game_loop { m += 1; call ss[m % 2] } }
  end

  def test_tests_of_several_kinds
    refused("m / flag", /`\/` of a number and true or false/, on: :compiled) { m = 0; game_loop { m += 1; m += m / (m > 2) } }
    refused("not choice chain", /`!` of a chain that gives an object with its own `!`/, on: :compiled) { m = 0; a = RefusedBranchNot.new(1); b = RefusedBranchPt.new(1, 2); @c = a; game_loop { m += 1; @c = m.even? ? a : b;  m += 1 if !(@c && @c) } }
    refused("not choice chain2", /`!` of a chain that gives an object with its own `!`/, on: :compiled) { m = 0; a = RefusedBranchNot.new(1); b = RefusedBranchPt.new(1, 2); @c = a; game_loop { m += 1; @c = m.even? ? a : b;  m += 1 if !(m > 2 && @c) } }
    refused("scene case fraction", /This `case` cannot run a scene, because it picks by a fraction\. A `case` that runs scenes /, on: :compiled) { m = 0; f = 1.5; scene(:a) { m += 1 }; scene(:b) { m += 2 }; game_loop { m += 1; f += 0.5; case f when 1 then call :a; when 2 then call :b; end } }
    refused("when arrays2", /A `when` on an Array, a Hash or a Set that holds an Array or an object of the game's/, on: :compiled) { m = 0; pr = RefusedBranchP.new(1); k = [pr]; game_loop { m += 1; pr.n += 1; case k when [pr, 1] then m += 1 end } }
    refused("case xs when [1]", /A `when` on an Array that the game changes/, on: :compiled) { m = 0; xs = [1]; game_loop { m += 1; xs[0] = m; case xs when [1] then m += 2 end } }
  end

  def test_arrays_made_and_shared
    refused("[pr] kept", /An Array made in per-frame code that holds a RefusedRowP, and that the game changes or keeps/, on: :compiled) { m = 0; pr = RefusedRowP.new(1); game_loop { m += 1; q = [pr, 1]; q << 4; m += q.size } }
    refused("Array.new(m, 1, 2)", /`Array\.new\(m, 1, 2\)`/, on: :compiled) { m = 0; game_loop { m += 1; q = Array.new(m, 1, 2); m += q.size } }
    refused("Array.new(2, room: 3)", /`Array\.new` given :room/, on: :compiled) { m = 0; game_loop { m += 1; q = Array.new(2, 0, room: 3); q << 1; m += q.size } }
    refused("Array.new(2, capacity: 0)", /`capacity:` is 0\. It must be the most items the Array can hold, like `capacity: 16`\./, on: :compiled) { m = 0; game_loop { m += 1; q = Array.new(2, 0, capacity: 0); q << 1; m += q.size } }
    refused("Array.new(2, width: 0)", /`width:` is :tiny\. It must be :byte, :half, :unsigned_half or :word\./, on: :compiled) { m = 0; game_loop { m += 1; q = Array.new(2, 0, width: :tiny); q << 1; m += q.size } }
    stops("Array.new(-1)", /negative array size \(ArgumentError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; if m > 2 then q = Array.new(-1); q << 1; m += q.size end } }
    stops("Array.new(-1) block", /negative array size \(ArgumentError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; if m > 2 then q = Array.new(-1) { 1 }; q << 1; m += q.size end } }
    refused("Array.new(2, pr)", /`Array\.new` of a RefusedRowP/, on: :compiled) { m = 0; pr = RefusedRowP.new(1); game_loop { m += 1; q = Array.new(2, pr); m += q.size } }
    stops("[m] * -1", /negative argument \(ArgumentError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; if m > 2 then q = [1] * -1; q << 1; m += q.size end } }
    refused("[1, 2] * m", /`\*` of an Array of 2 items by a number the game works out/, on: :compiled) { m = 0; game_loop { m += 1; q = [1, 2] * m;  m += q.size } }
    refused("[pr] * 2", /`\*` on an Array of things/, on: :compiled) { m = 0; pr = RefusedRowP.new(1); game_loop { m += 1; q = [pr] * 2;  m += q.size } }
    refused("Array.new(1,2) {}", /`Array\.new\(1, 2\) \{ 3 \}`/, on: :compiled) { m = 0; game_loop { m += 1; q = Array.new(1, 2) { 3 };  m += q.size } }
    refused("pool kept mixed", /An Array that holds a RefusedRowP, in a place that holds several Arrays,/, on: :compiled) { m = 0; pr = RefusedRowP.new(1); @a = [1]; game_loop { m += 1; @a = [pr, m] if m > 2; m += @a.size } }
    refused("pool kept mix2", /An Array that holds whole numbers and fractions, in a place that holds several Arrays,/, on: :compiled) { m = 0; f = 0.5; @a = [1]; game_loop { m += 1; f += 0.5; @a = [f, m] if m > 2; m += @a.size } }
    refused("capacity past", /An Array that setup put 4 items in, past its `capacity: 2`,/, on: :compiled) { m = 0; xs = Array.new(capacity: 2); 4.times { |i| xs << i }; game_loop { m += 1; xs << m if m > 2; m += xs.size } }
    refused("builder method", /`undo_to`/, on: :compiled) { m = 0; game_loop { m += 1; undo_to(3) } }
  end

  def test_objects_made_and_their_methods
    refused("Data init own", /`new` of RefusedMadeInitDt, which has an `initialize` of its own,/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeInitDt.new(m); m += d.x } }
    refused("Data few", /`RefusedMadeDt\.new` given 1 of its 2 members/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeDt.new(m); m += d.x } }
    refused("Data kw other", /`RefusedMadeDt\.new` given other keywords than its members/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeDt.new(x: m, z: 1); m += d.x } }
    refused("Struct init own", /`new` of RefusedMadeInitPt, which has an `initialize` of its own,/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeInitPt.new(m); m += d.x } }
    refused("Struct many", /`RefusedMadePt\.new` given more than its 2 members/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadePt.new(m, 1, 2); m += d.x } }
    refused("Struct kw other", /`RefusedMadeKpt\.new` given `x: m, z: 2`/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeKpt.new(x: m, z: 2); m += d.x } }
    refused("NoInit args", /`RefusedMadeNoInit\.new` given arguments its `initialize` does not take/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeNoInit.new(m); m += 1 } }
    refused("Error new", /`new` of RefusedMadeEx, whose `initialize` is not written in the game/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeEx.new("a"); m += 1 } }
    refused("Struct.new", /`new` on Class/, on: :compiled) { m = 0; game_loop { m += 1; d = Struct.new(:a).new(m); m += d.a } }
    refused("from range", /An object made from a Range of values the game works out/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeP.new(1..m); m += 1 if d } }
    refused("handed in init", /A RefusedMadeHand handed to `take` while its `initialize` runs/, on: :compiled) { m = 0; t = RefusedMadeTaker.new; game_loop { m += 1; d = RefusedMadeHand.new(t); m += d.o } }
    refused("dup in init", /`dup` of an object still being made/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeSelfCopy.new(m); m += d.n } }
    refused("dup given", /`clone` given `freeze: true`/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeP.new(m); e = d.clone(freeze: true); m += e.n } }
    refused("with 1", /`with` given `3`/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeDt.new(m, 2); e = d.with(3); m += e.x } }
    refused("with own init", /`with` on RefusedMadeInitDt, which has an `initialize` of its own,/, on: :compiled) { m = 0; k = RefusedMadeInitDt.new(x: 1); game_loop { m += 1; e = k.with(x: m); m += e.x } }
    refused("5.with", /`with` on Integer/, on: :compiled) { m = 0; game_loop { m += 1; e = 5.with(x: 1); m += 1 } }
    agrees("made class", reads: %i[m], passes: 3) { m = 0; game_loop { m += 1; d = RefusedMadeP.new(m); m += 1 if d.class == RefusedMadeP } }
    refused("made frozen", /`frozen\?` on a RefusedMadeP made as the game plays/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeP.new(m); m += 1 if d.frozen? } }
    refused("made is_a 3", /`is_a\?` given 3/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeP.new(m); m += 1 if d.is_a?(3) } }
    refused("made hash", /`hash` on a RefusedMadeP made as the game plays, which can be one of several equal copies,/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeP.new(m); m += d.hash } }
    refused("made inspect", /`inspect` on a RefusedMadeP made as the game plays/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeP.new(m); m += d.inspect.size } }
    refused("new field", /`@late` set on a RefusedMadeNewField made as the game plays, which its `initialize` does not/, on: :compiled) { m = 0; game_loop { m += 1; d = RefusedMadeNewField.new(m); d.late; m += d.n } }
    refused("no name class", /A place that holds nil or an object of a class with no name that no room holds/, on: :compiled) { m = 0; k = Class.new { def initialize(n) = @n = n; attr_accessor :n }; @o = nil; game_loop { m += 1; @o = k.new(m) if m == 2; m += 1 if @o } }
    refused("no name class2", /An object of a class with no name, made as the game plays and kept past the pass, is not b/, on: :compiled) { m = 0; k = Class.new { def initialize(n) = @n = n; attr_accessor :n }; @o = k.new(1); game_loop { m += 1; @o = k.new(m) if m == 2; @o.n += 1; m += @o.n } }
    refused("no name equal", /`equal\?` on an object of a class with no name made as the game plays, which can be one of /, on: :compiled) { m = 0; k = Class.new { def initialize(n) = @n = n; attr_reader :n }; game_loop { m += 1; a = k.new(m); b = a; m += 1 if a.equal?(b) ; c = k.new(m); m += 1 if a == c} }
    refused("eql? or nil member", /`eql\?` of a member that may be nil/, on: :compiled) { m = 0; n = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; a = RefusedMadePt.new(n, 1); b = RefusedMadePt.new(m, 1); m += 1 if a.eql?(b) } }
    stops("protected", /protected method 'guarded' called for an instance of RefusedMadeP \(NoMethodError\)/, passes: 4, on: COMPILER) { m = 0; pr = RefusedMadeP.new(1); o = RefusedMadeOuter.new; game_loop { m += 1; m += o.ask(pr) if m > 2 } }
    agrees("comparable clamp", reads: %i[m], passes: 3) { m = 0; a = RefusedMadeRank.new(1); game_loop { m += 1; a.n = m; b = a.clamp(a, a); m += 1 } }
    stops("comparable nil", /comparison of RefusedMadeCNil with RefusedMadeRank failed \(ArgumentError\)/, passes: 4, on: COMPILER) { m = 0; a = RefusedMadeCNil.new(1); b = RefusedMadeRank.new(3); game_loop { m += 1; a.n = m; m += 2 if a == b;  m += 1 if m > 2 && a < b;} }
    stops("frozen struct member", /can't modify frozen RefusedMadePt: #<struct RefusedMadePt x=1, y=2> \(FrozenError\)/, passes: 2, on: COMPILER) { m = 0; a = RefusedMadePt.new(1, 2).freeze; game_loop { m += 1; a.x = m if m == 2 } }
    agrees("rest", reads: %i[m], passes: 3) { m = 0; a = RefusedMadeP.new(1); game_loop { m += 1; m += a.rest(1, m) } }
    refused("none given 1", /`none` given 1 arguments, which it does not take,/, on: :compiled) { m = 0; a = RefusedMadeP.new(1); game_loop { m += 1; m += a.none(1) } }
    refused("go given 0", /`go` given 0 arguments, which it does not take,/, on: :compiled) { m = 0; a = RefusedMadeP.new(1); game_loop { m += 1; m += a.go } }
    refused("return top", /`return` out of a game block/, on: :compiled) { m = 0; game_loop { m += 1; return if m > 2 } }
  end

  def test_one_of_several_objects
    refused("two strings", /A place that holds a String and that the game changes/, on: :compiled) { m = 0; a = RefusedChosenA.new(1); b = RefusedChosenB.new(2); @c = a; game_loop { m += 1; @c = m.even? ? a : b; g = @c.kind_of_thing; m += 1 if g } }
    refused("xs == choice", /One of several objects \(a RefusedChosenA or a RefusedChosenB\), handed to `==`,/, on: :compiled) { m = 0; a = RefusedChosenA.new(1); b = RefusedChosenB.new(2); xs = [1]; @c = a; game_loop { m += 1; xs[0] = m; @c = m.even? ? a : b; m += 1 if xs == @c } }
    refused("place mixed st", /A place that holds a RefusedChosenA or a RefusedChosenB, then is given whole numbers \(another /, on: :compiled) { m = 0; n = nil; a = RefusedChosenA.new(1); b = RefusedChosenB.new(2); @c = a; game_loop { m += 1; n = m if m > 1; @c = m.even? ? a : b; @c = n if m > 2 } }
    refused("const part2", /A RefusedChosenB in a place that holds one of several objects/, on: :compiled) { m = 0; a = RefusedChosenA.new(1); @c = a; game_loop { m += 1; @c = m > 2 ? RefusedChosenKeptParts::LIST.first : a; m += @c.n } }
    refused("building in choice", /A RefusedChosenSelf kept in a place while its `initialize` runs/, on: :compiled) { m = 0; game_loop { m += 1; h = RefusedChosenSelf.new(self); m += 1 if h } }
  end

  def test_values_that_may_be_nil
    refused("missing", /`hit` on a RefusedMaybeMM, which answers methods it has not got,/, on: :compiled) { m = 0; a = RefusedMaybeA.new(1); b = RefusedMaybeMM.new(2); @c = a; game_loop { m += 1; @c = m.even? ? a : b; m += @c.hit } }
    refused("n.is_a?(3)", /`is_a\?` given `3`/, on: :compiled) { m = 0; n = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; m += 1 if n.is_a?(3) } }
    refused("n.is_a?()", /`is_a\?` given ``/, on: :compiled) { m = 0; n = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; m += 1 if n.is_a? } }
    refused("n.instance_of?(3)", /`instance_of\?` given `3`/, on: :compiled) { m = 0; n = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; m += 1 if n.instance_of?(3) } }
    refused("n.instance_of?()", /`instance_of\?` given ``/, on: :compiled) { m = 0; n = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; m += 1 if n.instance_of? } }
    refused("order of flag", /`<=>` on a value that may be nil/, on: :compiled) { m = 0; n = nil; game_loop { m += 1; n = m > 2 if m == 2; n = nil if m == 3; m += 1 if (n <=> true) == 0 } }
    refused("n == xs", /`==` of a value that may be nil and an Array/, on: :compiled) { m = 0; n = nil; xs = [1]; game_loop { m += 1; xs[0] = m; n = m if m == 2; n = nil if m == 3; m += 1 if n == xs } }
    refused("arr or nil ==", /`==` of two values that may be nil, one an Array,/, on: :compiled) { m = 0; @a = nil; @b = nil; game_loop { m += 1; @a = [m] if m == 2; @b = [m]; @b = nil if m == 4; m += 1 if @a == @b } }
    refused("n == st two kinds", /`==` of two values that may be nil, of two kinds,/, on: :compiled) { m = 0; n = nil; s = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; s = :a if m == 2; s = nil if m == 4; m += 1 if n == s } }
    refused("number given nil names", /`gcd` given a value that may be nil/, on: :compiled) { m = 0; n = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; m += 3.gcd(n) } }
    refused("case n when OwnCase", /A `when` of a class with its own `===` on a value that may be nil/, on: :compiled) { m = 0; n = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; case n when RefusedMaybeOwnCase then m += 10 end } }
    refused("&. &blk", /`&b` given to `hit`/, on: :compiled) { m = 0; a = RefusedMaybeA.new(1); b = proc { }; game_loop { m += 1; a&.hit(&b) } }
  end

  def test_once_and_make_once
    refused("once(1)", /`once` given arguments/, on: :compiled) { m = 0; game_loop { m += 1; m += once(1) { 3 } } }
    refused("once in made", /`once` in a method of a RefusedOnceC made as the game plays/, on: :compiled) { m = 0; game_loop { m += 1; c = RefusedOnceC.new(m); m += c.once_here(self) } }
    refused("made late", /`@late \|\|=` in a method of a RefusedOnceC made as the game plays, which its `initialize` doe/, on: :compiled) { m = 0; game_loop { m += 1; c = RefusedOnceC.new(m); m += c.late } }
    refused("frozen mk", /`@mk5 \|\|=` in a method of a frozen RefusedOnceA/, on: :compiled) { m = 0; a = RefusedOnceA.new(1).freeze; game_loop { m += 1; m += a.mk5 } }
    stops("once looked up none", /uninitialized constant TestRefusals::RefusedOnceNone \(NameError\)/, passes: 1, on: COMPILER) { m = 0; game_loop { m += 1; x = once { RefusedOnceNone } ; m += 1 } }
    refused("once two objects", /`once` in a method of a RefusedOnceA made as the game plays/, on: :compiled) { m = 0; a = RefusedOnceA.new(1); b = RefusedOnceA.new(2); game_loop { m += 1; 2.times { |i| x = (i == 0 ? a : b).lazy(self, m > 100 ? a : b); m += x.n } } }
    refused("once room", /A `once` made as the game plays that gives a RefusedOnceC the game keeps in a room,/, on: :compiled) { m = 0; @a = nil; game_loop { m += 1; @a = RefusedOnceC.new(m) if m == 2; @a.up if @a; x = once { @a }; m += x ? 1 : 2 } }
    refused("no loop room", /An object made as the game plays and kept past the pass, in a game whose per-frame code is/, on: :compiled) { m = 0; @a = RefusedOnceC.new(1); scene(:a) { @a = RefusedOnceC.new(m); @a.up }; call :a }
    refused("call table rec", /A `call` that can come back to the routine it is in, while a local of that routine holds a/, on: :compiled) { m = 0; func(:a) { m += 1; x = m; call [:a, :b], number: m; m += x }; func(:b) { m += 2 }; game_loop { call :a } }
    agrees("var in part", reads: %i[m v], passes: 3, on: COMPILER) { m = var(:m, 0); v = var(:v, 3); a = RefusedOnceA.new(v); game_loop { m += 1; a.n += 1; m += a.n } }
  end

  def test_objects_kept_in_places
    refused("n = s", /A place that holds whole numbers, then is given a Symbol \(another kind\),/, on: :compiled) { m = 0; n = nil; s = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; s = :a if m == 2; s = nil if m == 4; n = s if m > 4 } }
    refused("n = @a or nil", /A place that holds whole numbers, then is given a value that may be nil \(another kind\),/, on: :compiled) { m = 0; n = nil; @a = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; @a = RefusedHeldA.new(m) if m == 2; @a.hit if @a; n = @a if m > 4 } }
    refused("room place = 5", /A place that holds a RefusedHeldA made as the game plays, then is given an Integer,/, on: :compiled) { m = 0; @a = RefusedHeldA.new(1); game_loop { m += 1; @a = RefusedHeldA.new(m) if m > 2; @a.hit; @a = 5 if m == 4 } }
    refused("slot local = 5", /A place that holds a RefusedHeldA made as the game plays, then is given an Integer as well,/, on: :compiled) { m = 0; game_loop { m += 1; x = RefusedHeldA.new(m); x.hit; x = 5 if m == 3; m += 1 if x } }
    refused("value then 5", /A place that holds a RefusedHeldV made as the game plays, then is given an Integer,/, on: :compiled) { m = 0; @v = RefusedHeldV.new(1); game_loop { m += 1; @v = RefusedHeldV.new(m) if m == 2; @v = 5 if m == 3; m += @v.x } }
    refused("value noname part", /A place that holds an object of a class with no name made as the game plays, then is given/, on: :compiled) { m = 0; k = Class.new { def initialize(n) = @n = n; attr_reader :n }; p1 = k.new(2); game_loop { m += 1; x = k.new(m); x = p1 if m == 2; m += x.n } }
    refused("made in init of other", /A RefusedHeldSelfNew kept in a place while its `initialize` runs/, on: :compiled) { m = 0; game_loop { m += 1; x = RefusedHeldSelfNew.new(m); m += x.n } }
    refused("5.new", /`new` on RefusedHeldA/, on: :compiled) { m = 0; a = RefusedHeldA.new(1); game_loop { m += 1; m += 1 if a.new(1) } }
    refused("var fields room", /A RefusedHeldVar with other fields than the others of its class/, on: :compiled) { m = 0; @a = RefusedHeldVar.new(1); game_loop { m += 1; @a = RefusedHeldVar.new(5) if m == 2; @a.k += 1; m += @a.k } }
    refused("var fields room2", /A RefusedHeldVar with other fields than the others of its class/, on: :compiled) { m = 0; @a = RefusedHeldVar.new(5); b = RefusedHeldVar.new(1); @c = b; game_loop { m += 1; @a = RefusedHeldVar.new(5) if m == 2; @a.k += 1; m += @a.k; @c = @a if m > 3; m += @c.k } }
    refused("undef != choice", /`==` on RefusedHeldUndef/, on: :compiled) { m = 0; a = RefusedHeldUndef.new(1); b = RefusedHeldA.new(3); @c = a; game_loop { m += 1; @c = m > 2 ? a : b; m += 1 if @c != a } }
    refused("made handed m.foo", /A RefusedHeldV made as the game plays, handed to `clamp`,/, on: :compiled) { m = 0; game_loop { m += 1; m += 1 if m.clamp(RefusedHeldV.new(m), 3) } }
    refused("once holding choice", /A `once` made as the game plays that gives a RefusedHeldPt holding a RefusedHeldA changed afte/, on: :compiled) { m = 0; @a = RefusedHeldA.new(1); game_loop { m += 1; @a = RefusedHeldA.new(m) if m == 2; @c = m > 2 ? @a : RefusedHeldB.new(m); @c.hit; x = once { RefusedHeldPt.new(@c, m) }; m += x.y } }
    refused("once holding or nil", /A `once` made as the game plays that gives a RefusedHeldPt holding a RefusedHeldA changed afte/, on: :compiled) { m = 0; @a = nil; game_loop { m += 1; @a = RefusedHeldA.new(m) if m == 2; @a.hit if @a; x = once { RefusedHeldPt.new(@a, m) }; m += x.y } }
    refused("field obj to num", /A field of a RefusedHeldLate that holds a RefusedHeldA, then is given an Integer,/, on: :compiled) { m = 0; @a = RefusedHeldLate.new(1); game_loop { m += 1; @a = RefusedHeldLate.new(m) if m == 2; @a.o = RefusedHeldA.new(3); @a.o.hit; @a.o = 5 if m == 4; m += 1 } }
    refused("field noname", /An object of a class with no name, kept in a field of a RefusedHeldLate,/, on: :compiled) { m = 0; k = Class.new { def initialize(n) = @n = n; attr_reader :n }; @a = RefusedHeldLate.new(1); game_loop { m += 1; @a = RefusedHeldLate.new(m) if m == 2; @a.o = k.new(m); m += @a.n } }
    refused("array in init", /An object made as the game plays that holds an Array made in per-frame code that the game /, on: :compiled) { m = 0; game_loop { m += 1; a = RefusedHeldArrF.new(m); m += 1 if a } }
  end

  def test_arrays_and_scenes
    refused("scene empty when", /This `case` cannot run a scene, because the `when 3` side is not one `call` and nothing el/, on: :compiled) { m = 0; scene(:a) { m += 1 }; game_loop { m += 1; case m when 1 then call :a; when 3 then; end } }
    refused("scene call()", /This `case` cannot run a scene, because the `when 3` side is not one `call` and nothing el/, on: :compiled) { m = 0; scene(:a) { m += 1 }; game_loop { m += 1; case m when 1 then call :a; when 3 then call(); end } }
    refused("local arr given 5", /A place that holds an Array, then is given whole numbers \(another kind\),/, on: :compiled) { m = 0; game_loop { m += 1; p = [m, 1]; p << 2; p = 5 if m > 2; m += 1 if p } }
    refused("3 - state", /`-` given a Symbol/, on: :compiled) { m = 0; st = :a; game_loop { m += 1; st = :b if m > 2; m += 3 - st } }
    refused("mw each", /`sort` on an Array of values the game works out/, on: :compiled) { a = m = 0; game_loop { m += 1; m += (a, m = m, 2).sort.size } }
  end

  def test_what_is_left
    refused("m / st", /A state handed to `\/`/, on: :compiled) { m = 0; st = :a; game_loop { m += 1; st = :b if m > 2; m += m / st } }
    refused("m.div st", /`div` on Integer/, on: :compiled) { m = 0; st = :a; game_loop { m += 1; st = :b if m > 2; m += m.div(st) } }
    refused("m % st", /A state handed to `%`/, on: :compiled) { m = 0; st = :a; game_loop { m += 1; st = :b if m > 2; m += m % st } }
    refused("m.modulo st", /`modulo` on Integer/, on: :compiled) { m = 0; st = :a; game_loop { m += 1; st = :b if m > 2; m += m.modulo(st) } }
    refused("m.remainder st", /`remainder` on Integer/, on: :compiled) { m = 0; st = :a; game_loop { m += 1; st = :b if m > 2; m += m.remainder(st) } }
    refused("rec eq choice", /A method that calls itself, or calls more than 64 deep,/, on: :compiled) { m = 0; a = RefusedRestRecEq.new(1); b = RefusedRestB.new(2); @c = a; game_loop { m += 1; @c = m.even? ? a : b; m += 1 if @c == a } }
    refused("when undef eq in array", /A `when` on an Array, a Hash or a Set that holds an Array or an object of the game's/, on: :compiled) { m = 0; a = RefusedRestUEq.new(1); k = [a]; j = [RefusedRestUEq.new(2)]; game_loop { m += 1; case k when j then m += 1 end } }
  end

  def test_numbers_given_what_is_no_number
    stops("m + :a", /:m can't be coerced into Integer \(TypeError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; m += m + :m if m > 2 } }
    stops("m > :a", /comparison of Integer with :m failed(: coercion was not possible)? \(ArgumentError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; m += 1 if m > 2 && m > :m } }
    stops("m * 'a'", /String can't be coerced into Integer \(TypeError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; m += m * "a" if m > 2 } }
    stops("m - [1]", /Array can't be coerced into Integer \(TypeError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; m += m - [1] if m > 2 } }
    stops("f + :m", /:m can't be coerced into Float \(TypeError\)/, passes: 4, on: COMPILER) { m = 0; f = 1.5; game_loop { m += 1; f += f - :m if m > 2 } }
    stops("m.between?(:m, 5)", /comparison of Integer with :m failed(: coercion was not possible)? \(ArgumentError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; m += 1 if m > 2 && m.between?(:m, 5) } }
    refused("m.clamp(:m, 5)", /`clamp` given a Symbol/, on: :compiled) { m = 0; game_loop { m += 1; m = m.clamp(:m, 5) } }
    refused("m + pr", /`\+` of a number and a RefusedNumberLeaves/, on: :compiled) { m = 0; pr = RefusedNumberLeaves.new; game_loop { m += 1; m += m + pr } }
  end

  def test_more_of_arrays_and_objects
    agrees("5.clamp(m, 9)", reads: %i[m], passes: 5, on: COMPILER) { m = 0; game_loop { m += 1; m = 5.clamp(m, 9) } }
    stops("clamp excl", /cannot clamp with an exclusive range \(ArgumentError\)/, passes: 4, on: COMPILER) { m = 0; n = 0; game_loop { m += 1; n = m.clamp(1...3) if m > 2 } }
    stops("sum nils", /nil can't be coerced into Integer \(TypeError\)/, passes: 6, on: COMPILER) { m = 0; n = 0; xs = [1, nil]; game_loop { m += 1; xs[1] = nil if m == 3; xs[1] = 2 if m == 1; n += xs.sum } }
    refused("empty xs[0] = nil", /A write to an Array at a place it has no item in, which makes it longer,/, on: :compiled) { m = 0; xs = []; game_loop { m += 1; xs.clear; xs[0] = nil if m > 1 } }
    refused("empty xs[0] += 1", /A write to an Array at a place it has no item in, which makes it longer,/, on: :compiled) { m = 0; xs = []; game_loop { m += 1; xs.clear; xs[0] += 1 if m > 1 } }
    refused("@a = multiple", /An Array that no local of setup holds, in a place that holds several,/, on: :compiled) { m = 0; @a = [1]; b = c = 0; game_loop { m += 1; @a = (b, c = m, 2) if m > 2; m += @a.size } }
    refused("xs * 2 in room", /`\*` on an Array that the game changes, written this way,/, on: :compiled) { m = 0; pr = RefusedSecondA.new(1); ys = [1]; game_loop { m += 1; ys[0] = m; q = [ys] * 2; m += q.size } }
    refused("n = once obj", /A RefusedSecondHold that a `once` makes as the game plays, kept in a second place,/, on: :compiled) { m = 0; n = 1; game_loop { m += 1; x = once { RefusedSecondHold.new(m) }; x.x += 1; n = x if m > 2 } }
    refused("begin until", /`begin \.\.\. end until` with a jump in it/, on: :compiled) { m = 0; game_loop { begin m += 1; break if m > 1 end until m > 3 } }
    refused("once holding once obj", /A RefusedSecondHold that a `once` makes as the game plays, kept in a second place,/, on: :compiled) { m = 0; game_loop { m += 1; x = once { RefusedSecondHold.new(m) }; x.x += 1; y = once { RefusedSecondPt.new(x, m) }; m += y.y; m = m % 40 } }
    agrees("chain && of chain", reads: %i[m], passes: 5, on: COMPILER) { m = 0; n = nil; game_loop { m += 1; n = m if m == 2; n = nil if m == 3; z = (n || (m += 1; m)) && 2; m += z } }
  end

  def test_blocks_that_run_between_lines_and_more
    stops("[n, 3].max", /comparison of Integer with nil failed \(ArgumentError\)/, passes: 5, on: COMPILER) { m = 0; k = 0; n = nil; game_loop { m += 1; n = 4; n = nil if m == 3; k += [n, 3].max } }
    stops("x += 1 unset", /undefined method '\+' for nil \(NoMethodError\)/, passes: 4, on: COMPILER) { m = 0; game_loop { m += 1; if m > 2 then x += 1; m += x end } }
    refused("undef raise", /`raise` on RefusedThirdUndef/, on: :compiled) { m = 0; pr = RefusedThirdUndef.new(1); game_loop { m += 1; m += pr.rs(m) } }
    refused("xs[] ||=", /`xs\[\] \|\|= 1`/, on: :compiled) { m = 0; xs = [1]; game_loop { m += 1; xs[] ||= 1 } }
    refused("xs[] +=", /`xs\[\] \+= 1`/, on: :compiled) { m = 0; xs = [1]; game_loop { m += 1; xs[] += 1 } }
    refused("start_over arr", /`start_over` or `keep part:` in a game that changes an Array \(`ys` made at/, on: :compiled) { part :play; ys = nil; k = 0; game_loop { k += 1; ys = [k] if k == 1; ys << k if ys.size < 3; start_over :play if k == 4 } }
    refused("timer arr", /A timer.s `on_tick` block that uses/, on: :compiled) { tick = timer :tick, per_second: 120; xs = [1]; k = 0; func(:a) { xs[0] += 1 }; tick.on_tick { call :a }; game_loop { k += 1; xs[0] = k } }
    refused("timer row gone", /A timer.s `on_tick` block that uses/, on: :compiled) { tick = timer :tick, per_second: 120; @a = [1]; @b = [2]; k = 0; func(:a) { @a[0] += 1 }; tick.on_tick { call :a }; game_loop { k += 1; @a = @b if k == 2; @b = [k] if k == 4 } }
  end

  def test_loops_rooms_and_onces
    refused("once no block", /`once` needs a block: write `once \{ \.\.\. \}`\./, on: :compiled) { m = 0; game_loop { m += 1; m += once } }
    refused("call cycle local", /A `call` that can come back to the routine it is in, while a local of that routine holds a/, on: :compiled) { m = 0; func(:a) { x = m + 1; call :b; call :c; m += x }; func(:b) { m += 1; call :c }; func(:c) { call :b if m > 90; call :a if m < 3 }; game_loop { m += 1; call :a } }
    refused("once changes made", /A `once` made as the game plays whose answer is an Array that the game changes/, on: :compiled) { m = 0; game_loop { m += 1; q = [1, 2]; once { q << 4 }; m += q.size } }
    refused("once number then object", /A `once` made as the game plays that gives a different answer where it is reached again/, on: :compiled) { m = 0; a = RefusedFourthA.new(1); b = RefusedFourthV.new(2); game_loop { m += 1; y = a.lazy(self, m); x = a.lazy(self, b); m += 1 if x && y } }
    refused("value place and fields noname", /A change to the fields of an object of a class with no name that setup made, where a place/, on: :compiled) { m = 0; k = Class.new { def initialize(x) = @x = x; attr_accessor :x }; h = k.new(1); @k = h; game_loop { m += 1; @k = k.new(m) if m > 2; h.x += 1; m += @k.x } }
    refused("setup field num", /A field of a RefusedFourthD that holds a RefusedFourthA, then is given an Integer,/, on: :compiled) { m = 0; a = RefusedFourthD.new(1, RefusedFourthA.new(2)); b = RefusedFourthD.new(2, 5); @k = a; game_loop { m += 1; @k = RefusedFourthD.new(m, RefusedFourthA.new(m)) if m == 3; @k = b if m == 5; @k.n += 1; m += @k.n } }
    refused("setup field num choice", /A field of a RefusedFourthD that holds one of several objects, then is given an Integer,/, on: :compiled) { m = 0; pa = RefusedFourthA.new(2); a = RefusedFourthD.new(1, pa); b = RefusedFourthD.new(2, 5); c = RefusedFourthC.new(4); @k = a; game_loop { m += 1; @k = RefusedFourthD.new(m, m > 3 ? pa : c) if m == 3; @k = b if m == 5; @k.n += 1; m += @k.n } }
  end
end
