# frozen_string_literal: true

# The Structs and parts of test/all/vblank/dsl/test_plain_ruby_answers.rb, brought in by
# `require_relative`, so their methods are read as game code. Each is named for the
# answers suite, apart from the other test files' Structs.

require "delegate"
require "forwardable"

# A record that keeps the number it was made with.
AnswerFixed = Data.define(:x)

# A point: where it is and how fast it falls.
AnswerPoint = Struct.new(:x, :y, :vy)

# A drawn thing that answers a name through method_missing.
AnswerGhost = Struct.new(:x, :y) do
  drawn_as :square

  def method_missing(name, *) = name == :ghost ? x : super

  def respond_to_missing?(name, include_private = false) = name == :ghost || super
end

# A square drawn as a sprite, whose number in a draw order a method with a test in it works out.
AnswerDrawn = Struct.new(:x, :y, :near) do
  drawn_as :square

  def nearness
    return 0 if near < 2

    near * 10
  end

  def advance = self.near += 1

  private def secret = near

  # A number of 0 is what an empty place reads, so this is wrong for anything but a thing.
  def row_of_a_thing
    raise "asked of an empty place" if near == 0

    y
  end

  def row
    raise "too near" if near < 0

    y
  end

  def tripled
    total = 0
    4.times { total += near }
    total -= near
    total
  end
end

# A point ordered by its y, the smallest first.
AnswerLow = Struct.new(:x, :y) do
  include Comparable
  def <=>(other) = y <=> other.y
end

# A point ordered by its y, the biggest first, by turning the answer round.
AnswerHigh = Struct.new(:x, :y) do
  include Comparable
  def <=>(other) = -(y <=> other.y)
end

# A point whose order counts how often it was asked.
AnswerCounted = Struct.new(:x, :y, :n) do
  include Comparable

  def <=>(other)
    self.n += 1
    y <=> other.y
  end
end

# A point ordered by its y and then its x, one `<=>` of two Arrays.
AnswerTied = Struct.new(:x, :y) do
  include Comparable
  def <=>(other) = [y, x] <=> [other.y, other.x]
end

# A point ordered by the sum of its fields, an order that is not one field after another.
AnswerSummed = Struct.new(:x, :y) do
  include Comparable
  def <=>(other) = (x + y) <=> (other.x + other.y)
end

# Comparable with no `<=>` of its own.
AnswerUnordered = Struct.new(:x, :y) do
  include Comparable
end

# A point with no methods of its own.
AnswerPlain = Struct.new(:x, :y)

# A mover whose step asks a method of its own.
AnswerMover = Struct.new(:x, :y) do
  def step = self.x += speed
  def speed = x > 5 ? 3 : 1
end

# A card with a field called index.
AnswerCard = Struct.new(:x, :y, :index)

# A box whose members share their names with what a thing of an Array answers (left), with
# what a walk hands its block (move) and with `pool`'s own words (capacity, rate).
AnswerBox = Struct.new(:left, :move, :capacity, :rate)

# Setup draws a number from a method, the block naming it short.
class AnswerShortDraw
  def self.show(game) = [3].each { game.draw_number _1, 0, 0, :white }

  def initialize(game) = [3].each { game.draw_number _1, 0, 8, :white }
end

# A thing with a number in a field, which a test or a search above the loop can ask of.
AnswerShortItem = Struct.new(:n)

# A point that cannot change: a new one is made with `with`.
AnswerFixedPoint = Data.define(:x, :y)

# A lamp game code switches, with no game_variables line.
class AnswerLamp
  def initialize
    @lit = 0
  end

  def switch = @lit = 1 - @lit

  attr_reader :lit
end

# The same lamp switched by a routine it makes, as a part of a game does.
class AnswerRoutineLamp
  def initialize(build)
    @lit = 0
    build.func(:switch_answer_lamp) { @lit = 1 - @lit }
  end

  attr_reader :lit
end

# A count game code reads in one method before another changes it, and a size changed only while
# building.
class AnswerTicker
  def initialize
    @ticks = 0
    @size = 3
  end

  def grow! = @size += 1
  def shown = @ticks * 10
  def tick = @ticks += 1

  def reset = @ticks = 0

  attr_reader :size
end

# A flag game code tests before it changes it.
class AnswerDoor
  def initialize
    @open = false
  end

  def seen = @open ? 1 : 0
  def open? = @open
  def toggle = @open = !@open
end

# A flag a routine tests around game code and then toggles.
class AnswerRoutineDoor
  def initialize(build)
    @open = false
    @seen = 0
    build.func(:answer_door_tick) do
      @seen += 1 if @open
      @open = !@open
    end
  end

  attr_reader :seen
end

# A Hash of numbers game code counts up at keys known while building, with no game_variables line.
class AnswerTally
  SIDES = %i[left right].freeze

  def initialize
    @counters = SIDES.to_h { |side| [side, 0] }
  end

  def count = SIDES.each { |side| @counters[side] += 1 }
  def left = @counters[:left]
end

# An object that keeps a number it is given in a field of its own.
class AnswerCarrier
  attr_accessor :x

  def initialize(x)
    @x = x
  end
end

# An Array of numbers game code counts up at an index it works out, with no game_variables line.
class AnswerSlots
  def initialize
    @counts = [0, 0, 0]
  end

  def bump(at) = @counts[at] += 1
  def first = @counts[0]
end

# An Array of numbers the class names and hands out through its reader, which another part
# changes at an index the game works out.
class AnswerNamedTallies
  game_variables :counts
  attr_reader :counts

  def initialize
    @counts = [0, 0, 0]
  end
end

# The same, with no `game_variables` line.
class AnswerTallies
  attr_reader :counts

  def initialize
    @counts = [0, 0, 0]
  end
end

# A part changing another part's Array through its reader.
class AnswerTallyKeeper
  def initialize(tallies)
    @tallies = tallies
  end

  def bump(at) = @tallies.counts[at] += 1
  def first = @tallies.counts[0]
end

# A method named as a reader that hands out a copy: a change to the copy leaves the Array alone.
class AnswerCopiedTallies
  def initialize(start)
    @counts = [start, start, start]
  end

  def counts = @counts.dup
  def first = @counts[0]
end

# An Array handed in, which two parts can share.
class AnswerSharedTallies
  attr_reader :counts

  def initialize(given)
    @counts = given
  end

  def bump(at) = @counts[at] += 1
  def at(index) = @counts[index]
end

# A named Array read through a reader called `counts`, like AnswerTallies's, only at indexes known
# while building: its slots stay a variable each, whatever another class's `counts` is read at.
class AnswerNamedSizes
  game_variables :counts
  attr_reader :counts

  def initialize
    @counts = [3, 4]
  end
end

# An Array of numbers read through its reader only at indexes known while building.
class AnswerMarks
  game_variables :marks
  attr_reader :marks

  def initialize
    @marks = [0, 0]
  end
end

# An Array of numbers with no `game_variables` line, changed through its reader at known indexes.
class AnswerScores
  attr_reader :scores

  def initialize
    @scores = [5, 0]
  end
end

# A number changed from outside, through its writer.
class AnswerDial
  attr_accessor :level

  def initialize
    @level = 2
  end
end

# One number given another's, then the other counted up: each keeps a number of its own.
class AnswerPair
  def initialize
    @a = 0
    @b = 0
  end

  def step
    @a = @b
    @b += 1
  end

  attr_reader :a, :b
end

# A count set back to nothing under a test the game makes, then counted up.
class AnswerReset
  def initialize
    @n = 5
  end

  def step(reset)
    @n = 0 if reset
    @n += 1
  end

  attr_reader :n
end

# A count set back outright by one method, which nothing calls, and counted up by another.
class AnswerSetter
  def initialize
    @n = 5
  end

  def reset = @n = 0
  def step = @n += 1

  attr_reader :n
end

# A number a method of its own sets back outright, which the source does not mark.
class AnswerResetOutright
  def initialize
    @n = 7
  end

  def reset = @n = 0

  attr_reader :n
end

# Lives that start as nothing, given a number by one method and counted down by another.
class AnswerLives
  def initialize
    @lives = nil
  end

  def start = @lives = 3
  def lose = @lives -= 1

  attr_reader :lives
end

# A counter made inside game code: Ruby makes a new one each time that line runs.
class AnswerCounter
  def initialize
    @n = 0
  end

  def bump = @n += 1

  attr_reader :n
end

# An object whose `initialize` makes an Array of points of its own and fills it.
class AnswerFilled
  def initialize
    @points = Array.new(capacity: 4)
    2.times { |i| @points << AnswerPoint.new(i + 1, 0, 0) }
  end

  def count = @points.size

  WEIGHTS = [3, 4].freeze

  # A local summed over a Ruby Array, in a method game code calls: Ruby's own sum, while building.
  def weight
    sum = 0
    WEIGHTS.each { |each_weight| sum += each_weight }
    sum
  end

  # A local summed over a walk, in a method game code calls.
  def total_x
    sum = 0
    @points.each { |point| sum += point.x }
    sum
  end

  attr_reader :points

  # The same sum, walking what the build cannot read before the walk: the Array through its
  # reader, through a local, by a lambda handed with `&`, and through a helper that yields.
  def total_x_by_reader
    sum = 0
    points.each { |point| sum += point.x }
    sum
  end

  def total_x_by_local
    walked = @points
    sum = 0
    walked.each { |point| sum += point.x }
    sum
  end

  def total_x_by_lambda
    sum = 0
    add = ->(point) { sum += point.x }
    @points.each(&add)
    sum
  end

  def total_x_by_helper
    sum = 0
    each_point { |point| sum += point.x }
    sum
  end

  def each_point(&) = @points.each(&)
end

# A spot whose number never changes after it is made.
class AnswerSpot
  def initialize(x)
    @x = x
  end

  def left = @x - 1
end

# A counter that starts at 50, kept in the same instance variable as an AnswerCounter elsewhere.
class AnswerTallCounter
  def initialize
    @n = 50
  end

  def bump = @n += 1
end

# Keeps a counter with `||=` as it is made; nothing of its own changes.
class AnswerKeeper
  def initialize
    @inner ||= AnswerCounter.new
  end

  def bump = @inner.bump
end

# Makes its counter the first time it is asked; nothing of its own changes.
class AnswerLazyKeeper
  def initialize(x)
    @x = x
  end

  def counter = @counter ||= AnswerCounter.new
end

# Makes counters from class methods: one at once, or one a few calls down.
module AnswerCounters
  def self.make = AnswerCounter.new
  def self.make_deep = handed(make)
  def self.handed(counter) = counter
end

# Hands out counters from methods of its own: a new one, the one it was given, or none at all
# after making one it keeps nowhere.
class AnswerCounterShop
  def initialize(shared) = @shared = shared
  def fresh = AnswerCounters.make_deep
  def shared = @shared

  def lost
    AnswerCounters.make
    nil
  end
end

# Numbers queued in a plain Ruby Array, added to by whoever loads it.
class AnswerQueue
  def initialize = @cells = []

  def add(cells)
    @cells.concat(cells)
    cells.size
  end

  def size = @cells.size
end

# Loads an AnswerQueue from class methods: handing back how many went in, or nil.
module AnswerQueueing
  def self.load_two(queue) = queue.add([3, 4])

  def self.load_lost(queue)
    queue.add([5])
    nil
  end
end

# Counts the screens that name a routine of their own, each named from the count so far.
class AnswerDrains
  def initialize = @drains = 0

  def declare
    @drains += 1
    :"answer_drain#{@drains}"
  end

  attr_reader :drains
end

# A screen that takes its routine's name from an AnswerDrains as it is made.
class AnswerDrainedScreen
  def initialize(drains) = @routine = drains.declare
  attr_reader :routine

  # Makes a screen and keeps nothing, so `||=` runs this again on every pass.
  def self.lost(drains)
    new(drains)
    nil
  end
end

# A screen that counts itself in a field of an AnswerPoint as it is made, naming its routine
# from the count.
class AnswerPointCountedScreen
  def initialize(point)
    point.x += 1
    @routine = :"answer_drain#{point.x}"
  end

  attr_reader :routine
end

# Blocks to run on each pass, kept in a plain Ruby Array.
class AnswerHooks
  def initialize
    @asked = []
  end

  def after(&asked)
    @asked << asked
  end

  def run = @asked.each(&:call)
end

# Hands an AnswerHooks a block that counts, as it is made.
class AnswerHooked
  def initialize(hooks)
    @n = 0
    hooks.after { @n += 1 }
  end

  attr_reader :n
end

# A fraction counted up, and asked for its whole part with a verb a game's number does not answer.
class AnswerFraction
  def initialize
    @x = 0.0
  end

  def step = @x += 0.5
  def whole = @x.floor
end

# Counts the parts made with it, in plain Ruby: a part made once while setting up is counted once.
class AnswerMadeCount
  def initialize
    @made = 0
  end

  def note = @made += 1

  attr_reader :made
end

# A part that counts itself made, and counts its hits as the game plays.
class AnswerNamed
  def initialize(made)
    made.note
    @id = made.made
    @hits = 0
  end

  def hit = @hits += 1

  attr_reader :id, :hits
end

# A door a method of its own opens outright, asked through a reader or for a number.
class AnswerLatch
  def initialize
    @open = false
  end

  def open! = @open = true
  def open? = @open
  def seen = @open ? 1 : 0
end

# A once-guard asked through a reader: the first step declares a routine, and every step calls it.
class AnswerPlanner
  def initialize(build)
    @build = build
    @planned = false
    @steps = 0
  end

  def planned? = @planned

  def step
    plan unless planned?
    @build.call(:answer_planner_count)
  end

  def plan
    @planned = true
    @build.func(:answer_planner_count) { @steps += 1 }
  end

  attr_reader :steps
end

# A planner followed while the game is built: the cells it has filled, and how many, which its
# own methods change.
class AnswerTileBuffer
  def initialize
    @cells = Array.new(4, 0)
    @filled = 0
  end

  def place(at, tile)
    @cells[at] = tile
    @filled += 1
  end

  attr_reader :filled
end

# A once-guard on an instance variable read directly, set first thing in the method it guards:
# the first step plans with a buffer it makes and declares a routine, and every step calls it.
# Ruby runs #plan once, so it makes one buffer.
class AnswerOncePlanner
  def initialize(build)
    @build = build
    @steps = 0
  end

  def step
    plan unless @planned
    @build.call(:answer_once_count)
  end

  def plan
    @planned = true
    buffer = AnswerTileBuffer.new
    buffer.place(1, 5)
    buffer.place(2, 7)
    filled = buffer.filled
    @build.func(:answer_once_count) { @steps += filled }
    buffer
  end

  attr_reader :steps
end

# The same planner keeping what #plan gives with `||=`: Ruby runs #plan once, and keeps the buffer.
class AnswerKeptOncePlanner < AnswerOncePlanner
  def step
    @plan ||= plan
    @build.call(:answer_once_count)
  end
end

# An object whose initialize pushes into Arrays it is handed, not its own.
class AnswerHanded
  def initialize(notes, points, x)
    notes << x
    points << AnswerPoint.new(x, 0, 0)
  end
end

# A part's Array made with room for things, which its class body puts nothing into: what goes in
# comes from a reopened class, a subclass, a module, or game code outside the class.
class AnswerFlock
  attr_reader :dots

  def initialize
    @dots = Array.new(capacity: 4)
  end

  def total_x = @dots.sum(&:x)
end

# The same class reopened, putting things into the Array.
class AnswerFlock
  def add(x) = @dots << AnswerPoint.new(x, 0, 0)
end

# A subclass putting things into its parent's Array.
class AnswerBigFlock < AnswerFlock
  def add_big(x) = @dots << AnswerPoint.new(x * 10, 0, 0)
end

# A module putting things into the Array of whatever includes it.
module AnswerFlocking
  def add_dot(x) = @dots << AnswerPoint.new(x, 1, 0)
end

# A class whose Array only the module fills.
class AnswerMixedFlock
  include AnswerFlocking
  attr_reader :dots

  def initialize
    @dots = Array.new(capacity: 4)
  end
end

# A part's Array of numbers, made with room and empty, which a method of its own class fills.
class AnswerNumbers
  def initialize
    @numbers = Array.new(capacity: 4)
  end

  def add(number) = @numbers << number
  def count = @numbers.size
  def total = @numbers.sum
end

# The same Array, handed whatever its caller made: the class shows no Struct, so it keeps numbers.
class AnswerHandedItems
  def initialize
    @items = Array.new(capacity: 4)
  end

  def add(item) = @items << item
  def count = @items.size
end

# Names noted while it is set up, never changed as the game plays, and asked about in game code.
class AnswerNoted
  AIMS = %i[move_to].freeze

  def initialize(scripts)
    @n = 0
    @used = []
    scripts.each { |names| @used |= names }
  end

  def reach = @n += (@used.intersect?(AIMS) ? 1 : 10)

  attr_reader :n
end

# Names a game method switches one of on every pass.
class AnswerSwitchedNames
  def initialize
    @n = 0
    @states = %i[shut shut]
  end

  def flip
    if @states[0] == :shut
      @states[0] = :open
    else
      @states[0] = :shut
    end
    @n += 1 if @states[0] == :open
    @n
  end

  attr_reader :n
end

# Names a game method adds to with `|=` on every pass.
class AnswerGrownNames
  def initialize
    @n = 0
    @used = %i[walk]
    @used |= %i[wait]
  end

  def grow
    @used |= %i[run]
    @n += @used.length
  end

  attr_reader :n
end

# The same names named with `game_variables`, so the game keeps them and sees each switch.
class AnswerNamedSwitchedNames
  game_variables :states

  def initialize
    @n = 0
    @states = %i[shut shut]
  end

  def flip
    if @states[0] == :shut
      @states[0] = :open
    else
      @states[0] = :shut
    end
    @n += 1 if @states[0] == :open
    @n
  end

  attr_reader :n
end

# A cursor game code moves on, whose selection other parts are handed. It is named, so it is a
# game variable from its first number and a part is handed the variable itself.
class AnswerCursor
  game_variables :selection

  def initialize = @selection = 3
  def step = @selection += 1

  attr_reader :selection
end

# Handed the cursor's selection as it is made, then given a number of its own in game code. In
# Ruby the holder keeps its own number, and the cursor's selection stays as it was.
class AnswerSelectionHolder
  def initialize(cursor) = @held = cursor.selection
  def keep = @held = 5
  def bump = @held += 10

  attr_reader :held
end

# A local a `var` line makes, handed to two instance variables as it is made; game code gives one
# a number of its own. In Ruby the other still holds the local's number.
class AnswerLocalHolder
  def initialize(build)
    kept = build.var(:answer_kept, 3)
    @held = kept
    @shown = kept
  end

  def keep = @held = 7

  attr_reader :held, :shown
end

# A hero whose own `[]=` counts each write.
AnswerHits = Struct.new(:hp, :hits) do
  def []=(_key, value)
    self.hits += 1
    self.hp = value
  end
end

# A hero whose own `hp=` keeps a hundred times what it is given, which Ruby's `[]=` never runs.
AnswerScaled = Struct.new(:hp, :x) do
  def hp=(value)
    self.x = value * 100
  end
end

# Makes its own sprite the first time it is shown, on a line every ship runs.
class AnswerShownShip
  def initialize(game) = (@game, @pic = game, nil)

  def show_at(left)
    @pic = @game.sprite :dot, at: [left, 9] unless @pic
    @pic.x += 1
  end

  def across = @pic.x
end

# A part of the game whose method rolls into a number the game block keeps.
class AnswerRoller
  def initialize(game) = @game = game

  def heal = @game.roll(:hearts, 9..9)
end

# An object whose initialize counts a number in a repeat and reads it into another.
class AnswerStartStar
  def initialize(build)
    @x = 0
    build.repeat(5) { @x += 8 }
    @next_x = @x + 1
  end

  def seen = @next_x
end

# A scene that rolls as it is made, above the loop.
class AnswerStartRoller < VBlank::Scene
  def initialize = roll(:hearts, 9..9)

  def update = nil
end

# Methods that give back what another gave, and one that takes an answer apart as its last line.
class AnswerPassesOn
  def initialize = @cells = [7, 8, 9]

  def spot(at)
    return @cells if at.odd?

    @cells
  end

  def where(at) = spot(at)

  def place(at)
    return [at, at + 1] if at > 1

    [at + 2, at + 3]
  end

  def at(number) = place(number)

  def three(number)
    return [number, number + 1, number + 2] if number.odd?

    [number + 3, number + 4, number + 5]
  end

  def first_two(number)
    left, right = three(number)
  end

  def none_or(number)
    return nil if number.even?

    [number, number + 1]
  end

  # A way out at each depth: inside two loops and a test, inside a block of its own, and last.
  def deep(number)
    2.times do |row|
      3.times do |column|
        return row, column if (row * 3) + column == number
      end
    end
    [1, 2].each { |step| return [step, number] if number > 7 + step }
    [9, number]
  end

  def turn(left, right)
    return [right, left] if left > right

    [left + 1, right]
  end

  def short(number)
    return [number] if (number % 3).zero?

    [number, number + 1]
  end

  def hit(number)
    return nil unless number.odd?

    [number, number + 1]
  end

  def bare(number)
    return unless number.odd?

    [number / 2.0, number * 1.5]
  end

  def half(number)
    return 0, 0 if number.zero?

    [number / 2.0, number * 1.5]
  end
end

# A board whose methods give two values back.
class AnswerPairs
  def initialize = @cells = [10, 11, 12, 13]

  def place(at) = return at, @cells[at]

  def swapped(at) = return @cells[at], at

  def nothing_or(at) = return nil, at

  def through(at) = place(at)

  def given(at) = yield(at)

  # Leaves this method from inside the block of one of its own.
  def from_block(at)
    given(at) { |found| return found, found + 20 }
    nil
  end

  def guarded(at)
    return 0, 0 if at > 2
    [at, @cells[at]]
  end

  def guarded_nil(at)
    return [nil, at] if at > 2
    [at, nil]
  end

  def named(at)
    return [:red, at] if at > 2
    [:blue, @cells[at]]
  end

  def three_kinds(at)
    return [:red, 1.5, at] if at > 2
    [:blue, 2.5, at]
  end

  def sized(at)
    return nil if at.zero?
    return [at] if at > 2
    return at if at == 1
    [at, at]
  end

  def held(at) = guarded(at)

  def sides(at)
    if at > 1
      return at, 1 if at > 2
      [at, 2]
    else
      [at, 3]
    end
  end

  def first_over(least)
    @cells.each_with_index { |value, at| return at, value if value > least }
    return 0, 0
  end
end

# A place given a number that may be nil and also `false`, in both orders, as an answer, a field and
# an argument.
class AnswerNilNumberFalse
  attr_reader :field, :sum

  def initialize
    @passes = 0
    @held = 3
    @field = 0
    @sum = 0
  end

  def pass
    @passes += 1
    @held = @passes % 4 == 1 ? nil : @passes
  end

  def open? = @passes % 3 != 0
  def number_first = open? ? @held : false
  def false_first = open? ? false : @held
  def and_answer = open? && @held

  def early_answer
    return false if open?

    @held
  end

  def keep_number_first
    @field = @held
    @field = false if open?
  end

  def keep_false_first
    @field = false
    @field = @held if open?
  end

  # Each question tells the three apart in its own way, and leaves its answer in a digit.
  def ask(given)
    answer = 0
    answer += 1 if given
    answer += 10 if given.nil?
    answer += 100 if given == false
    answer += 1_000 unless given
    @sum = answer + ((given || 5) * 10_000)
  end
end

# A part whose method calls itself on itself.
class AnswerStepper
  def initialize(step) = @step = step

  def climb(n)
    return @step if n <= 0

    climb(n - 1) + @step
  end
end

# A Struct walked in an Array, whose method calls itself.
AnswerWalker = Struct.new(:size) do
  def weight(n)
    return size if n <= 0

    weight(n - 1) + size + n
  end
end

# A link of a chain, whose method calls itself on the next link.
AnswerLink = Struct.new(:value, :after) do
  def sum(link)
    return 0 if link.nil?

    link.value + sum(link.after)
  end
end

# A count that a method of its own adds to by calling itself, and that answers what it reached.
class AnswerDownTally
  attr_reader :total

  def initialize(total) = @total = total

  def down(n)
    return if n <= 0

    @total += n
    down(n - 1)
  end
end

# A place that holds one point.
AnswerBag = Struct.new(:held)

# Two methods that call themselves, one walked inside the other's walk: `pick` is a routine for a
# setup point handed to it and another for a passed one.
class AnswerWalked
  def initialize = @spot = AnswerPoint.new(2, 3, 0)

  def start(n) = pick(n, 1, 1, AnswerPoint.new(n, 1, 0)) % 9001

  def spread(n, mark, one, other)
    return 7 if n <= 0

    [1, 2].sum { spread(n - 2, 1, one, one) } % 997
  end

  def pick(n, low, depth, held)
    return 7 if n <= 0

    pick(n - 1, 0, 1, held)
    spread(n, depth, @spot, held)
    [pick(n - 2, low, n, @spot), low].min % 997
  end
end

# A thing whose place a frame block moves on.
class AnswerFrameMover
  attr_reader :at

  def initialize = @at = 1
  def move = @at += 1
end

# A ship whose x a frame block moves, and whose lives and speed the setting up sets.
AnswerFrameShip = Struct.new(:x, :lives)

# A thing whose frame block ticks one field, and whose setting up starts another.
class AnswerFrameClock
  attr_reader :ticks, :running, :lives
  attr_writer :ticks

  def initialize
    @ticks = 0
    @running = false
    @lives = 3
  end

  def tick = @ticks += 1

  def reset = @ticks = 0

  def put(ticks) = @ticks = ticks

  def start = @running = true
end

# A sign that keeps a font's name, and gives it or one of a list's.
AnswerSign = Struct.new(:font) do
  def pick(faces, n) = n > 2 ? font : faces[n % 2]
end

# Things a game hands to `overlaps?`, each giving its edges its own way. Each is 8 by 8, and
# `move` puts it at the left of the screen or 40 pixels along.
class AnswerEdgeByDef
  def initialize = @x = 0
  def move(to) = @x = to
  def left = @x
  def right = @x + 8
  def top = 0
  def bottom = 8
end

class AnswerEdgeByReader
  attr_reader :left, :right, :top, :bottom

  def initialize
    @left = @top = 0
    @right = @bottom = 8
  end

  def move(to)
    @left = to
    @right = to + 8
  end
end

AnswerEdgeByMember = Struct.new(:left, :right, :top, :bottom) do
  def move(to)
    self.left = to
    self.right = to + 8
  end
end

class AnswerEdgeByChoice
  def initialize = @far = 0
  def move(to) = @far = to > 0 ? 1 : 0
  def left = @far == 1 ? 40 : 0
  def right = @far == 1 ? 48 : 8
  def top = 0
  def bottom = 8
end

class AnswerEdgeByArray
  def initialize
    @xs = [0, 40]
    @at = 0
  end

  def move(to) = @at = to > 0 ? 1 : 0
  def left = @xs[@at]
  def right = @xs[@at] + 8
  def top = 0
  def bottom = 8
end

# A thing whose edges no method of its class is written for.
class AnswerEdgeByMissing
  def initialize = @x = 0
  def move(to) = @x = to
  def method_missing(name, *) = %i[left right top bottom].include?(name) ? @x : super
  def respond_to_missing?(name, include_private = false) = %i[left right top bottom].include?(name) || super
end

# Wrappers that hand a sprite's edges on with no `def` of their own.
class AnswerHandedForward
  extend Forwardable

  def_delegators :@sprite, :left, :right, :top, :bottom

  def initialize(sprite) = @sprite = sprite
end

class AnswerHandedSimple < SimpleDelegator
end

class AnswerHandedMissing
  EDGES = %i[left right top bottom].freeze

  def initialize(sprite) = @sprite = sprite

  def method_missing(name, *)
    case name
    when :left then @sprite.left
    when :right then @sprite.right
    when :top then @sprite.top
    when :bottom then @sprite.bottom
    else super
    end
  end

  def respond_to_missing?(name, include_private = false) = EDGES.include?(name) || super
end

# Edges handed on from an object that keeps them as numbers, which a delegator cannot give as the
# game plays.
class AnswerNumberForward
  extend Forwardable

  def_delegators :@pos, :left, :right, :top, :bottom

  def initialize = @pos = AnswerEdgeByDef.new
  def move(to) = @pos.move(to)
end

class AnswerNumberSimple < SimpleDelegator
  def initialize = super(AnswerEdgeByDef.new)
  def move(to) = __getobj__.move(to)
end

# Its methods are made from blocks, which no Ractor can run: a test that builds with it is played
# on the main one.
class AnswerNumberClass < DelegateClass(AnswerEdgeByDef)
  def initialize = super(AnswerEdgeByDef.new)
  def move(to) = __getobj__.move(to)
end

class AnswerEdgeBySplit
  def initialize = @words = "0 8"
  def left = @words.split.first.to_i
  def right = @words.split.last.to_i
  def top = 0
  def bottom = 8
end

# Numbers written through objects and places that methods give, each method noting when it ran.
class AnswerSpots
  attr_reader :total

  def initialize
    @spots = [AnswerPoint.new(2, 1, 0), AnswerPoint.new(4, 0, 0)]
    @places = [3, 1, 4, 1, 5]
    @log = 0
    @last = 0
    @total = 0
  end

  def spot(at)
    @log = ((@log * 3) + at) % 997
    @spots[at]
  end

  def number(given)
    @log = ((@log * 5) + given) % 997
    given
  end

  def step(seed)
    @log = seed
    spot(0).x, spot(1).y = number(2), number(seed)
    @total += @log
    @places[number(1)], @last = number(3), number(4)
    @total = (@total + @log + @last + @places[1] + @spots[0].x + @spots[1].y) % 1009
  end
end

# A method that hands its block on to another, whether it was given one or not.
class AnswerRelay
  def outer(x, &blk) = inner(x, &blk)
  def unnamed(x, &) = inner(x, &)
  def inner(x) = block_given? ? yield(x) : 40
end

# Objects that a scene keeps, whose `initialize` makes a Struct, a Set and an Array: what
# `start_over` puts back.
class AnswerPointKeeper
  attr_reader :point

  def initialize = @point = AnswerPoint.new(12, 3, 0)
end

class AnswerSetKeeper
  attr_accessor :hits
  attr_reader :lucky

  def initialize
    @lucky = Set.new([2, 5])
    @also = Set[1, :two]
    @hits = 4
  end
end

class AnswerNestKeeper
  attr_reader :keeper, :items

  def initialize(start)
    @keeper = AnswerPointKeeper.new
    @keeper.point.y = start
    @items = [start, start * 2]
  end

  # Made the first time a pass asks.
  def spare = (@spare ||= AnswerPointKeeper.new)
end

# Fills its Array of shots in a loop that a test of its size ends.
class AnswerMagazine
  attr_reader :shots

  def initialize = @shots = []

  def full? = @shots.size == 4

  def refill
    @shots.clear
    loop do
      @shots << AnswerPlain.new(@shots.size, 1)
      break if full?
    end
  end

  # Takes the last shot out and puts another in, by a loop that a `return` leaves.
  def fill_last_place
    @shots.pop
    loop do
      return @shots.size if full?

      @shots << AnswerPlain.new(9, 1)
    end
  end
end

# Keeps an object it is handed.
class AnswerHolder
  attr_reader :held

  def initialize(held) = @held = held
end

# A model a game picks by number: a record, with a method of its own.
AnswerModel = Data.define(:speed, :size) do
  def reach = speed + size
end

# The same as a Struct, which setup freezes, and as one it does not.
AnswerFrame = Struct.new(:x, :y) do
  def reach = x + y
end
AnswerLooseFrame = Struct.new(:x, :y) do
  def reach = x + y
end

# What keeps one of them in a field.
class AnswerHoldsItem
  attr_accessor :item

  def initialize(item)
    @item = item
  end
end

# An object whose `x` the console counts while the game is set up, for a later line to use.
class AnswerCountedField
  attr_accessor :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    game.repeat(5) { @x += 8 }
  end

  def put = @x = 20
  def label = "at #{@x}"
end

# The same, counted in Ruby: what the refusal of a later use says to write.
class AnswerCountedFieldByTimes
  attr_accessor :x, :y

  def initialize(_game)
    @x = 1
    @y = 0
    5.times { @x += 8 }
  end

  def put = @x = 20
  def label = "at #{@x}"
end

# An object that adds to a number right after the console counts it.
class AnswerAddsAfterCount
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    game.repeat(5) { @x += 8 }
    @x += 2
  end
end

# The same as its refusal says to write it.
class AnswerAddsAfterCountMended
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    5.times { @x += 8 }
    @x += 2
  end
end

# An object that works a second number out from the counted one.
class AnswerCopiesAfterCount
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    game.repeat(5) { @x += 8 }
    @y = @x + 2
  end
end

# The same as its refusal says to write it.
class AnswerCopiesAfterCountMended
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    5.times { @x += 8 }
    @y = @x + 2
  end
end

# An object that sets the counted number again.
class AnswerSetsAfterCount
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    game.repeat(5) { @x += 8 }
    @x = 20
  end
end

# The same as its refusal says to write it.
class AnswerSetsAfterCountMended
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    5.times { @x += 8 }
    @x = 20
  end
end

# An object that tests the counted number.
class AnswerTestsAfterCount
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    game.repeat(5) { @x += 8 }
    @x = 60 if @x > 30
  end
end

# The same as its refusal says to write it.
class AnswerTestsAfterCountMended
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    5.times { @x += 8 }
    @x = 60 if @x > 30
  end
end

# An object that counts and adds in a method setup calls.
class AnswerSpreads
  attr_reader :x

  def initialize = @x = 1

  def spread(game)
    game.repeat(5) { @x += 8 }
    @x += 2
  end
end

# The same as its refusal says to write it.
class AnswerSpreadsMended
  attr_reader :x

  def initialize = @x = 1

  def spread(game)
    5.times { @x += 8 }
    @x += 2
  end
end

# A scene that adds to a number right after the console counts it.
class AnswerCountingScene < VBlank::Scene
  attr_reader :x

  def initialize
    @x = 1
    repeat(5) { @x += 8 }
    @x += 2
  end

  def update = nil
end

# The same as its refusal says to write it.
class AnswerCountingSceneMended < VBlank::Scene
  attr_reader :x

  def initialize
    @x = 1
    5.times { @x += 8 }
    @x += 2
  end

  def update = nil
end

# An object whose number a routine counts, which only the console runs, and then adds to.
class AnswerAddsAfterCalls
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    game.func(:bump) { @x += 8 }
    game.repeat(5) { game.call(:bump) }
    @x += 2
  end
end

# The same, which works a second number out.
class AnswerCopiesAfterCalls
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    game.func(:bump) { @x += 8 }
    game.repeat(5) { game.call(:bump) }
    @y = @x + 2
  end
end

# The same, which sets the number again.
class AnswerSetsAfterCalls
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    game.func(:bump) { @x += 8 }
    game.repeat(5) { game.call(:bump) }
    @x = 20
  end
end

# The same, which tests the number.
class AnswerTestsAfterCalls
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 0
    game.func(:bump) { @x += 8 }
    game.repeat(5) { game.call(:bump) }
    @x = 60 if @x > 30
  end
end

# An object that the console gives a number the build knows, which a later line of setup uses.
class AnswerGivenKnown
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    game.repeat(5) { @x = 3 }
    @y = @x + 2
  end
end

# An object that freezes itself after the console counts its number.
class AnswerFrozenAfterCount
  attr_reader :x

  def initialize(game)
    @x = 1
    game.repeat(5) { @x += 8 }
    freeze
  end
end

# An object that the console counts twice, with no use of the number between.
class AnswerCountedTwice
  attr_reader :x

  def initialize(game)
    @x = 1
    game.repeat(5) { @x += 8 }
    game.repeat(2) { @x += 1 }
  end
end

# An object that the console sets a flag of, which a later line of setup tests.
class AnswerLitByConsole
  attr_reader :x

  def initialize(game)
    @lit = false
    game.repeat(1) { @lit = true }
    @x = @lit ? 5 : 9
  end
end

# The same, which adds the counted number to one the object already has.
class AnswerAddsOwnAfterCalls
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 5
    game.func(:bump) { @x += 8 }
    game.repeat(5) { game.call(:bump) }
    @y = @y + @x
  end
end

# The same as its refusal says to write it.
class AnswerAddsOwnAfterCallsMended
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    @y = 5
    5.times { @x += 8 }
    @y = @y + @x
  end
end

# An object whose number only a routine counts, for a line of the game block to use.
class AnswerCountedByRoutine
  attr_reader :x

  def initialize(game)
    @x = 1
    game.func(:bump) { @x += 8 }
    game.repeat(5) { game.call(:bump) }
  end
end

# An object that freezes itself after a count that waits, which only the console can do.
class AnswerFrozenAfterWaits
  attr_reader :x

  def initialize(game)
    @x = 1
    game.repeat(5) { @x += 8; game.wait_vblank }
    freeze
  end
end

# The same as its refusal says to write it.
class AnswerFrozenAfterWaitsMended
  attr_reader :x

  def initialize(game)
    @x = 1
    game.repeat(5) { @x += 8; game.wait_vblank }
  end
end

# An object with a method that freezes it, which nothing calls.
class AnswerWithLockNeverCalled
  attr_reader :x

  def initialize(game)
    @x = 1
    game.func(:bump) { @x += 8 }
    game.call(:bump)
  end

  def lock
    freeze
  end
end

# An object that freezes an Array of its own, and then itself after the console counts its number.
class AnswerFreezesItsNamesToo
  attr_reader :x

  def initialize(game)
    @names = %w[a b]
    @names.freeze
    @x = 1
    game.repeat(5) { @x += 8; game.wait_vblank }
    freeze
  end
end

# An object that freezes itself after calls of a routine that counts its number.
class AnswerFrozenAfterCalls
  attr_accessor :x

  def initialize(game)
    @x = 1
    game.func(:bump) { @x += 8 }
    5.times { game.call(:bump) }
    freeze
  end
end

# The same as its refusal says to write it.
class AnswerFrozenAfterCallsMended
  attr_accessor :x

  def initialize(game)
    @x = 1
    game.func(:bump) { @x += 8 }
    5.times { game.call(:bump) }
  end
end

# An object that freezes itself after one call of a routine that counts its number.
class AnswerFrozenAfterOneCall
  attr_reader :x

  def initialize(game)
    @x = 1
    game.func(:bump) { @x += 8 }
    game.call(:bump)
    freeze
  end
end

# The same as its refusal says to write it.
class AnswerFrozenAfterOneCallMended
  attr_reader :x

  def initialize(game)
    @x = 1
    game.func(:bump) { @x += 8 }
    game.call(:bump)
  end
end

# An object that freezes itself after a routine sets its number.
class AnswerFrozenAfterRoutineSets
  attr_reader :x

  def initialize(game)
    @x = 1
    game.func(:bump) { @x = 9 }
    game.call(:bump)
    freeze
  end
end

# The same as its refusal says to write it.
class AnswerFrozenAfterRoutineSetsMended
  attr_reader :x

  def initialize(game)
    @x = 1
    game.func(:bump) { @x = 9 }
    game.call(:bump)
  end
end

# An object that freezes itself after a routine counts its number under a test, called by another.
class AnswerFrozenAfterTestedCount
  attr_reader :x

  def initialize(game)
    @x = 1
    game.func(:count) { @x += 8 if @x < 20 }
    game.func(:bump) { game.call(:count) }
    5.times { game.call(:bump) }
    freeze
  end
end

# The same as its refusal says to write it.
class AnswerFrozenAfterTestedCountMended
  attr_reader :x

  def initialize(game)
    @x = 1
    game.func(:count) { @x += 8 if @x < 20 }
    game.func(:bump) { game.call(:count) }
    5.times { game.call(:bump) }
  end
end

# A scene with a routine that counts its number, for the game block to call.
class AnswerSceneWithCount < VBlank::Scene
  attr_reader :x

  def initialize
    @x = 1
    func(:bump) { @x += 8 }
  end

  def update = nil
end

# An object that freezes itself after a routine sets its flag.
class AnswerFrozenAfterLit
  attr_reader :lit

  def initialize(game)
    @lit = false
    game.func(:light) { @lit = true }
    game.call(:light)
    freeze
  end
end

# An object that freezes itself and then calls a routine that counts its number.
class AnswerFrozenBeforeCall
  attr_reader :x

  def initialize(game)
    @x = 1
    game.func(:bump) { @x += 8 }
    freeze
    game.call(:bump)
  end
end

# An object that tests the class of its number, and of a copy of it, after the console counts it.
class AnswerTestsItsKind
  attr_reader :x, :y

  def initialize(game)
    @x = 1
    game.repeat(5) { @x += 8 }
    copy = @x
    @y = case copy
         when Integer then 3
         else 4
         end
  end
end
