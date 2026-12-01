# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"

# A part the generated programs hand Arrays to, whose fields hold them and whose methods make and give them.
class GeneratedArrayMaker
  def initialize(items)
    @items = items
    @other = nil
    @base = 2
  end

  attr_accessor :items, :other

  def pair(value) = [@base, value]

  def upto(count, value)
    made = []
    count.times { |at| made << (value + at) }
    made
  end

  def found(given, value)
    return [value] if given.empty?

    given.each { |item| return given if item == value }
    [given.size, value]
  end

  def maybe(value)
    return nil if value.even?

    [value, 1]
  end

  def longer(one, other) = one.size > other.size ? one : other

  def grow(given, value)
    given << value if given.size < 6
    given
  end

  def keep(given)
    old = @items
    @items = given
    old
  end

  def swap
    return false if @other.nil?

    @items, @other = @other, @items
    true
  end

  def filled(value, given = [])
    given << value if given.size < 6
    return given if value > 3 && given.size > 1

    2.times { |at| return [at, value] if given[at] == at }
    given
  end

  def total(given)
    sum = 0
    given.each_with_index { |item, at| sum += item * (at + 1) }
    sum
  end
end

# Small programs made at random about the Arrays per-frame code makes: locals of the pass made in lines, branches, loops
# and methods, and setup's locals, instance variables and a part's fields given them, shared, swapped, put aside as nil and
# replaced while they are walked. Each is run as plain Ruby and as the game on the plain Ruby compiler, and its
# numbers are compared after several passes, a number gathered on every pass among them. Seeds, counts and kept programs are as in
# test_generated_programs.rb: GENERATED_SEED, GENERATED_PROGRAMS, GENERATED_KEEP.
class TestGeneratedFrameArrays < Minitest::Test
  include RubyAnswers

  PROGRAMS_DRAWN = 12
  READS = %i[a b c t].freeze

  def test_generated_frame_array_programs_answer_as_ruby_does
    seed = Integer(ENV.fetch("GENERATED_SEED", Random.new_seed % 1_000_000))
    count = Integer(ENV.fetch("GENERATED_PROGRAMS", PROGRAMS_DRAWN))
    puts "Generated frame arrays: GENERATED_SEED=#{seed} GENERATED_PROGRAMS=#{count}"
    random = Random.new(seed)
    failures = in_folder do |folder|
      Array.new(count) do |at|
        source = ProgramMaker.new(random).program
        path = File.join(folder, "generated_frame_array_#{at}.rb")
        File.write(path, source)
        failure(made_block(source, path), "program #{at} of GENERATED_SEED=#{seed}", source)
      end.compact
    end
    assert_empty failures, [*failures.map { |each| each.lines.first }, *failures.first(2)].join("\n")
  end

  private def in_folder(&)
    kept = ENV.fetch("GENERATED_KEEP", nil)
    return Dir.mktmpdir("generated_frame_arrays", &) unless kept

    Dir.mkdir(kept) unless Dir.exist?(kept)
    yield kept
  end

  private def failure(game, name, source)
    agrees(name, reads: READS, passes: 7, on: COMPILER, &game)
    nil
  rescue Minitest::Assertion, StandardError => e
    "#{name}: #{e.class}: #{e.message.lines.first(2).join.strip}\n#{source}"
  end

  private def made_block(source, path)
    # A generated game, written to a file of its own so the compiler reads its tree as a game's.
    eval(source, empty_binding, path, 1) # rubocop:disable Security/Eval -- the program this test made
  end

  private def empty_binding = binding

  private def answer_parts = [*super, "GeneratedArrayMaker"]

  # Writes one program as Ruby source: `proc do ... end` holding setup and a `game_loop`.
  class ProgramMaker
    NAMES = %w[a b c].freeze
    LOCALS = %w[p q r].freeze
    KEPT = %w[xs ys @zs maker.items].freeze
    MAYBE = %w[mb @mc maker.other].freeze
    MOST_DEPTH = 3

    def initialize(random)
      @random = random
      @lines = []
      @indent = 2
      @counter = 0
      @known = []
    end

    def program
      line("proc do")
      @indent += 2
      setup
      line("game_loop do")
      @indent += 2
      line("a += 1")
      @locals = []
      LOCALS.first(rand(0..3)).each do |name|
        line("#{name} = #{made([])}")
        @locals << name
      end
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
    def pick(items) = items.empty? ? nil : items[rand(items.size)]
    def line(text) = @lines << "#{' ' * @indent}#{text}"
    def fresh(stem) = "#{stem}#{@counter += 1}"
    def small = rand(-3..5).to_s

    def setup
      NAMES.each { |name| line("#{name} = #{rand(-3..5)}") }
      line("t = 0")
      line("xs = #{pick(['[1, 2]', '[3]', '[4, 5, 6]', '[]'])}")
      line("ys = #{pick(['xs', '[7, 8]', '[9, 1, 2]'])}")
      line("@zs = #{pick(%w[ys [1,1]])}")
      line("maker = GeneratedArrayMaker.new(#{pick(%w[xs [2,3]])})")
      line("mb = #{pick(%w[nil xs [6]])}")
      line("@mc = #{pick(%w[nil nil [5,5]])}")
      line("func(:remake) { #{pick(KEPT)} = [a % 7, #{pick(KEPT)}.size]; #{pick(KEPT)} = maker.pair(b); #{pick(['', "#{pick(KEPT)} = #{pick(KEPT)}", 'call :remake_more'])} }")
      line("func(:remake_more) { was = #{pick(KEPT)}; #{pick(KEPT)} = [c % 5]; #{pick(MAYBE)} = was; t = ((t * 3) + was.sum) % 100_003 }")
      # A program that keeps Arrays past the pass, and one that does not.
      @keeps = rand(0..3).positive?
    end

    def kept = @keeps ? pick([*KEPT, *@locals, *@locals]) : pick([*@locals, *@locals, "xs"])

    def settle
      NAMES.each { |name| line("#{name} = #{name}.clamp(-200, 200)") }
      [*KEPT, *@locals].each do |name|
        line("#{name}.each_with_index { |x, at| #{name}[at] = x.clamp(-50, 50) }")
        line("#{name}.shift while #{name}.size > 5")
        line("t = ((t * 3) + #{name}.sum + (#{name}.size * 7) + (#{name}[0] || 11) + ((#{name}[1] || 5) * 2)) % 100_003")
      end
      MAYBE.each { |name| line("t = ((t * 3) + (#{name} ? #{name}.sum + #{name}.size : 13)) % 100_003") }
      pairs = [*KEPT, *MAYBE, *@locals].combination(2).to_a
      4.times do |at|
        one, other = pick(pairs)
        line("t += #{at + 1} if #{one}.equal?(#{other})")
      end
    end

    def made(loops)
      n = number(loops)
      pick(["[]", "[#{small}]", "[#{small}, #{small}]", "[#{n}]", "[#{n}, #{small}, #{number(loops)}]", "Array.new(2, #{n})", "Array.new(3) { |i| i + #{n} }", "Array.new(#{number(loops)}.clamp(0, 3), #{small})", "Array.new(2) { #{n} }",
            "Array.new((#{n}) & 3) { |i| (i * 2) + #{n} }", "[#{n}] * 2", "[0] * 3", "maker.pair(#{n})", "maker.upto(2, #{n})", "maker.upto(#{n} & 3, #{small})", "maker.found(#{kept}, #{n})", "(maker.maybe(#{n}) || [#{small}])",
            "(#{condition(loops)} ? [#{n}] : [#{small}, 2])", "[#{item(loops)}, #{n}]", "maker.grow([#{n}], #{small})", "[#{kept}.size, #{n}]"])
    end

    def array(loops) = pick([made(loops), made(loops), kept, kept, "maker.longer(#{kept}, #{made(loops)})", "maker.longer(#{kept}, #{kept})", "maker.grow(#{kept}, #{number(loops)})", "(#{condition(loops)} ? #{kept} : #{made(loops)})", "(#{pick(MAYBE)} || #{kept})"])

    def item(loops)
      name = kept
      pick(["(#{name}[#{number(loops)}] || #{small})", "#{name}.size", "#{name}.sum.clamp(-60, 60)", "(#{name}.last || 3)", "(#{name}.pop || 4)", "(#{name}.max || 2)", "(#{name}.include?(#{small}) ? 1 : 2)", "maker.total(#{name}).clamp(-60, 60)",
            "(#{name}[-1] || 6)", "(#{pick(MAYBE)}&.size || 4)"])
    end

    def number(loops) = pick([*NAMES, *NAMES, *loops, small, small])

    def condition(loops)
      pick(["#{number(loops)} > #{small}", "#{kept}.size > #{rand(0..3)}", "#{kept}.empty?", "#{number(loops)}.even?", "#{kept}.equal?(#{kept})", "#{pick(MAYBE)}.nil?", "#{pick(MAYBE)}", "#{kept}.include?(#{number(loops)})", "(#{kept}[0] || 0) > #{small}",
            "(#{one = pick(MAYBE)} && #{one}.size > #{rand(0..2)})", "(#{one = pick(MAYBE)}.nil? || #{one}[0] == #{small})", "(#{one = pick(MAYBE)} && #{one}.include?(#{number(loops)}) && #{one}.size < 4)", "(#{number(loops)} > 1 && #{one = kept}.size > 1 && #{one}[1] > #{small})", "(#{pick(MAYBE)} == nil)"])
    end

    def statement(depth, loops)
      kinds = %i[give give give change change change read maybe maybe swap local local]
      kinds += %i[if if loop loop walk while method outlive outlive] if depth < MOST_DEPTH
      kinds += %i[jump] unless loops.empty?
      kinds += %i[routine routine] if @keeps
      case pick(kinds)
      when :give
        name = @keeps ? pick([*KEPT, *@locals]) : (@locals.empty? ? "a" : pick(@locals))
        return line("a += 1") if name == "a"

        line(pick(["#{name} = #{array(loops)}", "#{name} = #{array(loops)}", "#{name} = #{array(loops)} if #{condition(loops)}", "#{name} = [#{item(loops)}, #{item(loops)}]", "b += (#{name} = #{made(loops)}).size"]))
      when :change then change(loops)
      when :read
        name = pick(NAMES)
        line("#{name} = (#{pick(["#{item(loops)} + #{item(loops)}", "#{name} + #{item(loops)}", "#{item(loops)} - (#{name} += 1)"])}).clamp(-200, 200)")
      when :maybe then maybe(loops)
      when :swap
        names = @keeps ? [*KEPT, *@locals] : @locals
        return line("b += 1") if names.size < 2

        one, other = pick(names.combination(2).to_a)
        line(pick(["#{one}, #{other} = #{other}, #{one}", "#{one}, #{other} = #{other}, #{made(loops)}", "maker.swap", "#{one}, b = #{other}, #{one}.size"]))
      when :local then local_lines(loops)
      when :if
        line("if #{condition(loops)}")
        block(depth + 1, loops)
        if rand(0..1).zero?
          line("else")
          block(depth + 1, loops)
        end
        line("end")
      when :loop
        at = fresh("i")
        line("#{pick(%w[2 3 (a&3) b.clamp(0,2)])}.times do |#{at}|")
        block(depth + 1, [*loops, at])
        line("end")
      when :while
        at = fresh("w")
        held = fresh("h")
        line("#{at} = 0")
        line("#{held} = #{pick([made(loops), kept])}") if rand(0..1).zero?
        line("while #{at} < #{rand(1..3)}")
        @indent += 2
        line("#{at} += 1")
        line("#{held} = #{made([*loops, at])}")
        line("#{held} << #{at} if #{held}.size < 6")
        line("t = ((t * 3) + #{held}.sum) % 100_003")
        @indent -= 2
        block(depth + 1, [*loops, at])
        line("end")
        line("t += #{held}.size")
      when :walk
        x = fresh("x")
        name = kept
        line("#{name}.each do |#{x}|")
        block(depth + 1, [*loops, x])
        line("  break if t > 90_000")
        line("  b = (b + #{x}).clamp(-200, 200)")
        line("  #{name}.pop if #{name}.size > 5")
        line("end")
      when :method
        x = fresh("m")
        line("#{x} = #{pick(["maker.keep(#{array(loops)})", "maker.found(#{array(loops)}, #{number(loops)})", "maker.grow(#{array(loops)}, #{number(loops)})", "maker.maybe(#{number(loops)})"])}")
        line("b = (b + (#{x} ? #{x}.sum : 3)).clamp(-200, 200)")
        line("#{x} << 2 if #{x} && #{x}.size < 6")
      when :outlive then outlive(loops)
      when :routine
        held = fresh("f")
        line("#{held} = #{array(loops)}")
        line("call :remake")
        line("t = ((t * 3) + #{held}.sum + #{held}.size) % 100_003")
        line("#{held} << 2 if #{held}.size < 6")
      when :jump then line(pick(["next if #{condition(loops)}", "break if #{condition(loops)}", "#{condition(loops)} && next"]))
      end
    end

    def block(depth, loops)
      @indent += 2
      rand(1..3).times { statement(depth, loops) }
      @indent -= 2
    end

    def change(loops)
      name = kept
      n = number(loops)
      line(pick(["#{name} << #{n} if #{name}.size < 6", "#{name}.push(#{n}) if #{name}.size < 6", "#{name}.pop", "#{name}.shift", "#{name}.clear if #{condition(loops)}", "#{name}[0] = #{n} unless #{name}.empty?", "#{name}[-1] += #{small} if #{name}.size > 0",
                 "#{name}[#{n} % #{name}.size] = #{number(loops)} unless #{name}.empty?", "b = #{item(loops)}; #{name}[#{n} % #{name}.size] += b.clamp(-9, 9) unless #{name}.empty?", "#{name} << (#{name}.shift || 2) << 1 if #{name}.size < 5", "#{name} << #{item(loops)} if #{name}.size < 5", "#{name}.each_with_index { |x, at| #{name}[at] = (x + 1).clamp(-50, 50) }",
                 "#{name}[0] = #{name}.size if #{name}.size > 1", "maker.grow(#{name}, #{n})", "#{name} << #{name}.size if #{name}.size < 6",
                 "#{name}[0] ||= #{n} unless #{name}.empty?", "#{name}[-1] &&= #{n} unless #{name}.empty?", "maker.filled(#{n}, #{name})", "b = maker.filled(#{n}).size", "#{name}[0] += (#{pick(['a', name == 'xs' && @keeps ? "(xs = #{made(loops)}; 2)" : '1'])}).clamp(-3, 3) unless #{name}.empty?",
                 "if (z = maker.maybe(#{n})) then z << 1; b += z.sum end", "while (z = maker.maybe(c)) do c += 1; t += z.size end"]))
      line("b = b.clamp(-200, 200)")
    end

    def maybe(loops)
      name = pick(MAYBE)
      x = fresh("y")
      given = pick(["nil", array(loops), made(loops), kept, "maker.maybe(#{number(loops)})", pick(MAYBE)])
      line(pick(["#{name} = #{given}", "#{name} = #{given}", "#{name} = #{given} if #{condition(loops)}", "#{name} ||= #{array(loops)}", "#{name} << #{small} if #{name} && #{name}.size < 6", "b += #{name} ? #{name}.sum.clamp(-9, 9) : 1", "c += #{name}.nil? ? 2 : 3",
                 "#{x} = #{name}; #{x} << 1 if #{x} && #{x}.size < 6; t += #{x}.size if #{x}", "#{x} = #{made(loops)} if #{condition(loops)}; #{x} ||= #{array(loops)}; #{x} << 1 if #{x}.size < 6; t += #{x}.sum", "#{x} = case #{number(loops)} when 0, 1 then #{array(loops)} when 2 then #{made(loops)} else #{pick(['nil', kept])} end; t += #{x} ? #{x}.sum : 4",
                 "t += maker.total(#{kept}) + (#{name} ? maker.total(#{name}) : 0)", "#{x} = #{name}; #{name} = #{given}; t += #{x} ? #{x}.sum : 2", "t += (#{name} || #{made(loops)}).size + (#{name} = #{given}; 1)", "#{x} = #{made(loops)} if #{condition(loops)}; t += #{x} ? #{x}.sum : 5", "b += 1 if #{name}.equal?(#{kept})", "#{name}&.pop", "if #{name} then #{name} = nil if #{condition(loops)}; t += #{name} ? 1 : 2 end",
                 "#{name}.each { |x| b += x.clamp(-5, 5) } if #{name}", "#{name} = nil if #{name} && #{name}.size > 3"]))
      line("b = b.clamp(-200, 200)")
    end

    # An Array made on each round of a loop, kept by a name outside it on some of them, and read there in the rounds after.
    def outlive(loops)
      best = fresh("o")
      now = fresh("n")
      at = fresh("i")
      line("#{best} = #{pick(['nil', '[0]', made(loops), 'nil', "(#{condition(loops)} ? [1] : nil)"])}")
      counted = rand(0..1).zero?
      line(counted ? "#{pick(%w[3 4 (a&3)])}.times do |#{at}|" : "#{at} = 0")
      line("while #{at} < #{rand(2..4)}") unless counted
      @indent += 2
      line("#{at} += 1") unless counted
      inner = [*loops, at]
      line("t = ((t * 3) + (#{best} ? #{best}.sum + #{best}.size : 7)) % 100_003") if rand(0..1).zero?
      line("#{now} = #{pick(["[#{at}, #{number(loops)}]", "[#{at}]", "Array.new(2, #{at})", "maker.pair(#{at})", made(inner)])}")
      line(pick(["#{now} << #{at} if #{now}.size < 5", "#{now}[0] = #{at} + 5 unless #{now}.empty?", "#{now}.pop"]))
      line(pick(["#{best} = #{now} if #{condition(inner)}", "#{best} = #{now} if #{at} == 1", "#{best} = #{now}", "#{best} = #{now} unless #{best}", "#{best} = maker.longer(#{best} || [3], #{now})", "#{best}, #{now} = #{now}, #{best} || [#{at}]"]))
      line("t = ((t * 3) + (#{best} ? #{best}.sum + (#{best}.equal?(#{now}) ? 1 : 0) : 5)) % 100_003") if rand(0..1).zero?
      @indent -= 2
      line("end")
      line("t = ((t * 3) + (#{best} ? #{best}.sum + #{best}.size : 9)) % 100_003")
      line("#{best} << 1 if #{best} && #{best}.size < 6")
    end

    # Locals of their own, made, shared and changed.
    def local_lines(loops)
      one = fresh("l")
      other = fresh("l")
      line("#{one} = #{array(loops)}")
      line("#{other} = #{pick([one, made(loops), array(loops)])}")
      line("#{one} = #{made(loops)} if #{condition(loops)}") if rand(0..2).zero?
      line("#{other} << #{number(loops)} if #{other}.size < 6")
      outer = @keeps ? pick([*KEPT, *@locals, *@locals]) : pick(@locals)
      line(pick(["#{outer} = #{one}", "#{outer} = #{one} if #{condition(loops)}", "#{outer} = #{condition(loops)} ? #{one} : #{other}"])) if outer && rand(0..1).zero?
      line("#{one}[0] = 9 unless #{one}.empty?")
      line("t = ((t * 3) + #{one}.sum + (#{other}.sum * 2) + (#{one}.equal?(#{other}) ? 1 : 0)) % 100_003")
    end
  end
end
