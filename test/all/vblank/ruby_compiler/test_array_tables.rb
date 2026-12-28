# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that reads an Array it was handed, or one of its own.
class TableReader
  def initialize(items)
    @items = items
    @kinds = %i[fire ice rock]
  end

  attr_reader :items

  def at(place) = @items[place]
  def kind_at(place) = @kinds[place]
  def cost(place) = (@costs ||= [5, 50, 500])[place % 3]
  def put(place, value) = @items[place] = value
end

# A Struct whose member is an Array, and a Struct an Array may hold.
TableBox = Struct.new(:items)

# The Arrays the game never changes, read at a place it works out, on the plain Ruby compiler: a
# table in the cartridge, held to Ruby's own answers (RubyAnswers). The Arrays it changes are
# test_arrays.rb's, and what each read costs is test_arrays_cost.rb's.
class TestArrayTables < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "TableReader", "TableBox", "TestArrayTables"]

  SPEEDS = [3, -5, 8, 200].freeze
  SLOPES = [0.5, -1.25, 3.0].freeze
  STARTS = [4, 5, 6] # rubocop:disable Style/MutableConstant -- an Array the game could change, and does not
  LONG = Array.new(100) { |at| ((at * 37) % 101) - 50 }.freeze

  def test_a_symbol_read_for_its_truth_alone
    agrees("m += 1 if kinds[k % 2]", reads: %i[m], passes: 3, on: COMPILER) do
      kinds = %i[fire ice]
      k = 0
      m = 0
      game_loop do
        k += 1
        m += 1 if kinds[k % 2]
      end
    end
  end

  def test_whole_numbers_at_a_place_worked_out
    agrees("xs[a % 3]", reads: %i[a b], passes: 7, on: COMPILER) do
      xs = [10, 20, 30]
      a = 0
      b = 0
      game_loop do
        a += 1
        b = (b * 3) + xs[a % 3] + xs[a & 1]
      end
    end
  end

  def test_a_constant_and_a_written_out_array
    agrees("SPEEDS[a & 3]", reads: %i[a b c], passes: 9, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        b = (b * 2) + SPEEDS[a & 3] + STARTS[a % 3]
        c = (c * 2) + [7, 8, 9][a % 3]
      end
    end
  end

  def test_fractions
    agrees("SLOPES[a % 3]", reads: %i[a b c], passes: 7, on: COMPILER) do
      a = 0
      b = 0.0
      c = 0
      game_loop do
        a += 1
        b += SLOPES[a % 3]
        c += 1 if SLOPES[a % 3] > 0.25
      end
    end
  end

  def test_flags
    agrees("flags[a % 3]", reads: %i[a b c], passes: 8, on: COMPILER) do
      flags = [true, false, true]
      a = 0
      b = 0
      c = 0
      d = false
      game_loop do
        a += 1
        d = flags[a % 3]
        b += 1 if flags[a % 3]
        b += 10 unless flags[(a + 1) % 3] && d
        c = (c * 2) + (flags[a % 3] == flags[(a + 1) % 3] ? 1 : 0)
        c += 3 if flags[a % 3] == true
      end
    end
  end

  def test_symbols
    agrees("kinds[a % 3]", reads: %i[a b c], passes: 8, on: COMPILER) do
      kinds = %i[fire ice rock]
      a = 0
      b = 0
      c = 0
      mode = :rock
      game_loop do
        a += 1
        mode = kinds[a % 3] if a > 3
        b += 1 if kinds[a % 3] == :ice
        b += 10 if mode == kinds[(a + 1) % 3]
        c = (c * 5) + case kinds[(a * 2) % 3] when :fire then 1 when :ice then 2 else 3 end
        c += 1 if mode == :fire
      end
    end
  end

  def test_a_negative_place_counts_from_the_end
    agrees("xs[-a]", reads: %i[a b c], passes: 4, on: COMPILER) do
      xs = [1, 20, 300]
      flags = [true, false, true, false]
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        b = (b * 2) + xs[1 - a] if a < 4
        c += 1 if flags[-a]
      end
    end
  end

  # Where the game tells nil from an item, so does the read.
  def test_a_place_past_either_end_is_nil
    agrees("xs[a] || 7", reads: %i[a b c d e], passes: 12, on: COMPILER) do
      xs = [1, 20, 300]
      flags = [true, false]
      kinds = %i[fire ice]
      slopes = [0.5, 1.5]
      a = -6
      b = 0
      c = 0
      d = 0
      e = 0
      game_loop do
        a += 1
        b = (b * 3) + (xs[a] || 7)
        c = (c * 3) + (xs[a].nil? ? 1 : 2) + (xs[a] == 20 ? 4 : 8)
        d = (d * 3) + (flags[a] ? 1 : 2) + (flags[a].nil? ? 5 : 6) + (flags[a] == false ? 10 : 20)
        e = (e * 3) + (kinds[a] == :ice ? 1 : 2) + (kinds[a].nil? ? 5 : 6) + (slopes[a].nil? ? 10 : 20)
        e += case kinds[a] when nil then 7 when :fire then 8 else 9 end
        e %= 10_007
        d %= 10_007
        c %= 10_007
        b %= 10_007
      end
    end
  end

  def test_a_place_that_may_be_past_the_end_kept_in_places
    agrees("@mode = kinds[a]", reads: %i[a b c], passes: 8, on: COMPILER) do
      kinds = %i[fire ice]
      flags = [false, true]
      xs = [4, 9]
      @mode = :ice
      @lit = true
      @n = 3
      a = -3
      b = 0
      c = 0
      game_loop do
        a += 1
        @mode = kinds[a]
        @lit = flags[a]
        @n = xs[a]
        b = (b * 2) + (@mode == :ice ? 1 : 0) + (@mode ? 4 : 0) + (@lit ? 8 : 0) + (@lit.nil? ? 16 : 0)
        c = (c * 2) + (@n || 1)
      end
    end
  end

  def test_a_read_past_the_end_used_as_a_number_stops_the_game
    stops("xs[a] + 1", /The Array `xs` has no such item, so `\[\]` gives nil in Ruby/, passes: 4, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        b = xs[a] + 1
      end
    end
  end

  def test_nil_items
    agrees("gaps[a % 4]", reads: %i[a b c d], passes: 9, on: COMPILER) do
      gaps = [3, nil, 5, nil]
      names = [:fire, nil, :ice]
      flags = [nil, true, false]
      nothing = [nil, nil]
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        b = (b * 2) + (gaps[a % 4] || 100) + (gaps[a].nil? ? 1 : 2)
        c = (c * 2) + (names[a % 3].nil? ? 1 : 2) + (names[a] == :ice ? 4 : 8)
        d = (d * 2) + (flags[a % 3] ? 1 : 2) + (flags[a % 3].nil? ? 4 : 8) + (nothing[a & 1].nil? ? 16 : 32)
      end
    end
  end

  def test_fetch_of_nil_items_given_a_fallback_that_may_be_nil
    agrees("[nil].fetch(k % 2, a[k % 3])", reads: %i[m], passes: 7, on: COMPILER) do
      h = [nil]
      a = [4, 5]
      k = m = 0
      game_loop do
        k += 1
        v = h.fetch(k % 2, a[k % 3])
        m = (m * 3) + (v.nil? ? 1 : v) + (h.fetch(k % 3, nil).nil? ? 10 : 20)
      end
    end
  end

  def test_the_other_ways_to_read_one_item
    agrees("fetch, dig, at, slice", reads: %i[a b c d], passes: 6, on: COMPILER) do
      xs = [10, 20, 30]
      q = [1, 2]
      ys = [1, 2]
      flags = [true, false, true]
      a = -1
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        b = (b * 2) + xs.at(a % 3) + xs.slice(a % 3) + xs.dig(a % 3) + xs.fetch(a % 3) + xs.fetch(-1 - (a % 3))
        c = (c * 2) + xs.fetch(a, 5) + (xs.fetch(a, nil) || 6) + (xs.at(a) || 7) + xs.fetch(1) + xs.fetch(9, a) + xs.first + xs.last + xs.dig(2)
        q[0] += 1
        q << a if q.size < 4
        d = (d * 2) + q.fetch(a % 2) + q.fetch(a, 8) + (q.at(a) || 9) + q.dig(0) + q.fetch(-1) + xs.values_at(0, 2).sum
        ys[0] += 1
        d += ys.fetch(9, a) + ys.fetch(-2, a)
        d += 100 if flags.fetch(a % 3) && flags.fetch(a, false)
        c %= 10_007
      end
    end
  end

  def test_fetch_past_the_end_stops_the_game
    stops("xs.fetch(a)", /index outside of array bounds: -3\.\.\.3 \(IndexError\)/, passes: 4, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        b = xs.fetch(a)
      end
    end
    stops("xs.fetch(3)", /index 3 outside of array bounds: -3\.\.\.3 \(IndexError\)/, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        b = xs.fetch(3) if a == 2
      end
    end
  end

  def test_a_part_s_array_a_struct_s_and_one_kept_once
    agrees("reader.at(a)", reads: %i[a b c], passes: 6, on: COMPILER) do
      xs = [2, 4, 6, 8]
      reader = TableReader.new(xs)
      box = TableBox.new([5, 6, 7])
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        b = (b * 2) + reader.at(a & 3) + reader.items[a & 1] + box.items[a % 3] + reader.cost(a)
        squares = once { Array.new(8) { |n| n * n } }
        cubes = (@cubes ||= Array.new(8) { |n| n * n * n })
        c += squares[a & 7] - cubes[a & 7] + (reader.kind_at(a % 3) == :rock ? 1000 : 0)
      end
    end
  end

  # --- one the build finds changed ---

  # The read is walked before the line that changes the Array, in each of these.
  def test_an_array_found_changed_after_it_was_read_is_kept_in_memory
    agrees("b += xs[a % 3]; xs[0] += 1", reads: %i[xs a b], passes: 5, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        b = (b * 2) + xs[a % 3]
        xs[a % 3] += 10
      end
    end
  end

  def test_an_array_changed_through_another_name
    agrees("ys[0] += 1", reads: %i[xs a b c], passes: 5, on: COMPILER) do
      xs = [1, 2, 3]
      ys = xs
      reader = TableReader.new(ys)
      box = TableBox.new(xs)
      a = 0
      b = 0
      c = 0
      func(:later) { box.items[a % 3] += 100 }
      game_loop do
        a += 1
        b = (b * 2) + xs[a % 3] + ys[(a + 1) % 3]
        c = (c * 2) + reader.at(a % 3)
        zs = reader.items
        zs[a % 3] -= 1
        reader.put(a % 2, b % 7)
        call :later
      end
    end
  end

  def test_an_array_that_grows_after_it_was_read
    agrees("xs << a", reads: %i[xs a b], passes: 5, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        b = (b * 2) + (xs[a] || 50)
        xs << a if xs.size < 5
      end
    end
  end

  def test_an_array_a_once_changes_is_kept_in_memory
    agrees("once { xs << 4 }", reads: %i[a b], passes: 4, on: COMPILER) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      game_loop do
        a += 1
        b = (b * 2) + (xs[a] || 50)
        once { xs << 4 }
      end
    end
  end

  # What a line read is what setup had put there by then.
  def test_setup_changes_an_array_after_a_line_read_it
    skip_when_shortcut_is_off(:array_tables, "it holds what a table was made from")
    program = built_program(:compiled) do
      xs = [1, 2, 3]
      a = 0
      b = 0
      c = 0
      repeat(3) { |at| b += xs[at] }
      xs[0] = 100
      game_loop { c = xs[a % 3] }
    end
    player = game_player.run(program, frames: 1)

    assert_equal [6, 100], [player[:b], player[:c]]
  end

  # --- one table ---

  def test_one_table_however_many_reads_and_names
    skip_when_shortcut_is_off(:array_tables, "it counts the tables a build makes")
    names = tables_of do
      xs = [1, 2, 3]
      ys = xs
      reader = TableReader.new(xs)
      a = 0
      b = 0
      game_loop do
        a += 1
        b += xs[a % 3] + ys[a % 3] + reader.at(a % 3) + (xs[a] || 2)
        b += STARTS[a % 3]
        2.times { b += STARTS[a % 3] }
      end
    end

    assert_equal [[1, 2, 3], [4, 5, 6]], names.map(&:values).sort
  end

  def test_no_table_where_no_read_needs_one
    tables = tables_of do
      xs = [1, 2, 3]
      ys = [4, 5, 6]
      a = 0
      b = 0
      game_loop do
        a += 1
        b += xs[1] + xs.first + xs.sum + xs.size
        xs.each { |x| b += x }
        # Walked as a known loop, then taken back and made the game's.
        ys.each { |y| b += y if ys[0] == 4 }
        b += ys[a % 3] if ys.size > 5
      end
    end

    assert_empty tables
  end

  def test_a_table_is_as_narrow_as_its_values
    skip_when_shortcut_is_off(:narrow_tables, "it holds the width of a table")
    { [0, 255] => [:byte, false], [-128, 127] => [:byte, true], [0, 256] => [:half, false], [-129, 0] => [:half, true],
      [0, 65_536] => [:word, false], [-1, 40_000] => [:word, true] }.each do |values, (width, signed)|
      tables = tables_of do
        xs = values
        a = 0
        b = 0
        game_loop do
          a += 1
          b = xs[a & 1]
        end
      end
      assert_equal [[width, signed]], tables.map { |table| [table.width, table.signed] }, values.inspect
    end
  end

  # --- walks ---

  def test_each_over_a_long_array_is_a_loop
    agrees("LONG.each", reads: %i[a b c d], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        LONG.each { |x| b += x * a }
        LONG.each_with_index do |x, at|
          next if x < 0
          break if at > 80

          c += x - at
        end
        LONG.each { d += 1 }
        LONG.size.times { |at| d += LONG[at] if LONG[at] > 40 }
      end
    end
  end

  def test_each_over_long_arrays_of_each_kind
    agrees("flags.each", reads: %i[b c d e], passes: 2, on: COMPILER) do
      flags = Array.new(80) { |at| at % 3 == 0 } # rubocop:disable Style/NumericPredicate -- the case
      kinds = Array.new(70) { |at| %i[fire ice rock][at % 3] }
      slopes = Array.new(66) { |at| at * 0.25 }
      gaps = Array.new(90) { |at| at % 4 == 1 ? nil : at }
      b = 0
      c = 0
      d = 0
      e = 0
      game_loop do
        flags.each { |flag| b += flag ? 1 : 2 }
        kinds.each_with_index { |kind, at| c += at if kind == :ice }
        slopes.each { |slope| d += 1 if slope > 3.1 }
        gaps.each { |gap| e += gap || 1000 }
      end
    end
  end

  def test_walks_inside_walks_and_shadowed_locals
    agrees("LONG.each inside LONG.each", reads: %i[a b c x], passes: 2, on: COMPILER) do
      small = [1, 2, 3]
      a = 0
      b = 0
      c = 0
      x = 5
      game_loop do
        a += 1
        LONG.each_with_index do |x, at|
          next if at % 10 != 0

          small.each { |y| b += x * y }
          x += 1
          c += x
          small.each { |x| c += x } # rubocop:disable Lint/ShadowingOuterLocalVariable -- the case
          LONG.each { |z| b += 1 if z == x }
        end
        x += 1
      end
    end
  end

  # The item is what it was when the round began, whatever the block changes.
  def test_a_walk_s_item_is_read_before_the_block_changes_what_it_is_worked_out_from
    agrees("xs.each, xs[at] = 0", reads: %i[xs b c], passes: 3, on: COMPILER) do
      xs = Array.new(70) { |at| at }
      b = 0
      c = 0
      game_loop do
        xs.each_with_index do |x, at|
          xs[at] = 0
          b += x
        end
        xs.each_with_index { |x, at| xs[at] = x + at }
        xs.each { |x| c += x }
      end
    end
  end

  def test_the_value_of_a_walk
    agrees("100.times { break at }", reads: %i[a b c], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        b = 100.times { |at| break at if LONG[at] == a }
        c = 100.times { |at| c += 1 if at == a }
        b += 80.times { |at| break at if at == 70 + a && a < 3 }
        LONG.each { |x| break x if x == a }
        c += LONG.each { |x| c += 1 if x == a }.size
      end
    end
  end

  def test_include_of_a_number_the_game_works_out
    agrees("LONG.include?(a)", reads: %i[a b c d], passes: 8, on: COMPILER) do
      kinds = %i[fire ice rock]
      flags = [true, true]
      mixed = [1, 2.5, nil, :fire]
      a = -3
      b = 0
      c = 0
      d = 0
      f = 0.0
      mode = :fire
      game_loop do
        a += 1
        f += 0.5
        mode = kinds[a % 3]
        b += 1 if LONG.include?(a * 5)
        b += 100 if [3, 1, 2].include?(a)
        b += 1000 if [0, 4].member?(a)
        c += 1 if kinds.include?(mode)
        c += 10 if %i[ice rock].include?(mode)
        c += 100 if flags.include?(a > 2)
        d += 1 if SLOPES.include?(f)
        d += 10 if STARTS.include?(f)
        d += 100 if SLOPES.include?(a)
        d += 1000 if mixed.include?(a)
        d += 10_000 if mixed.include?(LONG[a])
        d += 1_000_000 if [false, false].include?(a > 2)
        d += 100_000 if mixed.include?(:fire) && kinds.include?(:ice) && !flags.include?(false) && mixed.include?(1.0) && !mixed.include?("x")
      end
    end
  end

  # --- places that are proven, and facts that end ---

  # A place whose tree proves it is in the Array is read with no test of it: none of these games
  # stops.
  def test_a_place_that_is_proven_is_not_tested
    skip_when_shortcut_is_off(:place_checks, "it counts the tests a read makes")
    skip_when_shortcut_is_off(:copies_left_out, "a copy of a place hides that its tree proves it in the Array")
    program = built_program(:compiled) do
      map = Array.new(64) { |n| n }
      order = [2, 0, 1]
      a = 0
      b = 0
      game_loop do
        a += 1
        b += map[((a & 7) * 8) + (a % 8)] + map[a.clamp(0, 63)] + map[(a & 255) >> 2] + map[63 & a] + order[order[a % 3]]
        8.times { |y| 8.times { |x| b += map[(y * 8) + x] if x == a } }
        70.times { |n| b += map[n] if a == n }
      end
    end

    assert_equal 1, program.walk.count { |node| node.kind == :stop }, "only map[n] of the 70 rounds is tested"
  end

  # A read under `if n < 64` of a 64-item Array needs no test of its place: the line before answered
  # it (IR::KnownSizes).
  def test_a_read_under_a_test_of_its_place_is_not_tested_again
    game = proc do
      map = Array.new(64) { |n| n }
      b = 0
      game_loop do
        70.times { |n| b += map[n] if n < 64 }
      end
    end

    skip_when_shortcut_is_off(:sizes_in_flow, "it counts the tests a read makes")
    skip_when_shortcut_is_off(:copies_left_out, "a copy of the place hides the test above from the read")
    assert_equal 0, built_program(:compiled, &game).walk.count { |node| node.kind == :stop }
    off = built_program(:compiled, shortcuts: VBlank::RubyCompiler::Shortcuts.without(:sizes_in_flow), &game)
    assert_equal 1, off.walk.count { |node| node.kind == :stop }, "with the pass off the test stays"
  end

  # One that is not: a number one past the last, a loop's number kept past the loop or changed in
  # it, a product past 32 bits.
  def test_a_place_that_is_not_proven_is_tested
    agrees("map[(a & 3) + 1]", reads: %i[a b], passes: 9, on: COMPILER) do
      map = [5, 6, 7, 8]
      a = 0
      b = 0
      game_loop do
        a += 1
        b = (b * 2) + (map[(a & 3) + 1] || 50) + (map[(a & 3) * 2] || 60) + (map[a.clamp(0, 4)] || 70) + (map[a.clamp(-5, 3)] || 80) + (map[(a & 7) >> 0] || 90)
        b += (map[(a & 1) * 4] || 130) + (map[[4, 0][a & 1]] || 140) + (map[a.clamp(-9, 2)] || 150)
        last = nil
        4.times { |n| last = n }
        70.times { |n| last = n if n == a * 2 }
        b += map[last] || 100
        6.times do |n|
          n += 1
          b += map[n] || 110
        end
        b += map[(a & 65_535) * 65_536 * 4] || 120
        b %= 10_007
      end
    end
  end

  def test_include_of_a_fraction_worked_out
    agrees("[1.0, 2.5].include?(g + 1.0)", reads: %i[b], passes: 8, on: COMPILER) do
      many = [0.5, 1.5, 2.5, 3.5, 9.0, Float::INFINITY, -Float::INFINITY, 1e9, Float::NAN]
      slopes = [0.5, 2.5, 4.0, 1.0, 3.5]
      a = 0
      b = 0
      g = 0.0
      game_loop do
        a += 1
        g += 0.5
        b = (b * 2) + ([1.0, 2.5].include?(g + 1.0) ? 1 : 0) + ([1, 2, 3].include?(g * 2.0) ? 2 : 0) + ([1, 2].include?(g) ? 4 : 0)
        b = (b * 2) + (slopes.include?(slopes[a % 5]) ? 1 : 0) + (many.include?(g) ? 2 : 0) + (many.include?(slopes[a % 5] + 1.0) ? 4 : 0) + (many.include?(a) ? 8 : 0)
        b += 16 if [Float::INFINITY, 2.0].include?(g) || [1e9].include?(g + 0.5)
        b %= 10_007
      end
    end
  end

  def test_a_walk_that_never_reads_its_item
    agrees("names.each_with_index { |_, at| }", reads: %i[b c], passes: 3, on: COMPILER) do
      names = Array.new(70, &:to_s)
      mixed = [1, :fire, "a", nil] * 20
      pair = [1, 2]
      b = 0
      c = 0
      game_loop do
        names.each_with_index { |_, at| b += at }
        mixed.each { |_| c += 1 }
        mixed.each { c += 2 }
        LONG.each_with_index { |it, _| b += it }
        LONG.each { b += it }
        LONG.each { b += _1 }
        names.each_with_index { |_name, at| pair.each { |x| c += x * at } }
      end
    end
  end

  def test_fetch_of_an_array_of_nothing_but_nil
    agrees("gaps.fetch(a, 7)", reads: %i[b c d], passes: 7, on: COMPILER) do
      gaps = [nil, nil, nil]
      later = [nil, nil, nil]
      a = -5
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        b = (b * 2) + (gaps.fetch(a, 7) || 1) + (gaps.fetch(a, nil).nil? ? 4 : 8)
        c = (c * 2) + (gaps.fetch(a % 3).nil? ? 1 : 2)
        d = (d * 2) + (later.fetch(a, 7) || 1) + (later.fetch(a % 3) || 5)
        later[a % 3] = a
      end
    end
    stops("gaps.fetch(a)", /index outside of array bounds: -2\.\.\.2 \(IndexError\)/, passes: 4, on: COMPILER) do
      gaps = [nil, nil]
      a = 0
      b = 0
      game_loop do
        a += 1
        b += 1 if gaps.fetch(a).nil?
      end
    end
  end

  # --- what is refused ---

  REFUSED = {
    "Arrays" => [/An Array that holds an Array, read at a place/, proc { a = 0; b = 0; xs = [[1], [2]]; game_loop { a += 1; b = xs[a & 1][0] } }],
    "a long walk of objects" => [/70 TableBox objects that setup made, more than the 8 its room holds/, proc { b = 0; xs = Array.new(70) { TableBox.new(1) }; game_loop { xs.each { |x| b += x.items } } }, { TableBox => 8 }],
    "whole numbers and fractions" => [/An Array that holds whole numbers and fractions, read at a place/, proc { a = 0; b = 0; xs = [1, 2.5]; game_loop { a += 1; b = 1 if xs[a & 1] > 1 } }],
    "a number too big" => [/An Array that holds 4294967296, a number past the biggest the console keeps,/, proc { a = 0; b = 0; xs = [1, 2**32]; game_loop { a += 1; b = xs[a & 1] } }],
    "no number" => [/An Array that holds Infinity/, proc { a = 0; b = 0; xs = [1.5, Float::INFINITY]; game_loop { a += 1; b = 1 if xs[a & 1] > 1.0 } }],
    "a fraction for a place" => [/An Array's place that is a fraction/, proc { f = 0.0; b = 0; xs = [1, 2]; game_loop { f += 0.5; b = xs[f] } }],
    "a slice" => [/`\[\]` on Array/, proc { a = 0; b = 0; xs = [1, 2]; game_loop { a += 1; b = xs[a, 1].size } }],
    "the value of a walk left with another" => [/`break` with a value out of a counted walk/, proc { a = 0; game_loop { a = LONG.each { |x| break x if x == a } } }],
    "an Array changed whose place setup moved" => [/that the game changes and that setup moved to another place/, proc { a = 0; b = 0; keeper = TableReader.new(nil); ys = [1, 2]; repeat(2) { b += ys[a & 1] }; keeper = TableReader.new(ys); ys = nil; game_loop { a += 1; keeper.put(a & 1, 4) } }]
  }.freeze

  def test_what_is_not_built_is_refused_naming_it
    REFUSED.each do |name, (words, game, rooms)|
      error = assert_raises(VBlank::RubyCompiler::Refused, name) { built_program(:compiled, rooms: rooms || {}, &game) }
      assert_match words, error.message, name
      assert_match(/\A#{Regexp.escape(File.basename(__FILE__))}:\d+: /, error.message, name)
    end
  end

  # An Array of rows read at a worked-out number is refused with what to write in its place.
  def test_a_row_picked_by_a_worked_out_number_says_what_to_write
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        k = 0
        far = 0
        rows = [[1.5, 0.0], [2.5, 0.0]]
        game_loop do
          k += 1
          row = rows[k & 1]
          far = 1 if row[0] > 2.0
        end
      end
    end

    assert_includes error.message, "`case k when 0 then rows[0] else rows[1] end`"
    assert_match(/one Array for each column/, error.message)
  end

  # The line that refusal says to write, as it says it, gives what Ruby gives.
  def test_the_case_the_row_refusal_says_to_write_builds
    agrees("far", reads: %i[far], passes: 6, on: COMPILER) do
      k = 0
      far = 0
      rows = [[1.5, 0.0], [2.5, 0.0]]
      game_loop do
        k = 1 - k
        row = case k when 0 then rows[0] else rows[1] end
        far += 1 if row[0] > 2.0
      end
    end
  end

  # --- what building costs ---

  # Twenty reads whose nil the game tells, and twenty Arrays found changed after they were read, are
  # each found in the build that finds the first number the game keeps. A read of a table needs
  # none.
  def test_many_sites_are_found_in_one_build
    told = builds_of do |builds|
      builds << 1
      a = 0
      b = 0
      xs = [1, 2, 3]
      game_loop do
        a += 1
        20.times { |n| b += xs[a + n] || 5 }
      end
    end
    changed = builds_of do |builds|
      builds << 1
      a = 0
      b = 0
      rows = Array.new(20) { [1, 2, 3] }
      game_loop do
        a += 1
        rows.each { |row| b += row[a % 3] }
        rows.each { |row| row[a % 3] += 1 }
      end
    end
    read = builds_of do |builds|
      builds << 1
      a = 0
      b = 0
      rows = Array.new(20) { |n| [1, 2, n] }
      game_loop do
        a += 1
        rows.each { |row| b += row[a % 3] }
      end
    end

    assert_equal [2, 2, 2], [told, changed, read]
  end

  private

  def tables_of(&game)
    built_program(:compiled, &game).walk.select { |node| node.kind == :table }
  end

  # How many times the game is built, each a run of its setup, which counts them.
  def builds_of(&game)
    builds = RubyAnswers::Builds.new
    built_program(:compiled) { instance_exec(builds, &game) }
    builds.count
  end
end
