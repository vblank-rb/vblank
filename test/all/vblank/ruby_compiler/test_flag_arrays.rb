# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Arrays of flags (true and false) and of Symbols that setup made and per-frame code changes, on the plain
# Ruby compiler, held to Ruby's own answers (RubyAnswers).
FlagFoe = Struct.new(:x, :awake, :mode)

FlagBox = Struct.new(:items)

FlagPurse = Struct.new(:coins)

class TestFlagArrays < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "FlagBox"]

  def test_a_flag_is_written_and_read_at_a_known_place
    agrees("flags[1] = true", reads: %i[m], passes: 3, on: COMPILER) do
      flags = [false, false, true]
      m = 0
      game_loop do
        flags[1] = true
        flags[2] = false if m > 1
        m += 1
        m += 10 if flags[1]
        m += 100 if flags[2]
      end
    end
  end

  def test_a_symbol_is_written_and_read_at_a_known_place
    agrees("states[1] = :awake", reads: %i[m], passes: 4, on: COMPILER) do
      states = %i[asleep asleep dead]
      m = 0
      game_loop do
        states[1] = :awake if m > 0
        states[0] = :dead if m > 2
        m += 1
        m += 10 if states[1] == :awake
        m += 100 if states[0] == :dead
      end
    end
  end

  def test_a_flag_at_a_place_the_game_works_out_and_written_from_a_test
    agrees("flags[m % 3] = m > 2", reads: %i[m n], passes: 8, on: COMPILER) do
      flags = [true, false, false]
      m = 0
      n = 0
      game_loop do
        m += 1
        flags[m % 3] = m > 2
        flags[(m + 1) % 3] = !flags[m % 3]
        n += 1 if flags[m % 3]
        n += 10 if flags[(m + 2) % 3] && m.odd?
      end
    end
  end

  def test_a_flag_read_into_a_local_and_a_negative_place
    agrees("f = flags[-1]; g = flags[a]", reads: %i[m], passes: 6, on: COMPILER) do
      flags = [false, true, false, true]
      a = 0
      m = 0
      game_loop do
        a = (a + 1) % 4
        flags[a] = !flags[a - 1]
        f = flags[-1]
        g = flags[a]
        m += 1 if f
        m += 10 if g
        m += 100 if flags.first
        m += 1000 if flags.last
      end
    end
  end

  def test_symbols_read_into_a_local_and_compared
    agrees("s = states[a]; case s", reads: %i[m], passes: 8, on: COMPILER) do
      states = %i[idle walk jump]
      a = 0
      m = 0
      game_loop do
        a = (a + 1) % 3
        s = states[a]
        states[(a + 1) % 3] = :idle if s == :jump
        states[a] = :jump if s == :walk
        case s
        when :idle then m += 1
        when :walk then m += 10
        else m += 100
        end
        m += 1000 if states[a] == :jump
      end
    end
  end

  def test_a_symbol_copied_from_one_item_to_another
    agrees("states[1] = states[0]", reads: %i[m], passes: 5, on: COMPILER) do
      states = %i[idle walk jump]
      mode = :idle
      m = 0
      game_loop do
        m += 1
        mode = :walk if m == 2
        states[m % 3] = mode
        states[(m + 1) % 3] = states[m % 3]
        m += 10 if states[0] == states[1]
      end
    end
  end

  def test_size_first_last_empty_and_include
    agrees("flags.size, include?", reads: %i[m], passes: 5, on: COMPILER) do
      flags = [false, false, false]
      states = %i[idle walk]
      mode = :idle
      m = 0
      game_loop do
        m += 1
        flags[m % 3] = true if m > 2
        mode = :walk if m > 3
        m += 100 if flags.include?(true)
        m += 1000 if flags.include?(false)
        m += 10 if states.include?(mode)
        m += 20 if states.include?(:jump)
        m += 30 if flags.include?(1)
        m += 40 if states.include?(1)
        m += flags.size
        m += 5000 unless flags.empty?
      end
    end
  end

  def test_each_and_each_with_index_over_flags_and_symbols
    agrees("flags.each, states.each_with_index", reads: %i[m n], passes: 4, on: COMPILER) do
      flags = [true, false, true]
      states = %i[idle walk jump]
      m = 0
      n = 0
      game_loop do
        m += 1
        flags[m % 3] = !flags[m % 3]
        flags.each { |flag| n += 1 if flag }
        states.each_with_index { |state, at| n += (at + 1) * 10 if state == :walk || (state == :jump && m > 2) }
        flags.each_with_index { |flag, at| n += 1000 * at if flag }
        states[m % 3] = :walk if m.even?
      end
    end
  end

  def test_flags_and_symbols_pushed_and_popped
    agrees("flags << m.odd?; states.pop", reads: %i[m n], passes: 7, on: COMPILER) do
      flags = [true]
      states = %i[idle]
      m = 0
      n = 0
      game_loop do
        m += 1
        flags << m.odd? if flags.size < 4
        states << :walk if m.even? && states.size < 3
        flags.shift if m == 5
        last = states.pop if m == 6
        n += 1 if last == :walk
        n += 10 if flags.last
        n += flags.size * 100 + states.size * 1000
      end
    end
  end

  def test_an_array_made_empty_takes_the_kind_of_what_it_is_given
    agrees("flags = []; flags << true", reads: %i[m], passes: 4, on: COMPILER) do
      flags = []
      names = []
      m = 0
      game_loop do
        m += 1
        flags << (m > 1) if flags.size < 3
        names << :walk if names.size < 2
        m += 10 if flags.last
        m += 100 if names.first == :walk
      end
    end
  end

  def test_sum_of_flags_is_refused
    refused("flags.sum", /`sum` of an Array of true or false/, on: :compiled) do
      flags = [true, false]
      m = 0
      game_loop { m += 1; flags[0] = false; m += flags.sum }
    end
  end

  def test_flags_and_symbols_in_one_array_are_built
    agrees("[true, :a]", reads: %i[m trues as], passes: 6, on: COMPILER) do
      items = [true, :a]
      m = trues = as = 0
      game_loop do
        m += 1
        items[0] = false if m == 3
        trues += 1 if items[0] == true
        as += 1 if items[1] == :a
      end
    end
  end

  def test_nil_beside_flags_is_refused
    refused("[true, nil]", /An Array of true or false that also holds nil/, on: :compiled) do
      items = [true, nil]
      m = 0
      game_loop { m += 1; items[0] = false }
    end
  end

  def test_a_read_past_the_end_is_nil_and_false_as_a_test
    agrees("flags[a]", reads: %i[m], passes: 6, on: COMPILER) do
      flags = [true, false, true]
      states = %i[idle walk]
      a = -5
      m = 0
      game_loop do
        a += 1
        m += 1 if flags[a]
        m += 10 if flags[a].nil?
        m += 100 if states[a] == :walk
        m += 1000 if states[a].nil?
        m += 10_000 if flags.fetch(a, true)
      end
    end
  end

  def test_array_new_of_flags_with_a_capacity
    agrees("Array.new(3, false, capacity: 6)", reads: %i[m], passes: 5, on: COMPILER) do
      taken = Array.new(3, false)
      seen = Array.new(4, :none, capacity: 4)
      m = 0
      game_loop do
        m += 1
        taken[m % 3] = true if m.odd?
        seen[m % 4] = :seen
        m += 10 if taken[0]
        m += 100 if seen[1] == :seen
        m += 1000 unless taken[2]
      end
    end
  end

  def test_a_flag_array_made_as_the_game_plays
    agrees("flags = Array.new(3, false) in the pass", reads: %i[m], passes: 4, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        flags = Array.new(3, false)
        flags[m % 3] = true
        m += 10 if flags[1]
        m += 100 if flags[2]
      end
    end
  end

  def test_a_field_of_a_pool_of_structs_that_holds_a_flag
    agrees("foes.each { |foe| foe.awake = ... }", reads: %i[m], passes: 5, on: COMPILER) do
      foes = [FlagFoe.new(1, false, :idle), FlagFoe.new(2, true, :idle)]
      m = 0
      game_loop do
        m += 1
        foes[m % 2].awake = !foes[m % 2].awake
        foes[m % 2].mode = :hunt if m > 2
        foes.each do |foe|
          m += 10 if foe.awake
          m += 100 if foe.mode == :hunt
        end
      end
    end
  end

  # An Array kept in a save record is saved and loaded as Ruby's own would be: the load puts back what the save held. The
  # answers are worked out by hand, since the Ruby run has no save memory.
  def test_an_array_of_flags_kept_in_a_save_record
    player = played_game(10, :compiled) do
      taken = [false, false, false]
      m = a = b = c = 0
      files = save_data(:game) { keep taken }
      game_loop do
        m += 1
        taken[m % 3] = true if m < 5
        files[0].save if m == 4
        taken[0] = !taken[0] if m == 6
        taken[1] = false if m == 6
        files[0].load if m == 8
        a = taken[0] ? 1 : 0
        b = taken[1] ? 1 : 0
        c = taken[2] ? 1 : 0
      end
    end
    # All three are taken when the save is made; pass 6 undoes two of them; the load on pass 8 puts all three back.
    assert_equal [1, 1, 1], [player[:a], player[:b], player[:c]]
  end

  def test_an_array_of_numbers_kept_in_a_save_record
    player = played_game(10, :compiled) do
      scores = [10, 20, 30]
      m = a = b = c = 0
      files = save_data(:game) { keep scores }
      game_loop do
        m += 1
        scores[m % 3] += m if m < 5
        files[0].save if m == 4
        scores[0] = 99 if m == 6
        files[0].load if m == 8
        a = scores[0]
        b = scores[1]
        c = scores[2]
      end
    end
    # [13, 25, 32] when saved; pass 6 writes 99; the load on pass 8 puts [13, 25, 32] back.
    assert_equal [13, 25, 32], [player[:a], player[:b], player[:c]]
  end

  def test_an_array_of_symbols_kept_in_a_save_record
    player = played_game(10, :compiled) do
      modes = %i[idle idle idle]
      m = a = b = 0
      files = save_data(:game) { keep modes }
      game_loop do
        m += 1
        modes[m % 3] = :hunt if m < 3
        files[0].save if m == 4
        modes[0] = :hunt if m == 6
        modes[1] = :idle if m == 6
        files[0].load if m == 8
        a = modes.count(:hunt)
        b = modes[1] == :hunt ? 1 : 0
      end
    end
    # [idle, hunt, hunt] when saved; pass 6 makes it [hunt, idle, hunt]; the load on pass 8 puts the saved one back.
    assert_equal [2, 1], [player[:a], player[:b]]
  end

  def test_an_array_of_fractions_and_one_a_struct_holds_kept_in_a_save_record
    player = played_game(10, :compiled) do
      steps = [0.5, 1.5]
      purse = FlagPurse.new([1, 2, 3])
      m = a = b = c = 0
      files = save_data(:game) { keep steps, purse.coins }
      game_loop do
        m += 1
        steps[m % 2] += 0.25 if m < 5
        purse.coins[m % 3] += 10 if m < 5
        files[0].save if m == 4
        steps[0] = 9.0 if m == 6
        purse.coins[2] = 0 if m == 6
        files[0].load if m == 8
        a = (steps[0] * 4).to_i
        b = (steps[1] * 4).to_i
        c = purse.coins[2]
      end
    end
    # steps [0.5, 1.5] gain 0.25 on passes 1 and 3 (item 1) and 2 and 4 (item 0): [1.0, 2.0] when saved; coins [1, 2, 3] gain
    # 10 on passes 1 to 4 at item m % 3: [11, 22, 13] when saved. The load on pass 8 puts both back.
    assert_equal [4, 8, 13], [player[:a], player[:b], player[:c]]
  end

  # An Array of flags whose size the game changes is saved with its size, and a load puts both back.
  def test_an_array_of_flags_that_changes_size_kept_in_a_save_record
    player = played_game(10, :compiled) do
      taken = [false, false]
      m = count = 0
      files = save_data(:game) { keep taken }
      game_loop do
        m += 1
        taken << true if m < 3
        files[0].save if m == 4
        taken << true if m == 5
        files[0].load if m == 7
        count = taken.size
      end
    end
    # Four flags saved on pass 4; pass 5 makes five; the load on pass 7 puts four back.
    assert_equal 4, player[:count]
  end

  def test_a_place_that_holds_one_of_two_arrays_of_flags
    agrees("rows = a.odd? ? one : two", reads: %i[m], passes: 6, on: COMPILER) do
      one = [true, false, false]
      two = [false, false, true]
      a = 0
      m = 0
      game_loop do
        a += 1
        rows = a.odd? ? one : two
        rows[a % 3] = !rows[(a + 1) % 3]
        m += 1 if one[0]
        m += 10 if two[2]
        m += 100 if rows.include?(true)
        m += 1000 if rows.first
      end
    end
  end

  def test_a_place_that_holds_one_of_two_arrays_of_symbols
    agrees("rows = a.odd? ? one : two", reads: %i[m], passes: 6, on: COMPILER) do
      one = %i[idle walk]
      two = %i[walk jump]
      a = 0
      m = 0
      game_loop do
        a += 1
        rows = a.odd? ? one : two
        rows[a % 2] = :jump if a > 2
        rows << :idle if rows.size < 3 && a > 3
        m += 1 if rows[0] == :walk
        m += 10 if one.include?(:jump)
        m += 100 if rows.last == :idle
      end
    end
  end

  def test_an_array_of_flags_beside_an_array_of_numbers_in_one_place_is_refused
    refused("rows = a.odd? ? flags : numbers", /holds several Arrays that are not all of one kind/, on: :compiled) do
      flags = [true, false]
      numbers = [1, 2]
      a = 0
      m = 0
      game_loop do
        a += 1
        rows = a.odd? ? flags : numbers
        m += 1 if rows.size > 1
      end
    end
  end

  def test_arrays_of_flags_and_symbols_made_as_the_game_plays
    agrees("q = [a > 2]; q << true; names = [:a]", reads: %i[m], passes: 6, on: COMPILER) do
      a = 0
      m = 0
      game_loop do
        a += 1
        q = [a > 2, a.odd?]
        q << (a > 4)
        names = [:idle, :walk]
        names << :jump if a > 3
        q[0] = !q[0] if a == 5
        names[1] = :idle if a == 4
        m += 1 if q[0]
        m += 10 if q.include?(true) && q.size == 3
        m += 100 if names.last == :jump
        m += 1000 if names.include?(:walk)
        m += 10_000 if q.last
      end
    end
  end

  def test_an_array_of_flags_made_as_the_game_plays_and_kept_by_a_local_for_many_passes
    agrees("seen = Array.new(3, false) in setup of a loop", reads: %i[m], passes: 6, on: COMPILER) do
      a = 0
      m = 0
      game_loop do
        a += 1
        seen = Array.new(3, false)
        3.times { |i| seen[i] = (a + i).odd? }
        seen.each_with_index { |flag, at| m += at + 1 if flag }
      end
    end
  end

  def test_arrays_of_symbols_held_by_the_fields_of_two_parts
    agrees("r = a.odd? ? p : q; r.items[0] == :a", reads: %i[m], passes: 6, on: COMPILER) do
      one = FlagBox.new([:a, :b])
      two = FlagBox.new([:b, :a])
      a = 0
      m = 0
      game_loop do
        a += 1
        r = a.odd? ? one : two
        r.items[1] = :a if a > 3
        m += 1 if r.items[0] == :a
        m += 10 if two.items.include?(:a) && a > 4
        m += 100 if r.items.first == :b
      end
    end
  end
end
