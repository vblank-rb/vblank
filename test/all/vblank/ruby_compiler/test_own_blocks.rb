# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A block read from a field and handed on, in a method no game line changes.
class OwnBlockFixedHolder
  def initialize = @add = proc { |x| x }
  def walk = [1].each(&@add).size
end

# Methods that take a block, and use it every way one can be used.
class OwnBlockPart
  attr_reader :n

  def initialize
    @n = 0
    @times = 0
  end

  def step = @n += 1
  def once_each = yield
  def with_one(given) = yield(given)
  def with_two = yield(@n, 3)
  def none = 5
  def maybe = block_given? ? yield : -1
  def when_big = @n > 2 ? yield(@n) : 0

  def twice
    yield
    yield
  end

  def many(count)
    count.times { |at| yield at }
  end

  def up_to_n
    at = 0
    while at < @n
      yield at
      at += 1
    end
  end

  # A block asked by its name is what these are for.
  # rubocop:disable Performance/RedundantBlockCall
  def named(&block) = block.call(@n)
  def named_or(&block) = block ? block.call : 8
  def unless_named(&block) = block.nil? ? 9 : block.()
  # rubocop:enable Performance/RedundantBlockCall
  def handed(&block) = with_one(7, &block)
  def handed_twice(&block) = handed(&block) + named(&block)
  def handed_unnamed(&) = with_one(4, &)
  def through = with_one(2) { |given| yield(given) + 1 }
  def asked = yield(@n) ? 10 : 20
  def early
    return 1 if yield

    2
  end

  def before_and_after
    before = @n
    yield
    before * 100 + @n
  end

  def poke_then_yield(object)
    object.bump
    yield
  end

  def keep(&block) = @kept = block
  def give(&block) = block
  def pass_on(&block) = with_one(block) { |given| given }
  def own_sum = many_sum { |at| at + @n }

  def many_sum
    total = 0
    3.times { |at| total += yield(at) }
    total
  end

  def hidden_one(&) = hide(&)
  def keyworded = yield(at: 1)
  def asked_size(&block) = block.arity
  def called_with(&block) = block.call(1, at: 2) # rubocop:disable Performance/RedundantBlockCall -- asked by its name
  def tested(&block)
    if (block) && @n > 1 then yield else 6 end
  end

  attr_reader :stage

  def flagged
    @stage = 1
    yield
    @stage = 2
  ensure
    @stage = 3
  end

  def walked(&block) = [1, 2, 3].each(&block)
  def counted(&block) = @n.times(&block)

  def deep(&) = deeper(&)
  def deeper(&) = deep(&)

  private def hide = yield + 1

  public

  # Nests a block in a block.
  def nested
    with_one(3) { |a| with_one(4) { |b| yield(a, b) } }
  end
end

# A part that hands Ruby's `each` a block it keeps.
class OwnBlockHolder
  def initialize = (@add = proc { |x| x }; @n = 0)
  def walk = [1].each(&@add).size + @n
  def tick = @n += 1
end
# A part whose method hands a Symbol naming its own protected method, and one naming a public one.
class OwnBlockPoker
  def initialize = @pokes = 0
  attr_reader :pokes

  def poke_all(others)
    others.each(&:poke)
    1
  end

  def bump_all(others)
    others.each(&:bump)
    1
  end

  def bump = @pokes += 1

  protected def poke = @pokes += 1
end

# An object whose own method changes a field.
class BumpedOwnBlockObject
  attr_reader :n

  def initialize(number) = @n = number
  def bump = @n += 100
end

# A part made as the game plays.
class AnswerOwnBlock
  attr_reader :n

  def initialize(number) = @n = number
  def run(part) = part.once_each { @n }
end

# Another part, whose methods run blocks as its own `self`.
class OwnBlockCaller
  attr_reader :total

  def initialize(part)
    @part = part
    @total = 0
  end

  def run
    @part.twice { @total += 1 }
    @part.with_one(5) { |given| add(given) }
  end

  def sum = @part.many_sum { |at| at * 2 }

  def add(number) = @total += number
end

# A block per-frame code gives one of the game's own methods (RubyCompiler::OwnBlocks).
class TestOwnBlocks < Minitest::Test
  include RubyAnswers

  # Each is asked with `part`, stepped each pass, `k` the pass, and answers in `m`.
  CASES = {
    "a block with no values" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { k += 1; m = part.once_each { k + 1 } } },
    "a block with one value" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { k += 1; m = part.with_one(k) { |given| given * 2 } } },
    "a block with two values" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.with_two { |a, b| a * 10 + b } } },
    "a block that takes fewer" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.with_two { |a| a } } },
    "a block that takes it" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.with_one(4) { it + part.n } } },
    "a block that takes numbered" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.with_two { _1 + _2 } } },
    "a block not asked" => proc { part = OwnBlockPart.new; m = 0; game_loop { m += part.none { m += 100 } } },
    "block_given" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.maybe + (part.maybe { part.n } * 10) } },
    "a block under a test" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.when_big { |given| given * 5 } } },
    "a write of a local" => proc { part = OwnBlockPart.new; m = 0; game_loop { t = 1; part.twice { t += 2 }; m = t } },
    "a write of setup's local" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.twice { m += 2 } } },
    "a write under a test" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; t = 1; part.when_big { |given| t = given }; m = t } },
    "a write in a loop" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; t = 0; part.up_to_n { |at| t += at }; m = t } },
    "a known loop" => proc { part = OwnBlockPart.new; m = 0; game_loop { t = 0; part.many(3) { |at| t += at + 1 }; m = t } },
    "a long loop" => proc { part = OwnBlockPart.new; m = 0; game_loop { t = 0; part.many(100) { |at| t += at }; m = t } },
    "a played loop" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { k += 1; t = 0; part.many(k) { |at| t += at + 1 }; m = t } },
    "a field the block writes" => proc { part = OwnBlockPart.new; m = 0; game_loop { m = part.before_and_after { part.step } } },
    "a block's own local" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.twice { t = 5; m += t } } },
    "a block's local of a name around it" => proc { part = OwnBlockPart.new; m = 0; game_loop { given = 1; m = part.with_one(9) { |other| given + other } + given } },
    "a local read that changes" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { k += 1; t = k * 2; m = part.twice { t + k } } },
    "next" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.with_one(part.n) { |given| next 50 if given > 2; given } } },
    "next with no value in a loop" => proc { part = OwnBlockPart.new; m = 0; game_loop { t = 0; part.many(4) { |at| next if at == 2; t += at }; m = t } },
    "next in a played loop" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; t = 0; part.up_to_n { |at| next if at == 1; t += at + 1 }; m = t } },
    "a loop of the block's own" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.with_one(2) { |given| t = 0; 3.times { |at| next if at == 1; t += at + given }; t } } },
    "a break of the block's own loop" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.with_one(2) { t = 0; 9.times { |at| break if at > part.n; t += 1 }; t } } },
    "a named block" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.named { |given| given + 1 } } },
    "a named block or none" => proc { part = OwnBlockPart.new; m = 0; game_loop { m = part.named_or * 10 + part.named_or { 3 } } },
    "a named block asked nil" => proc { part = OwnBlockPart.new; m = 0; game_loop { m = part.unless_named * 10 + part.unless_named { 3 } } },
    "a block handed on" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.handed { |given| given + part.n } } },
    "a block handed on twice" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.handed_twice { |given| given + 1 } } },
    "a block handed on with no name" => proc { part = OwnBlockPart.new; m = 0; game_loop { m = part.handed_unnamed { |given| given + 1 } } },
    "none handed on" => proc { part = OwnBlockPart.new; m = 0; game_loop { m = part.named_or(&nil) } },
    "a block that yields" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.through { |given| given * part.n } } },
    "a block in a block" => proc { part = OwnBlockPart.new; m = 0; game_loop { m = part.nested { |a, b| a * 10 + b } } },
    "a block in a block written here" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; t = 0; part.with_one(2) { |a| part.with_one(3) { |b| t += a * b }; t += 1 }; m = t } },
    "a test the block gives" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.asked { |given| given > 2 } } },
    "a test of two the block gives" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { k += 1; part.step; m = part.asked { |given| given == 2 || (given > 2 && k == 4) } } },
    "a method that returns on it" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.early { part.n == 2 } } },
    "a block of the method's self" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.own_sum } },
    "the block's self" => proc { part = OwnBlockPart.new; caller = OwnBlockCaller.new(part); m = 0; game_loop { caller.run; m = caller.total } },
    "two callers" => proc { part = OwnBlockPart.new; caller = OwnBlockCaller.new(part); m = 0; game_loop { m = caller.sum * 100 + part.many_sum { |at| at + 1 } } },
    "a lambda handed on" => proc { part = OwnBlockPart.new; f = ->(given) { given + 1 }; m = 0; game_loop { m = part.with_one(6, &f) } },
    "a read before the block writes it" => proc { part = OwnBlockPart.new; m = 0; game_loop { m = m + part.once_each { m += 1 } } },
    "an argument the block writes after" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { k += 1; m = part.with_one(k) { |given| k += 10; given + k } } },
    "a method called in a loop" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; t = 0; 3.times { |at| part.with_one(at) { |given| t += given } }; m = t } },
    "a method called under a test" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; t = 4; part.once_each { t = part.n } if part.n > 1; m = t } },
    "a private method of its own" => proc { part = OwnBlockPart.new; m = 0; game_loop { m = part.hidden_one { 4 } } },
    "a block tested beside another test" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m = part.tested { 2 } * 10 + part.tested } },
    "an object of the pass, read in the block" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; lit = AnswerOwnBlock.new(3); m = part.with_one(2) { |given| lit.n + given } } },
    "an object of the pass with a played field" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { k += 1; lit = AnswerOwnBlock.new(k * 2); m = part.with_one(2) { |given| lit.n + given } } },
    "an object of the pass, read in a loop the method runs" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { k += 1; lit = AnswerOwnBlock.new(k); t = 0; part.many(3) { |at| t += lit.n + at }; m = t } },
    "an object of the pass, read after the block changes a number" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { k += 1; lit = AnswerOwnBlock.new(k); m = part.with_one(1) { |given| k += 5; lit.n + given + k } } },
    "an object of the pass read in a loop, the game writes what it was made from" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { part.step; k += 1; lit = AnswerOwnBlock.new(k); t = 0; part.up_to_n { |at| t += lit.n * 10; k += 1 }; m = t } },
    "an object of the pass the method changes before it yields" => proc { part = OwnBlockPart.new; k = m = 0; game_loop { k += 1; lit = BumpedOwnBlockObject.new(k); m = part.poke_then_yield(lit) { lit.n } } },
    "a local known after" => proc { part = OwnBlockPart.new; m = 0; game_loop { t = 4; part.once_each { m += 1 }; m += [1, 2, 3, 4, 5][t] } }
  }.freeze

  CASES.each do |name, game|
    define_method(:"test_#{name.tr(" '", '__')}") { agrees(name, reads: %i[m], passes: 5, on: COMPILER, &game) }
  end

  # A Symbol or a block handed on (`&:step`, `&block`) to a walk of Ruby's own that hands the block one value each round.
  HANDED_ON = {
    "a Symbol to each" => proc { one = OwnBlockPart.new; two = OwnBlockPart.new; parts = [one, two, one]; m = 0; game_loop { parts.each(&:step); m = one.n * 10 + two.n } },
    "a Symbol to each_key and each_value" => proc { one = OwnBlockPart.new; two = OwnBlockPart.new; by = { one => two }; m = 0; game_loop { by.each_key(&:step); by.each_value(&:step); two.step; m = one.n * 10 + two.n } },
    "a Symbol to times" => proc { m = 0; game_loop { m += 1; m += 3.times(&:succ) } },
    "a Symbol calling each lambda" => proc { m = 0; adds = [-> { m += 1 }, -> { m *= 2 }].freeze; game_loop { adds.each(&:call) } },
    "a lambda to times" => proc { m = 0; add = ->(at) { m += at + 1 }; game_loop { 3.times(&add) } },
    "a proc to an Array the game changes" => proc { m = 0; xs = [1]; add = proc { |x| m += x }; game_loop { xs << m % 3; xs.each(&add) } },
    "a method's block to each" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.walked { |x| m += x } } },
    "a method's block to a played times" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; part.counted { |at| m += at * 10 } } },
    "a lambda to a Range the game works out" => proc { m = 0; k = 0; add = ->(at) { m += at }; game_loop { k += 1; (1..k).each(&add) } }
  }.freeze

  HANDED_ON.each do |name, game|
    define_method(:"test_#{name.tr(" '", '__')}") { agrees(name, reads: %i[m], passes: 4, on: COMPILER, &game) }
  end

  # `return` and `break` out of a block given to a method of the game's own, on a path the build knows.
  LEAVING = {
    "return out of a block" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m += OwnBlockReturner.run(part) } },
    "return out of a block, the answer unread" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; OwnBlockReturner.run(part); m += part.n } },
    "return out of a block in a loop of the method" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m += OwnBlockReturner.first_over(part, 1) } },
    "return of what the method reads" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m += OwnBlockReturner.n_of(part) } },
    "break with a value" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m += part.twice { break part.n * 3 } } },
    "break with none" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.twice { m += 1; break }; m += 10 } },
    "break out of a loop of the method" => proc { part = OwnBlockPart.new; m = 0; game_loop { m += part.many_sum { |at| break 100 + at if at == 1; at } } },
    "break out of a block handed on" => proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m += part.handed { |given| break given * part.n } } },
    "break through an ensure" => proc { part = OwnBlockPart.new; m = 0; game_loop { m += part.flagged { break 5 } * 10; m += part.stage } },
    "return through an ensure" => proc { part = OwnBlockPart.new; m = 0; game_loop { m += OwnBlockReturner.through_ensure(part) * 10; m += part.stage } },
    "an object given to the block" => proc { part = OwnBlockPart.new; m = 0; game_loop { m += part.with_one(AnswerOwnBlock.new(m)) { |o| o.n } } }
  }.freeze

  LEAVING.each do |name, game|
    define_method(:"test_#{name.tr(' ', '_')}") { agrees(name, reads: %i[m], passes: 3, on: COMPILER, &game) }
  end

  # Ruby's Symbol#to_proc calls the method from outside the object, so only a public one: a protected one raises even
  # where the Symbol is written inside its class.
  def test_a_symbol_naming_a_protected_method_stops_as_ruby_raises
    stops("others.each(&:poke), poke protected", /protected method 'poke' called for an instance of OwnBlockPoker \(NoMethodError\)/,
          passes: 3, on: COMPILER) do
      poker = OwnBlockPoker.new
      others = [OwnBlockPoker.new]
      m = 0
      game_loop { m += 1; m += poker.poke_all(others) if m > 1 }
    end
  end

  def test_a_symbol_naming_a_public_method_written_inside_its_class
    agrees("others.each(&:bump), bump public", reads: %i[m], passes: 3, on: COMPILER) do
      poker = OwnBlockPoker.new
      other = OwnBlockPoker.new
      m = 0
      game_loop { m += poker.bump_all([other]) + other.pokes }
    end
  end

  def test_yield_with_no_block_stops_as_ruby_does
    stops("yield", /no block given \(yield\) \(LocalJumpError\)/, on: COMPILER) { part = OwnBlockPart.new; m = 0; game_loop { m += 1; m += part.once_each if m > 1 } }
  end

  REFUSED = {
    "a block kept in a field" => [/a method's block, kept/, proc { part = OwnBlockPart.new; m = 0; game_loop { part.keep { m += 1 } } }],
    "a block given back" => [/a method's block, kept/, proc { part = OwnBlockPart.new; m = 0; game_loop { part.give { m += 1 } } }],
    "a block handed on as a value" => [/a method's block, kept/, proc { part = OwnBlockPart.new; m = 0; game_loop { part.pass_on { m += 1 } } }],
    "return out of a block under a test the game makes" => [/`return` out of a block given to `once_each`, under a test the game makes,/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += 1; m += OwnBlockReturner.when_over(part, m) } }],
    "break out of a block under a test the game makes" => [/`break` out of a block given to `twice`, under a test the game makes,/, proc { part = OwnBlockPart.new; m = 0; game_loop { part.twice { break if m > 2; m += 1 } } }],
    "return out of a game block" => [/`return` out of a game block/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += 1; part.once_each { return } } }],
    "break out of a block a loop of the game runs" => [/`break` out of a block given to `up_to_n`, under a test the game makes,/, proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m += 1; part.up_to_n { break } } }],
    "return out of a block given under a test of the method" => [/`return` out of a block given to `once_each`, under a test the game makes,/, proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m += OwnBlockReturner.under_test(part) } }],
    "return out of a block after a way out of the method" => [/`return` out of a block given to `once_each`, under a test the game makes,/, proc { part = OwnBlockPart.new; m = 0; game_loop { part.step; m += OwnBlockReturner.after_way_out(part) } }],
    "keywords" => [/Keywords given/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += part.with_one(given: 1) { 2 } } }],
    "a local first set" => [/`t`, which a block given/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += 1; t = 1 if m > 2; part.once_each { t = 3 }; m += t || 0 } }],
    "an Array of the pass" => [/read in a block given/, proc { part = OwnBlockPart.new; m = 0; game_loop { xs = [m, 1]; xs << 2; m = part.once_each { xs.size } } }],
    "an object of the pass the block gives another" => [/A block that writes `o`, given to `once_each`/, proc { part = OwnBlockPart.new; m = 0; game_loop { o = AnswerOwnBlock.new(m); m = part.once_each { o = AnswerOwnBlock.new(1); o.n } } }],
    "a write of an object of the pass" => [/`o`/, proc { part = OwnBlockPart.new; m = 0; game_loop { o = AnswerOwnBlock.new(m); part.once_each { o = AnswerOwnBlock.new(2) }; m += 1 } }],
    "an object the block gives" => [/that gives|cannot run/, proc { part = OwnBlockPart.new; m = 0; game_loop { o = part.once_each { AnswerOwnBlock.new(m) }; m += o.n } }],
    "keywords given to yield" => [/Keywords given to `yield`/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += part.keyworded { 1 } } }],
    "keywords given to a named block" => [/Keywords given to `call`/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += part.called_with { 1 } } }],
    "another question of a named block" => [/kept or handed on/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += part.asked_size { 1 } } }],
    "a hidden method" => [/private method 'hide' called/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += 1; m += part.hide { 1 } } }],
    "a method that hands its block round" => [/deep/, proc { part = OwnBlockPart.new; m = 0; game_loop { part.deep { m += 1 } } }],
    "block_given in a lambda" => [/`block_given\?`/, proc { m = 0; f = -> { block_given? ? 1 : 2 }; game_loop { m = f.call } }],
    "a lambda given too many" => [/`yield` given 1 arguments/, proc { part = OwnBlockPart.new; f = -> { 3 }; m = 0; game_loop { m += part.with_one(6, &f) } }],
    "a lambda given too few" => [/`yield` given 1 arguments/, proc { part = OwnBlockPart.new; f = ->(a, b) { a + b }; m = 0; game_loop { m += part.with_one(6, &f) } }],
    "a local that may be nil" => [/`x`, which holds/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += 1; x = nil; x = 3 if m > 2; m += part.once_each { x.nil? ? 1 : 2 } } }],
    "a block that may give nil" => [/that gives|cannot run/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += 1; n = part.once_each { m > 2 ? nil : m }; m += n.nil? ? 1 : 2 } }],
    "a reader" => [/A block given to `n`/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += part.n { 2 } } }],
    "a routine that comes back while a local lives" => [/can come back to the routine it is in/, proc { part = OwnBlockPart.new; m = 0; func(:a) { x = m + 1; part.once_each { call :b }; m += x }; func(:b) { call :a if m < 3 }; game_loop { call :a } }],
    "a Symbol" => [/`&:succ`/, proc { part = OwnBlockPart.new; m = 0; game_loop { m = part.with_one(1, &:succ) } }],
    "a Symbol to a walk that hands two values" => [/`&:step` given to `each_with_index`/, proc { parts = [OwnBlockPart.new]; m = 0; game_loop { m += 1; parts.each_with_index(&:step) } }],
    "a Symbol to a walk of Hash pairs" => [/`&:step` given to `each`/, proc { by = { OwnBlockPart.new => 1 }; m = 0; game_loop { m += 1; by.each(&:step) } }],
    "a Symbol to each given an argument" => [/`&:step` given to `count`/, proc { parts = [OwnBlockPart.new]; m = 0; game_loop { m += parts.count(1, &:step) } }],
    "a block read from a field" => [
      /`&@add`/, proc { part = OwnBlockHolder.new; m = 0; game_loop { part.tick; m += part.walk } }
    ],
    "no block handed on" => [/`&nil`|`&none`/, proc { m = 0; none = nil; game_loop { m += 1; [1].each(&none) } }],
    "a Symbol to a walk of a String" => [/`&:upcase` given to `each_char`/, proc { m = 0; game_loop { m += 1; "ab".each_char(&:upcase) } }],
    "a Symbol to what may be nil" => [/`&:succ` given to `each`/, proc { m = 0; game_loop { m += 1; xs = m > 2 ? [1, 2] : nil; xs.each(&:succ) } }],
    "a break of two values" => [/`break` of more than one value/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += 1; part.once_each { break 1, 2 } } }],
    "a break that gives an object" => [/A `break` that gives/, proc { part = OwnBlockPart.new; m = 0; game_loop { m += 1; part.once_each { break AnswerOwnBlock.new(m) } } }],
    "an Array to take apart" => [/taken apart/, proc { part = OwnBlockPart.new; m = 0; game_loop { m = part.with_one([1, 2]) { |a, b| a + b } } }]
  }.freeze

  REFUSED.each do |name, (words, game)|
    define_method(:"test_#{name.tr(' ', '_')}_is_refused") { refused(name, words, on: :compiled, &game) }
  end
end

# Leaves its method from a block.
module OwnBlockReturner
  def self.run(part)
    part.once_each { return 3 }
    4
  end

  def self.first_over(part, least)
    part.many(4) { |at| return at * 10 if at > least }
    99
  end

  def self.n_of(part)
    part.before_and_after { return part.n }
  end

  def self.through_ensure(part)
    part.flagged { return 4 }
    7
  end

  def self.after_way_out(part)
    return 1 if part.n > 2

    part.once_each { return 3 }
    4
  end

  def self.under_test(part)
    part.once_each { return 3 } if part.n > 1
    4
  end

  def self.when_over(part, limit)
    part.once_each { return 3 if limit > 2 }
    4
  end

  # A method that hands on a block read from a field has setup's answer, so it is run
  # while building.
  def test_a_block_read_from_a_field_in_a_method_nothing_changes_agrees_with_ruby
    agrees("&@add", reads: %i[m], passes: 3, on: COMPILER) do
      screen :bitmap
      part = OwnBlockFixedHolder.new
      m = 0
      game_loop { m += part.walk }
    end
  end
end
