# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that keeps an Array of its own and is handed others: methods that read one, change one and
# give one back.
class ArrayKeeper
  def initialize(items)
    @items = items
    @own = [1, 2]
  end

  attr_reader :items

  def add(value) = @items << value
  def bump(at) = @own[at] += 10
  def own_total = @own.sum
  def total_of(given) = given.sum

  def double(given)
    given.each_with_index { |item, at| given[at] = item * 2 }
    given
  end

  # Takes the oldest away where there are more than +most+: the last line's answer is nil or an item,
  # which no caller reads.
  def trim(most)
    @items.shift if @items.size > most
  end

  def drop_last = @items.pop
end

# A Struct whose members the game changes.
ArrayBox = Struct.new(:items, :n)

# A thing that cannot change.
ArrayPlain = Data.define(:a, :b)

# The Arrays of numbers that setup made and per-frame code changes, on the plain Ruby compiler: what
# every method built so far answers, held to Ruby's own answers (RubyAnswers), and what is refused or
# stops the game. What each costs on the Advance is test_arrays_cost.rb's.
class TestCompiledArrays < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "ArrayKeeper"]

  def test_an_item_is_written_and_read_at_a_known_place
    agrees("xs[1] = 9", reads: %i[xs a], on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      game_loop do
        xs[1] = 9
        a = xs[1] + xs[2]
      end
    end
  end

  def test_an_item_is_written_and_read_at_a_place_the_game_works_out
    agrees("xs[a % 3]", reads: %i[xs a b], passes: 5, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        xs[a % 3] += a
        xs[a & 1] = b
        b = xs[(a + 1) % 3]
      end
    end
  end

  def test_a_negative_place_counts_from_the_end
    agrees("xs[-a]", reads: %i[xs ys a b c], passes: 3, on: COMPILER) do
      xs = [1, 2, 3]
      ys = [5, 6, 7, 8]
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        xs[-1] += 1
        xs[-a] += 10
        ys[1 - a] += 10
        b = xs[-a] + xs[-3]
        c = ys[a - 3]
      end
    end
  end

  def test_two_names_are_one_array
    agrees("ys = xs", reads: %i[xs a b], on: COMPILER) do
      xs = [1, 2, 3]
      ys = xs
      keeper = ArrayKeeper.new(xs)
      a = 0
      b = 0
      game_loop do
        ys[0] += 1
        keeper.add(a)
        zs = keeper.items
        zs[1] += 2
        a = xs[0] + xs.size
        b = zs.equal?(ys) ? 1 : 2
      end
    end
  end

  def test_an_array_in_an_instance_variable_of_the_game_block
    agrees("@xs << a", reads: %i[a b], passes: 3, on: COMPILER) do
      @xs = [4]
      a = 0
      b = 0
      game_loop do
        a += 1
        @xs << a
        @xs[0] += 1
        b = @xs.sum
      end
    end
  end

  def test_a_part_s_array_changed_by_its_methods
    agrees("keeper.bump(a)", reads: %i[a b c], on: COMPILER) do
      keeper = ArrayKeeper.new([])
      a = 0
      b = 0
      c = 0
      game_loop do
        keeper.bump(a)
        a = 1 - a
        b = keeper.own_total
        c = keeper.total_of(keeper.double(keeper.items))
      end
    end
  end

  # An Array inside an Array setup made is its own, at a path of its own.
  def test_a_row_of_an_array_of_arrays_reached_at_a_known_place
    agrees("rows[0][a] += 1", reads: %i[a b], on: COMPILER) do
      rows = [[1, 2], [3, 4]]
      a = 0
      b = 0
      game_loop do
        rows[0][a] += 1
        rows.each { |row| row[1] += 5 }
        a = 1 - a
        b = rows[0].sum + (rows[1].sum * 10)
      end
    end
  end

  def test_an_array_grows_and_shrinks
    agrees("push, pop and shift", reads: %i[q a b c], passes: 6, on: COMPILER) do
      q = [1, 2, 3]
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        q << (a * 10) << a
        q.push(a + 1)
        b = q.shift
        c = q.pop + b
        q.shift if q.size > 4
      end
    end
  end

  def test_an_array_empty_at_the_start_takes_the_kind_of_what_it_is_given
    agrees("q = []", reads: %i[q a b], passes: 4, on: COMPILER) do
      q = []
      f = []
      a = 0
      b = 0
      g = 0.25
      game_loop do
        f.each { |n| b += 1 if n > 0.75 }
        q.each { |n| b += n }
        a += 1
        q << a if q.size < 3
        g += 0.25
        f << g if f.size < 3
      end
    end
  end

  def test_an_array_nothing_is_added_to_stays_empty
    agrees("an empty Array", reads: %i[a b], on: COMPILER) do
      q = []
      a = 0
      b = 0
      game_loop do
        q.clear
        q.pop
        a += 1 if q.empty?
        q.each { |n| b += n }
        b += q.size + q.sum + (q.include?(a) ? 5 : 0)
      end
    end
  end

  def test_pop_and_shift_of_an_empty_array_whose_answer_nothing_uses_do_nothing
    agrees("q.pop", reads: %i[q a], passes: 4, on: COMPILER) do
      q = [1, 2]
      a = 0
      game_loop do
        q.pop
        q.shift
        a += q.size
        q << a if a > 2
      end
    end
  end

  def test_a_method_whose_last_line_drops_an_item_that_no_caller_reads
    agrees("keeper.trim", reads: %i[xs a], passes: 5, on: COMPILER) do
      xs = []
      keeper = ArrayKeeper.new(xs)
      a = 0
      game_loop do
        a += 1
        keeper.drop_last
        keeper.add(a)
        keeper.add(a * 2)
        keeper.trim(1)
      end
    end
  end

  def test_first_last_size_length_and_empty
    agrees("first and last", reads: %i[a b c], passes: 3, on: COMPILER) do
      xs = [4, 5]
      q = [7]
      a = 0
      b = 0
      c = 0
      game_loop do
        xs[0] += 1
        q << xs.last
        a = xs.first + (xs.length * 100)
        b = q.first + (q.last * 10) + (q.size * 1000)
        c += 1 unless q.empty? || xs.empty?
      end
    end
  end

  def test_clear_empties_an_array
    agrees("q.clear", reads: %i[q a], passes: 5, on: COMPILER) do
      q = [1]
      a = 0
      game_loop do
        a += 1
        q.clear if a == 3
        q << a
      end
    end
  end

  def test_sum_min_max_and_include
    agrees("sum, min, max, include?", reads: %i[a b c d], passes: 4, on: COMPILER) do
      xs = [4, -5, 9]
      q = [2]
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        xs[1] += 3
        q << (xs[1] * 2)
        a = xs.sum + (q.sum * 100)
        b = xs.min + (xs.max * 100)
        c = q.min + (q.max * 100)
        d = (xs.include?(a % 10) ? 1 : 0) + (q.include?(2) ? 2 : 0) + (q.include?(99) ? 4 : 0) + (xs.include?(2.5) ? 8 : 0) + (xs.include?(nil) ? 16 : 0)
      end
    end
  end

  def test_an_array_of_fractions
    agrees("xs[0] += 0.25", reads: %i[a b], passes: 4, on: COMPILER) do
      xs = [0.5, 1.5]
      q = [1.0]
      a = 0
      b = 0
      game_loop do
        xs[0] += 0.25
        q << xs[0]
        q.shift
        a = 1 if xs.sum > 2.5
        b += 1 if q.max == 1.25 || xs.include?(1.5)
      end
    end
  end

  def test_each_walks_a_fixed_array
    agrees("xs.each", reads: %i[xs a b c], passes: 3, on: COMPILER) do
      xs = [1, 2, 3, 4]
      a = 0
      b = 0
      c = 0
      game_loop do
        xs.each { |x| a += x }
        xs.each_with_index do |x, at|
          next if x == 2
          break if at == 3

          xs[at] += 1
          xs[at + 1] += 1
          b += x * at
        end
        xs.each { c += 1 }
      end
    end
  end

  # `reverse_each` walks from the last item to the first: of an Array setup made and the game never changes, of one the
  # game changes outside the walk, and of one it changes items of inside the walk.
  def test_reverse_each_walks_from_the_last_item
    agrees("xs.reverse_each", reads: %i[xs a b c], passes: 4, on: COMPILER) do
      known = [5, 6, 7].freeze
      xs = [1, 2, 3]
      a = 0
      b = 0
      c = 0
      game_loop do
        known.reverse_each { |k| a = (a * 10) + k if a < 100_000 }
        xs << (xs.size + 1) if xs.size < 6
        xs.reverse_each do |x|
          next if x == 2
          break if x == 1

          b = (b * 3) + x
        end
        xs.reverse_each { |x| c += x }
        xs.each_with_index { |_x, at| xs[at] += 1 if at.even? }
      end
    end
  end

  # A walk from the end that changes the size of the Array it walks is refused: Ruby moves its place back to the end.
  def test_reverse_each_that_changes_the_size_is_refused
    refused("xs.reverse_each, changing xs", /`reverse_each` on an Array whose size its block changes/, on: :compiled) do
      xs = [1, 2, 3]
      game_loop { xs.reverse_each { |x| xs.pop if x > 2 } }
    end
  end

  # Ruby's `each` goes by index and asks the size again on every round.
  def test_each_walks_an_array_as_it_changes
    agrees("q.each, changing q", reads: %i[q a b], passes: 3, on: COMPILER) do
      q = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        q.each { |x| q << (x + 1) if q.size < 6 }
        q.each do |x|
          a += x
          q.shift if x > 2
        end
        q.each_with_index { |x, at| b += x * at }
      end
    end
  end

  def test_each_walks_an_array_a_routine_changes
    agrees("q.each, call :take", reads: %i[q a], passes: 3, on: COMPILER) do
      q = [1, 2, 3, 4]
      a = 0
      func(:take) { q.pop if q.size > 1 }
      game_loop do
        q.each do |x|
          a += x
          call :take
        end
      end
    end
  end

  # An item's value is what it was when Ruby read it, and an assignment gives what it was given.
  def test_an_item_is_read_when_ruby_reads_it
    agrees("xs[0] + (xs[0] += 1)", reads: %i[xs a b c], on: COMPILER) do
      xs = [1, 2]
      q = [5]
      a = 0
      b = 0
      c = 0
      game_loop do
        a = xs[0] + (xs[0] += 1) + xs[0]
        b = (xs[1] = a) + q.size
        n = q.last
        q << (c = n + 1)
        c += n + q.size
        xs[b % 2] += (b += 1)
      end
    end
  end

  def test_the_right_side_of_and_and_or_is_asked_only_where_ruby_asks_it
    agrees("a < q.size && q[a] == 3", reads: %i[a b c d], passes: 6, on: COMPILER) do
      q = [3, 4, 5]
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        b += 1 if a < q.size && q[a] == 4
        c += 1 if a >= q.size || q[a] > 3
        d = !q.empty? && q[-1] == 5 && a > 1 ? 7 : 8
        q.shift if a == 2
      end
    end
  end

  def test_the_right_side_of_and_may_change_a_number
    agrees("a > 2 && (b += 1) > 3", reads: %i[a b c d], passes: 8, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        c += 1 if a > 2 && (b += 1) > 3
        c += 10 if a > 5 || (d += 1) > 2
        i = n = 0
        while i < 4 && (n = i * 2) < a
          i += 1
          d += n
        end
      end
    end
  end

  def test_a_while_goes_to_the_end_of_an_array
    agrees("while i < q.size && q[i] != 4", reads: %i[a b], passes: 4, on: COMPILER) do
      q = [1, 2]
      a = 0
      b = 0
      game_loop do
        a += 1
        q << a
        i = 0
        i += 1 while i < q.size && q[i] != 4
        b = i
      end
    end
  end

  def test_a_when_asks_each_item_in_turn
    agrees("when q[0], q[5]", reads: %i[a b], passes: 3, on: COMPILER) do
      q = [1, 2]
      a = 0
      b = 0
      game_loop do
        a += 1
        q << 3 if a == 3
        b = case a when 1, q[1] then 5 when q[2] then 6 else 7 end
      end
    end
  end

  # An Array one block changes and another reads, met first by the one that reads.
  def test_an_array_changed_by_a_routine_walked_later
    agrees("call :change", reads: %i[xs a b], passes: 3, on: COMPILER) do
      xs = [1, 2]
      q = []
      a = 0
      b = 0
      func(:change) do
        xs[0] += 1
        q << xs[0]
      end
      game_loop do
        a += xs[0] + xs.size
        b += q.first unless q.empty?
        call :change
      end
    end
  end

  def test_an_array_the_game_only_reads_is_known
    agrees("sizes", reads: %i[a b], on: COMPILER) do
      sizes = [3, 5, 8]
      a = 0
      b = 0
      game_loop do
        a += sizes[1] + sizes[-1] + sizes.first + sizes.last + sizes.size
        b = a if sizes[7].nil? && !sizes.empty?
      end
    end
  end

  def test_a_loop_over_the_places_of_a_long_array
    agrees("100.times { |i| xs[i] }", reads: %i[a b], on: COMPILER) do
      xs = Array.new(100) { |at| at % 7 }
      a = 0
      b = 0
      game_loop do
        100.times { |i| xs[i] += i & 1 }
        (0...100).each { |i| a += xs[i] }
        i = 0
        while i < xs.size
          b += xs[i] * i
          i += 1
        end
      end
    end
  end

  def test_the_settings_of_array_new
    agrees("Array.new(capacity: 4)", reads: %i[q xs a], passes: 6, on: COMPILER) do
      q = Array.new(capacity: 4)
      xs = Array.new(3, 2, capacity: 6)
      a = 0
      game_loop do
        a += 1
        q << a if q.size < 4
        xs << a if xs.size < 6
      end
    end
  end

  def test_a_byte_wide_array_keeps_the_low_bits
    player = played_game(1, :compiled) do
      xs = Array.new(4, 0, width: :byte)
      game_loop { xs[0] = 200 }
    end
    assert_equal [-56, 0, 0, 0], player.list(:xs)
  end

  def test_an_array_once_reads_is_made_as_the_game_plays
    agrees("once { xs[0] }", reads: %i[a b], passes: 3, on: COMPILER) do
      xs = [1, 2]
      a = 0
      b = 0
      game_loop do
        xs[0] += 1
        a += once { xs[0] }
        once { xs << 4 }
        b = xs.sum
      end
    end
  end

  # Ruby compares the items there are now, where the build sees only what setup left in a row.
  def test_a_when_on_arrays_that_hold_one_the_game_changes_is_refused
    { "rows" => proc { a = 0; rows = [[1, 2]]; game_loop { rows[0][0] += 10; a = case rows when [[1, 2]] then 1 else 2 end } },
      "the other side" => proc { a = 0; rows = [[1, 2]]; game_loop { rows[0][0] += 10; a = case [[1, 2]] when rows then 1 else 2 end } },
      "an instance variable" => proc { @rows = [[1, 2]]; a = 0; game_loop { @rows[0] << 1; a = case @rows when [[1, 2]] then 1 else 2 end } } }.each do |name, game|
      error = assert_raises(VBlank::RubyCompiler::Refused, name) { built_program(:compiled, &game) }
      assert_match(/A `when` on an Array, a Hash or a Set that holds an Array or an object of the game's/, error.message, name)
    end
  end

  # A Struct in an Array is compared by its members, which the game may change.
  def test_a_when_on_arrays_or_hashes_that_hold_structs_is_refused
    { "an item of a member" => proc { s = ArrayBox.new([1, 2], 3); t = ArrayBox.new([1, 2], 3); b = 0; game_loop { s.items[0] += 5; case [s] when [t] then b += 1 else b += 2 end } },
      "a member" => proc { s = ArrayBox.new([1, 2], 3); t = ArrayBox.new([1, 2], 3); b = 0; game_loop { s.n += 5; case [s] when [t] then b += 1 else b += 2 end } },
      "a Hash" => proc { s = ArrayBox.new([1, 2], 3); t = ArrayBox.new([1, 2], 3); b = 0; h = { a: s }; g = { a: t }; game_loop { s.items[0] += 5; case h when g then b += 1 else b += 2 end } },
      "a Set of one" => proc { xs = [[1, 2]]; k = Set[[[1, 2]]]; b = 0; game_loop { xs[0][0] += 1; case xs when k then b += 1 else b += 2 end } } }.each do |name, game|
      error = assert_raises(VBlank::RubyCompiler::Refused, name) { built_program(:compiled, &game) }
      assert_match(/A `when` on/, error.message, name)
    end
  end

  # A frozen thing made of plain values is what setup made it, and no thing is a plain value.
  def test_a_when_on_things_that_cannot_change_is_known
    agrees("case [d] when [e]", reads: %i[a b c], on: COMPILER) do
      d = ArrayPlain.new(1, [2])
      e = ArrayPlain.new(1, [2])
      s = ArrayBox.new(1, 2)
      frozen = ArrayBox.new(3, 4).freeze
      same = ArrayBox.new(3, 4).freeze
      set = Set[1, :two]
      a = 0
      b = 0
      c = 0
      game_loop do
        s.n += 1
        a += case [d] when [e] then 1 else 2 end
        b += case s when set then 1 else 2 end
        c += case [frozen] when [same] then 1 else 2 end
      end
    end
  end

  def test_a_when_on_arrays_of_the_same_things_and_of_plain_values_is_known
    agrees("case [s] when [s]", reads: %i[a b], on: COMPILER) do
      s = ArrayBox.new([1], 3)
      names = [:a, "b", 3, nil, [1.5]]
      a = 0
      b = 0
      game_loop do
        s.n += 1
        a += case [s] when [s] then 1 else 2 end
        b += case names when [:a, "b", 3, nil, [1.5]] then 1 else 2 end
      end
    end
  end

  def test_an_array_holding_one_the_game_changes_is_handed_to_no_verb
    refused("table :t, rows", /An Array that the game changes, handed to `draw_number`/, on: :compiled) do
      rows = [[1, 2]]
      game_loop do
        rows[0][0] += 1
        draw_number rows, 0, 0, :white
      end
    end
  end

  def test_a_class_asked_of_an_array
    agrees("Array === xs", reads: %i[a b], on: COMPILER) do
      xs = [1]
      ys = [2]
      a = 0
      b = 0
      game_loop do
        xs[0] += 1
        a = Array === xs && Array === ys && !(Integer === xs) ? 1 : 2 # rubocop:disable Style/CaseEquality -- the case
        b = (Integer === xs[0] ? 1 : 2) + (ys.frozen? ? 10 : 20) + (xs.frozen? ? 100 : 200) # rubocop:disable Style/CaseEquality -- the case
      end
    end
  end

  def test_a_number_is_true_whatever_it_is
    agrees("xs[0] ? 1 : 2", reads: %i[a b c d], on: COMPILER) do
      xs = [0, 4]
      q = [1]
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        xs[0] += 1
        q << 2
        a = xs[0] ? 1 : 2
        b = q.size ? 3 : 4
        c += 1 if xs[0] && xs[0] > 1
        d = xs[1].nil? || xs[0] == nil ? 5 : (c + 1 ? 6 : 7) # rubocop:disable Style/NilComparison -- the case
      end
    end
  end

  def test_a_local_given_another_array_on_the_right_of_and
    agrees("(n = ys)[0] == 5", reads: %i[b], passes: 5, on: COMPILER) do
      xs = [1]
      ys = [2]
      a = 0
      b = 0
      game_loop do
        a += 1
        xs[0] += 1
        ys[0] += 2
        n = xs
        b += 1 if a > 2 && (n = ys)[0] == 5
        b += n[0]
      end
    end
  end

  # A place worked out before the line leaves is used by nothing, and no mistake of the author's.
  def test_a_line_that_leaves_after_it_worked_out_a_place
    agrees("xs[(a + 4) % 4] = (break)", reads: %i[a b xs], passes: 3, on: COMPILER) do
      xs = [1, 2, 3, 4]
      a = 0
      b = 0
      game_loop do
        a += 1
        2.times do |k|
          b += 1
          xs[(a + 4) % 4] = (k.even? ? 3 : (break)) if a < 3
        end
      end
    end
  end

  # --- what stops the game ---

  def test_a_read_past_the_end_stops_the_game
    stops("xs[a]", /The Array `xs` has no such item, so `\[\]` gives nil in Ruby/, passes: 4, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        xs[0] = a
        b = xs[a]
      end
    end
  end

  def test_a_place_before_the_first_item_stops_the_game
    stops("xs[a]", /has no such item/, passes: 4, on: COMPILER) do
      xs = [1, 2, 3]
      a = -1
      b = 0
      game_loop do
        a -= 1
        xs[0] = a
        b = xs[a]
      end
    end
  end

  def test_a_write_past_the_end_stops_the_game
    stops("xs[a] = 1", /no item at this place\. A write past the end makes an Array longer/, passes: 4, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      game_loop do
        a += 1
        xs[a] = 1
      end
    end
  end

  def test_pop_of_an_empty_array_whose_answer_is_used_stops_the_game
    stops("a = q.pop", /has no such item, so `pop` gives nil in Ruby/, on: COMPILER) do
      q = [1]
      a = 0
      game_loop { a = q.pop }
    end
  end

  def test_max_of_an_empty_array_stops_the_game
    stops("q.max", /so `max` gives nil in Ruby/, on: COMPILER) do
      q = [1]
      a = 0
      game_loop do
        a = q.max
        q.clear
      end
    end
  end

  def test_an_item_past_the_room_stops_the_game
    stops("q << 1", /`q` is full: it has room for 2 items/, passes: 3, on: COMPILER) do
      q = Array.new(capacity: 2)
      game_loop { q << 1 }
    end
  end

  def test_a_frozen_array_changed_stops_the_game
    stops("xs[0] = 1", /can't modify frozen Array: \[1, 2\] \(FrozenError\)/, on: COMPILER) do
      xs = [1, 2].freeze
      a = 0
      game_loop do
        a += 1
        xs[0] = 1 if a == 2
      end
    end
  end

  # --- what is refused for now ---

  REFUSED = {
    "flags" => [/then is given true or false/, proc { q = []; game_loop { q << true } }],
    "Symbols" => [/An Array that holds a Symbol/, proc { q = [:a]; game_loop { q[0] = :b } }],
    "whole numbers and fractions" => [/holds whole numbers and fractions/, proc { q = [1, 2.5]; game_loop { q[0] = 1 } }],
    "a fraction into whole numbers" => [/holds whole numbers, then is given a fraction/, proc { q = [1]; game_loop { q[0] = 1.5 } }],
    "a number and then a Symbol into nil" => [/then is given a Symbol/, proc { q = [nil]; game_loop { q[0] = 1; q << :a } }],
    "a write at the size" => [/which makes it longer/, proc { q = [1]; game_loop { q[1] = 2 } }],
    "a slice" => [/`\[\]` on an Array that the game changes, written this way/, proc { a = 0; q = [1]; game_loop { q[0] = 1; a = q[0, 1].size } }],
    "map" => [/`map` on an Array/, proc { q = [1]; game_loop { q[0] = 1; q.map { |x| x } } }],
    "insert" => [/`insert` on an Array/, proc { q = [1]; game_loop { q[0] = 1; q.insert(0, 1) } }],
    "==" => [/`==` on an Array/, proc { a = 0; q = [1]; game_loop { q[0] = 1; a = 1 if q == [1] } }],
    "for" => [/`for` over an Array/, proc { a = 0; q = [1]; game_loop { q[0] = 1; for x in q do a += x end } }],
    "a verb given one" => [/An Array that the game changes, handed to `draw_number`/, proc { q = [1]; game_loop { q[0] = 1; draw_number q, 0, 0, :white } }],
    "a constant's Array" => [/that no local of setup holds/, proc { game_loop { REFUSED_HOLDER << 1 } }]
  }.freeze
  REFUSED_HOLDER = [] # rubocop:disable Style/MutableConstant -- an Array a game changes

  def test_what_is_not_built_is_refused_naming_it
    REFUSED.each do |name, (words, game)|
      error = assert_raises(VBlank::RubyCompiler::Refused, name) { built_program(:compiled, &game) }
      assert_match words, error.message, name
    end
  end

  # Setup reads an entry of a table, at an index written out, into an Array the game then changes: the list starts
  # with that entry.
  def test_an_item_setup_read_from_a_table_starts_the_list
    agrees("items[0] = table[1]", reads: %i[a], passes: 4, on: COMPILER) do
      steps = table :start_steps, [4, 5, 6], width: :half
      items = [1, 2]
      items[0] = steps[1]
      a = 0
      game_loop do
        items[1] += 1
        a += items[0] + items[1]
      end
    end
  end

  # Setup stored a number the game works out (a table entry at a place the game picks) into an Array the game then
  # changes: the refusal names that, not the class the number would have.
  def test_an_item_setup_worked_out_names_a_number_the_game_works_out
    refused("items[axis] = table[n]", /An Array that holds a number the game works out, and that the game changes/, on: :compiled) do
      steps = table :worked_steps, [4, 5, 6], width: :half
      n = var :worked_n, 1
      items = [1, 2]
      2.times { |axis| items[axis] = steps[n] }
      game_loop do
        items[1] += 1
      end
    end
  end

  def test_a_narrow_width_on_an_array_of_fractions_is_refused
    { byte: proc { a = 0; xs = Array.new(2, 0.5, width: :byte); game_loop { xs[0] += 0.25; a = 1 if xs[0] > 0.7 } },
      half: proc { xs = Array.new(width: :half, capacity: 4); f = 0.5; game_loop { xs << f if xs.size < 4 } } }.each do |width, game|
      refused("width: :#{width}", /An Array of fractions with `width: :#{width}`.*fills a whole word/m, on: :compiled, &game)
      refused("width: :#{width}, rewritten", /holds fractions, and `width: :#{width}` is too small/, on: :rewritten, &game)
    end
  end

  def test_settings_array_new_cannot_take_are_refused
    error = assert_raises(ArgumentError) { built_program(:compiled) { Array.new(4, 0, capacity: 2) } }
    assert_match(/Give it a capacity of 4 or more/, error.message)
  end

  def test_array_new_outside_a_game_is_ruby_s_own
    assert_equal [], Array.new(width: :byte) # the settings only a build reads are dropped where none runs
    assert_equal [0, 0], Array.new(2, 0)
  end
end
