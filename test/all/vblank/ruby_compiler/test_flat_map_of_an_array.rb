# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `flat_map` on an Array the game changes, given a block that gives an Array: the answer holds
# every Array the block gave, joined.
class TestFlatMapOfAnArray < Minitest::Test
  include RubyAnswers

  def test_sum_and_size_of_pairs_the_block_gives
    agrees("marks.flat_map", reads: %i[marks total count], passes: 5, on: COMPILER) do
      marks = Array.new(capacity: 8)
      n = 0
      total = count = 0
      game_loop do
        n += 1
        marks.clear if marks.size > 4
        marks << n
        pairs = marks.flat_map { |x| [x, x + n] }
        total += pairs.sum
        count = pairs.size
      end
    end
  end

  def test_each_over_the_joined_items_and_an_index_read
    agrees("marks.flat_map each", reads: %i[seen at], passes: 5, on: COMPILER) do
      marks = Array.new(capacity: 6)
      n = 0
      seen = at = 0
      game_loop do
        n += 1
        marks.clear if marks.size > 3
        marks << n
        pairs = marks.flat_map { |x| [x, x * 2, 7] }
        seen = 0
        pairs.each { |item| seen += item }
        at = pairs[pairs.size - 2]
      end
    end
  end

  # A `flat_map` whose answer goes where its source can be: the room of the two is one, and the
  # build takes the multiple of it once, where it took it again in every build with no end.
  def test_the_answer_kept_where_the_source_can_be
    agrees("t = p, then t = p.flat_map", reads: %i[count total], passes: 6, on: COMPILER) do
      p = [1, 2]
      s = count = total = 0
      game_loop do
        s += 1
        t = p
        t = p.flat_map { |z| [z, z * 2] } if s > 2
        count = t.size
        total = t.sum
      end
    end
  end

  def test_the_answer_of_more_items_than_an_array_is_given
    agrees("twenty items of ten", reads: %i[count total], passes: 6, on: COMPILER) do
      p = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
      s = count = total = 0
      game_loop do
        s += 1
        t = p
        t = p.flat_map { |z| [z, z * 2] } if s > 2
        count = t.size
        total = t.sum
      end
    end
  end

  def test_an_array_made_from_itself
    agrees("t = t.flat_map while it is short", reads: %i[count total], passes: 7, on: COMPILER) do
      p = [1, 2]
      s = count = total = 0
      t = p
      game_loop do
        s += 1
        t = t.flat_map { |z| [z, z * 2] } if t.size < 8
        count = t.size
        total = t.sum
      end
    end
  end

  def test_two_names_each_made_from_the_other
    agrees("t = u.flat_map and u = t.flat_map", reads: %i[count total], passes: 8, on: COMPILER) do
      p = [1, 2]
      s = count = total = 0
      game_loop do
        s += 1
        t = p
        u = p
        t = u.flat_map { |z| [z, 1] } if s > 2
        u = t.flat_map { |z| [z, 2] } if s > 4
        count = t.size + (u.size * 100)
        total = t.sum + (u.sum * 100)
      end
    end
  end

  # The same circle by way of a copy: `dup` and `sort` ask for the room of their source.
  def test_a_dup_of_the_source_beside_the_answer
    agrees("t = t.flat_map, then t = p.dup", reads: %i[count total], passes: 8, on: COMPILER) do
      p = [1, 2]
      s = count = total = 0
      t = p
      game_loop do
        s += 1
        t = t.flat_map { |z| [z, 1] } if s == 3
        t = p.dup if s == 5
        count = t.size
        total = t.sum
      end
    end
  end

  def test_the_answer_then_sorted
    agrees("t = t.flat_map, then t = t.sort", reads: %i[count total], passes: 8, on: COMPILER) do
      p = [1, 2]
      s = count = total = 0
      t = p
      game_loop do
        s += 1
        t = t.flat_map { |z| [z, 1] } if s == 3
        t = t.sort if s == 5
        count = t.size
        total = t.sum
      end
    end
  end

  # ...and by way of Arrays that are not kept where the first one is.
  def test_a_chain_of_answers_kept_where_the_first_source_can_be
    agrees("c = b = a = p.flat_map, then t = c", reads: %i[count total], passes: 4, on: COMPILER) do
      p = [1, 2]
      count = total = 0
      t = p
      game_loop do
        a = p.flat_map { |z| [z, 1] }
        b = a.flat_map { |z| [z, 2] }
        c = b.flat_map { |z| [z, 3] }
        t = c
        count = t.size
        total = t.sum
      end
    end
  end

  # The last guard, for a way of asking that the pool does not see: a room that is bigger in build
  # after build stays as it is from then on, so the builds end.
  def test_a_room_bigger_in_every_build_stops_growing
    size = VBlank::RubyCompiler::Places::ArrayPoolSize.new(members: [], capacity: 16, static_rows: 1, taken_rows: 1,
                                                           generation: 0, grown: 0, lines: 1)
    rooms = Array.new(20) do
      size = size.with(capacity: size.capacity * 2).grown_from(size)
      size.capacity
    end

    assert_equal 16 << VBlank::RubyCompiler::Places::MOST_GROWTHS, rooms.last
    assert_equal size, size.with(capacity: size.capacity * 2).grown_from(size), "a build after it would start another"
    found = size.with(capacity: size.capacity * 2, lines: 2).grown_from(size)
    assert_equal size.capacity * 2, found.capacity, "a new line that adds is room asked for, not a circle"
  end

  # Each reading of the game finds one more line that adds, since the flag a line stands under is
  # set only under the line before. That growth ends by itself, at the last line, so the guard on a
  # room bigger in every build does not count it.
  def test_an_array_that_one_more_line_adds_to_in_each_reading
    agrees("adds found one reading at a time", reads: %i[log], passes: 24, on: COMPILER) do
      p = [1, 2]
      s = log = 0
      r1 = 0
      r2 = 0
      r3 = 0
      r4 = 0
      r5 = 0
      r6 = 0
      r7 = 0
      r8 = 0
      r9 = 0
      r10 = 0
      r11 = 0
      r12 = 0
      r13 = 0
      r14 = 0
      game_loop do
        s += 1
        t = [1, 2]
        t = p.dup if s > 90
        if r14 == 1
          t << 14
        end
        if r13 == 1
          t << 13
          r14 = 1
        end
        if r12 == 1
          t << 12
          r13 = 1
        end
        if r11 == 1
          t << 11
          r12 = 1
        end
        if r10 == 1
          t << 10
          r11 = 1
        end
        if r9 == 1
          t << 9
          r10 = 1
        end
        if r8 == 1
          t << 8
          r9 = 1
        end
        if r7 == 1
          t << 7
          r8 = 1
        end
        if r6 == 1
          t << 6
          r7 = 1
        end
        if r5 == 1
          t << 5
          r6 = 1
        end
        if r4 == 1
          t << 4
          r5 = 1
        end
        if r3 == 1
          t << 3
          r4 = 1
        end
        if r2 == 1
          t << 2
          r3 = 1
        end
        if r1 == 1
          t << 1
          r2 = 1
        end
        r1 = 1
        log = ((log * 31) + (t.size * 7) + t.sum) % 1_000_003
      end
    end
  end

  # A block that gives an Array the game makes, or one that is not written out: the refusal says
  # which, and what it says to write builds.
  def test_a_block_that_gives_an_array_the_game_makes_is_refused_in_those_words
    refused("flat_map of setup's Array, a test picking the Array", /block that gives an Array the game makes as it plays.*`joined << item`/m) do
      p = [1, 2]
      s = m = 0
      game_loop do
        s += 1
        t = p.flat_map { |z| s.odd? ? [z, s] : [z] }
        m = t.sum
      end
    end
    refused("flat_map of an Array the game changes, its block sorting", /block whose last line is not an Array written out.*`\[a, b\]`/m) do
      s = m = 0
      game_loop do
        s += 1
        p = [s, 2]
        t = p.flat_map { |z| [s, z].sort }
        m = t.sum
      end
    end
  end

  def test_what_those_refusals_say_to_write
    agrees("an each loop that adds each item", reads: %i[m n], passes: 5, on: COMPILER) do
      p = [1, 2]
      s = m = n = 0
      game_loop do
        s += 1
        joined = []
        p.each do |z|
          joined << z
          joined << s if s.odd?
        end
        m = joined.sum
        n = joined.size
      end
    end
  end

  def test_blocks_that_give_arrays_of_different_lengths
    agrees("marks.flat_map lengths", reads: %i[count total], passes: 6, on: COMPILER) do
      marks = Array.new(capacity: 6)
      n = 0
      count = total = 0
      game_loop do
        n += 1
        marks.clear if marks.size > 4
        marks << n
        out = marks.flat_map { |x| x.odd? ? [x, x + n] : [x] }
        count = out.size
        total = out.sum
      end
    end
  end

  def test_three_lengths_chosen_by_elsif
    agrees("marks.flat_map elsif", reads: %i[count total], passes: 8, on: COMPILER) do
      marks = Array.new(capacity: 8)
      n = 0
      count = total = 0
      game_loop do
        n += 1
        marks.clear if marks.size > 5
        marks << n
        out = marks.flat_map do |x|
          if x % 3 == 0
            [x, x, x]
          elsif x % 3 == 1
            []
          else
            [x * 10]
          end
        end
        count = out.size
        total = out.sum
      end
    end
  end

  def test_flat_map_of_nothing_gives_nothing
    agrees("marks.flat_map empty", reads: %i[count], passes: 3, on: COMPILER) do
      marks = Array.new(capacity: 4)
      count = 1
      game_loop do
        count = marks.flat_map { |x| [x, x] }.size
      end
    end
  end
end
