# frozen_string_literal: true

# Random plain Ruby games, for the test that holds each to Ruby's own answer
# (test/all/vblank/dsl/test_plain_ruby_answers_random_methods.rb). A game is a class whose methods
# call one another and loop, leaving the loops by `return`, `break` and `next`, over objects picked
# from an Array by numbers the methods change as they go, with copies of those numbers and objects
# kept in locals. A wrong copy, or one taken at the wrong moment, changes what the game notes.
#
# A seed makes one source file, the same every time: a case that fails is read there, and the seed
# that found a fault stays in the test's list.
#
# With `empty_arms:` a seed makes another game, with more tests of several shapes that have a side
# with nothing in it, a write at the start of each other side, and objects picked by numbers the
# game keeps as fields, an object's own among them.
#
# With `jumps:` a seed makes a game with empty sides where, besides, a local is set, set again in
# a loop that can be left or gone round between two sets, and read after it, and sides of tests
# write locals made above them.
class RandomWalker
  # The names a method has to read, by what each holds.
  Names = Struct.new(:plies, :nums, :flags, :fracs) do
    def copy = Names.new(*to_a.map(&:dup))
  end

  Method = Data.define(:name, :arguments, :body, :last)

  # A statement can open others until this many are made, and this deep.
  MOST_STATEMENTS_IN_A_METHOD = 9
  MOST_STATEMENTS_IN_THE_STEP = 8
  MOST_DEPTH = 4

  # The file of seed +seed+: a module of that name holding the class and the game.
  def self.source(seed, empty_arms: false, jumps: false) = new(seed, empty_arms: empty_arms, jumps: jumps).source

  def self.module_name(seed, empty_arms: false, jumps: false)
    kind = jumps ? "RandomJump" : (empty_arms && "RandomArm") || "RandomWalk"
    "#{kind}#{seed}"
  end

  def initialize(seed, empty_arms: false, jumps: false)
    @seed = seed
    @jumps = jumps
    @empty_arms = empty_arms || jumps
    @random = Random.new(seed)
    @names_made = 0
    @methods = []
    (1 + @random.rand(4)).times do |number|
      @budget = MOST_STATEMENTS_IN_A_METHOD
      @methods << random_method(number)
    end
    @budget = MOST_STATEMENTS_IN_THE_STEP
    @step = body(no_names, 1, @methods, returns: false, first: true)
  end

  def source
    <<~RUBY
      module #{self.class.module_name(@seed, empty_arms: @empty_arms, jumps: @jumps)}
        Ply = Struct.new(:way)

        class Walker
          attr_reader :log

          def initialize
            @plies = Array.new(4) { |i| Ply.new(i & 1) }
            @nums = [2, 0, 3, 1]
            @at = 1
      #{"      @sel = 2\n" if @empty_arms}      @k = 0
            @on = false
            @fx = 0.5
            @log = 0
          end

          def note(n)
            @log = (@log * 7 + n) % 10_007
          end

          def tell(answer)
            @log = (@log * 3 + (answer ? 1 : 2)) % 10_007
          end

      #{@methods.map { |method| method_source(method) }.join}
          def step
            @k = (@k + 1) & 7
            @at = (@at + 1) & 3
      #{@step.map { |line| "      #{line}\n" }.join}    end

          def finish
            @plies.each { |each| note(each.way); each.way = 0 if each.way > 4 }
            @nums.each { |each| note(each) }
            note(@at)
      #{"      note(@sel)\n" if @empty_arms}      note(@on ? 1 : 0)
            note(@fx > 1.0 ? 1 : 0)
          end
        end

        def self.game
          proc do
            walker = Walker.new
            out = 0
            game_loop do
              walker.step
              walker.finish
              out = walker.log
            end
          end
        end
      end
    RUBY
  end

  private

  def method_source(method)
    lines = [*method.body, method.last].map { |line| "      #{line}\n" }.join
    "    def #{method.name}(#{method.arguments.map(&:first).join(', ')})\n#{lines}    end\n"
  end

  def no_names = Names.new([], [], [], [])

  def pick(choices) = choices[@random.rand(choices.size)]

  def one_in(count) = @random.rand(count).zero?

  def new_name(prefix) = "#{prefix}#{@names_made += 1}"

  def random_method(number)
    arguments = [["ply", :plies]]
    arguments << ["num", :nums] if one_in(2)
    arguments << ["flag", :flags] if one_in(3)
    arguments << ["fr", :fracs] if one_in(3)
    arguments.shuffle!(random: @random)
    names = no_names
    arguments.each { |name, kind| names[kind] << name }
    lines = body(names, 2, @methods.dup, returns: true, first: true)
    last = pick([number_expression(names), "false", "true", flag_expression(names), "#{names.plies[0]}.way"])
    Method.new(name: "m#{number}", arguments: arguments, body: lines, last: last)
  end

  def ply_expression(names)
    return pick(names.plies) if names.plies.any? && !one_in(5)
    return pick(["@plies[@sel]", "@plies[@plies[@at].way & 3]", "@plies[@at]"]) if @empty_arms && one_in(2)

    pick(["@plies[@at]", "@plies[@at]", "@plies[3 - @at]", "@plies[@nums[@at] & 3]"])
  end

  def number_expression(names)
    return pick(["@sel", "@nums[@sel]", "@at"]) if @empty_arms && one_in(5)

    pick([*names.nums, *names.nums, "@at", "@nums[@at]", "#{ply_expression(names)}.way", "@k", @random.rand(4).to_s])
  end

  def flag_expression(names)
    pick([*names.flags, *names.flags, "@on", "#{number_expression(names)} > #{@random.rand(4)}",
          "#{number_expression(names)} == #{number_expression(names)}", "#{fraction_expression(names)} > 1.5"])
  end

  def fraction_expression(names) = pick([*names.fracs, *names.fracs, "@fx", "@fx"])

  def write_statement(names)
    if @jumps
      own = names.nums.grep(/\A[nv]\d/)
      return "#{pick(own)} = #{number_expression(names)}" if own.any? && one_in(4)
    end
    return "@sel = (@sel + #{1 + @random.rand(3)}) & 3" if @empty_arms && one_in(6)

    case @random.rand(9)
    when 0, 1 then "#{ply_expression(names)}.way += #{1 + @random.rand(2)}"
    when 2 then "@at = (@at + #{1 + @random.rand(3)}) & 3"
    when 3 then "@nums[@at] = (@nums[@at] + #{number_expression(names)}) & 7"
    when 4 then "@on = !@on"
    when 5 then "@fx = (@fx > 3.0 ? 0.25 : @fx + 0.75)"
    when 6 then "@nums[#{@random.rand(4)}] = #{number_expression(names)} & 7"
    else "note(#{number_expression(names)})"
    end
  end

  # A copy of an object or a number kept in a local, which later statements can read.
  def keep_in_local(names)
    case @random.rand(7)
    when 0, 1, 2
      name = new_name("p")
      line = "#{name} = #{pick(['@plies[@at]', '@plies[@at]', '@plies[@nums[@at] & 3]'])}"
      names.plies << name
    when 3, 4
      name = new_name("n")
      line = "#{name} = #{pick(['@at', '@nums[@at]', "#{ply_expression(names)}.way"])}"
      names.nums << name
    when 5
      name = new_name("b")
      line = "#{name} = #{pick(['@on', '@nums[@at] > 2', "#{ply_expression(names)}.way > 1"])}"
      names.flags << name
    else
      name = new_name("f")
      line = "#{name} = @fx"
      names.fracs << name
    end
    line
  end

  def call_statement(names, methods)
    method = pick(methods)
    arguments = method.arguments.map do |_, kind|
      case kind
      when :plies then ply_expression(names)
      when :nums then number_expression(names)
      when :flags then flag_expression(names)
      else fraction_expression(names)
      end
    end
    call = "#{method.name}(#{arguments.join(', ')})"
    case @random.rand(4)
    when 0 then call
    when 1 then "note(1) if #{call}"
    else "tell(#{call})"
    end
  end

  def body(names, depth, methods, returns:, first: false, loops: false)
    count = @random.rand(4) + (first ? 1 : 0)
    Array.new(count) { statement(names, depth, methods, returns, loops) }.flatten(1)
  end

  def indented(lines) = lines.map { |line| "  #{line}" }

  def leave_statement(names, returns, loops)
    ways = []
    ways << "return #{pick(['true', 'false', number_expression(names)])}" if returns
    ways << "break" << "next" if loops
    pick(ways)
  end

  def statement(names, depth, methods, returns, loops)
    @budget -= 1
    return jump_statement(names, depth, methods, returns) if @jumps && !@budget.negative? && depth < MOST_DEPTH && one_in(5)
    return empty_arm_statement(names, depth, methods, returns, loops) if @empty_arms && !@budget.negative? && depth <= MOST_DEPTH && one_in(4)

    kind = @budget.negative? || depth > MOST_DEPTH ? @random.rand(6) : @random.rand(22)
    case kind
    when 0, 1, 2 then [write_statement(names)]
    when 3, 4 then [keep_in_local(names)]
    when 5 then returns || loops ? ["#{leave_statement(names, returns, loops)} if #{flag_expression(names)}"] : [write_statement(names)]
    when 6, 7 then methods.any? ? [call_statement(names, methods)] : [keep_in_local(names)]
    when 8, 9, 10 then while_statement(names, depth, methods, returns)
    when 11 then loop_statement(names, depth, methods, returns)
    when 12, 13 then times_statement(names, depth, methods, returns)
    when 14 then each_statement(names, depth, methods, returns)
    when 15, 16, 17 then if_statement(names, depth, methods, returns, loops)
    when 18 then case_statement(names, depth, methods, returns, loops)
    when 19 then ["begin", *indented(body(names, depth + 1, methods, returns: returns, loops: loops)), "end"]
    when 20 then returns || loops ? ["#{leave_statement(names, returns, loops)} if #{flag_expression(names)}"] : [write_statement(names)]
    else
      kept = keep_in_local(names)
      [kept, *while_statement(names, depth, methods, returns)]
    end
  end

  def times_statement(names, depth, methods, returns)
    turn = new_name("i")
    inner = names.copy
    inner.nums << turn
    count = pick(["0", "1", "2", "3", "(#{number_expression(names)} & 3)"])
    lines = body(inner, depth + 1, methods, returns: returns, loops: true)
    ["#{count}.times do |#{turn}|", *indented(lines), "end"]
  end

  def each_statement(names, depth, methods, returns)
    item = new_name("e")
    inner = names.copy
    array, kind = pick([["[1, 2, 3]", :nums], ["@nums", :nums], ["@plies", :plies]])
    inner[kind] << item
    ["#{array}.each do |#{item}|", *indented(body(inner, depth + 1, methods, returns: returns, loops: true)), "end"]
  end

  def if_statement(names, depth, methods, returns, loops)
    taken = body(names.copy, depth + 1, methods, returns: returns, loops: loops)
    other = one_in(2) ? body(names.copy, depth + 1, methods, returns: returns, loops: loops) : nil
    taken = [write_statement(names)] if taken.empty? && !other
    opening = one_in(4) ? "unless #{flag_expression(names)}" : "if #{flag_expression(names)}"
    [opening, *indented(taken), *(other ? ["else", *indented(other)] : []), "end"]
  end

  def case_statement(names, depth, methods, returns, loops)
    subject = number_expression(names)
    arms = Array.new(3) { indented(body(names.copy, depth + 1, methods, returns: returns, loops: loops)) }
    ["case #{subject}", "when 0", *arms[0], "when 1, 2", *arms[1], "else", *arms[2], "end"]
  end

  # A side of a test: nothing, or a write and the lines after it.
  def side_of_test(names, depth, methods, returns, loops)
    return [] if one_in(3)

    indented([write_statement(names), *body(names.copy, depth + 1, methods, returns: returns, loops: loops)])
  end

  def empty_arm_statement(names, depth, methods, returns, loops)
    sides = Array.new(3) { side_of_test(names, depth, methods, returns, loops) }
    subject = number_expression(names)
    flag = flag_expression(names)
    case @random.rand(7)
    when 0 then ["case #{subject}", "when 0", *sides[0], "when 1, 2", *sides[1], "else", *sides[2], "end"]
    when 1 then ["case #{subject}", "in 0", *sides[0], "in 1 | 2", *sides[1], "else", *sides[2], "end"]
    when 2 then ["case", "when #{subject} == 0", *sides[0], "when #{subject} < 3", *sides[1], "end"]
    when 3 then ["if #{flag}", *sides[0], "elsif #{flag_expression(names)}", *sides[1], "else", *sides[2], "end"]
    when 4 then ["unless #{flag}", *sides[0], *(one_in(2) ? ["else", *sides[1]] : []), "end"]
    when 5 then ["(#{flag}) #{pick(['||', '&&'])} begin", *indented([write_statement(names), write_statement(names)]), "end"]
    else
      first, second = Array.new(2) { "(#{write_statement(names)})" }
      ["(#{flag}) ? #{pick([["nil", second], [first, "nil"], [first, second]]).join(' : ')}"]
    end
  end

  # A local set before a loop, set again in it before and after a way out of the turn, and noted
  # after. The way out is a `break` or a `next`, or in a method sometimes a `return` that hands
  # the local back.
  def jump_statement(names, depth, methods, returns)
    local = new_name("v")
    turn = new_name("i")
    before = "#{local} = #{number_expression(names)}"
    inner = names.copy
    inner.nums.push(local, turn)
    leave = returns && one_in(4) ? "return #{local}" : pick(["break", "next"])
    lines = [*(one_in(2) ? ["note(#{local})"] : []),
             "#{local} = #{number_expression(inner)}",
             *(one_in(2) ? body(inner.copy, depth + 1, methods, returns: returns, loops: true) : []),
             "#{leave} if #{flag_expression(inner)}",
             "#{local} = #{number_expression(names)}",
             *(one_in(3) ? ["note(#{local})"] : [])]
    header = one_in(3) ? "@nums.each do |#{turn}|" : "#{2 + @random.rand(2)}.times do |#{turn}|"
    names.nums << local
    [before, header, *indented(lines), "end", "note(#{local})"]
  end

  # A `while` or `until` that moves toward its end by itself.
  def while_statement(names, depth, methods, returns)
    inner = names.copy
    before = []
    case @random.rand(4)
    when 0, 1
      ply = ply_expression(names)
      ply = pick(names.plies) if names.plies.any?
      test = "#{ply}.way < #{1 + @random.rand(4)}"
      step = "#{ply}.way += 1"
      if ply.start_with?("@")
        local = new_name("p")
        before = ["#{local} = #{ply}"]
        test.sub!(ply, local)
        step.sub!(ply, local)
        names.plies << local
        inner = names.copy
      end
    when 2
      count = new_name("c")
      before = ["#{count} = #{pick(['0', '@at'])}"]
      test = "#{count} < #{2 + @random.rand(2)}"
      step = "#{count} += 1"
      inner.nums << count
    else
      count = new_name("c")
      before = ["#{count} = #{pick(['0', '@nums[@at] & 1'])}"]
      test = "#{count} < 3 && #{flag_expression(names)}"
      step = "#{count} += 1"
      inner.nums << count
    end
    lines = body(inner, depth + 1, methods, returns: returns)
    lines = one_in(2) ? [step, *lines] : [*lines, step]
    lines << leave_statement(names, returns, true).sub("next", "break") if one_in(3)
    while_source(before, test, lines)
  end

  def while_source(before, test, lines)
    opposite = test.include?("&&") ? nil : test.sub(" < ", " >= ")
    case @random.rand(4)
    when 0 then opposite ? [*before, "until #{opposite}", *indented(lines), "end"] : [*before, "while #{test}", *indented(lines), "end"]
    when 1
      return [*before, "begin", *indented(lines), "end while #{test}"] if one_in(2) && lines.none? { |line| line.match?(/break|next/) }

      [*before, "while #{test}", *indented(lines), "end"]
    else [*before, "while #{test}", *indented(lines), "end"]
    end
  end

  def loop_statement(names, depth, methods, returns)
    inner = names.copy
    count = new_name("c")
    inner.nums << count
    stop = pick(["break if #{count} > #{@random.rand(3)}",
                 returns ? "return true if #{count} > #{@random.rand(3)}" : "break if #{count} > 1"])
    lines = if one_in(2)
              [stop, "#{count} += 1", *body(inner, depth + 1, methods, returns: returns)]
            else
              ["#{count} += 1", *body(inner, depth + 1, methods, returns: returns), stop]
            end
    ["#{count} = 0", "loop do", *indented(lines), "end"]
  end
end
