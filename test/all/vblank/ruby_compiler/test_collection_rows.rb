# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The games below are the shapes a row names, so a cop's cheaper spelling would test another shape.
# rubocop:disable Performance/Sum, Performance/RedundantMerge, Performance/Count

# Things an Array of a case holds.
CollectionSpark = Struct.new(:x, :y)

# The rows of the design's appendix (docs/plain-ruby-compiler/appendix-94-cases.md, "PLAIN_RUBY.md's
# 94 cases on the compiler") for Arrays and Hashes, each one held to Ruby's own answers
# (RubyAnswers). The rows for Structs and parts in Arrays are in test_design_appendix.rb; the row's
# own words name its test.
#
# A row Ruby answers and the compiler builds is `agrees`. A row that makes a new Array, Hash or text as the game
# plays, or grows a Hash, is outside the list of what per-frame code may use, so it is `refused` naming its line.
class TestCollectionRows < Minitest::Test
  include RubyAnswers

  def test_an_empty_array_grown_in_game_code
    agrees("trail = []; trail << x", reads: %i[m], passes: 6, on: COMPILER) do
      trail = []
      k = m = 0
      game_loop do
        k += 1
        trail << k
        m = trail.sum
      end
    end
  end

  def test_array_new_with_no_start
    agrees("slots = Array.new(8); slots[0] = 1", reads: %i[m], passes: 4, on: COMPILER) do
      slots = Array.new(8)
      k = m = 0
      game_loop do
        k += 1
        slots[0] = k
        m = slots[0] + 1
      end
    end
  end

  def test_array_new_with_a_count_the_game_works_out
    agrees("row = Array.new(n, 0) with n a game number", reads: %i[m], passes: 5, on: COMPILER) do
      n = 4
      m = 0
      game_loop do
        n += 1
        row = Array.new(n, 0)
        row[0] += n
        m = row.size * 100 + row[0]
      end
    end
  end

  def test_a_range_mapped_with_a_count_the_game_works_out
    agrees("(0...n).map with n a game number", reads: %i[m], passes: 4) do
      n = 2
      m = 0
      game_loop do
        n += 1
        m = (0...n).map { |at| at * 2 }.sum
      end
    end
  end

  def test_rotate_of_a_kept_array_agrees
    agrees("marks.rotate!", reads: %i[m], passes: 5, on: COMPILER) do
      marks = [3, 1, 4]
      m = 0
      game_loop do
        marks.rotate!
        m = marks[0] * 100 + marks[2]
      end
    end
  end

  def test_unshift_and_map
    refused("marks.rotate!; marks.unshift; marks.map", /`map`/, on: :compiled) do
      marks = [3, 1, 4]
      m = 0
      game_loop do
        marks.rotate!
        marks.unshift(marks.size) if marks.size < 6
        m = marks.map { |mark| mark * 2 }.sum * 100 + marks[0]
      end
    end
  end

  def test_sort_and_sort_by_make_copies
    refused("marks.sort[0]; marks.sort_by", /`sort_by`/, on: :compiled) do
      marks = [3, 1, 4]
      m = 0
      game_loop do
        marks[0] += 1
        m = marks.sort[0] * 100 + marks.sort_by { |mark| -mark }[0]
      end
    end
  end

  def test_two_arrays_compared
    agrees("a == b on two Arrays the game keeps", reads: %i[same], passes: 6, on: COMPILER) do
      a = [1, 2]
      b = [1, 2]
      k = same = 0
      game_loop do
        k += 1
        a[0] += 1 if k == 2
        b[0] += 1 if k == 4
        same = a == b ? 1 : 0
      end
    end
  end

  def test_a_test_answer_kept_in_an_array
    agrees("answers[0] = hp == 1", reads: %i[m], passes: 4, on: COMPILER) do
      answers = [false, false]
      hp = 4
      m = 0
      game_loop do
        hp -= 1
        answers[0] = hp == 3
        m = answers[0] ? 1 : 0
      end
    end
  end

  def test_whole_numbers_and_fractions_in_one_array
    agrees("speeds << hp then speeds << 0.5", reads: %i[hp total], passes: 6, on: COMPILER) do
      hp = 3
      total = 0
      speeds = Array.new(capacity: 4)
      game_loop do
        hp -= 1
        speeds << hp if speeds.size < 4
        speeds << 0.5 if speeds.size < 4
        total += 1 if speeds[0] + 0.5 > 1
      end
    end
  end

  def test_arrays_inside_an_array
    agrees("grid[0][1] += 1", reads: %i[m], passes: 4, on: COMPILER) do
      grid = [[0, 0], [0, 0]]
      m = 0
      game_loop do
        grid[0][1] += 1
        m = grid[0][1] * 10 + grid[1][1]
      end
    end
  end

  def test_find_in_a_written_out_array_of_game_numbers
    agrees("[a, b].find { |n| n > 2 }", reads: %i[pick], passes: 4, on: COMPILER) do
      a = 1
      b = 2
      pick = 0
      game_loop do
        a += 1
        pick = [a, b].find { |n| n > 2 }
        pick ||= 0
      end
    end
  end

  def test_max_by_in_a_written_out_array_of_game_numbers
    agrees("[a, b].max_by { |n| n }", reads: %i[best], passes: 4, on: COMPILER) do
      a = 1
      b = 2
      best = 0
      game_loop do
        a += 1
        best = [a, b].max_by { |n| n }
      end
    end
  end

  def test_uniq_in_a_written_out_array_of_game_numbers
    agrees("[a, b].uniq.size", reads: %i[n], passes: 4) do
      a = 1
      b = 2
      n = 0
      game_loop do
        a += 1
        n = [a, b].uniq.size
      end
    end
  end

  def test_tally_and_difference_of_arrays
    refused("marks.tally, marks - other", /`tally`/, on: :compiled) do
      marks = [3, 1, 3, 4]
      other = [1]
      m = 0
      game_loop do
        marks[0] += 1
        m = marks.tally[3].to_i * 100 + (marks - other).size
      end
    end
  end

  def test_for_over_an_array
    agrees("for m in marks", reads: %i[m], passes: 3) do
      marks = [3, 1, 4]
      m = 0
      game_loop do
        marks[0] += 1
        for mark in marks
          m += mark
        end
      end
    end
  end

  def test_next_of_an_enumerator_in_a_loop
    agrees("steps.next in a loop do", reads: %i[m], passes: 3) do
      steps = [3, 1, 4].each
      m = 0
      game_loop do
        loop do
          m += steps.next
        end
        m += 1
      end
    end
  end

  def test_a_hash_given_a_new_key
    refused("h[:c] = 3 on a Hash that has :a and :b", /key\ added\ to\ a\ Hash/, on: :compiled) do
      h = { a: 1, b: 2 }
      k = m = 0
      game_loop do
        k += 1
        h[:c] = k
        m = h[:a] + h[:c]
      end
    end
  end

  def test_hash_delete_merge_bang_and_clear
    refused("h.delete(:b); h.merge!(...); h.clear", /`delete` on a Hash the game keeps cannot run/, on: :compiled) do
      h = { a: 1, b: 2 }
      k = m = 0
      game_loop do
        k += 1
        h.delete(:b) if k == 2
        h.merge!({ b: k }) if k == 3
        h.clear if k == 5
        m = h.size * 100 + h.fetch(:b, 0)
      end
    end
  end

  def test_hash_dup_merge_and_select
    refused("h.dup, h.merge, h.select", /A block given to `select` of a Hash that gives a test the game works out/, on: :compiled) do
      h = { a: 1, b: 2 }
      k = m = 0
      game_loop do
        k += 1
        h[:a] += k
        copy = h.dup
        copy[:a] = 100
        m = h[:a] + h.merge({ c: 3 })[:c] + h.select { |_name, value| value > 2 }.size * 1000 + copy[:a]
      end
    end
  end

  def test_values_of_a_hash
    agrees("v = h.values", reads: %i[m], passes: 3, on: COMPILER) do
      h = { a: 1, b: 2 }
      m = 0
      game_loop do
        h[:a] += 1
        values = h.values
        h[:a] += 5
        m = values[0] * 10 + h[:a]
      end
    end
  end

  def test_a_hash_read_at_a_key_the_game_works_out
    agrees("costs[kind] where kind is a game number", reads: %i[m], passes: 5, on: COMPILER) do
      costs = { 0 => 5, 1 => 7, 2 => 9 }
      kind = m = 0
      game_loop do
        kind = (kind + 1) % 3
        m += costs[kind]
      end
    end
  end

  def test_min_of_two_gives_a_copy
    agrees("sparks.min(2)", reads: %i[m], passes: 3) do
      sparks = [5, 3, 9, 1]
      m = 0
      game_loop do
        sparks[0] -= 1
        low = sparks.min(2)
        m = low[0] * 10 + low[1]
      end
    end
  end

  def test_first_and_a_range_slice_of_an_array
    refused("@counts.first(2) and counts[0..]", /`first`/, on: :compiled) do
      counts = [5, 3, 9, 1]
      m = 0
      game_loop do
        counts[0] += 1
        head = counts.first(2)
        tail = counts[1..]
        m = head[0] * 100 + tail.size * 10 + tail[0]
      end
    end
  end

  def test_dup_of_an_array_of_numbers
    refused("counts.dup", /`dup`/, on: :compiled) do
      counts = [5, 3, 9]
      m = 0
      game_loop do
        copy = counts.dup
        counts[0] += 1
        copy[1] = 100
        m = copy[0] * 1000 + counts[0] * 10 + counts[1] + copy[1]
      end
    end
  end

  def test_and_equals_on_a_number_item
    agrees("counts[0] &&= value", reads: %i[m], passes: 4, on: COMPILER) do
      counts = [1, 2]
      k = m = 0
      game_loop do
        k += 1
        counts[0] &&= counts[0] + k
        m = counts[0]
      end
    end
  end

  def test_or_equals_on_a_flag_item
    agrees("flags[0] ||= true on false", reads: %i[m], passes: 4, on: COMPILER) do
      flags = [false, true]
      k = m = 0
      game_loop do
        k += 1
        flags[0] ||= k > 2
        m = flags[0] ? 1 : 0
      end
    end
  end

  def test_push_onto_a_full_array
    stops("trail << x past capacity: 3", /capacity|room|full/i, passes: 6, on: COMPILER) do
      trail = Array.new(capacity: 3)
      k = 0
      game_loop do
        k += 1
        trail << k
      end
    end
  end

  def test_shift_of_the_oldest_item
    agrees("item = trail.shift", reads: %i[m], passes: 6, on: COMPILER) do
      trail = Array.new(capacity: 4)
      k = m = 0
      game_loop do
        k += 1
        trail << k
        m += trail.shift if trail.size > 3
      end
    end
  end

  def test_sum_and_max_of_a_long_list_each_pass
    agrees("long.sum and long.max each pass", reads: %i[m], passes: 4, on: COMPILER) do
      long = Array.new(40) { |at| at * 3 % 17 }
      k = m = 0
      game_loop do
        k += 1
        long[k] += 20
        m = long.sum + long.max
      end
    end
  end

  def test_sort_bang_each_pass
    agrees("long.sort! each pass", reads: %i[m], passes: 4, on: COMPILER) do
      long = Array.new(12) { |at| at * 5 % 11 }
      k = m = 0
      game_loop do
        k += 1
        long[0] += k
        long.sort!
        m = long[0] * 100 + long[11]
      end
    end
  end

  def test_one_array_given_to_a_struct_holder_and_changed
    agrees("sparks sorted and read as two names", reads: %i[m], passes: 4, on: COMPILER) do
      sparks = [CollectionSpark.new(3, 1), CollectionSpark.new(1, 2)]
      same = sparks
      m = 0
      game_loop do
        same[0].x += 1
        m = sparks[0].x
      end
    end
  end
end
# rubocop:enable Performance/Sum, Performance/RedundantMerge, Performance/Count
