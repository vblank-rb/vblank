# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Small value classes a game writes, loaded as Ruby loads them: what the compiler reads.
KeptVec = Struct.new(:x, :y) do
  def +(other) = KeptVec.new(x + other.x, y + other.y)
  def sum = x + y
end

KeptReading = Data.define(:level, :bonus) do
  def total = level + bonus
end

# A value class written by hand: only `initialize` sets its fields.
class KeptPair
  def initialize(left, right)
    @left = left
    @right = right
  end

  attr_reader :left, :right

  def swapped = KeptPair.new(@right, @left)
  def total = @left + @right
end

# A Struct with an `==` of its own, which compares one member: Ruby's `!=` asks it.
KeptLoose = Struct.new(:x, :tag) do
  def ==(other) = x == other.x
end

# A matcher a `when` asks with its own `===`, and a box whose own `==` compares one field.
class KeptMatcher
  def initialize(at) = @at = at
  def ===(other) = other.x > @at
end

class KeptBox
  def initialize(x) = @x = x
  attr_reader :x

  def ==(other) = other.x == @x
end

# A value whose copy is not its fields: `dup` runs its own `initialize_copy`.
class KeptCopied
  def initialize(n) = @n = n
  attr_reader :n

  def initialize_copy(_source) = @n = 99
end

# A value that answers methods it has not got.
class KeptAnswering
  def initialize(n) = @n = n
  def method_missing(_name, *) = 7
  def respond_to_missing?(*) = true
end

# A value whose `initialize` works its total out in a loop, through a method reading a field it set
# before the loop: the field holds the count as it was then. Ruby's total is the count squared.
class KeptLoopTally
  def initialize(count)
    @count = count
    @total = 0
    while count.positive?
      @total += first
      count -= 1
    end
  end

  attr_reader :total

  def first = @count
end

# A value whose `initialize` changes what it was given after keeping it, then reads the kept field
# through a method of its own.
class KeptLater
  def initialize(count)
    @count = count
    count += 10
    @later = first + count
  end

  attr_reader :later

  def first = @count
end

# A part a scene makes once, from a number the game works out, and changes after.
class KeptCounter
  def initialize(start)
    @count = start
  end

  attr_reader :count

  def bump = @count += 1
end

# A value holding a counter its `initialize` makes: the counter is a field of the wrapper.
class KeptWrap
  def initialize(start) = @inner = KeptCounter.new(start)
  attr_reader :inner
end

# A Struct holding another made object in its one field.
KeptHolder = Struct.new(:inner)

# A Struct with a `!=` of its own, which Ruby asks rather than its `==`.
KeptAlwaysOther = Struct.new(:x) do
  def !=(_other) = true
end

# Objects made in per-frame code (`new`, `dup`, `clone`, `Data#with`) of a game's own small value
# class, kept by value: the compiler copies them as their numbers, and the game answers as Ruby
# does (RubyAnswers).
class TestMadeObjects < Minitest::Test
  include RubyAnswers

  def test_a_struct_made_each_pass_from_a_sum
    agrees("pos = pos + vel", reads: %i[m n], passes: 4, on: COMPILER) do
      pos = KeptVec.new(1, 2)
      vel = KeptVec.new(3, -1)
      m = n = 0
      game_loop do
        pos = pos + vel
        m = pos.x
        n = pos.sum
      end
    end
  end

  def test_a_made_struct_in_a_local_of_the_pass
    agrees("v = KeptVec.new(k, 2); v.x + v.y", reads: %i[m], passes: 3, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 5
        v = KeptVec.new(k, 2)
        m += v.x + v.y
      end
    end
  end

  def test_a_data_given_another_field_with_with
    agrees("@reading = @reading.with(level: ...)", reads: %i[m], passes: 3, on: COMPILER) do
      @reading = KeptReading.new(level: 1, bonus: 10)
      m = 0
      game_loop do
        @reading = @reading.with(level: @reading.level + 2)
        m = @reading.total
      end
    end
  end

  def test_a_value_class_written_by_hand
    agrees("pair = pair.swapped", reads: %i[m n], passes: 3, on: COMPILER) do
      pair = KeptPair.new(1, 7)
      m = n = 0
      game_loop do
        pair = pair.swapped
        m = pair.left
        n = pair.total
      end
    end
  end

  def test_an_initialize_that_sets_a_field_in_a_loop_the_game_runs_is_refused_for_now
    refused("KeptLoopTally.new(k).total", /under a test or in a loop the game makes/, on: :compiled) do
      k = 0
      m = 0
      game_loop do
        k += 1
        m = KeptLoopTally.new(k).total
      end
    end
  end

  def test_an_initialize_that_reads_a_field_it_kept_through_a_method
    agrees("KeptLater.new(k).later", reads: %i[m], passes: 3, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        m = KeptLater.new(k).later
      end
    end
  end

  def test_a_copy_keeps_what_its_source_held_then
    agrees("copy = point.dup; point.x += 1; copy.x", reads: %i[m n], passes: 3, on: COMPILER) do
      point = KeptVec.new(1, 2)
      m = n = 0
      game_loop do
        copy = point.dup
        twin = point.clone
        point.x += 1
        m = copy.x
        n = twin.x + point.x
      end
    end
  end

  def test_a_made_object_read_after_what_it_was_made_from_changes
    agrees("v = KeptVec.new(k, k); k += 1; v.x", reads: %i[m], passes: 3, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = KeptVec.new(k, k)
        k += 10
        m = v.x
      end
    end
  end

  def test_two_structs_made_alike_are_equal
    agrees("KeptVec.new(1, k) == KeptVec.new(1, k)", reads: %i[m n], passes: 2, on: COMPILER) do
      start = KeptVec.new(1, 3)
      k = 2
      m = n = 0
      game_loop do
        k += 1
        m = KeptVec.new(1, k) == KeptVec.new(1, k) ? 1 : 0
        n = KeptVec.new(1, k) == start ? 1 : 0
      end
    end
  end

  def test_not_equal_asks_the_struct_s_own_equal
    agrees("KeptLoose.new(k, 1) != KeptLoose.new(k, 2)", reads: %i[m n], passes: 2, on: COMPILER) do
      k = 0
      m = n = 0
      game_loop do
        k += 1
        m = KeptLoose.new(k, 1) != KeptLoose.new(k, 2) ? 1 : 0
        n = KeptLoose.new(k, 1) == KeptLoose.new(k + 1, 1) ? 1 : 0
      end
    end
  end

  def test_a_made_object_given_under_a_test_the_game_makes
    agrees("v = KeptVec.new(...) under a played test", reads: %i[m], passes: 4, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = KeptVec.new(0, 1)
        v = KeptVec.new(k, 5) if k.odd?
        m += v.x + v.y
      end
    end
  end

  def test_a_made_object_kept_in_a_case_of_its_class
    agrees("case v when KeptVec", reads: %i[m], passes: 2, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = KeptVec.new(k, 1)
        m = case v
            when KeptReading then 100
            when KeptVec then v.x
            else 50
            end
      end
    end
  end

  def test_a_when_asks_its_own_object_whether_a_made_one_matches
    agrees("case v when matcher, when box", reads: %i[m n], passes: 4, on: COMPILER) do
      matcher = KeptMatcher.new(2)
      box = KeptBox.new(3)
      k = 0
      m = n = 0
      game_loop do
        k += 1
        v = KeptVec.new(k, 0)
        m += case v when matcher then 1 else 10 end
        n += case v when box then 1 when :idle, nil then 100 else 10 end
      end
    end
  end

  def test_a_copy_of_a_class_with_its_own_copy_is_refused_for_now
    refused("src.dup with initialize_copy", /`dup` of a KeptCopied, which copies itself its own way,/, on: :compiled) do
      src = KeptCopied.new(1)
      m = 0
      game_loop { m = src.dup.n }
    end
  end

  def test_a_made_object_of_a_class_that_answers_missing_methods_is_refused_for_now
    refused("KeptAnswering.new(k).anything", /KeptAnswering, which answers methods it has not got,/, on: :compiled) do
      k = 0
      m = 0
      game_loop do
        k += 1
        m = KeptAnswering.new(k).anything
      end
    end
  end

  # Asked whether it is another, an object lives in its class's room, one object under every name.
  def test_a_made_object_asked_whether_it_is_another
    agrees("v.equal?(w)", reads: %i[k], passes: 3, on: COMPILER) do
      k = 0
      game_loop do
        k += 1
        v = KeptVec.new(k, 1)
        w = v
        k += 1 if v.equal?(w)
        k += 10 if v.equal?(KeptVec.new(k, 1))
      end
    end
  end

  def test_a_field_of_a_struct_made_each_pass_changed_after
    agrees("v = KeptVec.new(k, 1); v.x = 3; v.y += k", reads: %i[k m], passes: 4, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        v = KeptVec.new(k, 1)
        v.x = 3
        v.y += k
        k = v.x + v.y
        m += v.sum
      end
    end
  end

  def test_a_change_through_one_name_shows_through_the_other
    agrees("w = v; w.x += 5; v.x", reads: %i[m n e], passes: 3, on: COMPILER) do
      k = 0
      m = n = e = 0
      game_loop do
        k += 1
        v = KeptVec.new(k, 0)
        w = v
        w.x += 5
        v.y = 7
        m = v.x
        n = w.y
        e = (v.equal?(w) ? 1 : 0) + (v.equal?(KeptVec.new(k + 5, 7)) ? 10 : 0) + (v == KeptVec.new(k + 5, 7) ? 100 : 0)
      end
    end
  end

  def test_a_made_object_changed_under_a_test_the_game_makes
    agrees("v.x += 10 if k.odd?", reads: %i[m], passes: 5, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = KeptVec.new(k, 0)
        v.x += 10 if k.odd?
        counter = KeptCounter.new(k)
        counter.bump if k > 2
        m += v.x + counter.count
      end
    end
  end

  def test_a_copy_of_a_changing_object_keeps_what_it_held_then
    agrees("copy = v.dup; v.x += 1; copy.x", reads: %i[m n], passes: 3, on: COMPILER) do
      k = 0
      m = n = 0
      game_loop do
        k += 1
        v = KeptVec.new(k, 2)
        copy = v.dup
        v.x += 1
        copy.y += 100
        m = copy.x + copy.y
        n = v.x + v.y
      end
    end
  end

  def test_a_changing_object_held_in_a_field_of_one_kept_by_value
    agrees("held = KeptHolder.new(KeptCounter.new(k)); c = held.inner; c.bump", reads: %i[m], passes: 3, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 2
        held = KeptHolder.new(KeptCounter.new(k))
        c = held.inner
        c.bump
        held.inner.bump
        m = held.inner.count + c.count
      end
    end
  end

  def test_objects_made_at_one_line_in_a_loop_gone_round_while_building_are_each_their_own
    agrees("3.times { |i| c = KeptCounter.new(k + i); c.bump; ... }", reads: %i[m], passes: 3, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        first = nil
        3.times do |i|
          c = KeptCounter.new(k + i)
          c.bump
          first ||= c
          first.bump
          m += c.count
        end
        m += first.count
      end
    end
  end

  def test_a_changing_object_kept_in_a_place_that_lasts_past_the_pass
    agrees("@ball = KeptCounter.new(k); @ball.bump", reads: %i[m], passes: 4, on: COMPILER) do
      @ball = KeptCounter.new(0)
      k = 0
      m = 0
      game_loop do
        k += 1
        ball = KeptCounter.new(k)
        ball.bump
        @ball.bump
        @ball = ball
        m += @ball.count
      end
    end
  end

  def test_a_changing_object_made_in_a_loop_the_game_runs
    agrees("while i < k; c = KeptCounter.new(i); c.bump", reads: %i[m], passes: 5, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        i = 0
        while i < k
          c = KeptCounter.new(i)
          c.bump
          m += c.count
          i += 1
        end
      end
    end
  end

  # Ruby's once keeps the first pass's counter, which the line above it makes again on every pass.
  def test_a_once_keeping_an_object_that_holds_a_changing_one_is_refused_for_now
    refused("c = KeptCounter.new(k); c.bump; once { KeptHolder.new(c) }", /holding a KeptCounter changed after it is made/, on: :compiled) do
      k = 0
      m = 0
      game_loop do
        k += 1
        c = KeptCounter.new(k)
        c.bump
        holder = once { KeptHolder.new(c) }
        m = holder.inner.count
      end
    end
  end

  # The change is to the object the local holds now, made by the last line. The local is set under
  # a test, so it holds a slot of the class's room, and the game answers as Ruby does.
  def test_a_change_marks_the_line_that_made_what_the_place_holds_now
    agrees("u = pos + vel; u = KeptVec.new(k, 1) if k.odd?; u = KeptVec.new(k, 2); u.x += 1", reads: %i[m], passes: 4,
                                                                                              on: COMPILER) do
      pos = KeptVec.new(0, 0)
      vel = KeptVec.new(1, 1)
      k = 0
      m = 0
      game_loop do
        k += 1
        u = pos + vel
        u = KeptVec.new(k, 1) if k.odd?
        u = KeptVec.new(k, 2)
        u.x += 1
        pos = pos + vel
        m = u.x + pos.x
      end
    end
  end

  def test_a_local_given_one_changing_object_then_another
    agrees("c = KeptCounter.new(0); c = KeptCounter.new(k) if k.odd?", reads: %i[m], passes: 4, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        c = KeptCounter.new(0)
        c = KeptCounter.new(k) if k.odd?
        c.bump
        m = c.count
      end
    end
  end

  def test_a_made_object_handed_to_a_verb_is_refused
    refused("draw_number KeptVec.new", /KeptVec made as the game plays, handed to `draw_number`/, on: :compiled) do
      k = 0
      game_loop do
        k += 1
        draw_number KeptVec.new(k, 1), at: [0, 0]
      end
    end
  end

  # The Array holds the object, so the class lives in a room and the Array keeps slots (test_object_arrays.rb).
  def test_a_made_object_put_in_a_setup_array
    agrees("spots << KeptVec.new", reads: %i[k m], passes: 4, on: COMPILER) do
      spots = []
      k = 0
      m = 0
      game_loop do
        k += 1
        spots << KeptVec.new(k, 1)
        m = spots[-1].x + spots.size
      end
    end
  end

  # Ruby shows the change through `pos` until `pos` is given a new Vec: the class lives in a room,
  # and both names reach the one slot.
  def test_a_setup_object_kept_and_changed_through_another_name
    agrees("pos = pos + vel with spawn.x changed", reads: %i[m], passes: 4, on: COMPILER) do
      pos = KeptVec.new(1, 2)
      spawn = pos
      vel = KeptVec.new(1, 1)
      k = 0
      m = 0
      game_loop do
        k += 1
        spawn.x += 1
        pos = pos + vel if k.even?
        m += pos.x * 100 + spawn.x
      end
    end
  end

  def test_a_class_that_changes_its_fields_made_each_pass
    agrees("counter = KeptCounter.new(k); counter.bump", reads: %i[k m], passes: 4, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        counter = KeptCounter.new(k)
        counter.bump
        counter.bump
        m += counter.count
      end
    end
  end

  def test_a_part_a_once_makes_from_a_played_number
    agrees("counter = once { KeptCounter.new(level) }", reads: %i[m], passes: 4, on: COMPILER) do
      level = 0
      m = 0
      game_loop do
        level += 3
        counter = once { KeptCounter.new(level) }
        counter.bump
        m = counter.count
      end
    end
  end

  def test_a_part_a_once_makes_is_one_object_under_two_names
    agrees("other = counter; other.bump; counter.count", reads: %i[m n], passes: 3, on: COMPILER) do
      level = 0
      m = n = 0
      game_loop do
        level += 2
        counter = once { KeptCounter.new(level) }
        other = counter
        other.bump
        m = counter.count
        n = counter.equal?(other) ? 1 : 0
      end
    end
  end

  def test_a_part_a_once_makes_kept_in_a_field_is_refused_for_now
    refused("@kept = once { KeptCounter.new(level) }", /makes as the game plays, kept in a second place/, on: :compiled) do
      @kept = KeptCounter.new(0)
      level = 0
      game_loop do
        level += 2
        @kept = once { KeptCounter.new(level) }
      end
    end
  end

  def test_a_once_whose_object_is_kept_by_value_elsewhere_too_is_refused
    refused("once { c = KeptCounter.new(level); @last = c; c }", /a local or a field holds too/, on: :compiled) do
      @last = KeptCounter.new(0)
      level = 0
      game_loop do
        level += 2
        counter = once do
          made = KeptCounter.new(level)
          @last = made
          made
        end
        counter.bump
      end
    end
  end

  # Ruby's once keeps the very counter the wrapper holds, so a bump through either name shows
  # through the other.
  def test_a_once_given_an_object_another_object_holds_is_refused
    refused("counter = once { w.inner }", /a local or a field holds too/, on: :compiled) do
      level = 0
      m = 0
      game_loop do
        level += 2
        wrap = KeptWrap.new(level)
        counter = once { wrap.inner }
        counter.bump
        m = wrap.inner.count
      end
    end
  end

  def test_a_made_object_held_in_a_field_of_another
    agrees("KeptHolder.new(KeptVec.new(k, 1)).inner, and a once of one", reads: %i[m n], passes: 3, on: COMPILER) do
      k = 0
      m = n = 0
      game_loop do
        k += 2
        held = KeptHolder.new(KeptVec.new(k, 1))
        m = held.inner.x + held.inner.sum
        n += once { KeptHolder.new(KeptVec.new(k, 2)) }.inner.sum
      end
    end
  end

  def test_not_equal_asks_a_setup_struct_s_own_not_equal
    agrees("start != KeptAlwaysOther.new(1)", reads: %i[m], passes: 2, on: COMPILER) do
      start = KeptAlwaysOther.new(1)
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (start != KeptAlwaysOther.new(1) ? 1 : 0) + k
      end
    end
  end

  def test_a_once_given_an_object_a_local_holds_too_is_refused
    refused("made = KeptCounter.new(level); counter = once { made }", /a local or a field holds too/, on: :compiled) do
      level = 0
      game_loop do
        level += 2
        made = KeptCounter.new(level)
        counter = once { made }
        counter.bump
        level = made.count
      end
    end
  end

  def test_a_struct_made_from_its_own_fields_crossed
    agrees("pos = KeptVec.new(pos.y, pos.x)", reads: %i[m n], passes: 3, on: COMPILER) do
      pos = KeptVec.new(1, 2)
      m = n = 0
      game_loop do
        pos = KeptVec.new(pos.y + 10, pos.x)
        m = pos.x
        n = pos.y
      end
    end
  end

  def test_a_made_object_chosen_by_a_test_the_game_makes
    agrees("v = k.odd? ? KeptVec.new(k, 5) : KeptVec.new(0, 1)", reads: %i[m], passes: 4, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = k.odd? ? KeptVec.new(k, 5) : KeptVec.new(0, 1)
        m += v.sum
      end
    end
  end

  def test_a_made_object_in_a_loop_the_game_runs
    agrees("while i < k; v = KeptVec.new(i, k); ...", reads: %i[m], passes: 3, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        i = 0
        held = KeptVec.new(k, 0)
        while i < k
          v = KeptVec.new(i, k)
          k += 0
          m += v.sum + held.x
          i += 1
        end
      end
    end
  end

  def test_what_ruby_answers_of_a_made_object
    agrees("nil?, is_a?, frozen? and != of made objects", reads: %i[m], passes: 2, on: COMPILER) do
      start = KeptReading.new(level: 1, bonus: 2)
      k = 0
      m = 0
      game_loop do
        k += 1
        reading = KeptReading.new(level: k, bonus: 2)
        m = 0
        m += 1 unless reading.nil?
        m += 10 if reading.is_a?(KeptReading)
        m += 100 if reading.frozen?
        m += 1000 if reading != start
        m += 10_000 if reading.with(level: 1) == start
      end
    end
  end
end
