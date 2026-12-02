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

# A position a Proc takes.
ProcPoint = Struct.new(:x, :y)

# A Proc that setup made, called by per-frame code (RubyCompiler::Procs).
class TestProcs < Minitest::Test
  include RubyAnswers

  # One shared between Ractors has no binding, and one of a Symbol no code.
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
    "of a Symbol" => [/A Proc made from a method or a Symbol/, proc { m = 0; add = :succ.to_proc; game_loop { m = add.call(m) } }],
    "of a method" => [/A Proc made from a method or a Symbol/, proc { m = 0; add = ProcPart.new.method(:add_twice).to_proc; game_loop { m += 1; add.call(m) } }], # rubocop:disable VBlank/ReachAround -- what is refused
    "a library" => [/A Proc of VBlank's own/, proc { m = 0; own = VBlank::Messages::MadeNames::DIGIT_WORDS; game_loop { m += 1; own.call(m) } }],
    "another of its methods" => [/`curry` on Proc/, proc { m = 0; add = ->(a) { m += a }; game_loop { add.curry } }]
  }.freeze

  REFUSED.each do |name, (phrase, game)|
    define_method(:"test_#{name.tr(" '", '__')}_is_refused") { refused(name, phrase, on: :compiled, &game) }
  end
end
