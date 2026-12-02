# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods make Arrays of their own, change ones they are handed and give them back.
class FrameArrayMaker
  def initialize(base) = @base = base

  def pair(value) = [@base, value]

  def upto(count)
    made = []
    count.times { |at| made << (at * @base) }
    made
  end

  def twice(given)
    given.each_with_index { |item, at| given[at] = item * 2 }
    given << given.size
  end

  def total(given) = given.sum

  def bump
    @base += 1
  end
end

# A Struct a game makes as it plays.
FrameArrayBox = Struct.new(:items, :n)

# The Arrays of numbers that per-frame code makes and changes, as locals of the pass, on the plain Ruby compiler.
class TestFrameArrays < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "FrameArrayMaker", "FrameArrayBox"]

  def test_an_empty_array_is_made_on_every_pass_and_added_to
    agrees("q = []; q << a", reads: %i[a b c], passes: 5, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        q = []
        q << a
        q.push(a * 2) if a.odd?
        b += q.sum + (q.size * 100)
        c = q.last
      end
    end
  end

  def test_a_written_out_array_is_changed
    agrees("q = [a, 2]", reads: %i[a b c], passes: 4, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        q = [a, 2, 3]
        q[1] += a
        q[a % 3] = 9
        b = (b * 3) + q[0] + (q[1] * 10) + (q[-1] * 100)
        c = q.max - q.min + (q.include?(9) ? 1000 : 0) + (q.empty? ? 5 : 6)
        r = [1, 2]
        r[0] = a
        c += r.sum
      end
    end
  end

  def test_two_names_are_one_array
    agrees("r = q", reads: %i[a b c], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        q = [a]
        r = q
        r << 5
        s = [a]
        s << 1
        b = q.size + q.sum
        c = (q.equal?(r) ? 1 : 2) + (q.equal?(s) ? 10 : 20)
      end
    end
  end

  def test_array_new_with_a_known_count
    agrees("Array.new(3, 0)", reads: %i[a b c d], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        q = Array.new(3, a)
        q[1] += 1
        r = Array.new(4) { |i| i * a }
        r << 7
        n = Array.new(2)
        n[0] = a
        z = [0] * 5
        z[a % 5] = 1
        e = Array.new
        e << a
        b = q.sum + (r.sum * 100) + (z.index(nil).nil? ? 0 : 1)
        c = (n[0] || 5) + (n[1] || 7) + n.size
        d = (z[a] || 3) + z.sum + e.first
      end
    end
  end

  def test_array_new_with_a_count_the_game_works_out
    agrees("Array.new(a % 4, 2)", reads: %i[a b c], passes: 9, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        q = Array.new(a % 4, a + 1)
        b = (b * 3) + q.sum + q.size
        r = Array.new(a & 3) { |i| (i * a) + 1 }
        r << 4
        c = (c * 3) + r.sum + (r.first * 10)
        s = [0] * (a % 3)
        s << 2
        c += s.size
        b %= 10_007
        c %= 10_007
      end
    end
  end

  def test_a_longer_array_is_made_by_a_loop
    agrees("Array.new(100) { ... }", reads: %i[a b c], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        q = Array.new(100) { |i| (i * a) & 7 }
        q[a] = 50
        b = q.sum
        r = Array.new(80, 1)
        r[a] = 2
        r << 3
        c = r.sum
      end
    end
  end

  def test_one_made_in_a_branch
    agrees("if a.odd?; q = [a]", reads: %i[a b], passes: 4, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        if a.odd?
          q = [a, 1]
          q << 2
          b += q.sum
        else
          q = [5, 6]
          b += q[1]
        end
      end
    end
  end

  def test_one_made_on_each_round_is_a_fresh_one
    agrees("3.times { q = [] }", reads: %i[a b c d], passes: 4, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        3.times do |i|
          q = []
          q << i
          q << a if i == 1
          b += q.size + (q.sum * 10)
        end
        a.times do |i|
          q = [i]
          q << a
          c += q.sum + q.size
        end
        i = 0
        while i < a
          r = [i, a]
          r << 3
          i += 1
          d += r.sum
        end
      end
    end
  end

  def test_one_handed_to_a_method_and_given_back
    agrees("maker.twice(q)", reads: %i[a b c], passes: 4, on: COMPILER) do
      maker = FrameArrayMaker.new(3)
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        maker.bump
        q = maker.pair(a)
        maker.twice(q)
        b = maker.total(q) + (q.size * 1000)
        c = maker.total(maker.twice(maker.upto(3))) + maker.upto(2).size
        2.times { |i| c += maker.twice([i, a]).last }
      end
    end
  end

  def test_each_walks_one_as_it_changes
    agrees("q.each { q << 1 }", reads: %i[a b], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        q = [1, 2]
        q.each { |x| q << (x + a) if q.size < 6 }
        q.each_with_index { |x, at| b += x * at }
        [a, 4].each { |x| b += x }
        while (x = q.pop)
          b += x
        end
      end
    end
  end

  def test_items_that_may_be_nil
    agrees("q = [nil, a]", reads: %i[a b], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        q = [nil, a]
        q << nil if a > 1
        q << 4
        b = (b * 5) + q.count(nil) + (q[0] || 9) + q.size
        q.compact!
        b += q.sum
      end
    end
  end

  def test_fractions
    agrees("q = [0.5]", reads: %i[a b], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      f = 0.25
      game_loop do
        a += 1
        f += 0.25
        q = [0.5, f]
        q << 1.5
        b += 1 if q.sum > 2.5
        b += 10 if q.max == 1.5
      end
    end
  end

  def test_the_order_ruby_works_things_out_in
    agrees("q << q.pop", reads: %i[a b c], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        q = [a, 2, 3]
        q << q.pop
        q << q.size
        q[0] = q.size
        q[0] = q.shift
        b = q.sum + (q[0] * 100) + q.size
        a += 1
        r = [a, (a += 1), a]
        r << a
        c = r[0] + (r[1] * 10) + (r[2] * 100) + (r[3] * 1000)
        a -= 2
        i = 0
        while i < 3
          s = [i, s ? s.size : 0] if i.zero?
          i += 1
        end
        c += s.sum
      end
    end
  end

  def test_one_only_read_is_its_items
    agrees("[a, b, 3]", reads: %i[a b c], passes: 3, on: COMPILER) do
      a = 0
      b = 4
      c = 0
      game_loop do
        a += 1
        q = [a, b, 3]
        c = q.size + q[0] + q[-1] + q.first + q.last + q.sum + (q.empty? ? 1 : 2) + q.max
        c += 100 if q.include?(a)
        c += q[a % 3] * 1000
      end
    end
  end

  def test_the_room_is_the_most_the_build_can_see
    program = built_program(:compiled) do
      a = 0
      game_loop do
        a += 1
        q = [1]
        3.times { |i| q << i }
        70.times { |i| q << i if a == i }
        q << 4
        a += q.sum
      end
    end
    assert_equal [1 + 3 + 70 + 1], program.walk.select { |node| node.kind == :list_new }.map(&:capacity).uniq
  end

  def test_a_full_room_stops_the_game_naming_the_line
    stops("a.times { q << 1 }", /\Atest_frame_arrays\.rb:\d+: The Array `\[\]` made at `test_frame_arrays\.rb:\d+` is full\. It has room for 16 items, and this line adds one more/, passes: 20, on: COMPILER) do
      a = 0
      game_loop do
        a += 1
        q = []
        a.times { q << 1 }
        a += q.size - a
      end
    end
  end

  def test_a_line_that_makes_more_than_the_room_stops_the_game
    stops("Array.new(a * 5)", /\Atest_frame_arrays\.rb:\d+: `Array\.new\(a \* 5, 1\)` makes more items than its room, which is 16/, passes: 5, on: COMPILER) do
      a = 0
      game_loop do
        a += 1
        q = Array.new(a * 5, 1)
        q << 1
        a += q.size - (a * 5) - 1
      end
    end
  end

  def test_a_negative_count_stops_the_game_in_ruby_s_words
    { /negative argument \(ArgumentError\)/ => proc { a = 2; game_loop { a -= 1; q = [7] * a; q << 1 } },
      /negative array size \(ArgumentError\)/ => proc { a = 2; game_loop { a -= 1; q = Array.new(a, 1); q << 1 } } }.each { |words, game| stops("a count", words, passes: 5, on: COMPILER, &game) }
  end

  # A count the build knows the most of is the room, however it is kept first.
  def test_a_known_bound_of_a_count_is_the_room
    agrees("Array.new(a % 30)", reads: %i[a b c], passes: 70, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        q = Array.new(a % 30, 1)
        q << 2
        r = [1] * (a % 20)
        r << 3
        n = a % 25
        s = []
        n.times { s << 1 }
        c = (c + 1) % 22
        u = Array.new(c) { |i| i }
        u.shift if a.odd?
        b = ((b * 3) + q.sum + r.sum + s.size + u.sum) % 10_007
      end
    end
  end

  def test_the_settings_of_array_new
    stops("Array.new(capacity: 3)", /The Array `Array\.new\(capacity: 3\)` made at `\S+` is full\. It has room for 3 items/, passes: 5, on: COMPILER) do
      a = 0
      game_loop do
        a += 1
        q = Array.new(capacity: 3)
        a.times { q << 1 }
        a += q.size - a
      end
    end
  end

  # Every line is found in the first build, which is none of the game's.
  def test_many_lines_are_found_in_one_build
    lines = Array.new(20) { |at| "    x#{at} = [a, #{at}]\n    x#{at} << 1 if a > #{at}\n    a += x#{at}.size\n" }
    source = "proc do\n  a = 0\n  game_loop do\n    a += 1\n#{lines.join}  end\nend\n"
    path = File.join(Dir.mktmpdir, "many_lines.rb")
    File.write(path, source)
    game = eval(source, binding, path, 1) # rubocop:disable Security/Eval -- the program this test made
    builds = RubyAnswers::Builds.new
    built_program(:compiled) do
      builds << :built
      instance_exec(&game)
    end
    assert_equal 2, builds.count
  end

  FRAME_ITEMS = [4, 5].freeze

  REFUSED = {
    "Arrays in an Array" => [/An Array made in per-frame code that the game changes, in a written-out Array/, proc { a = 0; game_loop { a += 1; g = [[a], [2]]; g[0] << 1 } }],
    "an Array in an Array" => [/then is given an Array/, proc { a = 0; xs = [1]; game_loop { a += 1; q = [a]; q << xs } }],
    "an Array in an object" => [/An object made from an Array made in per-frame code that the game changes/, proc { a = 0; game_loop { a += 1; q = [a]; q << 1; b = FrameArrayBox.new(q, 1); a += b.n } }],
    "Symbols" => [/An Array made in per-frame code that holds a Symbol/, proc { a = 0; game_loop { a += 1; q = [:a]; q << :b } }],
    "flags" => [/An Array made in per-frame code that holds true or false/, proc { a = 0; game_loop { a += 1; q = [a > 2]; q << true } }],
    "two kinds" => [/holds whole numbers and fractions/, proc { a = 0; game_loop { a += 1; q = [a, 1.5]; q << 1 } }],
    "two kinds in one place" => [/then is given a fraction/, proc { a = 0; q = [1]; game_loop { a += 1; q = [0.5]; a += q.size } }],
    "two kinds of setup's in one place" => [/The Array `r`, in a place that holds several Arrays that are not all/, proc { a = 0; q = [1]; r = [0.5]; game_loop { a += 1; q = r if a > 2; a += q.size } }],
    "a narrow one among several" => [/The Array `q`, with `width: :byte`, in a place that holds several/, proc { a = 0; q = Array.new(2, 0, width: :byte); game_loop { a += 1; q = [1, 2] if a > 2; a += q[0] } }],
    "an Array in a number's place" => [/holds whole numbers, then is given an Array/, proc { a = 0; q = 3; game_loop { a += 1; q = [1] if a > 2 } }],
    "a number in an Array's place" => [/holds an Array, then is given whole numbers/, proc { a = 0; q = [3]; game_loop { a += 1; q = 1 if a > 2 } }],
    "things" => [/then is given a FrameArrayBox/, proc { a = 0; b = FrameArrayBox.new(1, 2); game_loop { a += 1; q = []; q << b } }],
    "a copy" => [/`dup` on an Array/, proc { a = 0; game_loop { a += 1; q = [1]; q << 2; r = q.dup; a += r.size } }],
    "insert" => [/`insert` on Array/, proc { a = 0; game_loop { a += 1; q = [1]; q.insert(0, 2) } }],
    "flags among several" => [/An Array that holds true or false, in a place that holds several Arrays/, proc { a = 0; xs = [true]; ys = [false]; game_loop { a += 1; xs, ys = ys, xs; xs << true if xs.size < 3 } }],
    "Symbols of one of several parts" => [/An Array that holds a Symbol, in a place that holds several Arrays/, proc { a = 0; p = FrameArrayBox.new([:a], 1); q = FrameArrayBox.new([:b], 1); game_loop { a += 1; r = a.odd? ? p : q; a += 1 if r.items[0] == :a } }],
    "a constant's among several" => [/The Array of the constant `FRAME_ITEMS`, that no local of setup holds, in a place that holds several/, proc { a = 0; q = [1]; game_loop { a += 1; q = FRAME_ITEMS if a > 2; a += q.size } }],
    "a verb with a block given one" => [/An Array, handed to `repeat`/, proc { a = 0; game_loop { a += 1; q = [a]; q << 1; repeat(q) { a += 1 } } }],
    "a verb with a block given its items" => [/An Array, handed to `every`/, proc { a = 0; game_loop { a += 1; every([a]) { a += 1 } } }],
    "== of one only read" => [/`==` on an Array of values the game works out, written this way/, proc { a = 0; game_loop { a += 1; a += 1 if [a] == [2] } }],
    "a once's" => [/A `once` made as the game plays whose answer is an Array/, proc { a = 0; game_loop { a += 1; y = once { [a, 1] }; y << 2 } }],
    "next in the block of Array.new" => [/`next` out of the block of `Array\.new`/, proc { a = 0; game_loop { a += 1; q = Array.new(3) { |i| next 2 if i == a; i }; q << 1 } }],
    "more than its capacity" => [/`Array.new` makes 3 items, and `capacity: 2` is less/, proc { a = 0; game_loop { a += 1; q = Array.new(3, 0, capacity: 2); q << 1 } }],
    "a frozen one among several changed" => [/A change to an Array where it may be a frozen one/, proc { a = 0; q = [1].freeze; r = [2]; game_loop { a += 1; r = q if a > 2; r[0] += 1 } }]
  }.freeze

  def test_what_is_not_built_is_refused_naming_it
    REFUSED.each do |name, (words, game)|
      error = assert_raises(VBlank::RubyCompiler::Refused, name) { built_program(:compiled, &game) }
      assert_match words, error.message, name
    end
  end
end
