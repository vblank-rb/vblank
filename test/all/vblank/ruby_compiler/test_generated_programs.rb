# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"

# A point the generated programs move.
GeneratedPoint = Struct.new(:x, :y) do
  def sum = x + y
end

# A small value the generated programs make as they play, kept by value.
GeneratedVec = Struct.new(:x, :y) do
  def +(other) = GeneratedVec.new(x + other.x, y + other.y)
  def swapped = GeneratedVec.new(y, x)
  def sum = x + y
end

# A Data the generated programs give other members with `with`.
GeneratedSpan = Data.define(:low, :high) do
  def width = high - low
end

# A Struct with operators of its own: its `==` says near, and its `!=` is no opposite of it.
GeneratedNear = Struct.new(:x) do
  def ==(other) = (x - other.x).abs < 2
  def !=(other) = x > other.x
end

# A Struct holding a made Vec, which a once keeps and the programs read through its field.
GeneratedWrap = Struct.new(:inner)

# A part the generated programs make on every pass and change after making it, through a name of
# its own and another.
class GeneratedTally
  def initialize(n) = @n = n
  attr_reader :n

  def add(amount) = @n = (@n + amount).clamp(-1000, 1000)
end

# A part the generated programs keep past the pass, in an instance variable of the game block and
# a local of setup, give new ones to, copy and change, inside loops the game runs too.
class GeneratedKept
  def initialize(n) = @n = n
  attr_reader :n

  def add(amount) = @n = (@n + amount).clamp(-1000, 1000)
end

# A part that holds the game, which no room holds.
class GeneratedField
  def initialize(game)
    @game = game
    @n = 0
  end

  attr_reader :n

  def add(amount) = @n = (@n + amount).clamp(-1000, 1000)
end

# A cell the generated programs link to others and to itself, a chain or a loop of any shape.
class GeneratedCell
  def initialize(n, other)
    @n = n
    @other = other
  end

  attr_accessor :n, :other

  def add(amount) = @n = (@n + amount).clamp(-1000, 1000)
  def beyond = @other.other
end

# A link of a list whose end is nil, with a field of each kind that nothing sets at first.
class GeneratedLink
  def initialize(n, after)
    @n = n
    @after = after
    @worth = nil
    @lit = nil
    @mood = nil
    @power = nil
    @friend = nil
  end

  attr_accessor :n, :after, :worth, :lit, :mood, :power, :friend

  def add(amount) = @n = (@n + amount).clamp(-1000, 1000)
  def grow(amount) = @worth = ((@worth || amount) + amount).clamp(-500, 500)
  def grown = @worth ||= 3
  def cut = @after = nil
  def last = @after ? @after.after || @after : self
  def skip! = @after &&= @after.after
  def meet(other) = other && @friend = other
  def friendly? = @friend&.lit

  def take
    taken = @after
    @after = taken.after if taken
    taken
  end
end

# A Struct that holds a cell in a member.
GeneratedBox = Struct.new(:cell, :n)

# A part the generated programs call: a number it keeps, methods that change it, and one that
# moves a point it is handed.
class GeneratedMover
  def initialize
    @n = 0
    @on = false
    @lim = nil
    @mark = nil
    @marked = 0
  end

  attr_reader :n, :mark, :marked
  attr_accessor :lim

  # A writer of its own, which counts and keeps another number than it is given.
  def mark=(value)
    @marked += 1
    @mark = value && (value.clamp(-50, 50) + 1)
  end

  def limit(amount) = @lim ||= amount
  def lazy(amount) = @lazy ||= amount
  def lazy_now = @lazy
  def worked = @worked ||= @lazy ? 3 : 8
  def first_of(one, other) = one || other || @lim
  def all_of(one, other) = one && other && @mark

  # A flag the game flips, read by a reader of another name, so a once reading it is seen only by
  # what it runs.
  def flip = @on = !@on
  def lit? = @on

  def bump = @n += 1

  # Held near nought at once: a loop handing it its own answer would double it past 32 bits,
  # where the console's numbers wrap and Ruby's grow.
  def add(amount) = @n = (@n + amount).clamp(-1000, 1000)

  def push(point)
    point.x += 1
    point.x
  end

  def settle
    @n = 0 if @n > 500
    @n = @n.clamp(-1000, 1000)
  end

  # A number or nil, left with on some paths.
  def maybe(amount)
    return if amount > 6
    return amount + 1 if amount.even?

    amount.negative? ? nil : @n
  end

  # +amount+, or what it is where it is nil.
  def or_else(amount, other)
    amount = nil if other == 2
    amount.nil? ? other : amount
  end

  def capped(amount)
    return 0 if amount.negative?
    return @n if amount > 50

    amount * 2
  end

  # The first step past +limit+, leaving from inside loops.
  def first_over(limit)
    2.times do |round|
      step = 0
      while step < 4
        step += 1
        return (round * 10) + step if @n + step > limit
      end
    end
    0
  end

  # One more than the number this part kept the first time it was asked: a value the game works
  # out, so the once is made as the game plays.
  def first_n(game) = game.once { @n + 1 }

  # A point made the first time it is asked, its own for this part.
  def made_point(game) = game.once { GeneratedPoint.new(2, 3) }

  # Twice the number this part kept the first time it was asked, kept by `||=`.
  def best = @best ||= (@n * 2) + 1

  # The first round past +limit+, left from a known loop inside a loop the game runs.
  def round_past(limit)
    round = 0
    while round < limit
      round += 1
      3.times { |k| return (round * 10) + k if k == 1 }
    end
    -1
  end
end

# A part holding a point another name holds too: its methods read and write that one point.
class GeneratedHolder
  def initialize(point) = @point = point

  # The same as +other+ where the two points stand at one x.
  def ==(other) = other.x == x

  # The point it holds, handed out.
  def point = @point

  # Its point's x the first time it is asked, read through its own field.
  def first_x(game) = game.once { @point.x }

  def x = @point.x

  def push
    @point.y += 2
    @point.x += 1
  end
end

# Small programs made at random inside what the plain Ruby compiler builds today, each run as
# plain Ruby and as the game on the compiler, for a few passes, and compared name for name
# (RubyAnswers#agrees). A program is numbers, a fraction, a flag and a Symbol state, the locals of
# the pass, `if`, `unless`, `case`, the ternary, counted and tested loops with `break` and `next`,
# whose tests read the pass's Array and write numbers, jumps and writes on the right of `&&`, `||`,
# `and` and `or`, a method that leaves in the middle of its lines, method calls on a part and on a Struct
# (one Struct held by two names and by a part, and written by a method inside an expression that
# read it first), `clamp`, `max` and `min`, compound assignments inside expressions, and `once`
# and make-once `||=`, in the game block and in the part's methods, whose blocks read and write the
# pass's numbers, so some are made as the game plays and some run while building; their blocks
# also test states and flags, compare parts, and reach the point through the builder's instance
# variable, a method that hands it out, and a part's own field. Objects are made as the game plays
# and dropped each pass, kept by value: a Struct summed, swapped, made from numbers, copied with
# `dup` while what it was copied from moves on, compared, made by a `once` and read through the
# field of the object a once keeps, a Data given another member with `with`, and a Struct whose own
# `==` and `!=` the comparisons and a `when` ask. Objects made each pass are also changed after they
# are made, outside every loop: a field written through one name and read through another, a part's
# method changing it, under a test the game makes too, and a copy kept while it changes. Parts are
# kept past the pass too, in an instance variable of the game block and a local of setup, changed,
# given new ones (in loops the game runs as well), held by both names across passes, asked whether
# they are one, copied and swapped: each a slot of its class's room. Cells hold other cells in a
# field, and boxes hold cells: chains and loops of any shape, linked again, swapped, copied, walked
# by a loop the game runs, reached by two names and changed through either. The one collection is a
# two-item Array made each pass from numbers, read by `max` and `min`; other collections are not drawn. A
# global is not drawn: the programs play in a Ractor, which cannot reach one
# (test_once_globals.rb holds that case). nil is held by a number, a flag, a Symbol and a part in
# locals of setup and an instance variable, given and taken on any path, tested by `if`, `nil?`,
# `==` and `case`, used where it was tested and written there, handed to a method and given by one,
# and read from locals of the pass that only some paths set. `||`, `&&`, `||=`, `&&=` and `&.` are asked of
# each, for their value and as tests, chained and joined with flags, numbers and calls, their right sides
# writing, changing and jumping, on locals, instance variables, attributes and a part's own writer. Links hold
# others, or nil, in their fields, beside a number, a flag, a Symbol and a fraction that each may be nil. A few
# fields are set by several make-onces each, on some paths, in routines and from one another.
#
# The programs are drawn from a seed, printed first and carried in every failure's message (the
# native run's test processes keep what a test prints), so a failure is played again with
# `GENERATED_SEED=<seed>`. `GENERATED_PROGRAMS=<count>` draws more than the few the nearby tests
# play. A failing program is printed whole, ready to become a case of its own.
class TestGeneratedPrograms < Minitest::Test
  include RubyAnswers

  # How many programs a run draws where GENERATED_PROGRAMS names no count: few, since each is
  # built and played on every lowering.
  PROGRAMS_DRAWN = 12

  # How many passes each program plays.
  PASSES = 4

  # The names each program's Ruby and game answers are compared by.
  READS = %i[a b c t ln fl sn px py mn fn vx vy sw kn cn nv ll].freeze

  # The rooms of the classes the programs keep and make in loops: a loop goes round up to eight
  # times, and a line may make one on every round.
  ROOMS = { GeneratedKept => 64, GeneratedTally => 64, GeneratedCell => 64, GeneratedLink => 250, GeneratedBox => 64, GeneratedNear => 64 }.freeze

  def test_generated_programs_answer_as_ruby_does
    seed = Integer(ENV.fetch("GENERATED_SEED", Random.new_seed % 1_000_000))
    count = Integer(ENV.fetch("GENERATED_PROGRAMS", PROGRAMS_DRAWN))
    puts "Generated programs: GENERATED_SEED=#{seed} GENERATED_PROGRAMS=#{count}"
    random = Random.new(seed)
    failures = in_folder do |folder|
      Array.new(count) do |at|
        source = ProgramMaker.new(random).program
        path = File.join(folder, "generated_#{at}.rb")
        File.write(path, source)
        failure(made_block(source, path), "program #{at} of GENERATED_SEED=#{seed}", source)
      end.compact
    end
    puts "Generated programs: GENERATED_SEED=#{seed}, #{count - failures.size} of #{count} answer as Ruby does"
    assert_empty failures, [*failures.map { |each| each.lines.first }, *failures.first(2)].join("\n")
  end

  # Runs the block with the folder the programs are written to: GENERATED_KEEP names one to keep
  # them in, to read a failing program's lines by number; otherwise one of its own, taken away
  # after.
  private def in_folder(&)
    kept = ENV.fetch("GENERATED_KEEP", nil)
    return Dir.mktmpdir("generated_programs", &) unless kept

    Dir.mkdir(kept) unless Dir.exist?(kept)
    yield kept
  end

  # What +game+ answers otherwise than Ruby, as words with its +source+, or nil where it agrees.
  private def failure(game, name, source)
    agrees(name, reads: READS, passes: PASSES, on: COMPILER, rooms: ROOMS, &game)
    nil
  rescue Minitest::Assertion, StandardError => e
    "#{name}: #{e.class}: #{e.message.lines.first(2).join.strip}\n#{source}"
  end

  # The game block +source+ makes, read from +path+ as a game's file is.
  private def made_block(source, path)
    # A generated game, written to a file of its own so the compiler reads its tree as a game's.
    eval(source, empty_binding, path, 1) # rubocop:disable Security/Eval -- the program this test made
  end

  private def empty_binding = binding

  # The parts the generated programs use, beside the cases' own.
  private def answer_parts = [*super, "GeneratedPoint", "GeneratedMover", "GeneratedHolder", "GeneratedVec", "GeneratedSpan", "GeneratedNear", "GeneratedWrap", "GeneratedTally", "GeneratedKept", "GeneratedCell", "GeneratedLink", "GeneratedBox", "GeneratedField"]

  # Writes one program as Ruby source: `proc do ... end` holding setup and a `game_loop`.
  class ProgramMaker
    WHOLE = %w[a b c t].freeze
    POINTS = %w[pt pt2].freeze
    CONTROL_KINDS = %i[chosen links if_link make_once if_present if unless case_state case_number times while loop pass_next jump array_loop].freeze
    STATES = %i[idle run jump].freeze
    MOST_DEPTH = 3

    def initialize(random)
      @random = random
      @lines = []
      @indent = 2
    end

    def program
      line("proc do")
      @indent += 2
      setup
      line("game_loop do")
      @in_game = true
      @indent += 2
      line("t = a")
      line("i0 = i1 = i2 = 0")
      # Made under a test that always holds, so every line after may call it.
      line("@gf ||= GeneratedField.new(self) if a > -100_000")
      line("v = GeneratedVec.new(0, 0)")
      line("copy = pos.dup")
      line("arr = [#{atom([], arrays: false)}, #{atom([], arrays: false)}]")
      @array_remade = true
      rand(2..6).times { statement(0, []) }
      settle
      @indent -= 2
      line("end")
      @indent -= 2
      line("end")
      "#{@lines.join("\n")}\n"
    end

    private

    def rand(range) = @random.rand(range)
    def pick(items) = items[rand(items.size)]
    def chance(share) = @random.rand < share
    def line(text) = @lines << "#{' ' * @indent}#{text}"

    def setup
      line("a = #{rand(-5..9)}")
      line("b = #{rand(-5..9)}")
      line("c = #{rand(0..9)}")
      line("t = 0")
      line("f = #{pick(%w[0.0 0.5 1.25])}")
      line("flag = #{pick(%w[true false])}")
      line("st = #{pick(STATES).inspect}")
      line("pt = GeneratedPoint.new(#{rand(-3..3)}, #{rand(-3..3)})")
      line("pt2 = pt")
      line("holder = GeneratedHolder.new(pt)")
      line("holder2 = GeneratedHolder.new(GeneratedPoint.new(0, 0))")
      line("@kept_point = pt")
      line("mover = GeneratedMover.new")
      line("pos = GeneratedVec.new(#{rand(-3..3)}, #{rand(-3..3)})")
      line("vel = GeneratedVec.new(#{rand(-2..2)}, #{rand(-2..2)})")
      line("@span = GeneratedSpan.new(low: #{rand(-3..0)}, high: #{rand(1..4)})")
      line("near = GeneratedNear.new(#{rand(-3..3)})")
      leaver
      line("@kept_tally = GeneratedKept.new(#{rand(-3..3)})")
      line("keep = GeneratedKept.new(#{rand(-3..3)})")
      line("@cell = GeneratedCell.new(#{rand(-3..3)}, 0)")
      line("@cell.other = @cell")
      line("cell = GeneratedCell.new(#{rand(-3..3)}, @cell)")
      line("box = GeneratedBox.new(#{pick(%w[cell @cell])}, 1)")
      line("@lk = #{pick(['nil', 'GeneratedLink.new(1, nil)'])}")
      line("lk = GeneratedLink.new(2, @lk)")
      line("ll = 0")
      line("nn = #{pick(['nil', rand(-3..3).to_s])}")
      line("nm = nil")
      line("ns = #{pick(%w[nil :idle :run])}")
      line("nf = #{pick(%w[nil true false])}")
      line("@nk = #{pick(%w[nil nil 4])}")
      line("@aim = #{pick(%w[nil keep])}")
      line("aim = nil")
      line("func(:lazy_early) { #{make_once_line([])} }")
      line("func(:lazy_late) { #{make_once_line([])}; #{make_once_line([])} }")
      @reads_lazy = chance(0.4)
      line("ln = fl = sn = px = py = mn = fn = vx = vy = sw = kn = cn = nv = 0")
    end

    # A part whose method leaves in the middle of its lines: from tests, sums, Arrays, loops and loops'
    # tests, so what the rest of a line does is seen in the number the part keeps.
    def leaver
      line("lv = Class.new do")
      line("  def initialize = @n = #{rand(-2..4)}")
      line("  attr_reader :n")
      line("  def lift(x) = x > 4 ? (return 4) : x + 1")
      line("  def go(v)")
      @indent += 4
      line("w = 0")
      line("@n = @n.clamp(-100, 100)")
      line("v = v.clamp(-100, 100)")
      rand(2..5).times { leaving_line(0) }
      line(pick(["w", "return #{leaving_around}", "return 1 + lift(#{leaving_around})", "#{leaving_test} ? #{leaving_number} : #{leaving}", "(#{leaving_side}) ? (return w) : (return 3)",
                 "if #{leaving_side} then return #{leaving_number} else return #{leaving_number} end", "return (return #{leaving_number} if #{leaving_test}; #{leaving_number})"]))
      @indent -= 4
      line("  end")
      line("end.new")
    end

    def leaving_around = pick(["(#{leaving_test} ? #{leaving} : #{leaving_number})", "(#{leaving_test} ? #{leaving} : (w = #{leaving_number}))", "(w > 1 ? (return 9) : 1) + (#{leaving_test} ? #{leaving} : 2)",
                               "(#{leaving_test} ? #{leaving} : 1) + (w == w ? (return 9) : 1)"])

    def leaving_test(more = []) = "#{pick(%w[v v @n w] + more)} #{pick(%w[> < == >=])} #{rand(-2..5)}"
    def leaving_number = pick(%w[v w @n 1 2 -3])
    def leaving = pick(["(return #{leaving_number})", "(return #{leaving_number})", "(@n += #{rand(1..3)}; return #{leaving_number})"])
    def leaving_side(test = leaving_test) = pick(["#{test} && #{leaving}", "#{test} || #{leaving}", "#{leaving_test} && (#{test} || #{leaving})"])

    def leaving_line(depth)
      kinds = (0..13).to_a
      kinds = kinds.first(10) if depth > 1
      kinds += [14, 15]
      case pick(kinds)
      when 0 then line("@n += (#{leaving_test} ? #{leaving} : #{leaving_number})")
      when 1 then line("if #{leaving_side} then @n += #{rand(1..3)} else @n -= #{rand(1..3)} end")
      when 2 then line("(#{leaving_side}) #{pick(%w[&& ||])} @n += #{rand(1..3)}")
      when 3 then line("@n += #{rand(1..3)} #{pick(%w[if unless])} #{leaving_side}")
      when 4 then line("w = [#{leaving_test} ? #{leaving} : #{leaving_number}, (@n += 1)].max")
      when 5 then line("#{leaving_test} #{pick(%w[&& and || or])} (return #{leaving_number})")
      when 6 then line("case v when #{rand(0..2)}, (#{leaving_test} && #{leaving}) then @n += 1 else @n += 2 end")
      when 7 then line("w = (#{leaving_test} ? #{leaving_number} : #{leaving})")
      when 8 then line("return #{leaving_number} if #{leaving_test}")
      when 9 then line("@n = (@n + w).clamp(-100, 100)")
      when 14 then line("return #{leaving_around} if #{leaving_test}")
      when 15 then line("w = lift(#{leaving_around})")
      when 10
        line("if #{leaving_test}")
        leaving_block(depth)
        line("else")
        leaving_block(depth)
        line("end")
      when 11
        line("3.times do |i#{depth}|")
        line("  @n += (#{leaving_test(["i#{depth}"])} ? #{leaving} : i#{depth})")
        leaving_block(depth)
        line("  @n = @n.clamp(-100, 100)")
        line("  w = w.clamp(-100, 100)")
        line("end")
      when 12
        counter = "j#{depth}"
        line("#{counter} = 0")
        line("while #{counter} < 3 && (#{leaving_test} || #{leaving})")
        line("  #{counter} += 1")
        leaving_block(2)
        line("  @n = @n.clamp(-50, 50)")
        line("  w = w.clamp(-50, 50)")
        line("end")
      when 13 then line("w = (2.times { |q#{depth}| @n += q#{depth}; #{leaving_test(["q#{depth}"])} && #{leaving} }) + (@n += 1)")
      end
    end

    def leaving_block(depth)
      @indent += 2
      rand(1..2).times { leaving_line(depth + 1) }
      @indent -= 2
    end

    # What every pass ends with: each number held near nought, so no sum leaves 32 bits, and the
    # flag, the state and the fraction read into numbers.
    def settle
      WHOLE.each { |name| line("#{name} = #{name}.clamp(-1000, 1000)") }
      line("pt.x = pt.x.clamp(-1000, 1000)")
      line("pt.y = pt.y.clamp(-1000, 1000)")
      line("f = 0.0 if f > 4.0 || f < -4.0")
      line("mover.settle")
      line("ln = ((ln * 3) + (lv.go(a % 5) * 5) + lv.go(3 - (b % 5)) + (lv.n * 7)) % 100_003")
      line("fl = flag ? 1 : 0")
      line("sn = case st when :idle then 0 when :run then 1 else 2 end")
      line("px = pt.x")
      line("py = pt.y")
      line("mn = mover.n")
      line("fn = f > 1.0 ? 1 : 0")
      line("pos = GeneratedVec.new(pos.x.clamp(-1000, 1000), pos.y.clamp(-1000, 1000))")
      line("vel = GeneratedVec.new(vel.x.clamp(-5, 5), vel.y.clamp(-5, 5))")
      line("@span = @span.with(low: @span.low.clamp(-1000, 1000), high: @span.high.clamp(-1000, 1000))")
      line("vx = pos.x")
      line("vy = pos.y")
      line("sw = @span.width")
      line("kn = @kept_tally.n + (keep.n * 3) + (keep.equal?(@kept_tally) ? 10_000 : 0)")
      line("nn = nn.clamp(-1000, 1000) if nn")
      line("nm = nm.clamp(-1000, 1000) unless nm.nil?")
      line("nv = ((nv * 3) + (nn ? nn + 2000 : 1) + (nm.nil? ? 2 : nm * 5) + (case ns when nil then 3 when :idle then 4 else 5 end) + (nf ? 6 : (nf.nil? ? 7 : 8))) % 100_003")
      line("nv = (nv + (@aim ? @aim.n * 3 : 9) + (aim.nil? ? 10 : aim.n * 7) + (aim == @aim ? 11 : 12) + (aim.equal?(keep) ? 13 : 14)) % 100_003")
      line("nv = (nv + (@nk || 15) + (mover.lim || 16) + (mover.mark || 17) + mover.marked) % 100_003")
      line("nv = (nv + (@w0 || 21) + (@w1 || 22) * 3 + (mover.lazy_now || 23) + (@g0 ? @g0.n : 24) + (@g1.nil? ? 25 : @g1.n)) % 100_003") if @reads_lazy
      line("@nk = @nk&.clamp(-1000, 1000)")
      line("mover.lim &&= mover.lim.clamp(-1000, 1000)")
      links_read
      line("cn = @cell.n + (cell.n * 3) + (@cell.other.n * 5) + (cell.beyond.n * 7) + (box.cell.n * 11) + (box.cell.equal?(cell) ? 100_000 : 0)")
    end

    # Every link the two names reach, as far as six, read into a number.
    def links_read
      line("wl = lk")
      line("wn = 0")
      line("while wl && wn < 6")
      line("  ll = ((ll * 3) + wl.n + ((wl.worth || 50) * 5) + (wl.lit ? 1 : (wl.lit.nil? ? 2 : 3)) + (wl.friend.nil? ? 4 : wl.friend.n)) % 100_003")
      line("  ll = (ll + (case wl.mood when nil then 5 when :idle then 7 else 8 end) + ((wl.power || 0.5) > 1.0 ? 11 : 13)) % 100_003")
      line("  wl = wl.after")
      line("  wn += 1")
      line("end")
      line("ll = (ll + (@lk ? @lk.n * 17 : 19) + (@lk&.after.equal?(lk) ? 23 : 29) + (@lk == lk ? 31 : 37) + (@lk&.last&.n || 41)) % 100_003")
    end

    # A statement, +depth+ deep in tests and loops; +loops+ are the loops open around it, each
    # [:while or :block, its counter or block name].
    def statement(depth, loops)
      kinds = %i[assign assign assign joined change flag state fraction call field swap once made made]
      kinds += %i[array items items]
      kinds += %i[array_loop] if @array_remade
      # A Vec changed after it is made goes in a room with every Vec, so it is made outside loops
      # the game runs, whose sums would fill the room; a part kept past the pass, one loop deep.
      kinds += %i[changing changing] if loops.empty?
      kinds += %i[kept kept tally] if loops.size <= 1
      kinds += %i[cells cells] if loops.size <= 1
      kinds += %i[links links links if_link] if loops.size <= 1
      kinds += %i[nils nils nils chosen chosen chosen]
      kinds += %i[make_once make_once]
      kinds += %i[if_present] if depth < MOST_DEPTH
      kinds += %i[if if unless case_state case_number times while loop] if depth < MOST_DEPTH
      kinds += loops.empty? ? %i[pass_next] : %i[jump]
      kind = pick(kinds)
      @array_remade = false if CONTROL_KINDS.include?(kind)
      case kind
      when :assign then line("#{pick(WHOLE)} = #{pick([-> { whole(0, loops) }, -> { valued_test(loops) }]).call}")
      when :array then line("arr = [#{atom(loops, arrays: false)}, #{atom(loops, arrays: false)}]")
      when :items
        line(pick(["arr << #{atom(loops, arrays: false)} if arr.size < 8", "arr[#{rand(0..1)}] = #{atom(loops, arrays: false)} if arr.size > 1", "other = arr; other << 1 if other.size < 8", "arr.shift if arr.size > 1",
                   "#{pick(WHOLE)} = arr.size + (arr[2] || #{rand(0..4)})", "arr = (#{condition(1, loops)} ? [#{pick(WHOLE)}] : arr)", "arr.each { |item| ln = (ln + (item & 7)) % 100_003 }"]))
      when :array_loop
        line("arr = [#{pick(WHOLE)}, #{atom(loops, arrays: false)}]")
        while_loop(depth, loops, reading: true)
      when :joined then joined(loops)
      when :change then change(loops)
      when :swap then line("#{pick(WHOLE)}, #{pick(%w[pt.x pt.y])}, #{pick(WHOLE)} = #{whole(1, loops)}, #{whole(1, loops)}, #{atom(loops)}")
      when :flag then line("flag = #{pick(["!flag", condition(1, loops), 'true', 'false'])}")
      when :state then line(pick(["st = #{pick(STATES).inspect}", "st = (#{condition(1, loops)} ? :run : :idle)"]))
      when :fraction then line(pick(["f += 0.25", "f -= 0.5", "f = 0.0 if f > 2.5", "a += 1 if f > 1.5", "f += 0.75 if flag",
                                     "f = f * 2 if f < 1.0", "f = f / 2 if f > 2.0"]))
      when :call then line(pick(["mover.bump", "mover.flip", "mover.add(#{small_whole(loops)})", "#{pick(WHOLE)} = mover.push(#{pick(POINTS)})",
                                 "#{pick(WHOLE)} = pt.sum", "holder.push",
                                 "lv.go(#{small_whole(loops)})", "#{pick(WHOLE)} = lv.go(#{atom(loops)})", "#{pick(WHOLE)} = lv.go(#{atom(loops)}).clamp(-9, 9) + lv.n", "mover.made_point(self).y += #{small_whole(loops)}"]))
      when :once then once(loops)
      when :made then made(loops)
      when :changing then changing(loops)
      when :kept then kept(loops)
      when :tally then tally(loops)
      when :nils then nils(loops)
      when :chosen then chosen(loops)
      when :make_once then line(make_once_line(loops))
      when :if_present then if_present(depth, loops)
      when :cells then cells(loops)
      when :links then links(loops)
      when :if_link then if_link(depth, loops)
      when :field then field(loops)
      when :if then if_statement(depth, loops, "if")
      when :unless then if_statement(depth, loops, "unless")
      when :case_state then case_state(depth, loops)
      when :case_number then case_number(depth, loops)
      when :times then times_loop(depth, loops)
      when :while then while_loop(depth, loops)
      when :loop then forever_loop(depth, loops)
      when :jump then jump(loops)
      when :pass_next then pass_next(loops)
      end
    end

    # A `once`, or a make-once `||=` of an instance variable of its own, whose block may read and
    # write the pass's numbers: made as the game plays where it does.
    def once(loops)
      name = pick(WHOLE)
      @kept = (@kept || 0) + 1
      line(pick(["#{name} += once { #{whole(1, loops)} }",
                 "once { #{name} #{pick(%w[+= -=])} #{small_whole(loops)} }",
                 "flag = once { #{condition(1, loops)} }",
                 "#{name} += once { #{atom(loops)} }; #{pick(WHOLE)} -= once { #{atom(loops)} }",
                 "st = once { #{condition(1, loops)} ? :jump : :idle }",
                 "#{name} += once { mover.lit? ? #{rand(1..3)} : #{rand(4..6)} }",
                 "#{name} += once { pressed(:a) ? #{rand(1..3)} : #{rand(4..6)} }",
                 "#{name} += once { case st when :run then #{rand(1..3)} else #{rand(4..6)} end }",
                 "#{name} += once { :idle == st ? #{rand(1..3)} : #{rand(4..6)} }",
                 "#{name} += once { holder == holder2 ? #{rand(1..3)} : #{rand(4..6)} }",
                 "#{name} += once { @kept_point.#{pick(%w[x y])} }",
                 "#{name} += once { holder.point.x }",
                 "#{name} += holder.first_x(self)",
                 "#{name} = (@kept#{@kept} ||= #{whole(1, loops)}.abs + 1)"]))
    end

    # An object made as the game plays, kept by value: a sum, a swap, a copy kept while what it
    # was copied from moves on, a Data given another member, a comparison, and a once that makes one.
    def made(loops)
      name = pick(WHOLE)
      line(pick(["pos = pos + vel",
                 "pos = pos.swapped",
                 "pos = GeneratedVec.new(#{whole(1, loops)}, #{atom(loops)})",
                 "vel = GeneratedVec.new(#{small_whole(loops)}.clamp(-5, 5), #{rand(-2..2)})",
                 "@span = @span.with(#{pick(%w[low high])}: #{whole(1, loops)})",
                 # Held near nought at once: a loop adding a sum of itself would double it past 32 bits.
                 "v = GeneratedVec.new(#{atom(loops)}, #{atom(loops)}); #{name} = (#{name} + v.sum).clamp(-1000, 1000)",
                 "copy = pos.dup; pos = pos + vel; #{name} = copy.x",
                 "#{name} = pos == GeneratedVec.new(#{atom(loops)}, #{atom(loops)}) ? 1 : 2",
                 "#{name} += once { GeneratedVec.new(#{atom(loops)}, 2) }.sum",
                 "#{name} = (pos + GeneratedVec.new(#{small_whole(loops)}, 0)).x",
                 "#{name} = GeneratedNear.new(#{atom(loops)}) == GeneratedNear.new(#{atom(loops)}) ? 1 : 2",
                 "#{name} = GeneratedNear.new(#{atom(loops)}) != GeneratedNear.new(#{atom(loops)}) ? 1 : 2",
                 "#{name} = near != GeneratedNear.new(#{atom(loops)}) ? 3 : 4",
                 "#{name} = case GeneratedNear.new(#{atom(loops)}) when near then 5 else 6 end",
                 "#{name} += once { GeneratedWrap.new(GeneratedVec.new(#{atom(loops)}, 2)) }.inner.x"]))
    end

    # An object made as the game plays and changed after it is made, its locals named for the line
    # alone: a local given a second object is a choice, not built yet.
    def changing(loops)
      at = (@changing = (@changing || 0) + 1)
      name = pick(WHOLE)
      line(pick(["ch#{at} = GeneratedVec.new(#{atom(loops)}, #{atom(loops)}); al#{at} = ch#{at}; al#{at}.x += #{small_whole(loops)}; " \
                 "ch#{at}.y = #{atom(loops)}; #{name} = (al#{at}.sum + ch#{at}.x).clamp(-1000, 1000)",
                 "ta#{at} = GeneratedTally.new(#{atom(loops)}); ta#{at}.add(#{small_whole(loops)}); ot#{at} = ta#{at}; " \
                 "ot#{at}.add(#{atom(loops)}); #{name} = ta#{at}.n",
                 "ta#{at} = GeneratedTally.new(#{atom(loops)}); ta#{at}.add(#{rand(1..3)}) if #{condition(1, loops)}; #{name} = ta#{at}.n",
                 "ch#{at} = GeneratedVec.new(#{atom(loops)}, 0); cp#{at} = ch#{at}.dup; ch#{at}.x += 3; #{name} = cp#{at}.x - ch#{at}.x",
                 "ch#{at} = GeneratedVec.new(#{atom(loops)}, 1); al#{at} = ch#{at}; al#{at}.y -= 1; " \
                 "#{name} = (ch#{at}.equal?(al#{at}) ? 1 : 2) + (ch#{at} == GeneratedVec.new(ch#{at}.x, 0) ? 10 : 20)"]))
    end

    # A part kept past the pass (Ruby's heap, a slot of a room on the console): changed, given a
    # new one, held by a second name across passes, copied and swapped, inside loops too.
    def kept(loops)
      at = (@kept_line = (@kept_line || 0) + 1)
      name = pick(WHOLE)
      passing = ["old#{at} = @kept_tally; @kept_tally = GeneratedKept.new(#{atom(loops)}); old#{at}.add(#{small_whole(loops)}); " \
                 "#{name} = old#{at}.n"]
      line(pick([*passing,
                 "@kept_tally.add(#{small_whole(loops)})",
                 "@kept_tally = GeneratedKept.new(#{atom(loops)})",
                 "keep = @kept_tally if #{condition(1, loops)}",
                 "keep.add(#{small_whole(loops)}); #{name} = keep.equal?(@kept_tally) ? 1 : 2",
                 "@kept_tally = keep.dup; @kept_tally.add(1)",
                 "keep, @kept_tally = @kept_tally, keep",
                 "#{name} = (@kept_tally.n + keep.n).clamp(-1000, 1000)"]))
    end

    # A cell that holds another, and a box that holds one: linked, walked, changed through the name or
    # the field that holds it, swapped and copied. One is made outside loops alone, since a loop of
    # them let go of keeps its places.
    def cells(loops)
      at = (@cells_line = (@cells_line || 0) + 1)
      name = pick(WHOLE)
      one = pick(%w[@cell cell box.cell @cell.other cell.other cell.beyond])
      two = pick(%w[@cell cell box.cell @cell.other])
      place = pick(%w[@cell cell box.cell @cell.other cell.other])
      lines = ["#{one}.add(#{small_whole(loops)})",
               "#{one}.n += 1",
               "#{place} = #{one}",
               "#{place} = #{one} if #{condition(1, loops)}",
               "@cell, cell = cell, @cell",
               "@cell.other, cell.other = cell.other, @cell.other",
               "box.cell, @cell = @cell, box.cell",
               "lc#{at} = #{one}; #{place} = #{two}; lc#{at}.add(#{rand(1..4)}); #{name} = lc#{at}.n - #{place}.n",
               "lc#{at} = #{condition(1, loops)} ? #{one} : #{two}; lc#{at}.add(2); #{name} = lc#{at}.n",
               "#{name} = #{one}.equal?(#{two}) ? 1 : 2",
               "#{name} = #{one} == #{two} ? 3 : 4",
               "#{name} = #{one}.n",
               "wk#{at} = #{one}; (#{pick(WHOLE)}.clamp(0, 3)).times { wk#{at} = wk#{at}.other; wk#{at}.add(1) }; #{name} = wk#{at}.n"]
      if loops.empty?
        lines += ["#{place} = GeneratedCell.new(#{atom(loops)}, #{one})", "#{place} = GeneratedCell.new(#{atom(loops)}, GeneratedCell.new(#{rand(0..9)}, #{one}))",
                  "#{place} = #{one}.#{pick(%w[dup clone])}; #{place}.add(1)", "box = GeneratedBox.new(#{one}, #{atom(loops)})",
                  "box = box.dup; box.n = 3; box.cell = #{one}",
                  "lc#{at} = GeneratedCell.new(#{atom(loops)}, #{one}); lc#{at}.other = lc#{at} if #{condition(1, loops)}; #{place} = lc#{at}; #{name} = lc#{at}.other.n"]
      end
      line(pick(lines))
    end

    # A link, or nil.
    def maybe_link = pick(%w[@lk lk.after @lk&.after lk.friend lk.take lk.last.after])

    # A list whose end is nil: links made, held, cut, taken out, walked, and their fields given nil and values.
    def links(loops)
      at = (@links_line = (@links_line || 0) + 1)
      name = pick(WHOLE)
      one = maybe_link
      two = maybe_link
      place = pick(%w[@lk lk.after lk.friend lk.after lk.last.after])
      sure = pick(%w[lk lk lk.last])
      test = condition(1, loops)
      field = pick(["worth = #{pick(['nil', rand(-5..5).to_s, small_whole(loops)])}", "lit = #{pick(['nil', 'true', 'flag', test])}", "mood = #{pick(%w[nil :idle :run st ns])}",
                    "power = #{pick(%w[nil f 2.5])}", "friend = #{pick([one, 'lk', 'nil'])}", "worth = nn", "lit = nf"])
      line(pick(["#{place} = #{one}", "#{place} = nil", "#{place} = nil if #{test}", "#{place} = #{one} if #{test}", "#{place} = (#{test} ? nil : #{one})",
                 "#{place} ||= #{one}", "#{place} &&= #{one}", "lk = #{one} || lk", "qt#{at} = #{one}; lk = qt#{at} if qt#{at}", "@lk = lk", "@lk = lk if #{test}", "@lk, lk.after = lk.after, @lk",
                 "#{place} = GeneratedLink.new(#{atom(loops)}, #{one})", "#{place} = GeneratedLink.new(#{atom(loops)}, GeneratedLink.new(#{rand(0..9)}, nil))",
                 "lk = GeneratedLink.new(#{rand(0..9)}, #{pick(['lk', one, 'nil'])})", "#{place} ||= GeneratedLink.new(#{rand(0..9)}, nil)", "lk.after = lk.after&.after",
                 "#{sure}.#{field}", "#{sure}.#{field}", "#{one}&.#{field}", "#{sure}.#{field} if #{test}", "#{sure}.worth ||= #{small_whole(loops)}; #{sure}.worth = #{sure}.worth.clamp(-500, 500)",
                 "lk.worth &&= (lk.worth + 1).clamp(-500, 500)", "lk.lit ||= #{test}", "lk.mood ||= #{pick(%w[:idle st])}", "st = lk.mood || st", "flag = lk.lit || false", "nf = lk.lit",
                 "ns = lk.mood", "nn = lk.worth", "nm = #{one}&.worth", "f = lk.power || f", "#{name} = lk.worth || 4", "#{name} = #{one}&.n || 5", "#{name} = #{one}.nil? ? 6 : 7",
                 "#{name} = #{one}&.after&.worth || 8", "#{name} = lk.worth == #{pick(%w[nil nn 3])} ? 1 : 2", "#{name} = #{one} == #{two} ? 1 : 2", "#{name} = #{one}.equal?(lk) ? 3 : 4",
                 "#{name} = case lk.mood when nil then 1 when :idle, st then 2 else 3 end", "#{name} = case lk.worth when nil then 1 when 0..4 then 2 else 3 end",
                 "#{name} = lk.friendly? ? 1 : (lk.friendly?.nil? ? 2 : 3)", "lk.meet(#{one})", "#{name} = lk.grow(#{rand(1..4)})", "#{name} = lk.grown", "lk.cut if #{test}", "lk.skip!",
                 "lk.after.add(#{rand(1..4)}) if lk.after", "#{name} = lk.after.worth if lk.after && lk.after.worth", "#{name} += lk.worth.clamp(-9, 9) if lk.worth", "lk.last.add(1)",
                 "qa#{at} = lk; if qa#{at}.after then lk.after = nil if #{test}; #{name} = qa#{at}.after ? qa#{at}.after.n : 7 end",
                 "qo#{at} = #{one}; #{place} = nil; #{name} = qo#{at} ? qo#{at}.n : 3", "qn#{at} = #{one} if #{test}; #{name} = qn#{at} ? qn#{at}.n : 9", "#{name} = (lk.after = #{one}) ? 1 : 2",
                 "#{name} = (lk.worth = #{small_whole(loops)}).clamp(-9, 9); lk.worth = nil if #{test}", "lk.after = lk.after.dup if lk.after", "lk = lk.dup; lk.add(1)",
                 "qx#{at} = lk; #{pick(['3', "#{name}.clamp(0, 4)"])}.times { qx#{at} = qx#{at}.after if qx#{at} }; #{name} = qx#{at} ? qx#{at}.n : 2",
                 "qw#{at} = @lk; qc#{at} = 0; while qw#{at} && qc#{at} < 4; qw#{at}.add(1); qc#{at} += 1; qw#{at} = qw#{at}.after; end; #{name} = qc#{at}",
                 "qw#{at} = lk; qc#{at} = 0; until qw#{at}.nil? || qc#{at} > 3; #{pick(["qw#{at}.after = nil if #{test}", "qw#{at}.worth = #{rand(1..3)}", "lk.skip!"])}; qc#{at} += 1; qw#{at} = qw#{at}.after; end",
                 "#{name} = lk.after && lk.after.after ? lk.after.after.n : 4", "#{name} = 3 if lk.after.nil? || lk.after.lit || lk.after.after.nil?", "#{name} = lk.after.nil? ? 1 : lk.after.grow(1)"]))
      line("#{name} = #{name}.clamp(-1000, 1000)")
      line("lk.worth = lk.worth&.clamp(-500, 500)")
    end

    # A field that may be nil tested, used on the side where it is not, then whatever else, then asked again.
    def if_link(depth, loops)
      name = pick(WHOLE)
      held, used = pick([%w[lk.after lk.after.n], %w[lk.worth lk.worth], %w[lk.friend lk.friend.n], %w[@lk @lk.n], %w[@lk&.after @lk.after.n]])
      line(pick(["if #{held}", "unless #{held}.nil?", "if #{held} && #{condition(1, loops)}", "if !#{held}.nil? && #{used} > #{rand(-3..2)}"]))
      line("  #{name} = (#{name} + #{used}).clamp(-1000, 1000)")
      block(depth + 1, loops)
      line("  #{name} = (#{name} - (#{held} ? #{used} : 1)).clamp(-1000, 1000)")
      line("end")
      line("#{name} = (#{name} + (#{held} ? #{used} : 2)).clamp(-1000, 1000)")
    end

    # A part changed after it is made, made in a loop the game runs too, and held by locals there.
    def tally(loops)
      at = (@tally_line = (@tally_line || 0) + 1)
      name = pick(WHOLE)
      held = ["tl#{at} = GeneratedTally.new(#{atom(loops)}); tl#{at}.add(#{small_whole(loops)}); #{name} = tl#{at}.n",
              "tl#{at} = GeneratedTally.new(#{atom(loops)}); ak#{at} = tl#{at}; ak#{at}.add(2); #{name} = tl#{at}.n + ak#{at}.n"]
      line(pick([*held, "#{name} = GeneratedTally.new(#{atom(loops)}).add(#{small_whole(loops)})",
                 "@kept_tally = GeneratedKept.new(GeneratedTally.new(#{atom(loops)}).add(1))"]))
    end

    # A place that may hold nil given nil or a value, tested, used where it is tested, handed on and
    # compared.
    def nils(loops)
      at = (@nil_line = (@nil_line || 0) + 1)
      name = pick(WHOLE)
      one, two = pick([%w[nn nm], %w[nm nn]])
      test = condition(1, loops)
      line(pick(["#{one} = nil", "#{one} = #{atom(loops)}", "#{one} = nil if #{test}", "#{one} = #{atom(loops)} if #{test}", "#{one} = #{two}",
                 "#{one} = #{test} ? nil : #{atom(loops)}", "nn, nm = nm, nn", "#{one} = mover.maybe(#{atom(loops)})",
                 "#{one} += 1 if #{one}", "#{one} = (#{one} - 2).clamp(-100, 100) unless #{one}.nil?",
                 "#{name} = #{one} ? #{one} : #{small_whole(loops)}", "#{name} = #{one}.nil? ? #{small_whole(loops)} : #{one} + 1",
                 "#{name} = #{one} == #{atom(loops)} ? 1 : 2", "#{name} = #{atom(loops)} != #{one} ? 3 : 4", "#{name} = #{one} == #{two} ? 5 : 6",
                 "#{name} = case #{one} when nil then 7 when 0..4 then 8 when Integer then #{small_whole(loops)} else 9 end",
                 "#{name} = #{one} && #{one} > #{rand(-1..3)} ? 1 : 2", "#{name} = !#{one} || #{one}.even? ? 3 : 4",
                 "#{name} = mover.or_else(#{one}, #{small_whole(loops)})", "#{name} = mover.or_else(#{atom(loops)}, #{rand(1..3)})",
                 "un#{at} = #{atom(loops)} if #{test}; #{name} = un#{at} ? un#{at} : #{rand(1..9)}",
                 "if #{test} then un#{at} = :run else uo#{at} = #{atom(loops)} end; #{name} = un#{at} == :run ? 1 : (uo#{at} ? uo#{at} : 2)",
                 "un#{at} = (#{atom(loops)} if #{test}); #{name} = un#{at}.nil? ? 2 : un#{at}",
                 "ns = #{pick(%w[nil :idle :run])}", "ns = #{pick(%w[nil :idle])} if #{test}", "ns = st", "ns = (#{test} ? :run : nil)",
                 "#{name} = ns == #{pick(%w[:idle :run st])} ? 1 : 2", "st = ns if ns", "#{name} = case ns when nil then 1 when :idle, :jump then 2 else 3 end",
                 "nf = #{pick(%w[nil true false flag !nf nf.nil?])}", "nf = #{test}", "nf = nil if #{test}", "flag = nf == #{pick(%w[true false])}", "#{name} = nf ? 1 : 2",
                 "#{name} = (nf && #{test}) ? 1 : (nf.nil? ? 2 : 3)",
                 "@aim = #{pick(%w[nil keep @kept_tally aim])}", "aim = #{pick(%w[nil @aim keep])}", "aim, @aim = @aim, aim", "@aim = #{pick(%w[nil keep])} if #{test}",
                 "aim = #{test} ? nil : keep", "@aim.add(#{rand(1..3)}) if @aim", "#{name} = aim ? aim.n : 4", "#{name} = @aim.nil? ? 5 : @aim.n",
                 "#{name} = aim == @aim ? 1 : 2", "#{name} = aim.equal?(keep) ? 3 : 4", "#{name} = @aim != keep ? 5 : 6", "keep = aim if aim", "@kept_tally = @aim unless @aim.nil?",
                 # A right side that stops where it is reached, which it never is.
                 "#{name} = 3 if #{name} #{pick(%w[> ==])} 100_000_000 && (#{one}.nil? ? 1 / 0 : #{one}) > 2; #{name} = #{one} ? #{one} : 7",
                 "#{name} = 3 unless #{name} < 100_000_000 || (#{one} ? #{one} + 1 : 5 + nil) > 2; #{name} = #{one}.nil? ? 8 : #{one}",
                 "nf = #{name} > 100_000_000 && (@aim.nil? ? nil.n : @aim.n) > 2; #{name} = @aim ? @aim.n : 7",
                 "#{name} += 1 while #{name} > 100_000_000 && (#{one}.nil? ? 1 / 0 : #{one}) > 2; #{name} = #{one} ? 1 : 2",
                 "#{one} #{pick(%w[+= -=])} (#{one} = nil; #{rand(1..3)}) if #{one}; #{name} = #{one} ? #{one} : 9",
                 "#{one} += (#{test} ? (#{one} = nil; 1) : 2) unless #{one}.nil?; #{name} = #{one}.nil? ? 4 : #{one}",
                 "lb#{at} = #{pick(['3', '70', "#{name}.clamp(0, 3)"])}.times { |q#{at}| break if q#{at} == #{atom(loops)} }; #{name} = lb#{at} ? lb#{at} : 5",
                 "lb#{at} = 1.upto(4) { |q#{at}| break if q#{at} > #{small_whole(loops)} }; #{one} = lb#{at}",
                 "nf = flag #{pick(%w[== != & | ^])} (#{test})",
                 "ol#{at} = @aim; @aim = nil; #{name} = ol#{at} ? ol#{at}.n : 1", "oa#{at} = keep if #{test}; #{name} = oa#{at} ? oa#{at}.n : 1",
                 *(loops.size <= 1 ? ["@aim = GeneratedKept.new(#{atom(loops)})", "aim = GeneratedKept.new(1) if #{test}"] : [])]))
      line("#{name} = #{name}.clamp(-1000, 1000)") unless loops.empty?
    end

    # A place that may hold nil, or an expression that may give it, of a number: +depth+ deep.
    def maybe_number(loops, depth = 0)
      one = %w[nn nm @nk mover.lim @aim&.n aim&.n mover.mark]
      return pick(one) if depth > 1

      pick([*one, *one, "mover.maybe(#{atom(loops)})", "(#{maybe_number(loops, depth + 1)} && #{maybe_number(loops, depth + 1)})",
            "(#{maybe_number(loops, depth + 1)} || #{maybe_number(loops, depth + 1)})", "(#{pick(one)} && #{atom(loops)})",
            "mover.first_of(#{pick(one)}, #{pick(one)})", "mover.all_of(#{pick(one)}, #{atom(loops)})", "(#{pick(one)}&.clamp(-3, 3))",
            "(#{pick(one)}&.abs&.abs)", "(#{pick(%w[nn nm @nk])} ||= #{pick(one)})", "(#{pick(%w[nn nm @nk])} &&= #{small_whole(loops)})"])
    end

    # A number, chosen by `||` from what may be nil or false.
    def chosen_number(loops)
      last = pick([rand(0..9).to_s, atom(loops), "(#{pick(WHOLE)} += #{rand(1..3)})", "mover.n"])
      first = pick([maybe_number(loops), "#{maybe_number(loops)} || #{maybe_number(loops, 1)}", "(#{condition(1, loops)} && #{pick([atom(loops), maybe_number(loops, 1)])})",
                    "(#{maybe_flag(loops)} && #{maybe_number(loops, 1)})", "flag && nf && #{maybe_number(loops, 1)}"])
      "(#{first} || #{last})"
    end

    # true, false or nil, +depth+ deep.
    def maybe_flag(loops, depth = 0)
      one = ["nf", "flag", "(#{condition(1, loops)})"]
      return pick(one) if depth > 1

      pick([*one, "(#{maybe_flag(loops, depth + 1)} && #{maybe_flag(loops, depth + 1)})", "(#{maybe_flag(loops, depth + 1)} || #{maybe_flag(loops, depth + 1)})",
            "(#{maybe_number(loops, 1)} && #{maybe_flag(loops, depth + 1)})", "(flag || nil)", "(nf && nil)", "#{pick(%w[@aim aim])}&.equal?(keep)",
            "!(#{maybe_number(loops, 2)} && #{maybe_flag(loops, depth + 1)})", "!(#{maybe_flag(loops, depth + 1)} || #{maybe_number(loops, 2)})",
            "(nf ||= #{condition(1, loops)})", "((#{maybe_number(loops, 1)} || nf) && flag)", "#{pick(%w[nn nm @nk])}&.positive?"])
    end

    # An operator that chooses by nil and false, kept, tested or written.
    def chosen(loops)
      at = (@chosen_line = (@chosen_line || 0) + 1)
      name = pick(WHOLE)
      one = pick(%w[nn nm @nk mover.lim mover.mark])
      # Given what is not nil, known not to be: a part's own writer may keep anything.
      at_hand = pick(%w[nn nm @nk mover.lim])
      foe = pick(%w[@aim aim])
      test = condition(1, loops)
      jump = loops.empty? ? "next" : pick(%w[next break])
      line(pick(["#{name} = #{chosen_number(loops)}", "#{name} += #{chosen_number(loops)}", "#{name} = [#{chosen_number(loops)}, #{chosen_number(loops)}].max",
                 "#{name} = mover.add(#{chosen_number(loops)})",
                 "#{one} = #{maybe_number(loops)}", "co#{at} = #{maybe_number(loops)}; #{name} = co#{at} ? co#{at} : #{rand(1..9)}",
                 "#{one} ||= #{small_whole(loops)}", "#{one} ||= #{maybe_number(loops)}", "#{one} &&= #{small_whole(loops)}", "#{one} &&= #{maybe_number(loops, 1)}",
                 "#{one} ||= (#{pick(WHOLE)} += #{rand(1..3)})", "#{one} &&= (#{pick(WHOLE)} += #{rand(1..3)}) > #{rand(0..9)} ? nil : #{rand(1..9)}",
                 "#{one} ||= #{rand(1..9)} if #{test}", "#{at_hand} = nil if #{test}; #{at_hand} ||= #{small_whole(loops)}; #{name} = #{at_hand}",
                 "co#{at} = (#{one} ||= #{small_whole(loops)}); #{name} = co#{at}", "#{name} = (#{one} &&= #{maybe_number(loops, 1)}) || #{rand(1..9)}",
                 "#{name} = (#{one} ||= #{maybe_number(loops, 1)}) ? 3 : 4", "lo#{at} ||= #{small_whole(loops)}; #{name} = lo#{at}",
                 "lo#{at} = #{small_whole(loops)} if #{test}; lo#{at} ||= #{maybe_number(loops, 1)}; #{name} = lo#{at} || #{rand(1..9)}",
                 "lo#{at} = #{rand(1..5)} if #{test}; lo#{at} &&= lo#{at} + #{small_whole(loops)}; #{name} = lo#{at}.nil? ? 7 : lo#{at}",
                 "#{name} = mover.limit(#{atom(loops)})", "mover.lim = nil if #{test}",
                 "nf = #{maybe_flag(loops)}", "nf ||= #{maybe_flag(loops)}", "nf &&= #{maybe_flag(loops)}", "flag ||= #{test}", "flag &&= #{test}",
                 "co#{at} = #{maybe_flag(loops)}; #{name} = co#{at} ? 1 : (co#{at}.nil? ? 2 : 3)", "#{name} = #{maybe_flag(loops)} ? 1 : 2", "#{name} = (nf ||= #{test}) ? 1 : 2",
                 "ns ||= #{pick(%w[:idle :run])}", "ns &&= #{pick(%w[nil :jump st])}", "st = ns || :idle", "st = (#{test} && ns) || (flag && :run) || :jump",
                 "co#{at} = ns && #{maybe_number(loops, 1)}; #{name} = co#{at} || 5", "#{name} = (ns || st) == :run ? 1 : 2",
                 "@aim ||= keep", "aim ||= @aim", "@aim &&= aim", "aim &&= #{test} ? nil : keep", "keep = @aim || aim || keep", "aim = @aim && keep", "@aim = aim || (#{test} ? nil : keep)",
                 "(@aim || keep).add(#{rand(1..3)})", "#{name} = (aim || @aim || keep).n",
                 "#{foe}&.add(#{small_whole(loops)})", "#{name} = #{foe}&.add(#{pick(WHOLE)} += 1) || 4", "#{foe}&.add(#{maybe_number(loops, 1)} || 2)",
                 "#{name} = #{foe}&.n&.abs || 6", "#{name} += 1 if #{foe}&.n == #{rand(-2..5)}", "#{name} = #{foe}&.n.nil? ? 3 : 4", "#{name} = #{foe}&.equal?(#{pick(%w[@aim aim keep])}) ? 1 : 2",
                 "co#{at} = #{foe} && #{foe}.n; #{name} = co#{at} ? co#{at} : 8", "#{foe} && #{foe}.n > #{rand(0..4)} && #{foe}.add(1)",
                 "#{name} = #{maybe_number(loops, 1)} || (#{jump})", "#{name} = (#{maybe_number(loops, 1)} && (#{jump})) || #{rand(1..4)}", "#{maybe_number(loops, 1)} || #{jump}",
                 "#{one} ||= (#{test} ? (#{jump}) : #{rand(1..5)})", "#{one}&.clamp(0, 3)&.times { |q#{at}| #{name} += q#{at} }", "#{name} = (#{one}&.clamp(0, 3)&.times { |q#{at}| break if q#{at} == #{rand(0..2)} }) || 9",
                 "#{name} += 1 while (#{one} && #{name} < #{rand(-5..5)})", "#{name} += 1 until #{name} > #{rand(-5..5)} || !#{maybe_flag(loops, 1)}",
                 "@mk#{at} ||= #{pick([atom(loops), rand(1..5).to_s])}; #{name} += @mk#{at}.clamp(-9, 9)", "@mk#{at} ||= #{atom(loops)}; @mk#{at} = nil if #{test}; #{name} = @mk#{at} || 3",
                 "@mk#{at} ||= #{maybe_number(loops, 1)}; #{name} = @mk#{at} || 4", "#{name} += once { #{maybe_number(loops, 1)} } || 2", "@mf#{at} ||= #{test}; #{name} = @mf#{at} ? 1 : 2",
                 "#{name} = case #{maybe_number(loops, 1)} when nil then 1 when ..3 then 2 else 3 end", "if #{maybe_number(loops, 1)} && #{test} then #{name} += 1 else #{name} -= 1 end"]))
      line("#{name} = #{name}.clamp(-1000, 1000)") unless loops.empty?
    end

    # A line on the few fields make-onces set, several lines each: made while building, or as the game plays,
    # on some paths, in a routine, from another such field, read before and after, and kept in other places.
    def make_once_line(loops)
      name = pick(%w[a b c])
      # A routine reads no Array of the pass.
      test = @in_game ? condition(1, loops) : "#{pick(WHOLE)} > #{rand(0..6)}"
      number = pick(%w[@w0 @w1])
      part = pick(%w[@g0 @g1])
      pick(["#{number} ||= #{rand(1..4)}", "#{number} ||= #{rand(1..4)} if #{test}", "#{number} ||= 3", "@w1 ||= (@w0 ? 4 : 5)", "@w1 ||= (@w0 || 6) + 1", "#{number} ||= #{pick(WHOLE)}",
            "#{name} = #{number} || 7", "#{name} = (#{number} ||= #{rand(1..4)})", "#{name} = #{number}.nil? ? 1 : 2", "nn = #{number}", "nm = #{number} if #{test}", "#{number} = nil if #{test}",
            "#{name} += once { @w0 || 6 }", "#{name} += once { mover.lazy_now ? 1 : 2 }", "#{name} = mover.lazy(#{rand(1..4)})", "mover.lazy(#{rand(1..4)}) if #{test}", "#{name} = mover.lazy_now || 8",
            "#{name} = mover.worked", "2.times { |lz| #{name} = mover.lazy(lz + 1) if lz == 1 || #{test} }", "2.times { |lz| #{name} = once { lz } if lz == 1 || #{test} }",
            "#{part} ||= GeneratedKept.new(#{rand(1..4)})", "#{part} ||= GeneratedKept.new(#{rand(1..4)}) if #{test}", "#{part} ||= keep", "@g1 ||= @g0", "@g0 ||= @kept_tally if #{test}",
            "#{name} = #{part} ? 1 : 2", "#{name} = #{part}&.n || 4", "(#{part} || keep).add(1)", "@aim = #{part}", "aim = #{part} if #{test}", "#{name} = #{part} == keep ? 1 : 2", "gk = #{part}; #{name} = gk.nil? ? 3 : gk.n",
            "@gf.add(#{rand(1..3)})", "#{name} = @gf.n", "#{name} = (@gf ||= GeneratedField.new(self)).n",
            *(loops == [] ? ["call :lazy_early", "call :lazy_late", "call :lazy_late if #{test}"] : [])].then { |lines| @in_game ? lines : lines.grep_v(/call :/) })
    end

    # A place that may hold nil tested, and used as it is on the side where it holds something, then
    # whatever else, then tested again.
    def if_present(depth, loops)
      name = pick(WHOLE)
      held, used = pick([%w[nn nn], %w[nm nm], %w[@aim @aim.n], %w[aim aim.n]])
      line(pick(["if #{held}", "unless #{held}.nil?", "if #{held} && #{condition(1, loops)}", "if !#{held}.nil? && #{used} > #{rand(-3..2)}"]))
      line("  #{name} = (#{name} + #{used}).clamp(-1000, 1000)")
      block(depth + 1, loops)
      line("  #{name} = (#{name} - (#{held} ? #{used} : 1)).clamp(-1000, 1000)")
      if chance(0.5)
        line("else")
        line("  #{name} += #{held} ? 1 : 2")
        line("  #{name} = #{name}.clamp(-1000, 1000)")
        block(depth + 1, loops)
      end
      line("end")
      return unless chance(0.3)

      word = loops.empty? ? "next" : pick(%w[next break])
      line("#{word} #{pick(["if #{held}.nil?", "unless #{held}"])}")
      line("#{name} = (#{name} + #{used}).clamp(-1000, 1000)")
    end

    # `x += n` and its relatives. A product is held near nought at once: a loop could otherwise
    # multiply it past 32 bits, where the console's numbers wrap and Ruby's grow. So is a sum
    # inside a loop given a name rather than a number: `a += a`, or `pt.x += pt2.x` with both
    # names holding one Point, doubles on every round.
    def change(loops)
      name = pick(WHOLE)
      operator = pick(%w[+= -= *=])
      write_change(loops, name, operator, small_whole(loops))
    end

    # A field of a Point changed or given a number.
    def field(loops)
      write_change(loops, "#{pick(POINTS)}.#{pick(%w[x y])}", pick(%w[+= -= =]), small_whole(loops))
    end

    # The line changing +target+ by +operator+ and +given+, held near nought after it where it
    # may double.
    def write_change(loops, target, operator, given)
      line("#{target} #{operator} #{given}")
      held = operator == "*=" || (operator != "=" && !loops.empty? && !given.match?(/\A-?\d+\z/))
      line("#{target} = #{target}.clamp(-1000, 1000)") if held
    end

    def block(depth, loops)
      @indent += 2
      rand(1..3).times { statement(depth, loops) }
      @indent -= 2
    end

    def if_statement(depth, loops, word)
      line("#{word} #{condition(0, loops)}")
      block(depth + 1, loops)
      if chance(0.5)
        line("else")
        block(depth + 1, loops)
      end
      line("end")
    end

    def case_state(depth, loops)
      line("case st")
      STATES.first(rand(1..2)).each do |state|
        line("when #{state.inspect}")
        block(depth + 1, loops)
      end
      line("else")
      block(depth + 1, loops)
      line("end")
    end

    def case_number(depth, loops)
      line("case #{pick(WHOLE)}")
      line("when ..0")
      block(depth + 1, loops)
      line("when 1..#{rand(1..20)}, #{rand(30..40)}")
      block(depth + 1, loops)
      line("else")
      block(depth + 1, loops)
      line("end")
    end

    def times_loop(depth, loops)
      name = "k#{depth}"
      count = pick([rand(0..4).to_s, "#{pick(WHOLE)}.clamp(0, 3)"])
      line(pick(["#{count}.times do |#{name}|", "(1..#{rand(1..3)}).each do |#{name}|"]))
      block(depth + 1, [*loops, [:block, name]])
      line("end")
    end

    # A `while` or `until` counted by its own number, its test sometimes reading the pass's Array
    # or writing a number as well. What it writes is on the left of `&&` and `||`, which the game
    # works out on every round, as Ruby does.
    # +reading+ makes it one whose test reads the Array, held to eight rounds.
    def while_loop(depth, loops, reading: false)
      name = "i#{depth}"
      limit = pick([rand(1..4).to_s, "#{pick(WHOLE)}.clamp(0, 3)"])
      read = "arr.#{pick(%w[max min])} + #{name} #{pick(%w[< <=])} #{rand(0..8)}"
      write = "(#{pick(WHOLE)} #{pick(%w[+= -=])} #{rand(1..2)}) #{pick(%w[> <])} #{pick(%w[-100000 100000])}"
      line("#{name} = 0")
      tests = ["while #{name} < 8 && #{read}", "until #{name} >= 8 || !(#{read})"]
      unless reading
        tests += ["while #{name} < #{limit}", "while #{write} && #{name} < #{limit}",
                  "until #{name} >= #{limit}", "until !(#{write}) || #{name} >= #{limit}"]
      end
      line(pick(tests))
      @indent += 2
      line("#{name} += 1")
      @indent -= 2
      block(depth + 1, [*loops, [:while, name]])
      line("end")
    end

    def forever_loop(depth, loops)
      name = "i#{depth}"
      line("#{name} = 0")
      line("loop do")
      @indent += 2
      line("#{name} += 1")
      line("break if #{name} > #{rand(1..3)}")
      @indent -= 2
      block(depth + 1, [*loops, [:while, name]])
      line("end")
    end

    # An `if` or a `case` whose answer is kept.
    def valued_test(loops)
      pick([
             -> { "(if #{condition(1, loops)} then #{whole(1, loops)} else #{whole(1, loops)} end)" },
             -> { "(case #{pick(WHOLE)} when ..0 then #{whole(1, loops)} when 1..5 then #{whole(1, loops)} else #{atom(loops)} end)" },
             -> { "(case st when :idle then #{whole(1, loops)} else #{whole(1, loops)} end)" }
           ]).call
    end

    # `next` out of the game block, as a line and inside one.
    def pass_next(loops)
      test = condition(1, loops)
      name = pick(WHOLE)
      line(pick(["next if #{test}", "#{test} and next", "#{name} += (#{test} ? (next) : #{rand(1..3)})",
                 "if (#{test}) && (next) then #{name} += 1 else #{name} += 10 end", "((#{test}) && (next)) || #{name} += 1",
                 "#{name} = [(#{test} ? (next) : #{rand(1..3)}), (#{pick(WHOLE)} += 1)].max",
                 "case #{name} when #{rand(0..3)}, ((#{test}) && next) then #{name} += 1 else #{name} += 2 end"]))
    end

    def jump(loops)
      word = pick(%w[break next])
      if chance(0.4)
        test = condition(1, loops)
        name = pick(WHOLE)
        line(pick(["#{name} += (#{test} ? (#{word}) : #{rand(1..3)})", "if (#{test}) && (#{word}) then #{name} += 1 else #{name} += 10 end",
                   "((#{test}) && (#{word})) || #{name} += 1"]))
        return line("#{name} = #{name}.clamp(-1000, 1000)")
      end
      test = condition(1, loops)
      line(pick(["#{word} if #{test}", "#{test} && #{word}", "#{test} and #{word}", "(#{test}) || #{word}", "(#{test}) or #{word}",
                 "if #{condition(1, loops)} && (#{test}) && #{word} then #{pick(WHOLE)} += 1 end"]))
    end

    # A local the walk knows, written on the right of `&&` or `||`, whose other side leaves it alone.
    def joined(loops)
      at = (@joined = (@joined || 0) + 1)
      wrote = "(jn#{at} = #{rand(1..9)}) #{pick(%w[> < ==])} #{rand(1..9)}"
      line("jn#{at} = #{rand(1..9)}")
      line(pick(["#{pick(WHOLE)} += 1 if #{condition(1, loops)} #{pick(%w[&& ||])} #{wrote}",
                 "#{condition(1, loops)} #{pick(%w[&& || and or])} jn#{at} = #{atom(loops)}",
                 "#{condition(1, loops)} #{pick(%w[&& or])} #{pick(WHOLE)} += #{rand(1..3)}"]))
      line("#{pick(WHOLE)} += jn#{at}")
    end

    # The names a loop open around the line gives it to read.
    def loop_names(loops) = loops.map(&:last)

    def small_whole(loops) = chance(0.5) ? rand(-3..5).to_s : atom(loops)

    # A number with no parts: a local, a field, a method's answer. +arrays+ where `arr` is made.
    def atom(loops, arrays: true)
      kept = arrays ? ["arr.#{pick(%w[max min])}"] : []
      pick([*WHOLE, *WHOLE, *loop_names(loops), "pt.x", "pt.y", "pt2.x", "holder.x", "mover.n", "pt.sum", *kept, rand(-4..9).to_s])
    end

    # A whole number, +depth+ deep in the expression. A +pure+ one changes nothing: the right side
    # of `&&` and `||` on a test the game makes is asked on every pass.
    def whole(depth, loops, pure: false)
      return atom(loops) if depth >= 2 || chance(0.3)

      one = -> { whole(depth + 1, loops, pure: pure) }
      case pure ? pick([0, 1, 2, 3, 4, 6, 7, 8, 9, 10]) : rand(0..15)
      when 0 then "(#{one.call} + #{one.call})"
      when 1 then "(#{one.call} - #{one.call})"
      when 2 then "(#{one.call} * #{rand(-2..3)})"
      when 3 then "(#{one.call} / #{pick([1, 2, 3, 4, -2, 5])})"
      when 4 then "(#{one.call} % #{pick([2, 3, 4, 8, -3])})"
      when 5 then "(#{pick(WHOLE)} += #{rand(1..3)})"
      when 6 then "[#{one.call}, #{one.call}].#{pick(%w[max min])}"
      when 7 then "#{atom(loops)}.clamp(#{pick(['-5, 5', '0, 9', '..4', '2..'])})"
      when 8 then "(#{condition(depth + 1, loops)} ? #{one.call} : #{one.call})"
      when 9 then "#{atom(loops)}.abs"
      when 10 then "(#{one.call} & #{pick([1, 3, 7, 15])})"
      when 11 then "(pt.#{pick(%w[x y])} += #{rand(1..3)})"
      when 12 then pick(["mover.add(#{one.call})", "mover.capped(#{one.call})", "mover.first_over(#{one.call})",
                         "mover.round_past(#{one.call}.clamp(0, 4))", "mover.first_n(self)", "mover.best",
                         "mover.made_point(self).#{pick(%w[x y])}"])
      when 13 then "(#{pick(%w[pt.x pt.y pt2.x pt.sum holder.x])} + mover.push(#{pick(POINTS)}))"
      when 14 then "(#{pick(%w[pt.x pt2.y pt.sum])} - holder.push)"
      else pure ? "mover.n" : "mover.#{pick(%w[n bump])}"
      end
    end

    def condition(depth, loops)
      pick([
             -> { "#{whole(depth + 1, loops, pure: true)} #{pick(%w[< <= > >= == !=])} #{whole(depth + 1, loops, pure: true)}" },
             -> { pick(%w[flag !flag]) },
             -> { "#{atom(loops)} #{pick(%w[< > <= >=])} #{pick(%w[1.5 -0.5 2.0])}" },
             -> { "st == #{pick(STATES).inspect}" },
             -> { "#{atom(loops)}.#{pick(%w[zero? positive? negative? even? odd?])}" },
             -> { "#{atom(loops)}.between?(#{rand(-2..2)}, #{rand(3..8)})" },
             -> { depth.zero? ? "(#{condition(1, loops)} && #{condition(1, loops)})" : "flag" },
             -> { depth.zero? ? "(#{condition(1, loops)} || #{condition(1, loops)})" : "!flag" }
           ]).call
    end
  end
end
