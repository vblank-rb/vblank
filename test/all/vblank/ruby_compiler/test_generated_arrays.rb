# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"

# A part the generated programs give an Array, which another name may hold too.
class GeneratedArrayKeeper
  def initialize(items) = @items = items

  attr_reader :items

  def bump(at, amount) = @items[at % @items.size] += amount
  def total = @items.sum

  def trim(most)
    @items.shift if @items.size > most
  end

  def push_if_room(value)
    return 0 if @items.size >= 8

    @items << value
    @items.size
  end
end

# Small programs made at random about the Arrays setup makes and per-frame code changes, each run as
# plain Ruby and as the game on the plain Ruby compiler, for a few passes, and compared name for name
# (RubyAnswers#agrees): a fixed Array held by two locals and a part, an Array that grows and shrinks
# held by a local, a part and the game block, an Array of fractions, and rows inside an Array. Their
# items are read and written at places at the edges (the first, the last, negative ones, one past a
# test of the size), inside tests, loops, walks of the Array itself and of another, expressions that
# read an item and change it, and the right sides of `&&` and `||`.
#
# A place Ruby would give nil at is never drawn, since the game stops there (test_arrays.rb). Seeds,
# counts and kept programs are as in test_generated_programs.rb: GENERATED_SEED, GENERATED_PROGRAMS,
# GENERATED_KEEP.
class TestGeneratedArrays < Minitest::Test
  include RubyAnswers

  PROGRAMS_DRAWN = 12
  PASSES = 4
  READS = %i[a b c xs q sx sq sk sf sr].freeze

  def test_generated_array_programs_answer_as_ruby_does
    seed = Integer(ENV.fetch("GENERATED_SEED", Random.new_seed % 1_000_000))
    count = Integer(ENV.fetch("GENERATED_PROGRAMS", PROGRAMS_DRAWN))
    puts "Generated arrays: GENERATED_SEED=#{seed} GENERATED_PROGRAMS=#{count}"
    random = Random.new(seed)
    failures = in_folder do |folder|
      Array.new(count) do |at|
        source = ProgramMaker.new(random).program
        path = File.join(folder, "generated_array_#{at}.rb")
        File.write(path, source)
        failure(made_block(source, path), "program #{at} of GENERATED_SEED=#{seed}", source)
      end.compact
    end
    assert_empty failures, [*failures.map { |each| each.lines.first }, *failures.first(2)].join("\n")
  end

  private def in_folder(&)
    kept = ENV.fetch("GENERATED_KEEP", nil)
    return Dir.mktmpdir("generated_arrays", &) unless kept

    Dir.mkdir(kept) unless Dir.exist?(kept)
    yield kept
  end

  private def failure(game, name, source)
    agrees(name, reads: READS, passes: PASSES, on: COMPILER, &game)
    nil
  rescue Minitest::Assertion, StandardError => e
    "#{name}: #{e.class}: #{e.message.lines.first(2).join.strip}\n#{source}"
  end

  private def made_block(source, path)
    # A generated game, written to a file of its own so the compiler reads its tree as a game's.
    eval(source, empty_binding, path, 1) # rubocop:disable Security/Eval -- the program this test made
  end

  private def empty_binding = binding

  private def answer_parts = [*super, "GeneratedArrayKeeper"]

  # Writes one program as Ruby source: `proc do ... end` holding setup and a `game_loop`.
  class ProgramMaker
    NAMES = %w[a b c].freeze
    MOST_DEPTH = 3

    def initialize(random)
      @random = random
      @lines = []
      @indent = 2
      @walking = []
      @counter = 0
    end

    def program
      line("proc do")
      @indent += 2
      setup
      line("game_loop do")
      @indent += 2
      line("a += 1")
      rand(3..7).times { statement(0, []) }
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
    def line(text) = @lines << "#{' ' * @indent}#{text}"

    def setup
      @fixed = pick([3, 4, 5, 8])
      NAMES.each { |name| line("#{name} = #{rand(-3..5)}") }
      line("xs = [#{Array.new(@fixed) { rand(-5..9) }.join(', ')}]")
      line("ys = xs")
      line("q = Array.new(capacity: 8)")
      rand(0..3).times { line("q << #{rand(-5..9)}") }
      line("@gq = q")
      line("fixed_keeper = GeneratedArrayKeeper.new(#{pick(['xs', "[#{rand(1..9)}, #{rand(1..9)}]"])})")
      line("keeper = GeneratedArrayKeeper.new(#{pick(['q', 'Array.new(1, 4, capacity: 8)'])})")
      line("fs = [0.5, 1.25, -0.75]")
      line("rows = [[1, 2, 3], [4, 5, 6]]")
      line("sx = sq = sk = sf = sr = 0")
    end

    # What every pass ends with: each number held near nought, every Array changed and read into a
    # number.
    def settle
      NAMES.each { |name| line("#{name} = #{name}.clamp(-1000, 1000)") }
      line("xs.each_with_index { |x, at| xs[at] = x.clamp(-500, 500) }")
      line("q.each_with_index { |x, at| q[at] = x.clamp(-500, 500) }")
      line("fixed_keeper.items[0] = fixed_keeper.items[0].clamp(-500, 500)")
      line("keeper.trim(6)")
      line("keeper.push_if_room(1)")
      line("q << 1 if q.empty?")
      line("fs[2] += 0.0")
      line("fs[0] = 0.5 if fs[0] > 4.0 || fs[0] < -4.0")
      line("sx = xs.sum + (xs[0] * 3) + (xs[-1] * 5) + (xs.max * 7) + (xs.min * 11)")
      line("sq = q.size * 1000")
      line("q.each_with_index { |x, at| sq += x * (at + 1) }")
      line("sk = keeper.items.size + keeper.total + (fixed_keeper.total * 3)")
      line("sf = (fs.sum > 1.0 ? 1 : 0) + (fs.max == 1.25 ? 2 : 0) + (fs.include?(0.5) ? 4 : 0)")
      line("rows.each { |row| row[0] += 1 }")
      line("sr = rows[0].sum + (rows[1].sum * 10)")
    end

    def statement(depth, loops)
      kinds = %i[fixed fixed fixed queue queue queue part fraction row answer answer]
      kinds += %i[if if walk walk while times] if depth < MOST_DEPTH
      kinds << :jump unless loops.empty?
      case pick(kinds)
      when :fixed then fixed(loops)
      when :queue then queue(loops)
      when :part
        line(pick(["fixed_keeper.bump(#{number(loops)}, #{small})", "keeper.push_if_room(#{number(loops)})", "keeper.trim(#{rand(0..4)})",
                   "#{pick(NAMES)} = fixed_keeper.total", "#{pick(NAMES)} = keeper.push_if_room(#{small})"]))
        hold
      when :fraction
        line(pick(["fs[#{place(3, loops)}] += 0.25", "fs[0] = fs[1] + 0.5", "#{pick(NAMES)} += 1 if fs[#{place(3, loops)}] > 0.6",
                   "fs.each { |f| #{pick(NAMES)} += 1 if f < 0.0 }", "fs[1] = fs.max"]))
        line("fs[1] = 1.25 if fs[1] > 3.0")
        line("fs[2] = -0.75 if fs[2] > 3.0")
      when :row then line("rows[#{rand(0..1)}][#{place(3, loops)}] #{pick(%w[+= =])} #{small}")
      when :answer then answer(loops)
      when :if
        line("if #{condition(loops)}")
        block(depth + 1, loops)
        if rand(0..1).zero?
          line("else")
          block(depth + 1, loops)
        end
        line("end")
      when :walk then walk(depth, loops)
      when :while then while_loop(depth, loops)
      when :times
        name = fresh("k")
        line("#{pick([rand(1..4).to_s, 'q.size', 'xs.size', "#{pick(NAMES)}.clamp(0, 3)"])}.times do |#{name}|")
        block(depth + 1, [*loops, name])
        line("end")
      when :jump
        word = pick(%w[break next])
        name = pick(NAMES)
        line(pick(["#{name} += (#{condition(loops)} ? (#{word}) : #{small})", "if (#{condition(loops)}) && (#{word}) then xs[0] += 1 else q.pop end",
                   "xs[#{place(@fixed, loops)}] = ((#{condition(loops)}) ? #{small} : (#{word}))", "((#{condition(loops)}) && (#{word})) || q.shift",
                   "#{word} if #{condition(loops)}", "(#{condition(loops)}) && #{word}", "(#{condition(loops)}) or #{word}"]))
        line("#{name} = #{name}.clamp(-1000, 1000)")
      end
    end

    def block(depth, loops)
      @indent += 2
      rand(1..3).times { statement(depth, loops) }
      @indent -= 2
    end

    def fresh(stem) = "#{stem}#{@counter += 1}"

    # Every number an Array may hold, near nought at once: a loop could otherwise double one past 32 bits.
    def hold
      NAMES.each { |name| line("#{name} = #{name}.clamp(-1000, 1000)") }
      line("fixed_keeper.items[0] = fixed_keeper.items[0].clamp(-500, 500)")
    end

    def fixed(loops)
      name = pick(%w[xs ys])
      at = place(@fixed, loops)
      line(pick(["#{name}[#{at}] = #{number(loops)}", "#{name}[#{at}] += #{small}", "#{name}[#{at}] -= #{number(loops)}",
                 "#{pick(NAMES)} = #{name}[#{at}] + (#{name}[#{at}] += #{small})",
                 "#{pick(NAMES)} = (#{name}[#{at}] = #{small})",
                 "#{name}[#{at}] = #{name}[#{place(@fixed, loops)}] + #{small}",
                 "xs[#{place(@fixed, loops)}] += (ys[#{at}] = #{small})"]))
      line("xs.each_with_index { |x, at| xs[at] = x.clamp(-500, 500) }") unless loops.empty?
    end

    def queue(loops)
      name = pick(%w[q @gq])
      line(pick(["#{name} << #{number(loops)} if #{name}.size < 8", "#{name}.push(#{small}).push(#{small}) if #{name}.size < 7",
                 "#{name}.shift", "#{name}.pop", "#{pick(NAMES)} = #{name}.shift unless #{name}.empty?",
                 "#{pick(NAMES)} += #{name}.pop + #{name}.size if #{name}.size > 0", "#{name}.clear if #{condition(loops)}",
                 "#{name}[#{place('q.size', loops)}] += #{small} unless q.empty?", "q[-1] = #{number(loops)} if q.size >= 1",
                 "q[0] += (q.size > 1 ? (q.pop).clamp(-9, 9) : 1) unless q.empty?",
                 "#{name} << #{name}.shift << #{small} if #{name}.size.between?(1, 6)"]))
      line("a = a.clamp(-1000, 1000)")
    end

    # A number read from the Arrays, or asked of them.
    def answer(loops)
      name = pick(NAMES)
      at = number(loops)
      line(pick(["#{name} = xs[#{place(@fixed, loops)}]", "#{name} = xs.sum - ys.max", "#{name} = q.sum + q.size",
                 "#{name} += 1 if #{at} < q.size && #{at} >= 0 && q[#{at}] > #{small}",
                 "#{name} += 2 if q.empty? || q.first < q[-1] || q.max > #{small}",
                 "#{name} = xs.include?(#{number(loops)}) ? 1 : 2", "#{name} = q.include?(#{small}) ? 3 : 4",
                 "#{name} = (#{at} < #{@fixed} && #{at} >= -#{@fixed}) ? xs[#{at}] : #{small}",
                 "#{name} = rows[#{rand(0..1)}][#{place(3, loops)}] + rows[1].last",
                 "#{name} = case #{at} when xs[0], xs[#{place(@fixed, loops)}] then 5 else 6 end",
                 "#{condition(loops)} and xs[#{place(@fixed, loops)}] = #{small}", "#{condition(loops)} && q.shift",
                 "#{name} = q[-1] + q[q.size - 1] - q.first unless q.empty?"]))
      line("#{name} = #{name}.clamp(-1000, 1000)")
    end

    def walk(depth, loops)
      item = fresh("x")
      at = fresh("n")
      held = pick(["q", "xs", "ys", "@gq", "rows[#{rand(0..1)}]", "keeper.items"])
      if rand(0..1).zero?
        line("#{held}.each do |#{item}|")
        inner = [*loops, item]
      else
        line("#{held}.each_with_index do |#{item}, #{at}|")
        inner = [*loops, item, at]
      end
      block(depth + 1, inner)
      # A walk of a queue that adds to it goes on for as long as it adds: it adds no more than its room.
      @indent += 2
      line("#{pick(NAMES)} += #{item}.clamp(-3, 3)")
      line("break if a > 900")
      line("q.pop if q.size > 6")
      @indent -= 2
      line("end")
    end

    def while_loop(depth, loops)
      name = fresh("i")
      line("#{name} = 0")
      line("while #{pick(["#{name} < q.size && q[#{name}] != #{small}", "#{name} < xs.size && xs[#{name}] > #{small}", "#{name} < #{rand(1..3)}"])}")
      @indent += 2
      line("#{name} += 1")
      @indent -= 2
      block(depth + 1, [*loops, name])
      line("end")
    end

    # A place in an Array of +size+ items (a number, or the game's words for one), at its edges often.
    def place(size, loops)
      worked = ["#{number(loops)} % #{size}", "-1 - (#{number(loops)} % #{size})", "(#{number(loops)} + #{small}) % #{size}"]
      return pick(worked) unless size.is_a?(Integer)

      pick([*worked, *worked, "#{number(loops)}.clamp(-#{size}, #{size - 1})", "0", "-1", "-#{size}", (size - 1).to_s,
            *("#{number(loops)} & #{size - 1}" if [4, 8].include?(size))])
    end

    def small = rand(-3..5).to_s

    def number(loops) = pick([*NAMES, *NAMES, *loops, "xs[0]", "xs[-1]", "xs.size", small])

    def condition(loops)
      pick(["#{number(loops)} > #{small}", "q.size > #{rand(0..4)}", "xs[#{place(@fixed, loops)}] < #{number(loops)}", "q.empty?",
            "!q.empty? && q.last > #{small}", "xs.include?(#{small}) || q.size == 2", "#{number(loops)}.even?",
            "fs[#{place(3, loops)}] > 0.5", "(q.size < 3 && a > 0) || (q.size > 3 && q[2] > b)"])
    end
  end
end
