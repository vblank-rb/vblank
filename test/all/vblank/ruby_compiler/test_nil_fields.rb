# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A link of a list a game makes as it plays: the last one's next is nil.
class NilFieldNode
  def initialize(n, after)
    @n = n
    @after = after
  end

  attr_accessor :n, :after

  def add(by) = @n += by
  def last? = @after.nil?
  def cut = @after = nil
  def following = @after || self
end

# A foe whose every field but its place starts with nothing.
class NilFieldFoe
  def initialize(x)
    @x = x
    @hp = nil
    @speed = nil
    @angry = nil
    @mood = nil
    @target = nil
  end

  attr_accessor :x, :hp, :speed, :angry, :mood, :target

  def wake(hp)
    @hp ||= hp
    @mood = :awake
  end

  def hurt = @hp && (@hp -= 1)

  # Loses its points on an odd number, and goes on either way.
  def spend(number)
    @hp = nil if number.odd?
    true
  end

  def aim_at(other) = @target = other
  def target_x = @target&.x
end

# An object of a game's own that a foe can carry.
class NilFieldItem
  def initialize(worth) = @worth = worth
  attr_accessor :worth
end

# A Struct with a member that may be nil.
NilFieldPair = Struct.new(:left, :right)

# An object equal to nil by its own rule, once its number is big enough.
class NilFieldEqual
  def initialize(n) = @n = n
  attr_accessor :n
  def ==(other) = other.nil? ? @n > 2 : @n == other.n
end

# One whose `!=` is its own, and no opposite of its `==`.
class NilFieldDiffers
  def initialize(n) = @n = n
  attr_accessor :n
  def !=(other) = other.nil? ? @n > 2 : @n < other.n
end

# One whose `===` is its own, and is asked of nil.
class NilFieldMatcher
  def initialize(n) = @n = n
  attr_accessor :n
  def ===(other) = other.nil? ? @n > 2 : other.n % 2 == @n % 2
end

# nil in a field of an object that lives in a room of many slots, beside values of one kind: the game
# answers as Ruby does (RubyAnswers), and the room counts who holds what as Ruby's would.
class TestNilFields < Minitest::Test
  include RubyAnswers

  def test_a_linked_list_built_and_walked
    agrees("@head = NilFieldNode.new(k, @head); node = node.after while node", reads: %i[m c], passes: 6, on: COMPILER) do
      @head = nil
      k = 0
      m = c = 0
      game_loop do
        k += 1
        @head = NilFieldNode.new(k, @head)
        node = @head
        c = 0
        while node
          m += node.n * 3
          node.add(1)
          c += 1
          node = node.after
        end
      end
    end
  end

  # Taken off the front and dropped from the back, for long enough that a slot leaked or freed early shows.
  def test_a_queue_of_links_that_gives_its_slots_back
    agrees("a queue of links, 6 at most, for 60 passes", reads: %i[m size], passes: 60, on: COMPILER) do
      @first = nil
      @last = nil
      k = m = size = 0
      game_loop do
        k += 1
        made = NilFieldNode.new(k, nil)
        if @last
          @last.after = made
        else
          @first = made
        end
        @last = made
        size += 1
        if size > 4
          gone = @first
          @first = gone.after
          gone.after = nil
          m += gone.n
          size -= 1
        end
        if k % 20 == 19
          @first = @last = nil
          size = 0
        end
        node = @first
        while node
          m += node.n
          node = node.after
        end
      end
    end
  end

  def test_fields_of_each_kind_that_start_nil
    agrees("@hp, @speed, @angry, @mood, @target start nil", reads: %i[m e], passes: 12, on: COMPILER) do
      @foe = NilFieldFoe.new(1)
      @other = NilFieldFoe.new(7)
      k = m = e = 0
      game_loop do
        k += 1
        m += 1 if @foe.hp
        m += 10 if @foe.speed.nil?
        m += 100 if @foe.angry
        m += 200 if @foe.angry == false
        m += 1000 if @foe.mood == :awake
        m += 2000 if @foe.mood.nil?
        e += @foe.target_x || 5
        e += @foe.target.x if @foe.target
        e += 50 if @foe.target == @other
        @foe.wake(k) if k == 3
        @foe.hurt
        @foe.speed = 2.5 if k == 4
        @foe.angry = k > 5 if k.between?(4, 7)
        @foe.aim_at(@other) if k == 5
        @other.aim_at(@foe) if k == 6
        @other = NilFieldFoe.new(k) if k == 8
        if k == 10
          @foe.hp = @foe.speed = @foe.angry = @foe.mood = @foe.target = nil
        end
        e += 3 if (@foe.speed || 0.0) > 1.0
      end
    end
  end

  def test_nil_set_from_inside_and_outside_and_operators
    agrees("cut, following, &., ||=, &&= on a nil field", reads: %i[m e], passes: 9, on: COMPILER) do
      @node = NilFieldNode.new(1, nil)
      k = m = e = 0
      game_loop do
        k += 1
        @node.after ||= NilFieldNode.new(k * 10, nil) if k.odd?
        m += @node.after&.n || -1
        @node.after&.add(2)
        @node.after&.n += 1
        @node.after &&= NilFieldNode.new(@node.after.n + 1, @node.after) if k > 4
        @node.cut if k % 4 == 0
        e += 1 if @node.last?
        e += @node.following.n
        @node.add(1) unless @node.after
        e += 100 if @node.after && @node.after.after && @node.after.after.n > 3
        e += 1000 if @node.after&.after.nil?
      end
    end
  end

  # What is known not to be nil ends where another name may have written it, in a call, or a later round.
  def test_a_field_tested_and_then_given_nil_by_another_name
    agrees("if a.after; b.after = nil; a.after", reads: %i[m], passes: 8, on: COMPILER) do
      @a = NilFieldNode.new(1, NilFieldNode.new(2, nil))
      @b = NilFieldNode.new(5, nil)
      k = m = 0
      game_loop do
        k += 1
        @b = @a if k == 3
        @a.after = NilFieldNode.new(k, nil) unless @a.after
        a = @a
        if a.after
          @b.after = nil if k.odd?
          m += a.after ? a.after.n : 100
          m += 1000 if a.after.nil?
        end
        3.times do |i|
          m += 7 if a.after
          @a.cut if i == 1 && k > 5
        end
      end
    end
  end

  def test_a_field_read_for_nothing_is_ruby_s_error_where_it_is_nil
    stops("@node.after.n where after is nil", /undefined method 'n' for nil \(NoMethodError\)/, passes: 6, on: COMPILER) do
      @node = NilFieldNode.new(1, nil)
      k = m = 0
      game_loop do
        k += 1
        @node.after = NilFieldNode.new(k, nil) if k == 2
        @node.after = nil if k == 4
        m += @node.after.n if k > 2
      end
    end
  end

  def test_structs_with_a_member_that_may_be_nil
    agrees("NilFieldPair.new(k), ==, dup", reads: %i[m], passes: 8, on: COMPILER) do
      @pair = NilFieldPair.new(1, nil)
      @twin = NilFieldPair.new(1)
      k = m = 0
      game_loop do
        k += 1
        m += 1 if @pair == @twin
        @twin = @pair.dup if k.even?
        @pair.right = k == 3 ? nil : k
        @pair.right = nil if k == 6
        @twin.left += 1 if @twin.right.nil?
        m += 10 * (@twin.right || 2)
        m += 1000 if @pair != @twin
      end
    end
  end

  # A setup object's field starts nil, and holds an object of another class that setup never made.
  def test_a_setup_object_s_field_given_an_object_of_another_class
    agrees("@foe.target = NilFieldItem.new(k), read before a line makes any", reads: %i[m], passes: 14, on: COMPILER) do
      foe = NilFieldFoe.new(2)
      @held = foe
      k = m = 0
      game_loop do
        k += 1
        m += @held.target.worth if @held.target
        m += 5 if foe.target.nil?
        @held.target = nil if k % 5 == 0
        @held.target = NilFieldItem.new(k) if k % 3 == 0
        @held = NilFieldFoe.new(k) if k == 9
        foe.x += 1
      end
    end
  end

  # An object held by a field alone is let go of as the field is given nil, and not before: the room of
  # items holds two, with one made every second pass.
  def test_an_object_a_field_lets_go_of_is_freed_and_not_before
    agrees("@a.target = @b.target; @a.target = nil", reads: %i[m], passes: 40, on: COMPILER, rooms: { NilFieldItem => 4 }) do
      @a = NilFieldFoe.new(1)
      @b = NilFieldFoe.new(2)
      k = m = 0
      game_loop do
        k += 1
        @a.target = NilFieldItem.new(k) if k.even?
        @b.target = @a.target
        @a.target = nil if k % 4 == 1
        @b.target.worth += 1 if @b.target
        m += @a.target&.worth || 3
        m += (@b.target ? @b.target.worth : 4) * 10
      end
    end
  end

  # A chain dropped by a nil in its middle.
  def test_a_chain_cut_in_the_middle_gives_its_slots_back
    agrees("node.after = nil past the third", reads: %i[m], passes: 40, on: COMPILER, rooms: { NilFieldNode => 6 }) do
      @head = nil
      k = m = 0
      game_loop do
        k += 1
        @head = NilFieldNode.new(k, @head)
        node = @head
        at = 0
        while node
          at += 1
          node.after = nil if at == 3
          m += node.n * at
          node = node.after
        end
      end
    end
  end

  # A freed chain of another class's objects, some of whose fields are nil, is found by a full room.
  def test_a_full_room_frees_what_freed_objects_held_beside_nil
    agrees("NilFieldItem => 3 held by foes that are dropped", reads: %i[m], passes: 40, on: COMPILER,
                                                                rooms: { NilFieldItem => 3, NilFieldFoe => 8 }) do
      @foe = NilFieldFoe.new(0)
      k = m = 0
      game_loop do
        k += 1
        @foe = NilFieldFoe.new(k)
        @foe.target = NilFieldItem.new(k) if k % 3 != 0
        m += @foe.target ? @foe.target.worth : 7
      end
    end
  end

  def test_a_dropped_loop_is_still_named_where_fields_may_be_nil
    stops("a.after = b; b.after = a, dropped each pass", /loop.*`NilFieldNode#after` holds a NilFieldNode.*nil or another object/m,
          passes: 12, on: COMPILER) do
      @a = NilFieldNode.new(1, nil)
      k = 0
      game_loop do
        k += 1
        b = NilFieldNode.new(k, nil)
        a = NilFieldNode.new(k, b)
        b.after = a
        @a = a
      end
    end
  end

  def test_a_dropped_loop_undone_by_nil_is_freed
    agrees("a.after = b; b.after = a; then b.after = nil", reads: %i[m], passes: 30, on: COMPILER) do
      @a = NilFieldNode.new(1, nil)
      k = m = 0
      game_loop do
        k += 1
        @a.after&.after = nil
        b = NilFieldNode.new(k, nil)
        a = NilFieldNode.new(k, b)
        b.after = a
        @a = a
        m += @a.after.after.n
      end
    end
  end

  def test_objects_made_in_a_loop_with_a_field_that_starts_nil
    agrees("k.times { |i| node = NilFieldNode.new(i, node) }", reads: %i[m], passes: 8, on: COMPILER) do
      k = m = 0
      game_loop do
        k += 1
        chain = nil
        (k % 4).times { |i| chain = NilFieldNode.new(i + 1, chain) }
        while chain
          m += chain.n * 10
          m += 1 if chain.last?
          chain = chain.after
        end
      end
    end
  end

  # A field nothing gives a value is nil for good.
  def test_a_field_that_is_only_ever_nil
    agrees("@after is nil on every pass", reads: %i[m], passes: 4, on: COMPILER) do
      @node = NilFieldNode.new(1, nil)
      k = m = 0
      game_loop do
        k += 1
        @node = NilFieldNode.new(k, nil)
        @node.add(1)
        m += @node.n + (@node.after ? 100 : 1)
        @node.after = nil
      end
    end
  end

  # A place that may be nil, given to a field that held an object from the start.
  def test_what_may_be_nil_given_to_a_field
    agrees("@guard.after = @foe, @foe nil at first", reads: %i[m], passes: 8, on: COMPILER) do
      @foe = nil
      @guard = NilFieldNode.new(1, NilFieldNode.new(2, nil))
      k = m = 0
      game_loop do
        k += 1
        @foe = NilFieldNode.new(k, nil) if k == 3
        @foe = nil if k == 6
        @guard.after = @foe unless k == 1
        m += @guard.after.nil? ? 5 : @guard.after.n
        @guard = NilFieldNode.new(k, NilFieldNode.new(9, @guard)) if k == 4
      end
    end
  end

  # The right side of `&&` reads what the left side says is there, so it is a branch of its own: what it
  # asks is known where the whole holds, unless something written since it was asked may have changed it.
  def test_what_the_right_side_of_a_test_asked_is_known_where_it_holds
    agrees("if node.after && node.after.hp, and written inside the test", reads: %i[m e], passes: 12, on: COMPILER) do
      @foe = NilFieldFoe.new(1)
      k = m = e = 0
      game_loop do
        k += 1
        foe = @foe
        foe.target = k % 3 == 0 ? nil : NilFieldFoe.new(k)
        foe.target.hp = k if foe.target && k.even?
        m += (foe.target.nil? || foe.target.hp) ? 1 : (foe.target.hp || 50)
        m += foe.target.hp if foe.target && foe.target.hp
        e += foe.target.hp & 3 unless foe.target.nil? || foe.target.hp.nil?
        if foe.target && (foe.target.hp && (foe.target.hp = nil).nil?)
          m += foe.target.hp || 100
        end
        if foe.target && foe.target.hp.nil?
          m += foe.target.hp.nil? ? 1000 : foe.target.hp
        end
      end
    end
  end

  # A class's own `==` is asked of nil too, and a Struct asks whether two members are one object first.
  def test_objects_that_compare_in_their_own_way_where_either_may_be_nil
    agrees("@a == @b, == of the object's own, either nil", reads: %i[m], passes: 8, on: COMPILER) do
      @a = nil
      @b = nil
      @c = NilFieldPair.new(1, nil)
      @d = NilFieldPair.new(1, nil)
      k = m = 0
      game_loop do
        k += 1
        @a = NilFieldEqual.new(k) if k == 2
        @b = NilFieldEqual.new(k) if k == 6
        @a.n += 1 if @a
        m += (@a == @b) ? 1 : 10
        m += (@a != @b) ? 100 : 1000
        m += (@b == @a) ? 7 : 9
        @c.right = NilFieldEqual.new(k) if k == 2
        @d.right = @c.right if k == 4
        @d.right = NilFieldEqual.new(9) if k == 6
        m += (@c == @d) ? 10_000 : 20_000
        m += (@d == @c) ? 1 : 2
        @c.right.n += 1 if @c.right
      end
    end
    agrees("@a != @b, != of the object's own, either nil", reads: %i[m], passes: 8, on: COMPILER) do
      @a = nil
      @b = nil
      k = m = 0
      game_loop do
        k += 1
        @a = NilFieldDiffers.new(k) if k == 2
        @b = NilFieldDiffers.new(k) if k == 6
        @a.n += 1 if @a
        m += (@a != @b) ? 100 : 1000
        m += (@b != @a) ? 7 : 9
      end
    end
  end

  # A test of a loop that asks a field, and then a method that gives it nil.
  def test_a_loop_s_test_that_writes_what_it_asked
    agrees("while foe.hp && foe.spend(k)", reads: %i[m], passes: 8, on: COMPILER) do
      @foe = NilFieldFoe.new(1)
      k = m = 0
      game_loop do
        k += 1
        @foe = NilFieldFoe.new(k) if k == 4
        @foe.hp = 7
        foe = @foe
        rounds = 0
        while foe.hp && foe.spend(k + rounds)
          rounds += 1
          m += foe.hp || 100
          break if rounds > 2
        end
      end
    end
  end

  # `when` asks the `when` side's own `===`, or Ruby's, which asks its `==`: nil is handed to it, and a nil there
  # matches nil alone.
  def test_a_case_where_either_side_may_be_nil
    agrees("case @a when @c, a === and a == of their own", reads: %i[m], passes: 12, on: COMPILER) do
      @a = nil
      @c = NilFieldMatcher.new(2)
      @d = nil
      @e = NilFieldEqual.new(1)
      @f = nil
      setup = NilFieldMatcher.new(3)
      k = m = 0
      game_loop do
        k += 1
        @c = NilFieldMatcher.new(k % 6)
        @a = k % 3 == 0 ? nil : NilFieldMatcher.new(k % 4)
        @d = k % 2 == 0 ? nil : NilFieldMatcher.new(k % 5)
        @e = NilFieldEqual.new(k % 6)
        @f = k % 3 == 0 ? nil : NilFieldEqual.new(k % 4)
        m += case @a when @c then 1 else 2 end
        m += case @c when @a then 3 else 5 end
        m += case @a when @d then 7 else 11 end
        m += case @a when setup then 13 else 17 end
        m += case @a when nil then 19 when setup then 23 else 29 end
        m += case @f when @e then 31 else 37 end
        m += case @e when @f then 41 else 43 end
        m += (@e === @f) ? 47 : 53
        m = (m * 3) % 100_003
      end
    end
  end

  # A part that holds nil, made once and only called on where a line may not have made it: it stays the one
  # part, in no room, however many there are and whatever else their fields hold.
  def test_ten_parts_made_once_that_hold_nil
    agrees("@f1 ||= NilFieldFoe.new(1) in a func, @f1.x += k in another", reads: %i[m], passes: 12, on: COMPILER) do
      k = m = 0
      func(:make_first) { @f1 ||= NilFieldFoe.new(1) }
      func(:make_rest) do
        @f2 ||= NilFieldFoe.new(2)
        @f3 ||= NilFieldFoe.new(3)
        @f4 ||= NilFieldFoe.new(4)
        @f5 ||= NilFieldFoe.new(5)
        @f6 ||= NilFieldFoe.new(6)
        @f7 ||= NilFieldFoe.new(7)
        @f8 ||= NilFieldFoe.new(8)
        @f9 ||= NilFieldFoe.new(9)
        @f10 ||= NilFieldFoe.new(10)
      end
      func(:play) do
        @f1.x += k
        @f1.target = k
        @f2.target = :first
        m += @f1.x + @f2.x + @f3.x + @f4.x + @f5.x + @f6.x + @f7.x + @f8.x + @f9.x + @f10.x + @f1.target
        m += 1 if @f2.target == :first
      end
      game_loop do
        k += 1
        call :make_first
        call :make_rest
        call :play
      end
    end
  end

  # An item put in its place and others taken out, as a game keeps a list in order by hand.
  def test_a_list_kept_in_order_and_thinned
    agrees("at = at.after while at.after && at.after.n < v", reads: %i[m], passes: 14, on: COMPILER, rooms: { NilFieldNode => 20 }) do
      @head = nil
      k = m = 0
      game_loop do
        k += 1
        v = (k * 7) % 11
        made = NilFieldNode.new(v, nil)
        if @head.nil? || @head.n >= v
          made.after = @head
          @head = made
        else
          at = @head
          at = at.after while at.after && at.after.n < v
          made.after = at.after
          at.after = made
        end
        if k % 5 == 0
          before = nil
          node = @head
          while node
            if node.n.even?
              before ? before.after = node.after : @head = node.after
            else
              before = node
            end
            node = node.after
          end
        end
        place = 1
        node = @head
        while node
          m += node.n * place
          place += 1
          node = node.after
        end
      end
    end
  end

  REFUSED = {
    "two kinds" => [/holds whole numbers, then is given true or false/, proc do
      @node = NilFieldNode.new(1, nil)
      k = 0
      game_loop do
        k += 1
        @node = NilFieldNode.new(k, nil)
        @node.n = k > 2
      end
    end],
    "two kinds after nil" => [/holds .* given/, proc do
      @foe = NilFieldFoe.new(1)
      k = 0
      game_loop do
        k += 1
        @foe = NilFieldFoe.new(k)
        @foe.hp = 3 if k == 2
        @foe.hp = :none if k == 3
      end
    end]
  }.freeze

  def test_fields_of_two_kinds_beside_nil_are_refused
    REFUSED.each { |name, (phrase, game)| refused(name, phrase, on: :compiled, &game) }
  end
end
