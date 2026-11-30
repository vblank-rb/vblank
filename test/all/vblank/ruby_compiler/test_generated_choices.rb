# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"

# What every object of the generated programs answers, in its own way.
module GeneratedChosen
  attr_accessor :hp, :mate

  def kin = @mate || self
  def meet(other) = other && @mate = other
  def part! = @mate = nil
  def weaker(other) = other && other.hp < @hp ? other : self
  def same?(other) = other.equal?(self)
  def seen?(one) = one == self
  def heavy? = @hp > 3
end

# Objects of two classes the game makes as it plays, and their fields.
class GeneratedBat
  include GeneratedChosen

  def initialize(hp, mate = nil)
    @hp = hp
    @mate = mate
  end

  def hurt(by) = @hp = (@hp - by).clamp(-500, 500)
  def worth = @hp * 2
  def maybe = @hp.even? ? @hp : nil
  def mood = @hp > 2 ? :idle : :run
  def grow(by) = GeneratedBat.new((@hp + by).clamp(-500, 500), @mate)
  def turn(by) = GeneratedWall.new(by, @mate, 3)
  def bat_only = @hp + 1000
end

class GeneratedWall
  include GeneratedChosen

  def initialize(hp, mate, thick)
    @hp = hp
    @mate = mate
    @thick = thick
  end

  attr_accessor :thick

  def hurt(by)
    @thick = (@thick - by).clamp(-500, 500)
    return @hp if @thick > 2

    @hp = (@hp - 1).clamp(-500, 500)
  end

  def worth = @thick
  def maybe = @thick > 3 ? nil : @thick
  def mood = :jump
  def heavy? = @thick > 1
  def grow(_by) = self
  def turn(by) = GeneratedBat.new(by)
end

# Parts setup makes, which hold the game and so are in no room, the second inheriting from the first.
class GeneratedHero
  include GeneratedChosen

  def initialize(game, hp)
    @game = game
    @hp = hp
    @mate = nil
    @count = 0
  end

  attr_reader :count

  def hurt(by)
    @count = (@count + 1) % 100
    @hp = (@hp - (by * 2)).clamp(-500, 500)
  end

  def worth = 7 + @count
  def maybe = @count > 2 ? @count : nil
  def mood = @count.odd? ? :run : :idle
  def grow(by) = by > 2 ? self : kin
  def turn(_by) = self
end

class GeneratedBoss < GeneratedHero
  def worth = super_worth + 1
  def super_worth = @hp
  def mood = nil
  def same?(other) = !other.nil? && other.hp == @hp
  def ==(other) = other.is_a?(GeneratedBoss) && other.hp == @hp
end

# A part that keeps one of them.
class GeneratedKeeper
  def initialize
    @one = nil
    @two = nil
  end

  attr_accessor :one, :two

  def take(given)
    @two = @one
    @one = given
  end

  def drop = @one = nil
  def pick(first, second) = first || second || @one
  def both = @one && @two
  def flip = (@one, @two = @two, @one)
  def early(given, n) = n > 3 ? (return given) : (@two || given)
end

# A part that only another holds.
class GeneratedHolds
  def initialize(part) = @part = part
  attr_reader :part
end

# Small values, one with an `==` of its own.
GeneratedSpot = Struct.new(:x, :y) do
  def +(other) = GeneratedSpot.new((x + other.x).clamp(-500, 500), y + 1)
  def sum = x + y
end

class GeneratedClose
  def initialize(n) = @n = n
  attr_reader :n

  def sum = @n
  def ==(other) = other.is_a?(GeneratedClose) && (@n - other.n).abs < 2
end

# Programs made at random of places that hold one of several objects (Choices) and small values that may be nil:
# locals of setup and of the pass, instance variables, a part's fields and fields of objects in rooms, parameters and
# answers, given parts setup made and objects of two classes made as the game plays, and nil; called, compared,
# tested by class, swapped, copied, walked in loops. Each is run as Ruby and as the game, as in TestGeneratedPrograms, with the
# same settings (GENERATED_SEED, GENERATED_PROGRAMS, GENERATED_KEEP). Half of the programs are tight: no object holds
# another, so nothing is in a loop that only Ruby frees, and they play many passes in rooms with little to spare,
# where an object let go of too late fills the room and one let go of too soon changes an answer.
class TestGeneratedChoices < Minitest::Test
  include RubyAnswers

  PROGRAMS_DRAWN = 8
  READS = %i[a b log].freeze
  LOOSE_PASSES = 5
  TIGHT_PASSES = 60
  LOOSE_ROOMS = { GeneratedBat => 250, GeneratedWall => 250, GeneratedSpot => 250, GeneratedClose => 250 }.freeze

  def test_generated_choices_answer_as_ruby_does
    seed = Integer(ENV.fetch("GENERATED_SEED", Random.new_seed % 1_000_000))
    count = Integer(ENV.fetch("GENERATED_PROGRAMS", PROGRAMS_DRAWN))
    puts "Generated choices: GENERATED_SEED=#{seed} GENERATED_PROGRAMS=#{count}"
    random = Random.new(seed)
    failures = in_folder do |folder|
      Array.new(count) do |at|
        maker = ProgramMaker.new(random)
        source = maker.program
        path = File.join(folder, "choices_#{at}.rb")
        File.write(path, source)
        failure(made_block(source, path), "program #{at} of GENERATED_SEED=#{seed}", source, maker)
      end.compact
    end
    puts "Generated choices: GENERATED_SEED=#{seed}, #{count - failures.size} of #{count} answer as Ruby does"
    assert_empty failures, [*failures.map { |each| each.lines.first }, *failures.first(2)].join("\n")
  end

  private def in_folder(&)
    kept = ENV.fetch("GENERATED_KEEP", nil)
    return Dir.mktmpdir("generated_choices", &) unless kept

    Dir.mkdir(kept) unless Dir.exist?(kept)
    yield kept
  end

  private def failure(game, name, source, maker)
    agrees(name, reads: READS, passes: maker.passes, on: COMPILER, rooms: maker.rooms, &game)
    nil
  rescue Minitest::Assertion, StandardError => e
    "#{name}: #{e.class}: #{e.message.lines.first(2).join.strip}\n#{source}"
  end

  private def made_block(source, path)
    eval(source, empty_binding, path, 1) # rubocop:disable Security/Eval -- the program this test made
  end

  private def empty_binding = binding

  private def answer_parts = [*super, *Object.constants.grep(/\AGenerated/).map(&:to_s)]

  # Writes one program as Ruby source: `proc do ... end` holding setup and a `game_loop`.
  class ProgramMaker
    SURE = %w[@p q].freeze
    MAYBE = %w[@r s keeper.one keeper.two].freeze
    # A place of one class or nil, and one of another.
    ONE_KIND = { "@bat" => "GeneratedBat", "walled" => "GeneratedWall" }.freeze
    VALUES = %w[@v w].freeze
    CLASSES = %w[GeneratedBat GeneratedWall GeneratedHero GeneratedBoss GeneratedChosen].freeze

    attr_reader :passes, :rooms

    def initialize(random)
      @random = random
      @lines = []
      @indent = 2
      @line = 0
      @made = 0
    end

    def program
      @tight = chance(0.5)
      # With two classes of value in the value places, each is in a room; with one, none is.
      @two_values = chance(0.3)
      @bosses = chance(0.5)
      @spot = ->(x) { chance(0.5) && @two_values ? "GeneratedClose.new(#{x})" : "GeneratedSpot.new(#{x}, #{rand(0..3)})" }
      setup
      line("game_loop do")
      @indent += 2
      line("a += 1")
      line("log = ((log * 3) + (only ? only.hp : 3) + (@held ? @held.worth : 4)) % 100_003")
      rand(3..8).times { statement(0, []) }
      churn if @tight
      settle
      @indent -= 2
      line("end")
      line("end")
      @passes = @tight ? TIGHT_PASSES : LOOSE_PASSES
      @rooms = @tight ? LOOSE_ROOMS.transform_values { @made + 12 } : LOOSE_ROOMS
      "#{@lines.join("\n")}\n"
    end

    private

    def rand(range) = @random.rand(range)
    def pick(items) = items[rand(items.size)]
    def chance(share) = @random.rand < share
    def line(text) = @lines << "#{' ' * @indent}#{text}"

    def setup
      @lines << "proc do"
      line("@hero = GeneratedHero.new(self, #{rand(1..9)})")
      line("@other = GeneratedHero.new(self, #{rand(1..9)})")
      line("boss = GeneratedBoss.new(self, #{rand(1..9)})")
      line("@boss2 = GeneratedBoss.new(self, #{rand(1..9)})")
      line("@bat = nil")
      line("walled = #{pick(['nil', 'GeneratedWall.new(2, nil, 1)'])}")
      line("@p = #{pick(%w[@hero boss @other GeneratedBat.new(2) GeneratedWall.new(4,nil,2)])}")
      line("q = #{pick(['@hero', 'GeneratedWall.new(3, nil, 2)', 'boss', '@p'])}")
      line("@r = #{pick(%w[nil nil @p @other])}")
      line("s = #{pick(%w[nil q])}")
      line("keeper = GeneratedKeeper.new")
      line("keeper.one = #{pick(%w[nil q @hero])}")
      line("@v = #{pick(['nil', 'GeneratedSpot.new(1, 2)'])}")
      line("w = #{pick(['nil', @spot.call(3)])}")
      line("a = #{rand(0..3)}")
      line("b = #{rand(0..9)}")
      line("n = nil")
      line("log = 0")
      line("only = nil")
      line("holds = GeneratedHolds.new(#{pick(['GeneratedBat.new(4)', '@other'])})")
      line("@held = #{pick(['nil', 'GeneratedWall.new(1, nil, 1)'])}")
      line("func(:shuffle) { #{pick(['@p, q = q, @p', '@r = @p', 's = @r', 'keeper.flip', '@r = nil'])} }")
    end

    # Objects made and let go of on every pass, so one kept too long fills its room.
    def churn
      @made += 6
      line("@r = a.even? ? GeneratedBat.new(a % 7) : GeneratedWall.new(a % 5, nil, 1)")
      line("keeper.take(a % 3 == 0 ? GeneratedBat.new(a % 4) : GeneratedWall.new(1, nil, a % 4))")
      line("s = @r if a % 5 == 0")
      line("@bat = GeneratedBat.new(a % 9)")
      line("@p = a % 4 == 0 ? @bat : GeneratedWall.new(a % 3, nil, 2)")
      line("w = #{@spot.call('a % 6')} if a % 3 == 1")
      line("@v = w if a % 4 == 2")
    end

    def settle
      ONE_KIND.each_key { |one| line("log = ((log * 3) + (#{one} ? #{one}.hp : 5) + (#{one} == @r ? 1 : 2) + (s == #{one} ? 4 : 5)) % 100_003") }
      (SURE + MAYBE.map { |one| "(#{one} || @hero)" }).each do |one|
        line("log = ((log * 3) + #{one}.hp + #{one}.worth + #{one}.kin.hp + (#{one}.maybe || 5) + (#{one}.heavy? ? 1 : 2)) % 100_003")
      end
      MAYBE.each { |one| line("log = ((log * 3) + (#{one}.nil? ? 1 : 2) + (#{one}.is_a?(GeneratedBat) ? 4 : 5) + (#{one}.equal?(@p) ? 7 : 8)) % 100_003") }
      VALUES.each { |one| line("log = ((log * 3) + (#{one} ? #{one}.sum : 9)) % 100_003") }
      line("b = b.clamp(-100, 100)")
      line("log = (log + (n || 3)) % 100_003")
      line("n = n.clamp(-100, 100) if n")
    end

    def number = pick(["a", "b", rand(-2..6).to_s, rand(-2..6).to_s, "(a % 4)", "#{pick(SURE)}.hp"])

    def test
      one = pick(SURE)
      maybe = pick(MAYBE)
      pick(["a % #{rand(2..4)} == #{rand(0..1)}", "b > #{rand(-2..6)}", "#{one}.is_a?(#{pick(CLASSES)})", "#{maybe}.is_a?(#{pick(CLASSES)})", "#{maybe}.nil?", maybe, "!#{maybe}",
            "#{one} == #{any}", "#{maybe} == #{any}", "#{any}.equal?(#{one})", "#{maybe} != #{any}", "#{one}.heavy?", "#{one}.same?(#{any})", "#{one}.seen?(#{any})", "#{maybe}&.heavy?",
            "#{one}.instance_of?(#{pick(CLASSES.first(4))})", "#{one}.eql?(#{any})", "(#{maybe} && #{maybe}.hp > #{rand(0..4)})", "#{one}.mood == #{pick(%w[:idle :run nil])}",
            "#{one_kind} == #{any}", "#{any} == #{one_kind}", "#{maybe}.equal?(#{one_kind})", "#{one_kind} != #{maybe}", "boss == @boss2", "#{any} == @boss2",
            "#{pick(VALUES)} == #{pick(VALUES)}", "#{pick(VALUES)}.nil?", "(#{maybe} == #{one} || #{maybe}.nil?)"])
    end

    def one_kind = pick(ONE_KIND.keys)

    # An object, or nil.
    def any = pick([*SURE, *MAYBE, *MAYBE, one_kind, one_kind, "@hero", "boss", "@other", "@boss2", "nil", "keeper.both", "(#{pick(MAYBE)} || #{pick(SURE)})", "#{pick(SURE)}.mate", "#{pick(SURE)}.kin"])

    # An object, never nil.
    def sure(loops = [0, 0])
      made = loops.size > 1 || (@tight && loops.any?) ? [] : [made_one, made_one]
      pick([*SURE, *SURE, "@hero", "boss", "@other", "@boss2", "(#{one_kind} || boss)", "(#{pick(MAYBE)} || #{pick(SURE)})", "#{pick(SURE)}.kin", "keeper.pick(#{pick(MAYBE)}, #{pick(SURE)})",
            "#{pick(SURE)}.weaker(#{any})", "(#{test} ? #{pick(SURE)} : @hero)", "keeper.early(#{pick(SURE)}, #{number})", *made])
    end

    def made_one
      @made += 1
      mate = @tight ? "nil" : pick(["nil", any])
      pick(["GeneratedBat.new(#{number}, #{mate})", "GeneratedWall.new(#{number}, #{mate}, #{rand(0..6)})", "#{pick(SURE)}.turn(#{rand(0..5)})", "#{pick(SURE)}.grow(#{rand(0..4)})"])
    end

    def statement(depth, loops)
      @line += 1
      kinds = %i[give give give hurt hurt number number value value local keep swap one_kind left]
      kinds += %i[mates mates] unless @tight
      kinds += %i[if if case case_object times while] if depth < 3
      kinds << :func if loops.empty? && depth.zero?
      kinds << (loops.empty? ? :pass_next : :jump)
      case pick(kinds)
      when :one_kind then one_of_kind(loops)
      when :left
        one = pick([*SURE, *MAYBE])
        line(pick(["#{pick(%w[only @held])} = #{one} unless #{one}.is_a?(#{pick(CLASSES.first(3))})", "#{pick(%w[only @held])} = #{one} if #{one}.is_a?(#{pick(CLASSES.first(3))})",
                   "#{pick(%w[only @held])} = nil if #{test}", "only&.hurt(1)", "@held&.hp += 1", "@once ||= #{pick(['GeneratedBat.new(3)', 'GeneratedWall.new(2, nil, 4)', pick(SURE)])}",
                   "#{pick([*SURE, *MAYBE])} = @once || #{pick(SURE)}", "b = @once ? @once.hp.clamp(-50, 50) : 5", "@once&.hurt(1)",
                   "@twin ||= @hero\n@twin.hurt(1)\nb = @twin.hp", "@twin ||= @hero", "@twin ||= @hero if #{test}", "b = @twin ? 1 : 2", "@mine ||= holds.part\n@mine.hp += 1\nlog += holds.part.hp",
                   "#{pick([*SURE, *MAYBE])} = (@mine ||= holds.part)"]))
      when :give then give(loops)
      when :hurt
        at = @line
        line(pick(["#{pick(SURE)}.hurt(#{rand(0..4)})", "#{pick(MAYBE)}&.hurt(#{rand(0..4)})", "#{pick(SURE)}.hp += #{rand(-2..2)}", "#{pick(MAYBE)}.hp -= 1 if #{pick(MAYBE)} && false",
                   "#{sure}.hurt(#{number}.clamp(-3, 3))", "h#{at} = #{pick(SURE)}; h#{at}.hp = (h#{at}.hp + (b += 1)).clamp(-50, 50)",
                   "h#{at} = #{any}; h#{at}.hurt(1) if h#{at}", "b = #{pick(SURE)}.hurt((#{pick(SURE)} = #{pick(SURE)}) ? #{rand(0..3)} : 4)",
                   "#{pick(SURE)}.bat_only if #{pick(SURE)}.is_a?(GeneratedBat) && false", "#{one = pick(SURE)}.thick += 1 if #{one}.is_a?(GeneratedWall)",
                   "b += #{one = pick(MAYBE)}.bat_only if #{one}.is_a?(GeneratedBat)"]))
        line("b = b.clamp(-100, 100)")
      when :number
        line(pick(["b = #{pick(SURE)}.worth", "b = #{pick(MAYBE)}&.worth || #{number}", "n = #{pick(SURE)}.maybe", "n = #{pick(MAYBE)}&.maybe", "b = #{sure}.hp", "b = #{test} ? #{number} : #{number}",
                   "b += #{pick(SURE)}.hp if #{test}", "n ||= #{pick(SURE)}.maybe", "b = (#{pick(MAYBE)} || #{pick(SURE)}).worth", "b = #{pick(SURE)}.equal?(#{any}) ? 1 : 2",
                   "b = case #{pick(SURE)}.mood when :idle then 1 when nil then 2 else 3 end", "b = #{test} && #{test} ? 4 : 5", "b = !(#{test} || #{test}) ? 6 : 7"]))
        line("b = b.clamp(-100, 100)")
        line("n = n.clamp(-100, 100) if n")
      when :value then value(loops)
      when :local then local(loops)
      when :keep
        line(pick(["keeper.take(#{any})", "keeper.take(#{sure(loops)})", "keeper.drop", "keeper.flip", "keeper.one = keeper.two", "keeper.two ||= #{sure}", "keeper.one &&= #{any}",
                   "keeper.one = nil if #{test}"]))
      when :swap then line(pick(["@p, q = q, @p", "@r, s = s, @r", "@p, @r = (@r || q), @p", "keeper.one, s = s, keeper.one", "@v, w = w, @v"]))
      when :mates
        line(pick(["#{pick(SURE)}.mate = #{any}", "#{pick(SURE)}.meet(#{any})", "#{pick(SURE)}.part!", "#{pick(MAYBE)}&.mate = #{any}", "#{pick(SURE)}.mate ||= #{any}",
                   "#{pick(SURE)}.mate = nil if #{test}", "#{pick(SURE)}.mate.hurt(1) if #{pick(SURE)}.mate && false", "m#{@line} = #{pick(SURE)}.mate; m#{@line}.hurt(1) if m#{@line}",
                   "#{one = pick(SURE)}.mate = #{one}.mate&.mate", "#{one = pick(SURE)}.mate.hp += 1 if #{one}.mate", "@r = #{pick(SURE)}.mate"]))
      when :if
        line("#{pick(%w[if unless])} #{test}#{pick(['', '', " && #{test}", " || #{test}"])}")
        block(depth, loops)
        if chance(0.6)
          line("else")
          block(depth, loops)
        end
        line("end")
        line("log = (log + (#{one = pick(MAYBE)}.nil? ? 1 : #{one}.worth * 3)) % 100_003")
      when :case
        one = pick([*SURE, *MAYBE, *MAYBE])
        line("case #{one}")
        [*CLASSES, "nil", "#{pick(CLASSES)}, #{pick(CLASSES)}"].shuffle(random: @random).first(rand(1..3)).each do |given|
          line("when #{given}")
          line("  b = #{one}.bat_only % 100") if given == "GeneratedBat"
          line("  b = #{one}.hp") if given.match?(/\AGenerated\w+\z/)
          block(depth, loops)
        end
        line("else")
        line("  log = (log + (#{one}.nil? ? 11 : 12)) % 100_003")
        block(depth, loops)
        line("end")
        line("log = (log + (#{one} ? #{one}.worth * 5 : 13)) % 100_003")
      when :case_object
        line("case #{pick([*SURE, *MAYBE])}")
        line("when #{any}#{pick(['', ", #{any}"])}")
        block(depth, loops)
        line("else")
        block(depth, loops)
        line("end")
      when :times
        line("#{pick([rand(1..3).to_s, '(b.clamp(0, 3))'])}.times do |k#{depth}|")
        block(depth, [*loops, :block])
        line("end")
      when :while
        line("i#{depth} = 0")
        line("while i#{depth} < #{rand(1..3)}#{pick(['', " && !#{pick(MAYBE)}.nil?", " && #{pick(SURE)}.hp < 40"])}")
        line("  i#{depth} += 1")
        block(depth, [*loops, :while])
        line("end")
      when :func then line("call :shuffle")
      when :pass_next then line("next if #{test}")
      when :jump then line("#{pick(%w[next break])} if #{test}")
      end
    end

    def block(depth, loops)
      @indent += 2
      rand(1..3).times { statement(depth + 1, loops) }
      @indent -= 2
    end

    # A place of one class given an object of it, or nil, or a place of several where a test says it is of that class.
    def one_of_kind(loops)
      one, kind = ONE_KIND.to_a[rand(0..1)]
      other = pick([*SURE, *MAYBE])
      fresh = kind == "GeneratedBat" ? "GeneratedBat.new(#{number})" : "GeneratedWall.new(#{number}, nil, 2)"
      @made += 1 unless @tight && loops.any?
      fresh = one if loops.size > 1 || (@tight && loops.any?)
      line(pick(["#{one} = #{fresh}", "#{one} = nil", "#{one} = #{fresh} if #{test}", "#{one} = #{other} if #{other}.is_a?(#{kind})", "#{one} = nil if #{test}", "#{one}&.hurt(1)",
                 "#{pick(MAYBE)} = #{one}", "#{pick(MAYBE)} = #{one} if #{test}", "#{pick(SURE)} = #{one} || #{pick(SURE)}", "#{one} ||= #{fresh}", "b = #{one}.hp if #{one}"]))
      line("b = b.clamp(-100, 100)")
    end

    # A place given an object.
    def give(loops)
      at = @line
      line(pick(["#{pick(SURE)} = #{sure(loops)}", "#{pick(SURE)} = #{sure(loops)}", "#{pick(SURE)} = #{sure(loops)} if #{test}", "#{pick(MAYBE)} = #{any}", "#{pick(MAYBE)} = #{sure(loops)}",
                 "#{pick(MAYBE)} = nil", "#{pick(MAYBE)} = nil if #{test}", "#{pick(MAYBE)} = #{test} ? #{any} : #{any}", "#{pick(%w[@r s])} ||= #{sure(loops)}", "#{pick(%w[@r s])} &&= #{any}",
                 "#{pick(SURE)} = #{one = pick(MAYBE)} if #{one}", "g#{at} = #{any}; #{pick(SURE)} = g#{at} if g#{at}", "#{pick(SURE)} = #{pick(MAYBE)} || #{pick(SURE)}",
                 "#{pick(MAYBE)} = #{pick(MAYBE)} && #{any}", "#{pick(MAYBE)} = (#{pick(SURE)} = #{sure})", "o#{at} = @p; @p = #{sure(loops)}; o#{at}.hurt(1); b = o#{at}.equal?(@p) ? 1 : 2"]))
    end

    # A local of the pass that holds one of several, set on some paths or in a loop.
    def local(loops)
      at = @line
      line(pick(["l#{at} = #{sure(loops)} if #{test}; b = l#{at} ? l#{at}.hp : 3", "l#{at} = #{any}; b = l#{at}&.worth || 4; @r = l#{at}",
                 "if #{test} then l#{at} = #{sure(loops)} else l#{at} = #{sure} end; l#{at}.hurt(1); b = l#{at}.hp", "l#{at} = #{pick(SURE)}; 2.times { l#{at} = l#{at}.kin; l#{at}.hurt(1) }; b = l#{at}.worth",
                 "l#{at} = #{any}; j#{at} = 0; while l#{at} && j#{at} < 3; l#{at}.hp += 1; j#{at} += 1; l#{at} = l#{at}.mate; end; b = j#{at}",
                 "l#{at} = #{pick(SURE)}; #{pick(SURE)} = #{sure(loops)}; b = l#{at}.hp - l#{at}.worth", "l#{at} = nil; l#{at} = #{any} if #{test}; l#{at} ||= @hero; b = l#{at}.hp",
                 "l#{at} = [#{number}, #{pick(SURE)}.hp].max; b = l#{at}"]))
      line("b = b.clamp(-100, 100)")
    end

    # A small value, or nil.
    def value(loops)
      at = @line
      one, two = VALUES.shuffle(random: @random)
      @made += 2
      fresh = loops.size > 1 || (@tight && loops.any?) ? pick(VALUES) : @spot.call(number)
      sums = @two_values ? ["#{one} = #{one} + #{one} if #{one}.is_a?(GeneratedSpot) && #{loops.empty?}"] : ["#{one} = #{one} + #{one} if #{one} && #{loops.empty?}", "#{one} += #{two} if #{one} && #{two} && #{loops.empty?}"]
      line(pick([*sums, "#{one} = #{fresh}", "#{one} = #{fresh} if #{test}", "#{one} = nil", "#{one} = nil if #{test}", "#{one} = #{two}", "#{one} = #{one}", "#{one} = #{test} ? #{one} : nil", "#{one} = #{test} ? #{fresh} : nil", "#{one} ||= #{fresh}",
                 "#{one} &&= #{two}", "b = #{one}&.sum || 4", "v#{at} = #{one}; #{one} = #{fresh}; b = v#{at} ? v#{at}.sum : 2", "b = #{one} == #{two} ? 1 : 2", "b = #{one}.nil? ? 3 : #{one}.sum",
                 "v#{at} = #{fresh} if #{test}; b = v#{at} ? v#{at}.sum : 6; #{two} = v#{at}", "b = case #{one} when nil then 1 when GeneratedSpot then 2 else 3 end", "#{one} = #{two} || #{fresh}",
                 "b = #{one}.sum if #{one} && #{one}.sum > 2", "b = #{one} != #{two} ? 4 : 5", "#{one} = (#{one} ? nil : #{fresh})"]))
      line("b = b.clamp(-100, 100)")
    end
  end
end
