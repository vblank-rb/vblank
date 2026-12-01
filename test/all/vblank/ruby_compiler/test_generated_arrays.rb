# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"

# A part the generated programs give an Array, which another name may hold too.
class GeneratedArrayKeeper
  def initialize(items)
    @items = items
    @best = 1
  end

  attr_reader :items
  attr_accessor :best

  def item(at) = @items[at]
  def take = @items.pop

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
# Others the game only reads, at places it works out: numbers, flags, Symbols, fractions, some with nil beside
# them, one of more than 64 items, held by locals, a part and written out. Some programs have a line, met after the
# reads, that changes one of them through one of its names.
#
# Items past either end, and those an empty Array has none of, are read where the program tells nil from
# a number: kept in numbers of the game, a part's field and locals, tested, compared, chosen by `||`, and
# the test of a loop. A nil used as a number is never drawn, since Ruby raises there. Seeds,
# counts and kept programs are as in test_generated_programs.rb: GENERATED_SEED, GENERATED_PROGRAMS,
# GENERATED_KEEP.
class TestGeneratedArrays < Minitest::Test
  include RubyAnswers

  PROGRAMS_DRAWN = 12
  PASSES = 4
  READS = %i[a b c sx sq sk sf sr sm st].freeze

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
      rand(4..8).times { statement(0, []) }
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
      line("ns = #{pick(['Array.new(4)', '[nil, 3, nil, -1]', '[2, 1, 0, 5]'])}")
      line("@ns = ns")
      line("nq = Array.new(capacity: 8)")
      line("nq << #{pick(%w[nil 2])}") if rand(0..1).zero?
      line("gaps = GeneratedArrayKeeper.new(nq)")
      line("mb = #{pick(%w[2 nil])}")
      line("@mb = 4")
      line("sx = sq = sk = sf = sr = sm = st = 0")
      tables
    end

    # The Arrays that a program only reads, all but the one it changes.
    def tables
      @table_size = pick([2, 3, 4, 7, 8])
      @long_size = pick([65, 70, 100])
      line("ts = [#{Array.new(@table_size) { rand(0..9).zero? ? pick(%w[300 -129 40000]) : rand(-5..9) }.join(', ')}]")
      line("us = ts")
      line("tabled = GeneratedArrayKeeper.new(ts)")
      line("flags = [#{Array.new(@table_size) { pick(%w[true false]) }.join(', ')}]")
      line("kinds = [#{Array.new(@table_size) { pick(%w[:fire :ice :rock]) }.join(', ')}]")
      line("gapped = [#{Array.new(@table_size) { pick(%w[nil 1 2 -4]) }.join(', ')}, 6]")
      line("gapped_flags = [true, nil, false]")
      line("gapped_kinds = [nil, :ice, :fire]")
      line("slopes = [0.5, -1.25, 2.0]")
      line("long = Array.new(#{@long_size}) { |n| ((n * #{rand(3..40)}) % 23) - 11 }")
      line("long_flags = Array.new(#{@long_size}) { |n| n % #{rand(2..4)} == 0 }")
      line("@mode = :ice")
      line("@lit = false")
      line("func(:change_late) { #{pick(%w[us tabled.items])}[0] += 1 }") if (@change = pick([nil, nil, nil, :call, :line, :long, :once])) == :call
    end

    # A line, walked after all that read it, that changes an Array the rest of the program reads.
    def change_late
      case @change
      when :call then line("call :change_late")
      when :line then line(pick(["us[a % #{@table_size}] += 1", "tabled.bump(a, 1)", "ts << 4 if ts.size < #{@table_size + 2} && a > 2", "gapped[a % 3] = nil"]))
      when :long then line(pick(["long[a % 65] = b.clamp(-9, 9)", "long.each_with_index { |x, at| long[at] = (x + 1).clamp(-11, 11) if at.even? }"]))
      when :once then line(pick(["once { us[1] = 7 }", "once { tabled.items[0] = 3 }"]))
      end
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
      line("xs.each_with_index { |x, at| sx = ((sx * 7) + (x * (at + 1))) % 1_000_003 }")
      line("sq = q.size * 1000")
      line("q.each_with_index { |x, at| sq += x * (at + 1) }")
      line("sk = keeper.items.size + keeper.total + (fixed_keeper.total * 3)")
      line("sf = (fs.sum > 1.0 ? 1 : 0) + (fs.max == 1.25 ? 2 : 0) + (fs.include?(0.5) ? 4 : 0)")
      line("mb = mb.clamp(-500, 500) if mb")
      line("@mb &&= @mb.clamp(-500, 500)")
      line("keeper.best = keeper.best.clamp(-500, 500) unless keeper.best.nil?")
      line("sm = ((sm * 3) + (mb || 11) + ((@mb || 12) * 3) + (keeper.best.nil? ? 13 : keeper.best * 5) + (q[4] || 14) + (xs[a] || 15)) % 100_003")
      line("ns.each_with_index { |x, at| ns[at] = x.clamp(-500, 500) if x }")
      line("ns.each { |x| sm = ((sm * 3) + (x || 21)) % 100_003 }")
      line("nq.shift if nq.size > 5")
      line("nq.each_with_index { |x, at| nq[at] = x&.clamp(-500, 500) }")
      line("nq.each_with_index { |x, at| sm = ((sm * 3) + (x.nil? ? 22 : x * (at + 1))) % 100_003 }")
      line("ns[0] = nil if a == -7")
      line("nq << nil if a == -8")
      line("sm = (sm + nq.size + (ns.count(nil) * 5) + (nq.index(nil) || 31) + (nq.include?(nil) ? 7 : 8)) % 100_003")
      change_late
      line("st = ((st * 3) + (ts[a % #{@table_size}] * 2) + (flags[b] ? 1 : 4) + (kinds[c] == :ice ? 5 : 7) + (long[a] || 9) + (@mode.nil? ? 1 : 2) + (@mode == :fire ? 3 : 6) + (@lit ? 8 : 10)) % 100_003")
      line("rows.each { |row| row[0] += 1 }")
      line("sr = rows[0].sum + (rows[1].sum * 10)")
    end

    def statement(depth, loops)
      kinds = %i[fixed fixed queue queue part fraction row answer maybe maybe gaps gaps table table table table]
      kinds += %i[if if walk walk while times] if depth < MOST_DEPTH
      kinds << :long if depth < MOST_DEPTH && loops.size < 2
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
      when :maybe then maybe(loops)
      when :gaps then gaps(loops)
      when :table then table(loops)
      when :long then long_walk(depth, loops)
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
                 "#{name} = q[-1] + q[q.size - 1] - q.first unless q.empty?",
                 "z = [xs[0], #{at}]; z << q.size; z[0] += 1; #{name} = z.sum", "z = []; q.each { |x| z << x if x > #{small} }; #{name} = z.size + (z.max || 2)", "z = Array.new(3) { |i| xs[i % #{@fixed}] }; z[#{place(3, loops)}] = #{small}; #{name} = z.sum",
                 "z = #{condition(loops)} ? xs : [#{small}, 1]; z[0] = #{small}; #{name} = z.sum", "z = [0] * (#{at} & 3); z << 1; #{name} = z.size", "z = (#{condition(loops)} ? q : keeper.items); #{name} = z.size + (z[0] || 7)"]))
      line("#{name} = #{name}.clamp(-1000, 1000)")
    end

    # What an Array may give nil for.
    def maybe_item(loops)
      pick(["xs[#{number(loops)}]", "ys[#{number(loops)}]", "q[#{number(loops)}]", "@gq[#{small}]", "q[q.size]", "xs[#{@fixed}]", "xs[-#{@fixed + 1}]", "q.first", "q.last", "q.max", "q.min",
            "q.pop", "q.shift", "@gq.shift", "keeper.item(#{number(loops)})", "keeper.take", "rows[1][#{number(loops)}]", "fixed_keeper.item(#{number(loops)})"])
    end

    # Arrays that hold nil beside numbers, given both, moved, walked and asked.
    def gaps(loops)
      name = pick(NAMES)
      held = pick(%w[mb @mb keeper.best])
      at = place(4, loops)
      row = pick(%w[ns @ns])
      queue = pick(%w[nq nq gaps.items])
      test = condition(loops)
      local = fresh("z")
      given = pick(["nil", number(loops), held, "#{row}[#{place(4, loops)}]", "#{queue}[#{small}]", "xs[#{number(loops)}]", "q.first", "(#{test} ? nil : #{small})", "(#{held} || #{small})"])
      line(pick(["#{row}[#{at}] = #{given}", "#{row}[#{at}] = #{given}", "#{row}[#{at}] = nil if #{test}", "#{row}[#{at}] ||= #{given}", "#{row}[#{at}] &&= #{given}", "#{name} = (#{row}[#{at}] ||= #{number(loops)}).clamp(-9, 9)",
                 "#{name} = #{row}[#{at}] || #{small}", "#{name} = #{row}[#{number(loops)}].nil? ? 1 : 2", "#{held} = #{row}[#{at}]", "#{name} += #{row}[#{at}].clamp(-9, 9) if #{row}[#{at}]",
                 "#{row}[0] += 1 if #{row}[0]", "#{row}[-1] -= #{small} unless ns[3].nil?", "if ns[0] then @ns[0] = nil if #{test}; #{name} = ns[0] || 7 end", "#{local} = ns[0]; ns[0] = ns[1]; ns[1] = #{local}",
                 "ns[0] = ns[(ns[0] || 2) & 3]", "#{queue} << #{given} if #{queue}.size < 8", "#{queue} << #{given} if #{queue}.size < 8", "#{queue} << #{queue}[-1] if nq.size.between?(1, 6)", "#{queue}.push(nil).push(#{small}) if nq.size < 6",
                 "#{queue}.compact!", "#{queue}.compact! if #{test}", "#{queue}.shift", "#{queue}.pop", "#{name} = #{queue}.pop || 4", "#{local} = #{queue}.shift; #{name} = #{local} ? #{local} : 9", "#{queue}.clear if #{test}",
                 "#{name} = #{queue}.first || 3", "#{name} = #{queue}.last.nil? ? 5 : 6", "#{name} = gaps.take || 8", "#{name} = gaps.item(#{number(loops)}) || 2", "#{held} = #{queue}.shift", "q << #{queue}.first if #{queue}.first && q.size < 8",
                 "#{row}.each { |#{local}| #{name} += #{local} ? #{local}.clamp(-2, 2) : 1 }", "#{queue}.each_with_index { |#{local}, n#{local}| next unless #{local}; #{name} += n#{local}; nq[n#{local}] = nil if #{test} }",
                 "#{row}.each { |#{local}| break if #{local}.nil?; #{name} += 1 }", "#{name} = ns.include?(#{pick(['nil', small, held, number(loops)])}) ? 1 : 2", "#{name} = nq.include?(#{pick(['nil', small])}) ? 3 : 4",
                 "#{name} = ns.count(nil)", "#{name} = nq.index(nil) || 5", "#{name} = case #{row}[#{at}] when nil then 1 when ns[0] then 2 when 1..3 then 3 else 4 end", "#{name} = ns[#{at}] == #{row}[#{place(4, loops)}] ? 1 : 2",
                 "#{name} = ns.sum.clamp(-50, 50) unless ns.include?(nil)", "#{name} = nq.max || 2 unless nq.include?(nil)", "while (#{local} = nq.pop); #{name} += 1; end"]))
      line("#{name} = #{name}.clamp(-1000, 1000)")
      line("#{held} = #{held}.clamp(-500, 500) if #{held}")
      line("ns.each_with_index { |x, at| ns[at] = x.clamp(-500, 500) if x }") unless loops.empty?
    end

    # Where an Array the game only reads has an item, or one of them.
    def table_item(loops)
      known = place(@table_size, loops)
      pick(["ts[#{known}]", "us[#{known}]", "tabled.item(#{known})", "tabled.items[#{known}]", "ts.fetch(#{known})", "ts.at(#{known})", "ts.dig(#{known})", "long[#{place(64, loops)}]",
            "[4, 8, 1][#{place(3, loops)}]", "(ts[#{number(loops)}] || #{small})", "ts.fetch(#{number(loops)}, #{number(loops)})", "(gapped[#{number(loops)}] || 3)", "ts[(ts[#{known}] % 2)]",
            "long[(#{number(loops)} & 7) + #{rand(0..3)}]", "ts[ts.size - 1 - (#{number(loops)} % #{@table_size})]", "(ts.fetch(#{number(loops)}, nil) || 4)", "xs.fetch(#{place(@fixed, loops)})", "q.fetch(#{number(loops)}, 6)"])
    end

    # The Arrays the game only reads, read into numbers, flags and Symbols.
    def table(loops)
      name = pick(NAMES)
      at = number(loops)
      known = place(@table_size, loops)
      local = fresh("w")
      test = condition(loops)
      line(pick(["#{name} = #{table_item(loops)}", "#{name} += #{table_item(loops)} - #{table_item(loops)}", "#{name} = #{table_item(loops)} + (#{name} += #{small}) + #{table_item(loops)}",
                 "#{local} = #{table_item(loops)}; #{name} += 1; #{name} = #{local} + #{name}", "xs[#{place(@fixed, loops)}] = #{table_item(loops)}.clamp(-400, 400)",
                 "#{name} += 1 if flags[#{pick([known, at])}]", "#{name} = flags[#{at}].nil? ? 3 : (flags[#{known}] ? 4 : 5)", "@lit = flags[#{pick([known, at])}]", "@lit = !flags[#{at}]", "@lit = gapped_flags[#{at}] || #{test}", "#{name} += 2 if @lit == flags[#{known}]",
                 "#{name} += 2 if flags[#{at}] && #{test}", "#{name} += 3 unless #{test} || flags[#{at}]", "#{name} = gapped_flags[#{place(3, loops)}].nil? ? 1 : 2", "@lit = flags.fetch(#{at}, #{test})", "#{name} += 1 if flags.fetch(#{known}) != @lit",
                 "@mode = kinds[#{pick([known, at])}]", "@mode = gapped_kinds[#{at}]", "#{name} = case kinds[#{pick([known, at])}] when :fire then 1 when :ice, nil then 2 else 3 end", "#{name} += 1 if kinds[#{at}] == kinds[#{known}]", "#{name} += 2 if @mode != kinds[#{at}]",
                 "#{local} = kinds[#{at}]; @mode = #{local} || :rock", "#{name} = kinds[#{known}] == :rock ? 1 : 2", "@mode = kinds.fetch(#{at}, :ice)", "#{name} = kinds[#{at}].nil? ? 6 : 7", "#{name} += 1 if kinds.include?(@mode)", "#{name} += 1 if %i[ice rock].include?(kinds[#{at}])",
                 "#{name} += 1 if ts.include?(#{at})", "#{name} += 2 if [1, 2, 3].include?(#{at})", "#{name} += 2 if long.include?(#{table_item(loops)})", "#{name} += 2 if gapped.include?(ts[#{at}])", "#{name} += 1 if flags.include?(#{test})", "#{name} += 1 if [0, 2.5, nil, :fire].include?(#{at})",
                 "#{name} = ts[#{at}] || 5", "#{name} = ts[#{at}].nil? ? 1 : 2", "#{name} += 1 if us[#{at}] == #{small}", "mb = ts[#{at}]", "@mb = gapped[#{at}]", "#{local} = #{test} ? ts[#{at}] : nil; #{name} = #{local} || 8", "nq << gapped[#{at}] if nq.size < 8",
                 "#{name} = gapped[#{known}] ? 1 : 2", "#{name} += gapped[#{known}] || 4", "#{name} += 1 if slopes[#{place(3, loops)}] > 0.1", "fs[0] = slopes[#{place(3, loops)}]", "#{name} = slopes[#{at}].nil? ? 2 : 3", "#{name} += 1 if #{at} < ts.size && #{at} >= 0 && ts[#{at}] > 1",
                 "#{name} = (ts[#{at}] || 1) + (ts[#{at}] || 2)", "#{local} = 0; while #{local} < ts.size && ts[#{local}] != #{small}; #{local} += 1; end; #{name} += #{local}", "keeper.best = us[#{at}]"]))
      line("#{name} = #{name}.clamp(-1000, 1000)")
      line("mb = mb.clamp(-500, 500) if mb")
    end

    # A walk of an Array of more than 64 items, which goes round as the game runs.
    def long_walk(depth, loops)
      item = fresh("x")
      at = fresh("n")
      name = pick(NAMES)
      # A `for` over an Array the game changes is not built yet.
      case @change == :long ? pick([0, 1, 2, 3, 4, 5, 7]) : rand(0..7)
      when 0 then line("long.each { |#{item}| #{name} += #{item} }")
      when 1 then line("long_flags.each_with_index { |#{item}, #{at}| #{name} += #{at} & 1 if #{item} }")
      when 2 then line("#{name} = #{@long_size}.times { |#{at}| break #{at} if long[#{at}] == #{number(loops)} }")
      when 3 then line("#{name} = #{@long_size}.times { |#{at}| break #{at} + 1 if #{condition(loops)} && long[#{at}] > #{small} }")
      when 4 then line("long.each_with_index { |#{item}, #{at}| break #{item} if #{item} == #{number(loops)}; #{name} += long[-1 - #{at}] - #{item} if #{at} > #{number(loops)} }")
      when 5 then line("ts.each { |#{item}| #{name} += #{item}; long.each { |#{item}| #{name} += 1 if #{item} > #{small} } }")
      when 6 then line("for #{item} in long do next if #{item} < #{small}; #{name} += #{item} & 3; end")
      else
        line("long.each_with_index do |#{item}, #{at}|")
        @indent += 2
        line("next if #{at} % 9 != #{rand(0..8)}")
        block(depth + 2, [*loops, item, at])
        line("#{name} = (#{name} + #{item}).clamp(-1000, 1000)")
        line(pick(["break if #{item} == #{small}", "#{name} += long[#{at}]", "#{name} += #{at} & #{item}"]))
        @indent -= 2
        line("end")
      end
      line("#{name} = #{name}.clamp(-1000, 1000)")
    end

    # A nil from an Array, told from a number.
    def maybe(loops)
      name = pick(NAMES)
      one = maybe_item(loops)
      held = pick(%w[mb @mb keeper.best])
      local = fresh("y")
      test = condition(loops)
      line(pick(["#{name} = #{one} || #{small}", "#{name} = #{one}.nil? ? 1 : 2", "#{name} += 1 if #{one} == #{number(loops)}", "#{name} += 2 unless #{one} != #{small}", "#{held} = #{one}", "#{held} = #{one} if #{test}",
                 "#{local} = #{one}; #{name} = #{local} ? #{local} + 1 : 5", "#{local} = #{one}; #{name} = #{local}.nil? ? 7 : #{local}", "#{local} = #{test} ? #{one} : #{small}; #{name} = #{local} || 6",
                 "#{name} = case #{one} when nil then 1 when 0..3 then 2 else 3 end", "#{name} = case #{one} when Integer then 4 else 5 end", "#{held} ||= #{one}", "#{held} &&= #{one}",
                 "#{name} = #{one}&.abs || 8", "#{name} = (#{one} && 3) || 4", "#{name} = #{one} || #{one} || 9", "#{name} += 1 if #{held} == #{one}", "#{name} = #{held} ? #{held} + 1 : 2", "#{held} = nil if #{test}",
                 "#{held} = #{number(loops)}", "#{name} += #{held} if #{held} && #{held} > #{small}", "#{local} = #{held}; #{held} = #{one}; #{name} = #{local} || 3",
                 "while (#{local} = q.shift); #{name} += #{local}.clamp(-3, 3); end", "#{local} = q.pop; while #{local}; #{name} += #{local}.clamp(-3, 3); #{local} = q.pop; end",
                 "loop do; #{local} = q.shift; break unless #{local}; #{name} += #{local}.clamp(-3, 3); end", "until (#{local} = @gq.pop).nil?; #{name} += 1; end",
                 "#{name} += 1 if #{one} && #{test}", "#{name} += 2 if #{test} && #{one}", "#{name} = !#{one} ? 1 : 2", "#{local}a, #{local}b = #{one}, #{held}; #{name} = (#{local}a || 1) + (#{local}b || 2)",
                 "#{name} = [#{held} || 3, #{small}].max", "#{name} = xs.include?(#{held}) ? 1 : 2", "#{local} = #{one}; q << #{local} if #{local} && q.size < 8"]))
      line("#{name} = #{name}.clamp(-1000, 1000)")
      line("#{held} = #{held}.clamp(-500, 500) if #{held}")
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
