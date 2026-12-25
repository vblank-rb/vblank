# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that holds what it is given.
class ProcHolder
  attr_reader :held
  attr_accessor :count

  def initialize(held)
    @held = held
    @count = 0
  end
end

# A part that makes a Proc in its initialize, whose self is the part.
class ProcPart
  attr_reader :total, :adder

  def initialize
    @total = 0
    @adder = ->(by) { @total += by }
  end

  def add_twice(by)
    @adder.call(by)
    @adder.call(by)
  end
end

# A part whose method makes a lambda each time it runs.
class ProcMaker
  attr_reader :total

  def initialize = @total = 0

  def bump(by)
    add = ->(step) { @total += step }
    add.call(by)
    add.(by + 1)
  end
end

# A position a Proc takes.
ProcPoint = Struct.new(:x, :y)

# A Proc that setup made, called by per-frame code (RubyCompiler::Procs).
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or
# about its handle.
class TestProcs < Minitest::Test
  include RubyAnswers

  # One shared between Ractors has no binding, and one of a Symbol no code.
# A Proc made from a Symbol asks the Symbol's method of its first argument, given the rest.
  def test_a_proc_made_from_a_symbol_asks_the_method_of_its_first_argument
    agrees("add = :+.to_proc; add.call(m, 3); :succ.to_proc", reads: %i[m n], passes: 4, on: COMPILER) do
      m = n = 0
      add = :+.to_proc
      next_of = :succ.to_proc
      game_loop do
        m = add.call(m, 3)
        n = next_of.call(m)
      end
    end
  end

  def test_a_proc_with_no_binding
    refused("a shareable block called", /A Proc made to be shared between Ractors/, on: :compiled) do
      step = Ractor.shareable_proc { 4 }
      m = 0
      game_loop { m += step.call }
    end
    agrees("a once beside both, held by a part", reads: %i[m n], passes: 3, on: COMPILER) do
      held = [Ractor.shareable_proc { 4 }, :size.to_proc]
      part = ProcPart.new
      m = 0
      n = 0
      game_loop do
        m += once { held.size + 1 }
        n = once { ProcHolder.new(held) }.held.size + part.total
      end
    end
    agrees("a once that changes what holds them", reads: %i[m], passes: 3, on: COMPILER) do
      holder = ProcHolder.new([Ractor.shareable_proc { 4 }, :size.to_proc])
      m = 0
      game_loop do
        once { holder.count += 1 }
        m = holder.count + holder.held.size
      end
    end
    agrees("a var's number beside both", reads: %i[m], passes: 3, on: COMPILER) do
      hp = var :hp, 3
      held = [Ractor.shareable_proc { 4 }, :size.to_proc]
      m = 0
      game_loop { hp += 1; m = hp + held.size }
    end
  end

  def test_a_lambda_changes_the_locals_around_it
    agrees("lambda", reads: %i[m n], passes: 4, on: COMPILER) do
      m = 0
      n = 0
      bump = lambda do |by|
        m += by
        by += 100
        n += by
      end
      game_loop do
        bump.call(1)
        bump.call(m) if m > 2
        bump.(2)
        bump[3]
      end
    end
  end

  # A parameter is the lambda's own: the caller's place keeps what it holds.
  def test_a_parameter_is_a_copy
    agrees("a parameter", reads: %i[m n k], passes: 3, on: COMPILER) do
      m = 1
      n = 0
      k = 0
      take = lambda do |given, more = (given + 1)|
        m += 10
        k += given + more
        given = 0
        n += given
      end
      game_loop do
        take.call(m)
        take.call(m, 5)
      end
    end
  end

  def test_keywords_of_a_lambda
    agrees("add.call(a: m), add.call", reads: %i[m], passes: 3, on: COMPILER) do
      m = 1
      add = ->(a: 1, b: a * 2) { m += a + b }
      game_loop do
        add.call(a: m)
        add.call
        add.(b: 3)
      end
    end
  end

  def test_its_answer
    agrees("an answer", reads: %i[m n], passes: 4, on: COMPILER) do
      m = 0
      n = 0
      twice = ->(v) { v * 2 }
      sign = lambda do |v|
        next 5 if v > 2
        return 7 if v > 1

        v
      end
      game_loop do
        m += 1
        n = (n * 10) + twice.call(m) + sign.call(m)
        n += sign.call(1) + sign.call(9)
      end
    end
  end

  # `next` ends the call alone, under a test the game makes and one known, in a loop's round as in its line.
  def test_next
    agrees("next", reads: %i[m n k], passes: 5, on: COMPILER) do
      m = 0
      n = 0
      k = 0
      climb = lambda do |stairs|
        m += 1
        next unless stairs
        next if m.odd?

        2.times do |at|
          next if at == 0

          k += 1
        end
        n += stairs
      end
      game_loop do
        climb.call(nil)
        climb.call(3)
        3.times { climb.call(1) }
        k += 100
      end
    end
  end

  def test_next_inside_an_expression
    agrees("next in an expression", reads: %i[m n], passes: 5, on: COMPILER) do
      m = 0
      n = 0
      step = ->(v) { n += (v > 2 ? (next 4) : 5) }
      game_loop do
        m += 1
        n += step.call(m)
      end
    end
  end

  # A proc, unlike a lambda, takes fewer or more values than it names.
  def test_a_proc
    agrees("a proc", reads: %i[m n], passes: 3, on: COMPILER) do
      m = 0
      n = 0
      add = proc do |a, b|
        m += 10
        n += a * 1000
        m += a
        n += 1 if b.nil?
        n += 10 unless b.nil?
      end
      game_loop do
        add.call(1)
        add.call(2, 3)
        add.call(4, 5, 6)
        add.call(m)
      end
    end
  end

  def test_implicit_parameters
    agrees("it and _1", reads: %i[m n], passes: 3, on: COMPILER) do
      m = 0
      n = 0
      one = -> { m += it }
      two = -> { n += _1 - _2 }
      game_loop do
        one.call(2)
        two.call(m, 1)
      end
    end
  end

  # A Proc's self is where it was made, whoever calls it.
  def test_a_proc_of_a_part
    agrees("a part's", reads: %i[m], passes: 3, on: COMPILER) do
      part = ProcPart.new
      m = 0
      game_loop do
        part.adder.call(2)
        part.add_twice(m)
        m += part.total
      end
    end
  end

  def test_one_that_calls_another
    agrees("a call in a call", reads: %i[m n], passes: 3, on: COMPILER) do
      m = 0
      n = 0
      inner = ->(v) { n += v; n }
      outer = ->(v) { inner.call(v) + inner.call(1) }
      steps = [inner, outer].freeze
      game_loop do
        m += outer.call(m)
        steps.each { |each_step| m += each_step.call(1) }
      end
    end
  end

  def test_what_it_is_given
    agrees("objects, nil and Arrays", reads: %i[m n], passes: 4, on: COMPILER) do
      m = 0
      n = 0
      points = [1, 2, 3]
      spot = ProcPoint.new(1, 2)
      move = lambda do |point, by|
        point.x += by.nil? ? 1 : by
        n += point.x
      end
      put = lambda do |list|
        list[0] += 1
        n += list[0]
      end
      game_loop do
        m += 1
        by = m > 2 ? m : nil
        move.call(spot, by)
        move.call(ProcPoint.new(m, 0), 3)
        put.call(points)
      end
    end
  end

  # One made in a block that setup runs on each round reads that round's locals.
  def test_one_for_each_round
    agrees("made in a round", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      adds = [1, 10].map { |by| -> { m += by } }.freeze
      game_loop { adds.each { |add| add.call } } # rubocop:disable Style/SymbolProc -- a block to walk
    end
  end

  # What a Proc writes is seen by the loop's test, the branch and the block it is called in.
  def test_where_it_is_called
    agrees("in loops and blocks", reads: %i[m n k], passes: 6, on: COMPILER) do
      m = 0
      n = 0
      k = 0
      bump = lambda do |by|
        next if by > 4

        k += by
      end
      game_loop do
        m += 1
        k = 0
        bump.call(m) while k < 3 && m < 5
        now = k
        bump.call(1) if m.even?
        n += now + (k * 10)
        every(2) { bump.call(2) }
        (1..m).each { |at| bump.call(at) }
        n += k
      end
    end
  end

  def test_one_called_in_a_once
    agrees("once", reads: %i[m n], passes: 3, on: COMPILER) do
      m = 0
      n = 0
      sum = ->(a) { a + n }
      known = ->(a) { a * 3 }
      game_loop do
        n += 2
        m += once { known.call(2) } + once { sum.call(1) }
      end
    end
  end

  # A count of its own for each Proc made: each is right, or the game is refused.
  def test_a_local_of_each_round
    refused("a count each", /A local of a block or lambda that setup runs more than once, which the game changes/, on: :compiled) do
      m = 0
      adds = [1, 10].map do |by|
        count = 0
        lambda do
          count += by
          m += count
        end
      end.freeze
      game_loop { adds.each { |add| add.call } } # rubocop:disable Style/SymbolProc -- a block to walk
    end
  end

  # --- a Proc made in per-frame code (OwnBlocks), called on the pass that made it ---

  def test_a_proc_made_on_the_pass
    agrees("proc called twice", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        step = proc { |by, times| m += by * (times || 1) }
        step.call(2)
        step.(1, 3, 99)
      end
    end
    agrees("a lambda reads a local made before it", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        k = m
        add = ->(by) { m += by + k }
        add[1]
        add = lambda { |by| m -= by }
        add.call(2)
      end
    end
  end

  def test_a_proc_made_on_the_pass_reads_a_local_as_it_is_when_called
    agrees("k set again after", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        k = 1
        add = -> { m += k }
        k = 5
        add.call
        k = m
        add.call
      end
    end
  end

  def test_a_proc_made_in_a_method_of_the_game
    agrees("in a part's method", reads: %i[m], passes: 3, on: COMPILER) do
      part = ProcMaker.new
      m = 0
      game_loop do
        part.bump(m % 4)
        m = part.total
      end
    end
  end

  def test_a_proc_made_on_the_pass_called_under_a_played_test
    agrees("grid_cursor's step", reads: %i[m n], passes: 6, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        k = 0
        step = proc do |by, last|
          m += by
          m = m.clamp(0, last)
          k += 1
        end
        step.call(3, 7) if n.odd?
        step.call(-1, 7) if n % 3 == 0
        n += 1 + k
      end
    end
  end

  def test_a_proc_made_on_the_pass_called_in_a_walk
    agrees("called inside times and handed on", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        add = ->(by) { m += by }
        3.times { |at| add.call(at) }
        [5, 6].each(&add)
      end
    end
  end

  def test_a_proc_made_on_the_pass_gives_an_answer
    agrees("next and a lambda's return", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        half = proc { |at| next 1 if at.zero?; at / 2 }
        twice = lambda do |at|
          return 0 if at > 50

          at * 2
        end
        m += half.call(m) + twice.call(m)
      end
    end
  end

  def test_a_proc_made_on_the_pass_and_kept_is_refused
    refused("kept in a local of setup", /A proc made as the game plays, kept in `step`/, on: :compiled) do
      m = 0
      step = nil
      game_loop do
        step = proc { m += 1 }
        step.call
      end
    end
    refused("kept in a field", /`proc` cannot run/, on: :compiled) do
      m = 0
      game_loop do
        @step = proc { m += 1 }
        @step.call
      end
    end
    refused("handed on as a value", /`step`, a proc made as the game plays, kept or handed on as a value/, on: :compiled) do
      m = 0
      game_loop do
        step = proc { m += 1 }
        other = step
        other.call
      end
    end
    refused("made under a played test", /A proc made under a test or a loop the game works out/, on: :compiled) do
      m = 0
      game_loop do
        m += 1
        if m.odd?
          step = proc { m += 2 }
          step.call
        end
      end
    end
  end

  def test_a_proc_made_on_the_pass_that_sets_a_local_it_cannot_is_refused
    refused("a local first set under a test", /`t`, which the proc in `step` sets and no line before it does/, on: :compiled) do
      m = 0
      game_loop do
        m += 1
        t = 1 if m > 2
        step = proc { t = 3 }
        step.call
        m += t || 0
      end
    end
    refused("a local holding an Array", /The proc in `step`, which writes `xs`/, on: :compiled) do
      m = 0
      game_loop do
        xs = [m, 1]
        step = proc { xs = [2] }
        step.call
        m += xs.first
      end
    end
  end

  def test_a_local_of_a_proc_given_a_number_is_refused
    refused("a number then a proc", /`step`, which holds a value the game works out and then a proc/, on: :compiled) do
      m = 0
      game_loop do
        step = m
        step = proc { m += 1 }
        step.call
      end
    end
    refused("a proc then a number under a test", /`step`, which holds a proc, set again under a test or a loop the game works out/, on: :compiled) do
      m = 0
      game_loop do
        step = proc { m += 1 }
        step.call
        step = 0 if m.odd?
      end
    end
  end

  def test_a_proc_made_on_the_pass_that_leaves_is_refused
    refused("return in a proc", /`return` out of a proc made as the game plays/, on: :compiled) do
      m = 0
      game_loop do
        step = proc { m += 1; return }
        step.call
      end
    end
    refused("break in a lambda", /`break` out of a proc made as the game plays/, on: :compiled) do
      m = 0
      game_loop do
        step = -> { m += 1; break }
        step.call
      end
    end
  end

  REFUSED = {
    "too few" => [/`call` given 0 arguments, which it does not take/, proc { m = 0; add = ->(a) { m += a }; game_loop { add.call } }],
    "too few for _1 and _2" => [/`call` given 1 arguments, which it does not take/, proc { m = 0; add = -> { m += _1 + _2 }; game_loop { add.call(1) } }],
    "too many" => [/`call` given 2 arguments, which it does not take/, proc { m = 0; add = ->(a) { m += a }; game_loop { add.call(1, 2) } }],
    "a keyword of a proc" => [/Keywords given to `call` of a proc/, proc { m = 0; add = proc { |a: 1| m += a }; game_loop { add.call(a: 2) } }],
    "a lambda's keyword rest" => [/A lambda that takes `\*\*more`/, proc { m = 0; add = ->(**more) { m += more.size }; game_loop { add.call } }],
    "return in a proc" => [/`return` out of a game block/, proc { m = 0; add = proc { m += 1; return }; game_loop { add.call } }],
    "break" => [/`break` out of a game block/, proc { m = 0; add = -> { m += 1; break if m > 2 }; game_loop { add.call } }],
    "an Array taken apart" => [/An Array taken apart into the names of a proc/, proc { m = 0; add = proc { |a, b| m += a + b }; game_loop { add.call([1, 2]) } }],
    "itself" => [/A method that calls itself/, proc { m = 0; add = nil; add = -> { m += 1; add.call }; game_loop { add.call } }],
    "a library" => [/A Proc of VBlank's own/, proc { m = 0; own = VBlank::Messages::MadeNames::DIGIT_WORDS; game_loop { m += 1; own.call(m) } }],
    "another of its methods" => [/`curry` on Proc/, proc { m = 0; add = ->(a) { m += a }; game_loop { add.curry } }]
  }.freeze

  REFUSED.each do |name, (phrase, game)|
    define_method(:"test_#{name.tr(" '", '__')}_is_refused") { refused(name, phrase, on: :compiled, &game) }
  end
end
