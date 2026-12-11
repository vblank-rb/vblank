# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A spark with the fields the guide's examples change.
GuideSpark = Struct.new(:x, :y)

# A spark ordered by the sum of its fields, which the game cannot sort by.
GuideSumSpark = Struct.new(:x, :y) do
  include Comparable

  def <=>(other) = (x + y) <=> (other.x + other.y)
end

# A spark ordered by one field, which the game can sort by.
GuideOrderedSpark = Struct.new(:x, :y) do
  include Comparable

  def <=>(other) = y <=> other.y
end

# A point that only a `func` makes.
GuidePoint = Struct.new(:x, :y)

# PLAIN_RUBY.md showed these lines as refused, and the compiler builds them. Each is held to
# Ruby's answers as every pass ends (RubyAnswers), so the guide can show it working.
class TestGuideExamplesAnswers < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "GuideSpark", "GuideSumSpark", "GuideOrderedSpark", "GuidePoint"]

  def test_a_pick_with_no_else_is_nil_when_the_test_fails
    agrees("shown = if hp > 1 then 5 end", reads: %i[none value], passes: 3) do
      screen :bitmap
      hp = 3
      shown = 0
      none = value = 0
      game_loop do
        hp -= 1
        shown = if hp > 1 then 5 end
        none = shown.nil? ? 1 : 0
        value = shown || -1
      end
    end
  end

  def test_text_padded_to_a_width_with_a_number_in_it
    agrees("\"HP \#{hp}\".center(12)", reads: %i[hp size total], passes: 3) do
      screen :bitmap
      hp = 3
      size = total = 0
      game_loop do
        hp -= 1
        shown = "HP #{hp}".center(12)
        size = shown.size
        total = shown.sum
        draw_text shown, 10, 10, :white
      end
    end
  end

  def test_next_leaves_a_pass_under_a_test_of_the_game
    agrees("next if hp > 0", reads: %i[hp count], passes: 5) do
      screen :bitmap
      hp = 3
      count = 0
      game_loop do
        hp -= 1
        next if hp > 0
        count += 1
      end
    end
  end

  def test_break_leaves_times_under_a_test_of_the_game
    agrees("3.times { break if hp > i }", reads: %i[hp total], passes: 5) do
      screen :bitmap
      hp = 4
      total = 0
      game_loop do
        hp -= 1
        3.times do |i|
          break if hp > i
          total += 1
        end
      end
    end
  end

  def test_an_empty_array_is_added_to
    agrees("trail = []; trail << n", reads: %i[size last], passes: 5) do
      screen :bitmap
      trail = []
      size = last = n = 0
      game_loop do
        n += 1
        trail << n
        size = trail.size
        last = trail[-1]
      end
    end
  end

  def test_an_empty_array_that_grows_past_its_room_stops_the_game
    stops("trail = []; trail << 1 for 20 passes", /`trail` is full: it has room for 16 items/, passes: 20) do
      screen :bitmap
      trail = []
      game_loop do
        trail << 1
      end
    end
  end

  def test_an_array_of_nil_is_read_where_it_was_set
    agrees("slots = Array.new(8)", reads: %i[a none size], passes: 3) do
      screen :bitmap
      slots = Array.new(4)
      a = none = size = n = 0
      game_loop do
        n += 1
        slots[0] = n
        a = slots[0] + 1
        none = slots[1].nil? ? 1 : 0
        size = slots.size
      end
    end
  end

  def test_an_array_made_with_a_size_the_game_works_out
    agrees("Array.new(n, 0)", reads: %i[n r size], passes: 4) do
      screen :bitmap
      n = 4
      r = size = 0
      game_loop do
        n += 1
        row = Array.new(n, 0)
        row[0] += 1
        r = row[0] + row[n - 1]
        size = row.size
      end
    end
  end

  def test_rotate_turns_an_array
    agrees("marks.rotate!", reads: %i[a b c], passes: 4) do
      screen :bitmap
      marks = [3, 1, 4]
      a = b = c = 0
      game_loop do
        marks.rotate!
        a = marks[0]
        b = marks[1]
        c = marks[2]
      end
    end
  end

  def test_two_arrays_of_numbers_are_equal_when_their_items_are
    agrees("a == b", reads: %i[same eql differ], passes: 4) do
      screen :bitmap
      a = [1, 2]
      b = [1, 2]
      same = eql = differ = n = 0
      game_loop do
        n += 1
        a[0] += 1 if n == 1
        b[1] += 1 if n == 2
        b[0] += 1 if n == 3
        same = a == b ? 1 : 2
        eql = a.eql?(b) ? 1 : 2
        differ = a != b ? 1 : 2
      end
    end
  end

  def test_an_array_inside_an_array
    agrees("grid[0][1] += 1", reads: %i[v w], passes: 3) do
      screen :bitmap
      grid = [[0, 0], [0, 0]]
      v = w = 0
      game_loop do
        grid[0][1] += 1
        grid[1][0] += 2
        v = grid[0][1]
        w = grid[1][0]
      end
    end
  end

  def test_find_in_an_array_of_numbers_the_game_works_out
    agrees("[a, b].find { |n| n > 2 }", reads: %i[none value], passes: 4) do
      screen :bitmap
      a = 0
      b = 1
      pick = none = value = 0
      game_loop do
        a += 1
        pick = [a, b].find { |n| n > 2 }
        none = pick.nil? ? 1 : 0
        value = pick || -1
      end
    end
  end

  def test_max_by_and_min_by_of_numbers_the_game_works_out
    agrees("[a, b].max_by", reads: %i[best least], passes: 4) do
      screen :bitmap
      a = 1
      b = 2
      best = least = 0
      game_loop do
        a += 1
        best = [a, b].max_by { |n| n }
        least = [a, b].min_by { |n| n }
      end
    end
  end

  def test_the_values_of_a_hash_the_game_changes
    agrees("v = h.values", reads: %i[total first], passes: 3) do
      screen :bitmap
      h = { a: 1, b: 2 }
      total = first = 0
      game_loop do
        h[:a] += 1
        v = h.values
        total = v.sum
        first = v[0]
        h[:b] += 5
      end
    end
  end

  def test_min_by_of_an_array_of_structs
    agrees("sparks.min_by", reads: %i[low], passes: 5) do
      screen :bitmap
      sparks = Array.new(capacity: 8)
      n = low = 0
      game_loop do
        n += 1
        sparks << GuideSpark.new(n, (n * 5) % 7) if sparks.size < 8
        found = sparks.min_by { |s| s.y }
        low = found.x
      end
    end
  end

  def test_sort_by_inside_a_walk_of_the_array
    agrees("sparks.each { sparks.sort_by! }", reads: %i[sparks], passes: 4) do
      screen :bitmap
      sparks = Array.new(capacity: 8)
      n = 0
      game_loop do
        n += 1
        sparks << GuideSpark.new(n, 10 - n) if sparks.size < 8
        sparks.each do |s|
          s.y += 1
          sparks.sort_by! { |t| t.y }
        end
      end
    end
  end

  def test_clamp_of_a_thing_between_two_other_things
    agrees("s.clamp(low, high)", reads: %i[sparks], passes: 3) do
      screen :bitmap
      sparks = Array.new(capacity: 8)
      low = GuideOrderedSpark.new(0, 2)
      high = GuideOrderedSpark.new(0, 9)
      n = 0
      game_loop do
        n += 1
        sparks << GuideOrderedSpark.new(n, n * 4) if sparks.size < 8
        sparks.each { |s| s.y = s.clamp(low, high).y }
      end
    end
  end

  def test_sort_by_an_order_that_adds_fields
    agrees("sparks.sort! with <=> of x + y", reads: %i[sparks], passes: 5) do
      screen :bitmap
      sparks = Array.new(capacity: 8)
      n = 0
      game_loop do
        n += 1
        sparks << GuideSumSpark.new(10 - n, n * 3) if sparks.size < 8
        sparks.sort!
      end
    end
  end

  def test_a_part_a_func_makes_is_read_in_the_loop
    agrees("@point set in a func", reads: %i[x y], passes: 3) do
      screen :bitmap
      x = y = 0
      func(:place) { @point = GuidePoint.new(5, 6) }
      game_loop do
        call :place
        x = @point.x
        y = @point.y
      end
    end
  end

  def test_and_assign_on_an_item_of_an_array
    agrees("counts[0] &&= counts[1]", reads: %i[counts], passes: 4) do
      screen :bitmap
      counts = [0, 0]
      game_loop do
        counts[1] += 1
        counts[0] &&= counts[1]
      end
    end
  end

  def test_or_assign_on_a_false_item_of_a_hash
    agrees("flags[:open] ||= true", reads: %i[open shut], passes: 4) do
      screen :bitmap
      flags = { open: false, shut: false }
      open = shut = n = 0
      game_loop do
        n += 1
        flags[:open] ||= true if n > 2
        flags[:shut] ||= false
        open = flags[:open] ? 1 : 2
        shut = flags[:shut] ? 1 : 2
      end
    end
  end

  def test_a_pattern_that_names_a_number_the_game_keeps
    agrees("case hp in Integer => n if n > 2", reads: %i[hp shown], passes: 4) do
      screen :bitmap
      hp = 4
      shown = 0
      game_loop do
        hp -= 1
        case hp
        in Integer => n if n > 2 then shown = n
        else shown = -1
        end
      end
    end
  end
end
