# frozen_string_literal: true

require_relative "program"

# A point the generated methods hand on: the one they were handed, or a new one at a call.
GeneratedPoint = Struct.new(:x, :y)

module CompilerRandom
  # Two or three methods that call one another in a circle, each call one level lower, with lambdas
  # over their locals handed to a walker that calls itself, and points or numbers handed on. A call
  # has a number of its own for every local, as in Ruby, and what a lambda writes to it from
  # further in stays.
  class SelfCalls < Program
    READS = %i[a k].freeze
    PASSES = 4
    ROOMS = { GeneratedPoint => 250 }.freeze

    def source
      id = rand(1_000_000_000)
      @names = Array.new(pick([2, 2, 3])) { |at| "circled#{id}_#{at}" }
      @walk = "walked#{id}"
      @points = chance(0.65)
      @lambdas = 0
      super
    end

    private

    def setup
      @names.each_with_index { |name, at| circled(name, @names[(at + 1) % @names.size]) }
      line("def #{@walk}(k, f)")
      nested do
        line("return if k <= 0")
        line("")
        line("f.call(k)")
        line("#{@walk}(k - 1, f)")
      end
      line("end")
      line("@point = GeneratedPoint.new(#{small}, #{small})") if @points
      line("a = k = 0")
    end

    def pass
      line("k += 1")
      line("a = ((a * 3) + #{@names.first}(k.clamp(0, 3), #{@points ? '@point' : small})) % 997")
    end

    # A method of the circle, which calls +after+ at least once.
    def circled(name, after)
      line("def #{name}(n, z)")
      nested do
        line("return #{pick([small, handed, 'n'])} if n <= 0")
        line("")
        line("r = #{small}")
        line("s = #{pick([small, handed, 'n'])}")
        line("r += #{call_of(after)}") if chance(0.5)
        lambda_over([], after)
        rand(1..3).times { statement(0, after) }
        line("((r * 3) + s#{" + #{handed}" if chance(0.6)}) % 97")
      end
      line("end")
    end

    def statement(depth, after)
      case pick(%i[add add max lambda lambda lambda times when touch])
      when :add then line("#{local} += #{sum([], after)}")
      when :max then line("#{one = local} = [#{one}, #{sum([], after)}].max")
      # A lambda is written only where every way through the method comes to it.
      when :lambda then depth.zero? ? lambda_over([], after) : line("#{local} += #{sum([], after)}")
      when :times
        line("#{pick(%w[2.times n.times])} do |i#{depth}|")
        nested { line("#{local} += #{sum(["i#{depth}"], after)}") }
        line("end")
      when :when
        line("if #{pick(['n > 1', 'r.odd?', 's > 2', "#{handed}.even?"])}")
        nested { statement(depth + 1, after) }
        line("end")
      when :touch
        line(@points && chance(0.6) ? change([]) : "#{local} = (#{local} + #{handed}) % 97")
      end
      line("r %= 997")
      line("s %= 997")
    end

    # A lambda that writes a local of the method, handed to the walker where it is written, maybe
    # with another walk inside it.
    def lambda_over(names, after)
      v = "v#{@lambdas += 1}"
      seen = [*names, v]
      body = Array.new(pick([1, 1, 2])) { "#{local} #{pick(['+=', '+=', '='])} #{sum(seen, after)}" }
      body << "#{local} = [#{local}, #{term(seen)}].max" if chance(0.15)
      body.insert(rand(0..body.size), change(seen)) if @points && chance(0.25)
      if chance(0.25)
        inner = "y#{@lambdas}"
        body << "#{@walk}(#{v} & 1, ->(#{inner}) { #{local} += #{sum([*seen, inner], after)} })"
      end
      line("#{@walk}(#{pick(['n', 'n', '2'])}, ->(#{v}) { #{body.join('; ')} })")
      line("r %= 997")
      line("s %= 997")
    end

    def local = pick(%w[r s])

    # A change to a field of the point the method was handed, which whoever made it sees.
    def change(names) = pick(["z.x = (z.x + 1) % 31", "z.y = (z.y + #{term(names)}) % 31"])

    # What the method was handed, read.
    def handed = @points ? pick(%w[z.x z.y]) : "z"

    def term(names) = pick([small, "n", "r", "s", handed, handed, *names, *names])

    # One or two terms, and at most one call, so a program does not run for ever.
    def sum(names, after)
      called = chance(0.3) ? call_of(chance(0.6) ? after : pick(@names), names) : nil
      parts = [term(names), called || (chance(0.5) ? term(names) : nil)].compact.shuffle(random: @random)
      return "((#{parts.join(' * ')}) % 89)" if chance(0.1)

      parts.join(pick([" + ", " + ", " - "]))
    end

    # A call one level lower than the method is at, or than the walk's turn is.
    def call_of(name, names = [])
      turn = names.grep(/\Av/).last
      depth = turn && chance(0.5) ? "[#{turn}, n].min - 1" : pick(["n - 1", "n - 1", "n - 2"])
      "#{name}(#{depth}, #{argument(names)})"
    end

    def argument(names)
      other = names.last || "n"
      return pick(["z", "n", "z + 1", "#{other} + 2", "r % 13", small]) unless @points

      pick(["z", "z", "GeneratedPoint.new(n, #{other})", "GeneratedPoint.new(#{other}, n + 2)",
            "GeneratedPoint.new(z.x + 1, z.y)", "GeneratedPoint.new(r % 13, s % 13)"])
    end
  end
end
