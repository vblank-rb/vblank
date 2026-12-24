# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

require_relative "../../../ruby_answers_parts"

# A sorted Array drawn on the screen, row by row, matches the order Ruby sorts it in. Each item
# is a bar as long as its number, so a bar's end shows which item stands in that row.
class TestSortOrder < Minitest::Test
  include RubyAnswers

  STARTS = [[30, 2], [10, 1], [50, 2], [20, 1], [40, 0]].freeze

  # The order a game's `sort!` gives: Ruby's, with level things kept as they were. Ruby's own `sort`
  # says nothing of where level things go, and on Windows it turns them round.
  private def ruby_order(kind)
    things = STARTS.map { |x, y| kind.new(x, y) }
    things.each_with_index.sort { |(a, i), (b, j)| (a <=> b).nonzero? || (i <=> j) }.map { |thing, _| thing.x }
  end

  # The things are made from STARTS on the first pass, sorted with `sort!` each pass and drawn
  # as bars of their x. A Struct is named in each game block, which is how the build tells an
  # Array of Structs.
  def test_a_struct_ordered_by_one_field_sorts_as_ruby_does
    starts = STARTS
    screen = screen_after do
      spots = Array.new(capacity: 5)
      started = 0
      game_loop do
        if started == 0
          starts.each { |x, y| spots << AnswerLow.new(x, y) }
          started = 1
        end
        spots.sort!
        clear_screen :black
        spots.each_with_index { |s, at| draw_rect_at 0, 10 + (at * 10), s.x, 4, :yellow }
      end
    end

    assert_equal ruby_order(AnswerLow), bar_lengths(screen, 5)
  end

  def test_a_struct_ordered_by_one_field_the_biggest_first_sorts_as_ruby_does
    starts = STARTS
    screen = screen_after do
      spots = Array.new(capacity: 5)
      started = 0
      game_loop do
        if started == 0
          starts.each { |x, y| spots << AnswerHigh.new(x, y) }
          started = 1
        end
        spots.sort!
        clear_screen :black
        spots.each_with_index { |s, at| draw_rect_at 0, 10 + (at * 10), s.x, 4, :yellow }
      end
    end

    assert_equal ruby_order(AnswerHigh), bar_lengths(screen, 5)
  end

  def test_a_struct_ordered_by_two_fields_sorts_as_ruby_does
    starts = STARTS
    screen = screen_after do
      spots = Array.new(capacity: 5)
      started = 0
      game_loop do
        if started == 0
          starts.each { |x, y| spots << AnswerTied.new(x, y) }
          started = 1
        end
        spots.sort!
        clear_screen :black
        spots.each_with_index { |s, at| draw_rect_at 0, 10 + (at * 10), s.x, 4, :yellow }
      end
    end

    assert_equal ruby_order(AnswerTied), bar_lengths(screen, 5)
  end

  # `min`, `max` and `minmax` hand back the things the Struct's order puts first and last; with
  # ties by y, Tied's x decides.
  def test_min_max_and_minmax_follow_the_structs_own_order
    starts = STARTS
    player = game_player
    player.run(built_program do
      spots = Array.new(capacity: 5)
      started = 0
      low_x = 0
      high_x = 0
      pair_low_x = 0
      pair_high_x = 0
      game_loop do
        if started == 0
          starts.each { |x, y| spots << AnswerTied.new(x, y) }
          started = 1
        end
        low_x = spots.min.x
        high_x = spots.max.x
        low, high = spots.minmax
        pair_low_x = low.x
        pair_high_x = high.x
      end
    end, frames: 2)

    sorted = STARTS.map { |x, y| AnswerTied.new(x, y) }.sort.map(&:x)
    assert_equal [sorted.first, sorted.last, sorted.first, sorted.last],
                 %i[low_x high_x pair_low_x pair_high_x].map { |name| player[name] }
  end

  # Two things compared with `<`, `>`, `<=`, `>=`, `between?`, `clamp` and Comparable's `==`
  # answer as Ruby's Comparable does by the Struct's `<=>`: each answer is a bit of `bits`. Low
  # orders by y alone, so (30, 2) and (50, 2) are level, and `==` holds for them as Ruby's does.
  def test_things_compare_as_comparable_says
    player = game_player
    player.run(built_program do
      spots = Array.new(capacity: 3)
      started = 0
      bits = 0
      clamped_x = 0
      game_loop do
        if started == 0
          [[30, 2], [50, 2], [10, 1]].each { |x, y| spots << AnswerLow.new(x, y) }
          started = 1
        end
        bits = 0
        low = spots.min
        high = spots.max
        spots.each do |s|
          bits *= 2
          bits += 1 if s < high
          bits *= 2
          bits += 1 if s > low
          bits *= 2
          bits += 1 if s <= low
          bits *= 2
          bits += 1 if s >= high
          bits *= 2
          bits += 1 if s.between?(low, high)
          bits *= 2
          bits += 1 if s == high
        end
        clamped_x = spots.min.clamp(high, high).x
      end
    end, frames: 2)

    things = [[30, 2], [50, 2], [10, 1]].map { |x, y| AnswerLow.new(x, y) }
    low = things.min
    high = things.max
    ruby_bits = things.reduce(0) do |bits, s|
      [s < high, s > low, s <= low, s >= high, s.between?(low, high), s == high].reduce(bits) do |all, bit|
        (all * 2) + (bit ? 1 : 0)
      end
    end
    assert_equal [ruby_bits, low.clamp(high, high).x], [player[:bits], player[:clamped_x]]
  end

  # A comparing block given to `sort!`, `min` or `max` orders by itself, as in Ruby, not by the
  # Struct's own `<=>`. The blocks are the form under test, so the cop's `max_by` does not apply.
  # rubocop:disable Performance/CompareWithBlock
  def test_a_comparing_block_orders_instead_of_the_structs_own
    starts = STARTS
    player = game_player
    player.run(built_program do
      spots = Array.new(capacity: 5)
      started = 0
      first_x = 0
      biggest_x = 0
      smallest_x = 0
      game_loop do
        if started == 0
          starts.each { |x, y| spots << AnswerLow.new(x, y) }
          started = 1
        end
        spots.sort! { |p, q| q.y <=> p.y }
        first_x = 0
        spots.each_with_index { |s, at| first_x = s.x if at == 0 }
        biggest_x = spots.max { |p, q| p.x <=> q.x }.x
        smallest_x = spots.min { |p, q| p.x <=> q.x }.x
      end
    end, frames: 2)

    things = STARTS.map { |x, y| AnswerLow.new(x, y) }
    ruby = [things.sort_by.with_index { |thing, at| [-thing.y, at] }.first.x, things.max { |p, q| p.x <=> q.x }.x,
            things.min { |p, q| p.x <=> q.x }.x]
    assert_equal ruby, %i[first_x biggest_x smallest_x].map { |name| player[name] }
  end
  # rubocop:enable Performance/CompareWithBlock

# `min(n)` and `max(n)` of things make a new Array of the n smallest or biggest by `<=>`, the
# smallest first for `min` and the biggest first for `max`, and all of them where there are fewer.
  def test_min_or_max_of_a_count_of_things_answers_as_ruby_does
    agrees("spots.min(2) and spots.max(2) of things", reads: %i[low high many first_x], passes: 5) do
      spots = Array.new(capacity: 6)
      low = high = many = first_x = 0
      n = 0
      game_loop do
        n += 1
        spots << AnswerLow.new(n, (n * 7) % 11) if spots.size < 5
        low = spots.min(2).last.x
        high = spots.max(2).first.x
        many = spots.min(9).size
        first_x = spots.first.x
      end
    end
  end

  # The count is a number the game works out, and the copy held the things a pass before: the Array
  # they came from changes between passes, and the copy keeps what it held when it was made.
  def test_min_of_a_count_the_game_works_out_keeps_the_things_it_took
    agrees("spots.min(count) kept in a local", reads: %i[sum_x kept_size], passes: 6) do
      spots = Array.new(capacity: 6)
      sum_x = kept_size = 0
      n = 0
      game_loop do
        n += 1
        spots << AnswerLow.new(n, (n * 5) % 7) if spots.size < 5
        lowest = spots.max(n % 4)
        spots.pop if n % 2 == 0
        sum_x = lowest.sum(&:x)
        kept_size = lowest.size
      end
    end
  end

  def test_a_negative_count_of_min_stops_as_ruby_raises
    stops("spots.min(-1) of things", /negative size \(-1\)/, passes: 2) do
      spots = Array.new(capacity: 3)
      game_loop do
        spots << AnswerLow.new(1, 2) if spots.empty?
        spots.min(-1)
      end
    end
  end

  # `eql?` stays Struct's, every field, as Ruby's Comparable defines none: two things level by y
  # alone are `==` and not `eql?`.
  def test_eql_compares_every_field
    player = game_player
    player.run(built_program do
      spots = Array.new(capacity: 2)
      started = 0
      equal = 0
      eql = 0
      game_loop do
        if started == 0
          spots << AnswerLow.new(1, 2)
          spots << AnswerLow.new(3, 2)
          started = 1
        end
        first = spots.min
        equal = 0
        eql = 0
        spots.each do |s|
          equal += 1 if s == first
          eql += 1 if s.eql?(first)
        end
      end
    end, frames: 2)

    assert_equal [2, 1], [player[:equal], player[:eql]]
  end

  def test_a_struct_order_that_changes_something_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program do
        spots = Array.new(capacity: 3)
        game_loop do
          spots << AnswerCounted.new(1, 2, 0) if spots.empty?
          spots.sort!
        end
      end
    end

    assert_match(/`<=>`/, error.message)
  end

  # Ruby's `clamp` stops with an error where min comes after max: the game stops there, with Ruby's
  # words.
  def test_clamp_between_two_things_the_wrong_way_round_stops
    stops("clamp(max, min)", /min argument must be less than or equal to max argument/, passes: 1) do
      spots = Array.new(capacity: 3)
      kept = 0
      game_loop do
        if spots.empty?
          spots << AnswerLow.new(1, 2)
          spots << AnswerLow.new(5, 9)
        end
        kept = spots.min.clamp(spots.max, spots.min).x
      end
    end
  end

  # Two things of two different Arrays are compared by the Struct's `<=>` as two of one Array are.
  def test_comparing_a_thing_of_another_array
    agrees("spots.min < others.min", reads: %i[seen], passes: 3) do
      spots = Array.new(capacity: 3)
      others = Array.new(capacity: 3)
      seen = 0
      game_loop do
        spots << AnswerLow.new(1, 2) if spots.empty?
        others << AnswerLow.new(1, 3) if others.empty?
        seen += 1 if spots.min < others.min
      end
    end
  end

  # `min` of an empty Array is nil in Ruby, so `if (m = spots.min)` does not run: the thing it
  # hands back is a test that the Array was not empty.
  def test_min_of_an_empty_array_is_false_as_a_test
    player = game_player
    player.run(built_program do
      spots = Array.new(capacity: 3)
      runs = 0
      game_loop do
        spots << AnswerLow.new(1, 2)
        spots.clear
        runs += 1 if spots.min
        runs += 10 if (smallest = spots.max)
        runs += 100 unless smallest
      end
    end, frames: 2)

    # The two tests never hold, and the `unless` does on each of the two passes.
    assert_equal 200, player[:runs]
  end

  # `min` in a routine that a walk of the same Array calls reads the Array as the walk leaves it.
  def test_min_in_a_routine_a_walk_may_call
    agrees("min in a func called in a walk", reads: %i[smallest]) do
      spots = Array.new(capacity: 3)
      smallest = 0
      func :smallest_x do
        smallest = spots.min.x
      end
      game_loop do
        spots << AnswerLow.new(1, 2) if spots.empty?
        spots.each { |_s| call :smallest_x }
      end
    end
  end

  # Comparable with no `<=>` of its own: Ruby's `==` is then the same thing only.
  def test_comparable_with_no_order_is_equal_only_to_itself
    player = game_player
    player.run(built_program do
      spots = Array.new(capacity: 2)
      started = 0
      equal = 0
      game_loop do
        if started == 0
          spots << AnswerUnordered.new(1, 2)
          spots << AnswerUnordered.new(1, 2)
          started = 1
        end
        pick = nil
        spots.each { |s| pick = s if s.x == 1 }
        equal = 0
        spots.each { |s| equal += 1 if s == pick }
      end
    end, frames: 2)

    # Both things hold the same fields, and only the one picked, the second, is == to it.
    assert_equal 1, player[:equal]
  end

  # An order that is not one field after another, the sum of two, is sorted by as Ruby sorts by it.
  def test_a_struct_order_that_is_not_fields
    agrees("sort! by x + y", reads: %i[first]) do
      spots = Array.new(capacity: 3)
      started = first = 0
      game_loop do
        if started == 0
          [[30, 2], [10, 1], [5, 40]].each { |x, y| spots << AnswerSummed.new(x, y) }
          started = 1
        end
        spots.sort!
        spots.each_with_index { |s, at| first = s.x if at == 0 }
      end
    end
  end

  private def screen_after(frames: 2, &block) = played_game(frames, &block).screen

  # The length of the bar in each of +rows+ rows, 10 pixels apart from y = 10.
  private def bar_lengths(screen, rows)
    Array.new(rows) do |row|
      y = 10 + (row * 10)
      (0...240).count { |x| screen.pixel(x, y) == Color.resolve(:yellow) }
    end
  end

  def test_sorted_scores_are_drawn_in_rubys_order
    screen = screen_after do
      scores = [30, 10, 50, 20, 40]
      game_loop do
        scores[0] += 1 if pressed(:a)
        scores.sort! { |a, b| b <=> a }
        clear_screen :black
        scores.each_with_index { |score, at| draw_rect_at 0, 10 + (at * 10), score, 4, :yellow }
      end
    end

    assert_equal [30, 10, 50, 20, 40].sort.reverse, bar_lengths(screen, 5)
  end

  # Sorted by y, and where two share a y, by x the biggest first: a key of two fields.
  def test_sorted_structs_are_drawn_in_rubys_order_by_a_key_of_two_fields
    starts = [[30, 2], [10, 1], [50, 2], [20, 1], [40, 0]]
    screen = screen_after do
      spots = Array.new(capacity: 5)
      started = 0
      game_loop do
        if started == 0
          starts.each { |x, y| spots << AnswerPlain.new(x, y) }
          started = 1
        end
        spots.sort_by! { |s| [s.y, -s.x] }
        clear_screen :black
        spots.each_with_index { |s, at| draw_rect_at 0, 10 + (at * 10), s.x, 4, :yellow }
      end
    end

    ruby = starts.map { |x, y| AnswerPlain.new(x, y) }.sort_by { |s| [s.y, -s.x] }.map(&:x)
    assert_equal ruby, bar_lengths(screen, 5)
  end

  # The same key the other way round, with `reverse!`.
  def test_a_key_of_two_fields_reversed
    starts = [[30, 2], [10, 1], [50, 2], [20, 1], [40, 0]]
    screen = screen_after do
      spots = Array.new(capacity: 5)
      started = 0
      game_loop do
        if started == 0
          starts.each { |x, y| spots << AnswerPlain.new(x, y) }
          started = 1
        end
        spots.sort_by! { |s| [s.y, s.x] }.reverse!
        clear_screen :black
        spots.each_with_index { |s, at| draw_rect_at 0, 10 + (at * 10), s.x, 4, :yellow }
      end
    end

    ruby = starts.map { |x, y| AnswerPlain.new(x, y) }.sort_by { |s| [s.y, s.x] }.reverse.map(&:x)
    assert_equal ruby, bar_lengths(screen, 5)
  end

  # Two sorts of one Array on one line, by different keys: each sorts by its own.
  def test_two_sorts_on_one_line_each_sort_by_their_own_key
    starts = [[30, 10], [10, 30], [20, 20]]
    screen = screen_after do
      spots = Array.new(capacity: 3)
      started = 0
      game_loop do
        if started == 0
          starts.each { |x, y| spots << AnswerPlain.new(x, y) }
          started = 1
        end
        spots.sort_by! { |s| -s.y }; spots.sort_by! { |s| -s.x } # rubocop:disable Style/Semicolon
        clear_screen :black
        spots.each_with_index { |s, at| draw_rect_at 0, 10 + (at * 10), s.x, 4, :yellow }
      end
    end

    assert_equal [30, 20, 10], bar_lengths(screen, 3)
  end

  # A sort in a routine that a walk of the same Array calls moves the things under the walk, as
  # Ruby's does.
  def test_a_sort_in_a_routine_called_during_a_walk
    agrees("sort_by! in a func called in an each of the same Array", reads: %i[seen], passes: 3) do
      spots = Array.new(capacity: 3)
      seen = 0
      func :order do
        spots.sort_by! { |s| s.y }
      end
      game_loop do
        spots << AnswerPlain.new(1, 2) if spots.empty?
        seen = 0
        spots.each do |s|
          seen += s.x
          call :order if s.x == 1
        end
      end
    end
  end

  # `sort!.reverse!` puts the numbers in order, biggest first.
  def test_sort_then_reverse_puts_the_biggest_first
    agrees("marks.sort!.reverse!", reads: %i[marks]) do
      marks = [3, 1, 4]
      game_loop do
        marks[0] += 1 if pressed(:a)
        marks.sort!.reverse!
      end
    end
  end

  # A key of two numbers sorts numbers as Ruby does: by the first, and by the second where level.
  def test_a_key_of_two_numbers_on_an_array_of_numbers
    agrees("marks.sort_by! { |n| [n, -n] }", reads: %i[marks]) do
      marks = [3, 1, 4]
      game_loop do
        marks[0] += 1 if pressed(:a)
        marks.sort_by! { |n| [n, -n] }
      end
    end
  end
end
