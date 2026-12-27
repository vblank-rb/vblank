# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A ball a game keeps and moves: its one field changes after it is made.
class RoomedBall
  def initialize(x) = @x = x
  attr_reader :x

  def move(by) = @x += by
end

# A Struct the game changes after it is made.
RoomedPoint = Struct.new(:x, :y)

# A Struct that names the width of two of its fields, as an Array of it drawn as sprites would.
RoomedNarrow = Struct.new(:count, :timer, :total) do
  narrow count: :byte, timer: :half
end

# A part setup makes, whose field holds a ball the game gives it again and again.
class RoomedHolder
  def initialize(ball) = @ball = ball
  attr_accessor :ball
end

# A link that can hold another link: a chain, or a cycle.
class RoomedLink
  def initialize(n, other)
    @n = n
    @other = other
  end

  attr_accessor :n, :other
end

# A spot a ball leaves behind it, held in a field of the ball.
class RoomedTrail
  def initialize(x) = @x = x
  attr_accessor :x
end

# A ball holding its trail: an object that changes, held by another.
class RoomedComet
  def initialize(x, trail)
    @x = x
    @trail = trail
  end

  attr_accessor :x, :trail

  def drag = @trail.x += @x
  def latest = trail
end

# A ship that makes what it holds as it is made, and hands it out, gives it up and trades it.
class RoomedShip
  def initialize(x)
    @x = x
    @trail = RoomedTrail.new(x * 2)
    @trail.x += 1
  end

  attr_accessor :x, :trail

  def pick(other, number)
    return @trail if number > 2

    other.trail
  end

  def renew
    old = @trail
    @trail = RoomedTrail.new(@x)
    old.x += 1
    @trail.x += 5
    old
  end

  def keep_trail = @trail ||= RoomedTrail.new(9)

  def trade(other) = (@trail, other.trail = other.trail, @trail)
end

# A number of its own that is equal to one Ruby counts.
class RoomedNumber
  def initialize(n) = @n = n
  attr_accessor :n

  def ==(other) = @n == other
end

# A number whose `==` counts how often it is asked.
class RoomedAsked
  def initialize(n)
    @n = n
    @asked = 0
  end

  attr_accessor :n, :asked

  def ==(other)
    @asked += 1
    @n == other.n
  end
end

# A switch a game flips.
RoomedSwitch = Struct.new(:lit)

# A Struct whose member holds another object.
RoomedPair = Struct.new(:left, :right)

# A Struct that can hold another of its own.
RoomedNode = Struct.new(:n, :next)

# A trail that says when two of them are the same by its own rule.
class RoomedNear
  def initialize(x) = @x = x
  attr_accessor :x
  def ==(other) = (x - other.x).abs == 1
end

# A counter with a flag and a state as well as a number.
class RoomedLamp
  def initialize(level)
    @level = level
    @lit = false
    @mood = :calm
  end

  attr_reader :level, :lit, :mood

  def flick
    @lit = !@lit
    @mood = @lit ? :glad : :calm
    @level += 1
  end
end

# Objects made as the game plays and changed after they are made, that a place lasting past the
# pass keeps, or that a loop the game runs makes: each is a slot of its class's room, found as the
# game plays, and the game answers as Ruby does (RubyAnswers).
class TestObjectRooms < Minitest::Test
  include RubyAnswers

  def test_an_object_kept_in_an_instance_variable_of_the_game
    agrees("@ball.move(1); @ball = RoomedBall.new(k * 100) on every third pass", reads: %i[m], passes: 8, on: COMPILER) do
      @ball = RoomedBall.new(10)
      k = 0
      m = 0
      game_loop do
        k += 1
        @ball.move(1)
        @ball = RoomedBall.new(k * 100) if k % 3 == 0
        m += @ball.x
      end
    end
  end

  def test_an_object_kept_in_a_local_of_setup
    agrees("ball.move(2); ball = RoomedBall.new(k) if k.odd?", reads: %i[m], passes: 6, on: COMPILER) do
      ball = RoomedBall.new(5)
      k = 0
      m = 0
      game_loop do
        k += 1
        ball.move(2)
        ball = RoomedBall.new(k) if k.odd?
        m += ball.x
      end
    end
  end

  # `@last` is nil until a line further down sets it, so the first reading passes over the line that
  # makes a ball and sizes the room for the twelve setup made. A later reading finds that line, and
  # the room has to grow again, or the first new ball finds it full.
  def test_a_room_sized_for_setup_s_objects_grows_when_a_later_reading_finds_one_made
    agrees("balls[k % 12] = RoomedBall.new(@last.x) if @last; @last = balls[2] if k == 3", reads: %i[m], passes: 8, on: COMPILER) do
      balls = Array.new(12) { |i| RoomedBall.new(i) }
      @last = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        balls[k % 12] = RoomedBall.new(@last.x) if @last
        @last = balls[2] if k == 3
        balls.each { |ball| ball.move(1) }
        m = balls.sum(&:x)
      end
    end
  end

  def test_a_struct_kept_past_the_pass_and_changed
    agrees("@spot.x += 1; @spot = RoomedPoint.new(k, k) if k.even?", reads: %i[m], passes: 6, on: COMPILER) do
      @spot = RoomedPoint.new(0, 7)
      k = 0
      m = 0
      game_loop do
        k += 1
        @spot.x += 1
        @spot = RoomedPoint.new(k, k * 2) if k.even?
        @spot.y -= 1
        m += @spot.x * 10 + @spot.y
      end
    end
  end

  # A Struct's `narrow` names the width of a field in a room as it does in a pool: its list keeps the field in a
  # byte or two, where a field with no `narrow` takes a whole word. A room of many objects would otherwise take
  # four bytes of the console's small quick memory for every flag.
  def test_a_struct_s_narrow_sets_the_width_of_its_field_in_a_room
    program = built_program(:compiled) do
      @shot = RoomedNarrow.new(1, 2, 3)
      game_loop do
        @shot.count += 1
        @shot = RoomedNarrow.new(@shot.count, 0, 0) if @shot.count > 3
      end
    end
    widths = {}
    program.walk { |node| widths[node.name] = node.width if node.kind == :list_new }
    assert_equal({ count: :byte, timer: :half, total: :word }, %i[count timer total].to_h { |field| [field, widths.fetch(:"roomed_narrow_room_#{field}")] })
  end

  def test_a_struct_with_narrow_fields_kept_past_the_pass_and_changed
    agrees("@shot.count += 1; @shot.timer += 300; @shot = RoomedNarrow.new(k, k, k) if k.even?", reads: %i[m], passes: 6, on: COMPILER) do
      @shot = RoomedNarrow.new(0, 7, 1000)
      k = 0
      m = 0
      game_loop do
        k += 1
        @shot.count += 1
        @shot.timer += 300
        @shot.total += 5
        @shot = RoomedNarrow.new(k, k, k) if k.even?
        m += @shot.count * 100 + @shot.timer + @shot.total
      end
    end
  end

  # An object a place holds as it is made sets no made-on number (ObjectRoom#hold!), so one let go of
  # in the same pass, which a local still reads, must still keep its slot from the objects made after it.
  def test_an_object_held_as_it_is_made_and_let_go_of_in_the_pass_keeps_its_slot
    agrees("@ball = RoomedBall.new(k); first = @ball; @ball = RoomedBall.new(k * 10); third = RoomedBall.new(k * 100)",
           reads: %i[m], passes: 9, on: COMPILER, rooms: { RoomedBall => 4 }) do
      @ball = RoomedBall.new(1)
      k = 0
      m = 0
      game_loop do
        k += 1
        @ball = RoomedBall.new(k)
        first = @ball
        @ball = RoomedBall.new(k * 10)
        third = RoomedBall.new(k * 100)
        first.move(1)
        m += first.x + @ball.x + third.x
      end
    end
  end

  def test_two_names_across_passes_are_one_object
    agrees("old = @ball; @ball = RoomedBall.new(k); old.move(10); @last = old", reads: %i[m e], passes: 7, on: COMPILER) do
      @ball = RoomedBall.new(1)
      @last = @ball
      k = 0
      m = e = 0
      game_loop do
        k += 1
        old = @ball
        @ball = RoomedBall.new(k)
        old.move(10)
        m += @last.x + old.x + @ball.x
        @last = old if k.even?
        e += 1 if @last.equal?(old)
        e += 100 if @last.equal?(@ball)
      end
    end
  end

  def test_an_object_a_pass_local_holds_is_never_given_to_another
    agrees("held = @a; @a = @b; RoomedBall.new(k); held.x", reads: %i[m], passes: 12, on: COMPILER) do
      @a = RoomedBall.new(1)
      @b = RoomedBall.new(2)
      k = 0
      m = 0
      game_loop do
        k += 1
        held = @a
        @a = @b
        @b = RoomedBall.new(k)
        fresh = RoomedBall.new(k * 1000)
        fresh.move(1)
        held.move(5)
        m += held.x + fresh.x
      end
    end
  end

  def test_objects_made_in_a_loop_the_game_runs
    agrees("while i < k; c = RoomedBall.new(i); c.move(1)", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        i = 0
        first = RoomedBall.new(0)
        while i < k
          c = RoomedBall.new(i)
          c.move(1)
          first = c if i == 1
          m += c.x
          i += 1
        end
        first.move(100)
        m += first.x
      end
    end
  end

  def test_objects_made_in_a_verb_s_block
    agrees("repeat(k) { |i| c = RoomedBall.new(i); c.move(2) }", reads: %i[m], passes: 5, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        repeat(k) do |i|
          c = RoomedBall.new(i)
          c.move(2)
          m += c.x
        end
      end
    end
  end

  def test_an_object_a_loop_the_game_runs_keeps_past_the_pass
    agrees("while i < k; @ball = RoomedBall.new(i) if i == 2", reads: %i[m], passes: 6, on: COMPILER) do
      @ball = RoomedBall.new(50)
      k = 0
      m = 0
      game_loop do
        k += 1
        i = 0
        while i < k
          @ball = RoomedBall.new(i * 10) if i == 2
          i += 1
        end
        @ball.move(1)
        m += @ball.x
      end
    end
  end

  def test_an_object_kept_in_a_field_of_a_part_setup_made
    agrees("holder.ball = RoomedBall.new(k) if k.odd?; holder.ball.move(1)", reads: %i[m], passes: 6, on: COMPILER) do
      holder = RoomedHolder.new(RoomedBall.new(3))
      k = 0
      m = 0
      game_loop do
        k += 1
        holder.ball = RoomedBall.new(k) if k.odd?
        holder.ball.move(1)
        m += holder.ball.x
      end
    end
  end

  def test_a_copy_of_a_kept_object_keeps_what_it_held_then
    agrees("@copy = @ball.dup if k == 2; @ball.move(1)", reads: %i[m], passes: 5, on: COMPILER) do
      @ball = RoomedBall.new(10)
      @copy = RoomedBall.new(0)
      k = 0
      m = 0
      game_loop do
        k += 1
        @copy = @ball.dup if k == 2
        @ball.move(1)
        @copy.move(100) if k == 4
        m += @copy.x * 1000 + @ball.x
        m += 7 if @copy.equal?(@ball)
      end
    end
  end

  def test_an_object_with_a_flag_and_a_state_kept_past_the_pass
    agrees("@lamp.flick; @lamp = RoomedLamp.new(k) if k == 3", reads: %i[m], passes: 6, on: COMPILER) do
      @lamp = RoomedLamp.new(0)
      k = 0
      m = 0
      game_loop do
        k += 1
        @lamp.flick
        @lamp = RoomedLamp.new(k * 10) if k == 3
        m += @lamp.level
        m += 1000 if @lamp.lit
        m += 100_000 if @lamp.mood == :glad
      end
    end
  end

  def test_a_full_room_stops_the_game_naming_the_line
    stops("while i < k; RoomedBall.new(i).move(1)", /RoomedBall.*room.*full|room.*RoomedBall.*full/, passes: 12, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        i = 0
        while i < k
          c = RoomedBall.new(i)
          c.move(1)
          m += c.x
          i += 1
        end
      end
    end
  end

  def test_a_room_the_game_names_holds_as_many_as_it_says
    agrees("rooms: { RoomedBall => 16 }; while i < k; RoomedBall.new(i).move(1)", reads: %i[m], passes: 12, on: COMPILER,
                                                                                   rooms: { RoomedBall => 16 }) do
      k = 0
      m = 0
      game_loop do
        k += 1
        i = 0
        while i < k
          c = RoomedBall.new(i)
          c.move(1)
          m += c.x
          i += 1
        end
      end
    end
  end

  # Ruby frees an object nothing holds. The game frees a slot when nothing holds it once the pass
  # it was last held in ends: so a game that makes one new ball each pass and keeps only the last
  # never fills its room, however long it plays.
  def test_a_slot_nothing_holds_is_used_again
    agrees("@ball = RoomedBall.new(k) on every pass, for 40 passes", reads: %i[m], passes: 40, on: COMPILER) do
      @ball = RoomedBall.new(0)
      k = 0
      m = 0
      game_loop do
        k += 1
        @ball.move(1)
        @ball = RoomedBall.new(k)
        m += @ball.x
      end
    end
  end

  # A new ball's slot is given to one place by the local the test may change, then to another by its
  # first name: two holders, so it is kept when the second place lets go of it.
  def test_a_new_object_held_by_a_second_name_and_then_by_its_first_has_two_holders
    agrees("b = RoomedBall.new(k); c = b; @x = c; @z = b; @z = another", reads: %i[m], passes: 14, on: COMPILER,
                                                                         rooms: { RoomedBall => 12 }) do
      @x = RoomedBall.new(1)
      @z = RoomedBall.new(2)
      @l = RoomedBall.new(3)
      k = 0
      m = 0
      game_loop do
        k += 1
        m += @x.x * 3 + @z.x
        b = RoomedBall.new(k * 10)
        c = b
        c = @z if k > 100
        @l = @x if k.odd?
        @x = c
        @z = b
        @z = RoomedBall.new(7)
        b.move(1)
        4.times { |i| RoomedBall.new(i * 1000).move(1) }
        m += @l.x
      end
    end
  end

  def test_a_field_changed_through_the_object_that_holds_it
    agrees("@comet.trail.x += 1; @comet.trail = RoomedTrail.new(k) if k.odd?", reads: %i[m], passes: 9, on: COMPILER) do
      @comet = RoomedComet.new(0, RoomedTrail.new(5))
      k = 0
      m = 0
      game_loop do
        k += 1
        @comet.trail.x += 1
        @comet.x += 2
        m += @comet.trail.x * 10 + @comet.x
        @comet.trail = RoomedTrail.new(k * 100) if k.odd?
        @comet.drag
        m += @comet.trail.x
      end
    end
  end

  def test_an_object_made_holding_another_made_there
    agrees("@comet = RoomedComet.new(k, RoomedTrail.new(k)) on every pass", reads: %i[m], passes: 40, on: COMPILER) do
      @comet = RoomedComet.new(0, RoomedTrail.new(5))
      k = 0
      m = 0
      game_loop do
        k += 1
        @comet = RoomedComet.new(k, RoomedTrail.new(k * 3))
        @comet.trail.x += 1
        m += @comet.trail.x + @comet.x
      end
    end
  end

  def test_one_object_held_by_a_field_and_by_a_place
    agrees("trail = @comet.trail; @kept = trail; @kept.x changed, read through @comet", reads: %i[m e], passes: 12, on: COMPILER) do
      @comet = RoomedComet.new(1, RoomedTrail.new(5))
      @kept = RoomedTrail.new(1000)
      k = 0
      m = e = 0
      game_loop do
        k += 1
        trail = @comet.trail
        @kept = trail if k % 3 == 0
        trail.x += 1
        @kept.x += 10
        m += @comet.trail.x * 3 + @kept.x
        e += 1 if @kept.equal?(@comet.trail)
        e += 100 if @kept == trail
        e += 10_000 if trail != @kept
        @comet.trail = RoomedTrail.new(k) if k % 4 == 0
      end
    end
  end

  def test_an_object_two_others_hold
    agrees("both comets hold one trail, and one is given another", reads: %i[m e], passes: 30, on: COMPILER) do
      shared = RoomedTrail.new(0)
      @one = RoomedComet.new(1, shared)
      @two = RoomedComet.new(2, shared)
      k = 0
      m = e = 0
      game_loop do
        k += 1
        @one.trail.x += 1
        @two.trail.x += 10
        m += @one.trail.x * 3 + @two.trail.x
        e += 1 if @one.trail.equal?(@two.trail)
        @one.trail = RoomedTrail.new(k) if k % 5 == 2
        @two.trail = @one.trail if k % 5 == 4
        @one = RoomedComet.new(k, @two.trail) if k % 7 == 0
      end
    end
  end

  # The trail lives as long as either comet holds it: dropping one comet must not free it.
  def test_an_object_outlives_one_of_its_two_holders
    agrees("@one dropped, @two still holds the trail they shared", reads: %i[m], passes: 20, on: COMPILER,
                                                                  rooms: { RoomedTrail => 6, RoomedComet => 6 }) do
      @one = RoomedComet.new(1, RoomedTrail.new(0))
      @two = RoomedComet.new(2, RoomedTrail.new(7))
      k = 0
      m = 0
      game_loop do
        k += 1
        @two.trail = @one.trail
        @one = RoomedComet.new(k, RoomedTrail.new(k * 100))
        @two.trail.x += 1
        m += @two.trail.x * 2 + @one.trail.x
      end
    end
  end

  def test_two_holders_swapped_and_their_fields_crossed
    agrees("@one, @two = @two, @one; @one.trail, @two.trail = @two.trail, @one.trail", reads: %i[m], passes: 20, on: COMPILER) do
      @one = RoomedComet.new(1, RoomedTrail.new(10))
      @two = RoomedComet.new(2, RoomedTrail.new(20))
      k = 0
      m = 0
      game_loop do
        k += 1
        @one, @two = @two, @one if k.odd?
        @one.trail, @two.trail = @two.trail, @one.trail if k % 3 == 0
        @one.trail.x += k
        @two.trail = RoomedTrail.new(k) if k % 5 == 0
        m += @one.trail.x * 10 + @two.trail.x + @one.x
      end
    end
  end

  # `dup` and `clone` are shallow: the copy holds the very object the first holds, and both hold it.
  def test_a_copy_holds_the_object_the_first_holds
    agrees("@copy = @comet.dup; @copy.trail.x += 1 shows through @comet", reads: %i[m e], passes: 24, on: COMPILER) do
      @comet = RoomedComet.new(1, RoomedTrail.new(0))
      @copy = RoomedComet.new(2, RoomedTrail.new(0))
      k = 0
      m = e = 0
      game_loop do
        k += 1
        @copy = @comet.dup if k % 4 == 1
        @copy = @comet.clone if k % 4 == 3
        @copy.trail.x += 1
        @copy.x += 100
        m += @comet.trail.x * 7 + @comet.x + @copy.x
        e += 1 if @copy.trail.equal?(@comet.trail)
        e += 1000 if @copy.equal?(@comet)
        @comet = RoomedComet.new(k, RoomedTrail.new(k)) if k % 6 == 0
        m += @copy.trail.x
      end
    end
  end

  def test_members_that_hold_objects_are_compared_as_ruby_does
    agrees("RoomedPair == RoomedPair: a Struct's members, objects and Structs", reads: %i[e], passes: 8, on: COMPILER) do
      @one = RoomedPair.new(RoomedPoint.new(1, 2), RoomedTrail.new(0))
      @two = RoomedPair.new(RoomedPoint.new(1, 2), RoomedTrail.new(0))
      k = 0
      e = 0
      game_loop do
        k += 1
        e += 1 if @one == @two
        e += 10 if @one.left == @two.left
        e += 100 if @one.left.equal?(@two.left)
        e += 1000 if @one.right == @two.right
        e += 10_000 if @one == @one.dup
        @one.left.x += 1 if k == 2
        @two.right = @one.right if k == 4
        @two.left.x += 1 if k == 5
      end
    end
  end

  # Ruby's Struct asks whether two members are one object before it asks their own `==`.
  def test_a_member_with_an_equality_of_its_own
    agrees("RoomedPair.new(RoomedNear, RoomedNear) == its own copy", reads: %i[e], passes: 4, on: COMPILER) do
      @one = RoomedPair.new(RoomedNear.new(1), RoomedNear.new(5))
      @two = RoomedPair.new(RoomedNear.new(2), RoomedNear.new(6))
      k = 0
      e = 0
      game_loop do
        k += 1
        e += 1 if @one == @two
        e += 10 if @one == @one.dup
        e += 100 if @one.left == @one.left
        @two.left = @one.left if k == 2
        @two.right.x += 1 if k == 3
      end
    end
  end

  # A name the game never changes and a place it changes hold one ball until the place is given
  # another, whether or not any line changes a ball.
  def test_a_setup_object_asked_whether_it_is_the_one_a_place_holds
    agrees("first.equal?(@ball)", reads: %i[e], passes: 6, on: COMPILER) do
      @ball = RoomedBall.new(1)
      first = @ball
      k = 0
      e = 0
      game_loop do
        k += 1
        e += 1 if first.equal?(@ball)
        @ball = RoomedBall.new(1) if k == 3
      end
    end
  end

  def test_a_setup_object_compared_with_the_one_a_place_holds
    agrees("first == @ball; first != @ball", reads: %i[e], passes: 6, on: COMPILER) do
      @ball = RoomedBall.new(1)
      first = @ball
      k = 0
      e = 0
      game_loop do
        k += 1
        e += 10 if first == @ball
        e += 100 if first != @ball
        @ball = RoomedBall.new(1) if k == 3
      end
    end
  end

  # Every question that asks whether two objects are the same, of names the game never changes, of
  # places it does, and of what they hold.
  def test_questions_of_sameness_of_setup_objects
    agrees("first.eql?(@ball); first === @ball; pair.eql?(other); case when", reads: %i[e f], passes: 6, on: COMPILER) do
      @ball = RoomedBall.new(1)
      first = @ball
      lone = RoomedBall.new(1)
      pair = RoomedPair.new(1, RoomedPoint.new(2, 3))
      other = RoomedPair.new(1, RoomedPoint.new(2, 3))
      parts = RoomedPair.new(1, 2.0)
      near = RoomedNear.new(3)
      @near = near
      k = 0
      e = f = 0
      game_loop do
        k += 1
        e += 1 if first.eql?(@ball)
        e += 2 if first === @ball
        e += 4 if @ball === first
        e += 8 if first.eql?(lone) || first === lone
        e += 16 if first.eql?(k) || first === 5 || first.equal?(k)
        e += 32 if pair.eql?(other)
        e += 64 if pair.eql?(5)
        e += 128 if parts.eql?(RoomedPair.new(1, 2.0))
        e += 256 if parts.eql?(RoomedPair.new(1, 2))
        e += 512 if pair === other
        f += 1 if near === @near
        f += 10 if near == @near
        f += 100 if near === RoomedNear.new(4)
        f += 1000 if @near.eql?(near)
        case @ball
        when lone then f += 10_000
        when first then f += 20_000
        end
        @ball = RoomedBall.new(1) if k == 3
        other.right.x += 1 if k == 2
        @near = RoomedNear.new(3) if k == 4
      end
    end
  end

  # Ruby asks the object in the `when` whether the subject is its own, by the object's own `==`.
  def test_a_setup_object_in_a_when
    agrees("case k when near; case ball when near", reads: %i[e], passes: 6, on: COMPILER) do
      near = RoomedNumber.new(3)
      lone = RoomedBall.new(1)
      k = 0
      e = 0
      game_loop do
        k += 1
        near.n += 1 if k == 4
        e += 1 if near == 4
        case k
        when lone then e += 10
        when near then e += 100
        end
        case 4
        when near then e += 1000
        end
        case lone
        when lone then e += 10_000
        end
      end
    end
  end

  # Ruby asks a member's own `==` only where the members before it are equal and the two are not one
  # object: one that counts its calls tells.
  def test_a_member_s_own_equality_is_asked_only_where_ruby_asks_it
    agrees("RoomedPair of RoomedAsked, whose == counts", reads: %i[e m], passes: 10, on: COMPILER) do
      @one = RoomedPair.new(1, RoomedPair.new(RoomedAsked.new(1), RoomedAsked.new(2)))
      @two = RoomedPair.new(2, RoomedPair.new(RoomedAsked.new(1), RoomedAsked.new(2)))
      k = 0
      e = m = 0
      game_loop do
        k += 1
        e += 1 if @one.right == @two.right
        e += 100 if @one == @two
        e += 10_000 if @one.right === @one.right
        m += @one.right.left.asked * 3 + @one.right.right.asked
        @two.left = 1 if k == 3
        @two.right.left = @one.right.left if k == 5
        @two.right.left.n += 1 if k == 7
        @two.right.right.n += 1 if k == 8
        @two.right.left = RoomedAsked.new(9) if k == 9
      end
    end
  end

  # A field that holds a number, a state or an object is never nil, so `||=` leaves it, with its right
  # side not worked out, and `&&=` writes it.
  def test_logical_writes_of_fields_that_are_never_nil
    agrees("@comet.trail ||= ...; comet.x &&= k; @trail ||= ...; number ||= 5", reads: %i[m n], passes: 8, on: COMPILER) do
      @comet = RoomedComet.new(1, RoomedTrail.new(5))
      @ship = RoomedShip.new(2)
      @lamp = RoomedLamp.new(1)
      k = 0
      m = n = 0
      game_loop do
        k += 1
        @comet.trail ||= RoomedTrail.new(n += 1)
        @comet.trail &&= RoomedTrail.new(k) if k.even?
        @comet.x ||= 100
        @comet.x &&= @comet.x + k
        kept = (@ship.trail ||= RoomedTrail.new(0))
        kept.x += 1
        @ship.keep_trail.x += 10
        n ||= 50
        n &&= n + 1
        @comet&.x ||= 4
        m += @comet.trail.x + @comet.x * 3 + @ship.trail.x * 5
        @ship = RoomedShip.new(k) if k == 5
      end
    end
  end

  def test_a_logical_write_of_a_field_that_may_be_false
    agrees("lamp.lit ||= k > 3", reads: %i[m], passes: 8, on: COMPILER) do
      @lamp = RoomedSwitch.new(false)
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 10_007
        @lamp = RoomedSwitch.new(k == 5) if k.odd?
        @lamp.lit = !@lamp.lit if k == 4
        @lamp.lit ||= k > 5
        m += @lamp.lit ? 1 : 2
        @lamp.lit &&= k != 6
        m += @lamp.lit ? 10 : 20
      end
    end
  end

  # A timer's handler runs between any two lines of the game, in the middle of a line that makes or
  # writes an object of a room, so none may use one, through a routine it calls either.
  def test_a_room_used_by_a_routine_a_timer_s_handler_calls_is_refused
    refused("tick.on_tick { call :fresh }; func(:fresh) { @ball = RoomedBall.new(k) }",
            /A timer.s `on_tick` block that uses/, on: :compiled) do
      tick = timer :tick, per_second: 120
      @ball = RoomedBall.new(0)
      k = 0
      func(:fresh) { @ball = RoomedBall.new(k) }
      tick.on_tick { call :fresh }
      game_loop do
        k += 1
        @ball.move(1)
        @ball = RoomedBall.new(k) if k.odd?
      end
    end
  end

  def test_methods_that_hand_out_and_trade_what_they_hold
    agrees("@ship.renew; @ship.trade(@other); @ship.pick(@other, k).x += 2", reads: %i[m], passes: 15, on: COMPILER) do
      @ship = RoomedShip.new(1)
      @other = RoomedShip.new(5)
      k = 0
      m = 0
      game_loop do
        k += 1
        old = @ship.renew
        m += old.x
        @ship.trade(@other) if k.even?
        picked = @ship.pick(@other, k)
        picked.x += 1
        m += picked.x * 3 + @other.trail.x
        @ship.pick(@other, k % 5).x += 2
        either = k.odd? ? @ship.trail : @other.trail
        either.x += 1
        @ship = RoomedShip.new(k) if k % 6 == 0
        m += @ship.trail.x - @other.trail.x
      end
    end
  end

  # A field given another object on the right side of a line that read the field first.
  def test_a_field_given_another_object_inside_the_line_that_reads_it
    agrees("@a.other.other.n += (@a.other = @b).n; @b, @b.other = @b.other, @b", reads: %i[m], passes: 15, on: COMPILER,
                                                                               rooms: { RoomedLink => 40 }) do
      @a = RoomedLink.new(1, 0)
      @a.other = @a
      @b = RoomedLink.new(2, @a)
      k = 0
      m = 0
      game_loop do
        k += 1
        @a.other.other.n += (@a.other = @b).n
        m += @a.other.n + (@b = RoomedLink.new(k, @a)).n + @b.other.n
        @a.n = @a.n.clamp(-500, 500)
        was = @b.other
        @b.other = @b.other.other
        was.n += 1
        m += was.n + @b.other.n
        @a.other = @a
        @b, @b.other = @b.other, @b
        m += @b.n
        @b = RoomedLink.new(3, @a)
      end
    end
  end

  def test_held_objects_changed_in_routines_and_timed_blocks
    agrees("func(:fresh) { @ship.trail = RoomedTrail.new(k) }; every(3) { @ship.trail.x += 10 }", reads: %i[m], passes: 15, on: COMPILER) do
      @ship = RoomedShip.new(1)
      k = 0
      m = 0
      func(:tick) { @ship.trail.x += 1 }
      func(:fresh) do
        @ship.trail = RoomedTrail.new(k)
        @ship = RoomedShip.new(k) if k > 6
      end
      game_loop do
        k += 1
        trail = @ship.trail
        call :tick
        call :fresh if k % 4 == 0
        every(3) do
          @ship.trail.x += 10
          trail.x += 3
        end
        m += trail.x + @ship.trail.x
        m += once { @ship.trail.x + 5 }
      end
    end
  end

  # Objects made holding others in a loop the build goes round, which a test the game makes leaves:
  # the rounds are taken back and the loop is the game's.
  def test_objects_that_hold_others_made_in_a_loop_left_part_way
    agrees("3.times { ship = RoomedShip.new(i + k); break if ship.trail.x > 20 + i }", reads: %i[m], passes: 9, on: COMPILER,
                                                                                    rooms: { RoomedTrail => 30, RoomedShip => 16 }) do
      @ship = RoomedShip.new(1)
      k = 0
      m = 0
      game_loop do
        k += 1
        3.times do |i|
          ship = RoomedShip.new(i + k)
          ship.trail.x += 1
          @ship = ship if i == 2
          break if ship.trail.x > 20 + i

          m += ship.trail.x
        end
        @ship.x += 1 while RoomedTrail.new(@ship.x).x < k
        m += @ship.trail.x
      end
    end
  end

  def test_equality_of_structs_that_can_hold_their_own_class_is_refused
    refused("@one == @two, each a RoomedNode holding a RoomedNode", /`==` of two RoomedNode objects that can hold others of their own class/, on: :compiled) do
      @one = RoomedNode.new(1, 0)
      @one.next = @one
      @two = RoomedNode.new(1, @one)
      k = 0
      game_loop do
        k += 1
        @one.n += 1
        @one = RoomedNode.new(k, @two) if k == 3
        k += 1 if @one == @two
      end
    end
  end

  def test_a_held_object_reached_through_a_method
    agrees("@comet.latest.x += 1; latest = @comet.latest", reads: %i[m], passes: 12, on: COMPILER) do
      @comet = RoomedComet.new(1, RoomedTrail.new(5))
      k = 0
      m = 0
      game_loop do
        k += 1
        @comet.latest.x += 1
        latest = @comet.latest
        @comet.trail = RoomedTrail.new(k * 10) if k.even?
        latest.x += 100
        @comet.drag
        m += latest.x * 5 + @comet.latest.x
      end
    end
  end

  def test_a_holder_let_go_of_while_a_local_still_reads_what_it_held
    agrees("trail = @comet.trail; @comet = another; new trails; trail.x", reads: %i[m], passes: 30, on: COMPILER) do
      @comet = RoomedComet.new(1, RoomedTrail.new(5))
      k = 0
      m = 0
      game_loop do
        k += 1
        old = @comet
        trail = @comet.trail
        @comet = RoomedComet.new(k, RoomedTrail.new(k * 10))
        other = RoomedTrail.new(9000)
        other.x += 1
        trail.x += 1
        old.trail.x += 1
        m += trail.x + old.trail.x + old.x + other.x + @comet.trail.x
        @comet = old if k % 4 == 0
      end
    end
  end

  # Three links in a chain, the first held by one place: dropping it drops all three, in one pass.
  # Five slots hold two chains of two beside the last link, so a slot of each must come back.
  def test_a_chain_let_go_of_in_one_pass_gives_its_slots_back
    agrees("@head = RoomedLink.new(k, RoomedLink.new(k + 1, last)) on every second pass", reads: %i[m], passes: 40, on: COMPILER,
                                                                                         rooms: { RoomedLink => 5 }) do
      last = RoomedLink.new(1000, 0)
      last.other = last
      @head = RoomedLink.new(0, last)
      k = 0
      m = 0
      game_loop do
        k += 1
        @head = RoomedLink.new(k, RoomedLink.new(k + 1, last)) if k.even?
        @head.other.n += 1
        m += @head.n + @head.other.n + @head.other.other.n
      end
    end
  end

  # The trails are held by comets nothing holds, which are still in places of their own room no
  # comet has taken: a full room of trails finds them.
  def test_a_full_room_frees_what_objects_of_another_class_held
    agrees("RoomedTrail => 3 and RoomedComet => 8: each pass drops a comet and its trail", reads: %i[m], passes: 40, on: COMPILER,
                                                                                          rooms: { RoomedTrail => 3, RoomedComet => 8 }) do
      @comet = RoomedComet.new(0, RoomedTrail.new(0))
      k = 0
      m = 0
      game_loop do
        k += 1
        @comet = RoomedComet.new(k, RoomedTrail.new(k))
        @comet.trail.x += 1
        m += @comet.trail.x + @comet.x
      end
    end
  end

  # A pair holds a comet, which holds a trail: the trail room finds its places through both.
  def test_a_full_room_frees_what_a_chain_of_classes_held
    agrees("RoomedPair of RoomedComet of RoomedTrail, the trails' room of 3", reads: %i[m], passes: 40, on: COMPILER,
                                                                             rooms: { RoomedTrail => 3, RoomedComet => 8, RoomedPair => 8 }) do
      @pair = RoomedPair.new(RoomedComet.new(0, RoomedTrail.new(0)), 0)
      k = 0
      m = 0
      game_loop do
        k += 1
        @pair = RoomedPair.new(RoomedComet.new(k, RoomedTrail.new(k)), k)
        @pair.left.trail.x += 1
        m += @pair.left.trail.x + @pair.right
      end
    end
  end

  def test_a_chain_walked_by_a_loop_the_game_runs
    agrees("while i < k % 4; at = at.other; at.n += 1", reads: %i[m], passes: 20, on: COMPILER) do
      last = RoomedLink.new(100, 0)
      last.other = last
      @head = RoomedLink.new(0, last)
      k = 0
      m = 0
      game_loop do
        k += 1
        @head = RoomedLink.new(k, RoomedLink.new(k * 2, last)) if k % 5 == 0
        at = @head
        i = 0
        while i < k % 4
          at = at.other
          at.n += 1
          i += 1
        end
        m += at.n
        @head.other.other = RoomedLink.new(k, last) if k == 12
      end
    end
  end

  # Links that point at each other, kept: Ruby and the game read the same numbers round and round.
  def test_objects_that_hold_each_other
    agrees("a.other = b; b.other = a, kept and changed", reads: %i[m e], passes: 10, on: COMPILER) do
      @a = RoomedLink.new(1, 0)
      @b = RoomedLink.new(2, @a)
      @a.other = @b
      k = 0
      m = e = 0
      game_loop do
        k += 1
        @a.other.other.n += 1
        @b.other.n += 10 if k.even?
        m += @a.n + @a.other.n * 3
        e += 1 if @a.other.other.equal?(@a)
        e += 100 if @a.other.equal?(@a)
        @a.other = @a if k == 7
      end
    end
  end

  # A link in a place, given a loop of its own each pass: each loop let go of keeps its slots, so
  # the room fills, and the stop says that a loop holds them.
  def test_a_full_room_names_the_loop_that_holds_its_slots
    stops("a.other = b; b.other = a; both dropped each pass", /loop.*`RoomedLink#other` holds a RoomedLink.*rooms: \{ RoomedLink => 16 \}/m,
          passes: 12, on: COMPILER) do
      @a = RoomedLink.new(1, 0)
      @a.other = @a
      k = 0
      game_loop do
        k += 1
        a = RoomedLink.new(k, @a)
        b = RoomedLink.new(k, a)
        a.other = b
        @a = b
      end
    end
  end

  # A loop of two classes: a comet whose trail holds the comet.
  def test_a_full_room_names_a_loop_of_two_classes
    stops("@pair = RoomedPair.new(node, 0); node.next = pair", /loop.*`RoomedPair#left` holds a RoomedNode, and `RoomedNode#next` holds a RoomedPair/m,
          passes: 20, on: COMPILER) do
      node = RoomedNode.new(0, 0)
      @pair = RoomedPair.new(node, 0)
      node.next = @pair
      k = 0
      game_loop do
        k += 1
        made = RoomedNode.new(k, @pair)
        @pair = RoomedPair.new(made, k)
        made.next = @pair
      end
    end
  end

  # The room is full of trails that a dropped loop of comets holds: the loop is what is named.
  def test_a_full_room_names_a_loop_of_objects_that_hold_its_own
    stops("a loop of RoomedPairs each holding a trail", /RoomedTrail objects is full.*loop.*`RoomedPair#left` holds a RoomedPair/m,
          passes: 20, on: COMPILER, rooms: { RoomedPair => 64, RoomedTrail => 8 }) do
      @pair = RoomedPair.new(0, RoomedTrail.new(0))
      @pair.left = @pair
      k = 0
      game_loop do
        k += 1
        @pair.right.x += 1
        made = RoomedPair.new(@pair, RoomedTrail.new(k))
        made.left = made
        @pair = made
      end
    end
  end

  # The places of a full room are held by links the game still reaches, in a loop or not: no loop
  # is why it is full.
  def test_a_full_room_names_no_loop_where_the_game_still_holds_them_all
    error = assert_raises(VBlank::IR::ProgramError) do
      played_game(12, :compiled) do
        @head = RoomedLink.new(1, 0)
        @head.other = @head
        k = 0
        game_loop do
          k += 1
          @head = RoomedLink.new(k, @head)
        end
      end
    end
    assert_match(/room for RoomedLink objects is full/, error.message)
    refute_match(/loop/, error.message)
  end

  def test_a_field_given_an_object_of_another_class
    agrees("@comet.trail = RoomedBall.new(k)", reads: %i[log], passes: 60, on: COMPILER) do
      @comet = RoomedComet.new(0, RoomedTrail.new(5))
      k = log = 0
      game_loop do
        k += 1
        @comet.trail.x += 1 if @comet.trail.is_a?(RoomedTrail)
        @comet = RoomedComet.new(k, RoomedTrail.new(k)) if k.odd?
        @comet.trail = RoomedBall.new(k) if k % 3 == 0
        log = ((log * 2) + @comet.trail.x) % 100_003
      end
    end
  end

  def test_a_field_of_numbers_given_an_object_is_refused
    refused("@link.other = RoomedLink.new(k, 0)", /A field of a RoomedLink that holds whole numbers, then is given a RoomedLink/, on: :compiled) do
      @link = RoomedLink.new(0, 0)
      k = 0
      game_loop do
        k += 1
        @link.n += 1
        @link = RoomedLink.new(k, 0) if k.odd?
        @link.other = RoomedLink.new(k, 0)
      end
    end
  end

  # An answer dropped, a test of an object and a chain read for nothing: Ruby works each out.
  def test_a_held_object_read_and_not_used
    agrees("@comet.trail; unused = @comet.trail; m += 1 if @comet.trail", reads: %i[m], passes: 4, on: COMPILER) do
      @comet = RoomedComet.new(1, RoomedTrail.new(5))
      k = 0
      m = 0
      game_loop do
        k += 1
        @comet.trail
        _unused = @comet.trail
        m += 1 if @comet.trail
        @comet.trail.x += 1
        m += 5 unless @comet.trail.nil?
        @comet.trail = RoomedTrail.new(k) if k == 2
        kept = (@comet.trail = RoomedTrail.new(k * 7))
        kept.x += 1
        m += @comet.trail.x
      end
    end
  end

  def test_a_place_that_keeps_a_value_holding_an_object_that_changes
    agrees("@pair = RoomedPair.new(@pair.right, @pair.left), the balls in it moved", reads: %i[m e], passes: 20, on: COMPILER) do
      ball = RoomedBall.new(1)
      @pair = RoomedPair.new(ball, RoomedBall.new(20))
      @last = ball
      k = 0
      m = e = 0
      game_loop do
        k += 1
        @pair.left.move(1)
        @pair = RoomedPair.new(@pair.right, @pair.left)
        m += @pair.left.x * 3 + @pair.right.x
        @pair = RoomedPair.new(RoomedBall.new(k), @pair.left) if k % 4 == 0
        @last.move(100)
        @last = @pair.right if k % 3 == 0
        e += 1 if @last.equal?(@pair.left)
      end
    end
  end

  def test_a_place_that_starts_as_a_value_holding_an_object_no_line_changes
    agrees("@pair = RoomedPair.new(@pair.right, RoomedVec.new(k, 1))", reads: %i[m], passes: 10, on: COMPILER) do
      @pair = RoomedPair.new(RoomedPoint.new(1, 2), RoomedPoint.new(3, 4))
      k = 0
      m = 0
      game_loop do
        k += 1
        @pair = RoomedPair.new(@pair.right, RoomedPoint.new(k, 1))
        m += @pair.left.x * 10 + @pair.right.x + @pair.left.y
      end
    end
  end

  # Every name for an object setup made reaches its one slot, a name the game never changes too.
  # Both places count, so the one that keeps it alone keeps it from the next ball made.
  def test_a_new_object_given_to_two_places_and_let_go_of_by_one
    agrees("@first = ball; @second = ball; @first = nil", reads: %i[m], passes: 5, on: COMPILER, rooms: { RoomedBall => 4 }) do
      k = m = 0
      @first = @second = nil
      game_loop do
        k += 1
        ball = RoomedBall.new(k)
        ball.move(1)
        m += @second ? @second.x : 0
        @first = ball
        @second = ball
        @first = nil
      end
    end
  end

  def test_a_setup_object_held_by_two_names
    agrees("ball = RoomedBall.new(1); @ball = ball; then @ball is given another", reads: %i[m n], passes: 5, on: COMPILER) do
      ball = RoomedBall.new(1)
      @ball = ball
      k = 0
      m = n = 0
      game_loop do
        k += 1
        @ball.move(1)
        @ball = RoomedBall.new(k) if k.odd?
        ball.move(100) if k == 4
        m += ball.x
        n += @ball.x + (ball.equal?(@ball) ? 1000 : 0)
      end
    end
  end

  # Each ball setup made that per-frame code reaches keeps a slot for all of the game, so nine of
  # them do not fit a room the game gave eight.
  def test_more_setup_objects_than_the_room_holds_is_refused_naming_the_setting
    refused("nine balls setup made, each moved", /rooms: \{ RoomedBall => 9 \}/, on: :compiled, rooms: { RoomedBall => 8 }) do
      b1 = RoomedBall.new(1)
      b2 = RoomedBall.new(2)
      b3 = RoomedBall.new(3)
      b4 = RoomedBall.new(4)
      b5 = RoomedBall.new(5)
      b6 = RoomedBall.new(6)
      b7 = RoomedBall.new(7)
      b8 = RoomedBall.new(8)
      b9 = RoomedBall.new(9)
      k = 0
      game_loop do
        k += 1
        b1.move(1)
        b2.move(1)
        b3.move(1)
        b4.move(1)
        b5.move(1)
        b6.move(1)
        b7.move(1)
        b8.move(1)
        b9.move(1)
        b1 = RoomedBall.new(k) if k.odd?
      end
    end
  end

  # With no size set, the room holds every ball setup made.
  def test_nine_setup_objects_need_no_room_set
    agrees("nine balls setup made, each moved", reads: %i[m], passes: 3, on: COMPILER) do
      balls = Array.new(9) { |i| RoomedBall.new(i) }
      at = 0
      m = 0
      game_loop do
        balls[at].move(1)
        m += balls[at].x
        at = (at + 1) % 9
      end
    end
  end

  # The ball setup made is held by `@ball` alone, which the game counts, so its slot is free once
  # `@ball` is given another: two slots hold a game that keeps one ball and makes the next.
  def test_a_slot_setup_s_object_held_by_a_counted_place_alone_is_used_again
    agrees("@ball = RoomedBall.new(k) on every pass in a room of 2", reads: %i[m], passes: 12, on: COMPILER,
                                                                      rooms: { RoomedBall => 2 }) do
      @ball = RoomedBall.new(0)
      k = 0
      m = 0
      game_loop do
        k += 1
        @ball = RoomedBall.new(k)
        @ball.move(1)
        m += @ball.x
      end
    end
  end

  # A name the game never changes holds the ball setup made for good, so its slot stays held.
  def test_a_slot_a_name_the_game_never_changes_holds_stays_held
    agrees("first = @ball, read after @ball is given others", reads: %i[m], passes: 8, on: COMPILER,
                                                              rooms: { RoomedBall => 3 }) do
      @ball = RoomedBall.new(5)
      first = @ball
      k = 0
      m = 0
      game_loop do
        k += 1
        @ball = RoomedBall.new(k)
        first.move(1)
        m += first.x * 100 + @ball.x
      end
    end
  end

  # Ruby keeps the one ball `@b` holds when the loop ends. A ball let go of in a pass keeps its
  # place until the pass ends, so ten rounds do not fit eight places, and the stop says why.
  def test_a_full_room_says_that_what_a_pass_lets_go_of_waits_for_the_next
    stops("while i < 10; @b = RoomedBall.new(i)", /let go of in a pass.*until the pass ends/, passes: 2, on: COMPILER) do
      @b = RoomedBall.new(0)
      game_loop do
        i = 0
        while i < 10
          @b = RoomedBall.new(i)
          @b.move(1)
          i += 1
        end
      end
    end
  end

  def test_an_every_block_reading_a_local_that_holds_an_object_of_a_room
    agrees("b = RoomedBall.new(k); every(3) { m += b.x }", reads: %i[m], passes: 12, on: COMPILER, rooms: { RoomedBall => 3 }) do
      @ball = RoomedBall.new(0)
      k = 0
      m = 0
      game_loop do
        k += 1
        b = RoomedBall.new(k)
        b.move(1)
        every(3) { m += b.x }
        after(5) { m += b.x * 1000 }
        @ball = RoomedBall.new(k + 50)
        @ball.move(1)
        m += @ball.x
      end
    end
  end

  # A part's places go back as setup left them, which for an object in a room would also have to
  # put back its slot's fields and holders.
  def test_start_over_of_a_game_with_a_room_is_refused_for_now
    refused("part :play; @ball kept in a room; start_over :play", /`start_over` or `keep part:` in a game whose objects live in a room/, on: :compiled) do
      part :play
      @ball = RoomedBall.new(0)
      k = 0
      game_loop do
        k += 1
        @ball.move(1)
        @ball = RoomedBall.new(k) if k.odd?
        start_over :play if k == 4
      end
    end
  end

  # A timer's handler runs between any two lines of the game, so it could take a slot the line it
  # stopped was about to take. A handler written inside the game loop is registered once, as one
  # written in setup is, and either is refused where it uses a room (the test above).
  def test_an_object_of_a_room_made_in_a_timer_s_handler_is_refused
    refused("tick.on_tick { @ball = RoomedBall.new(1) }",
            /`on_tick` block that uses the RoomedBall objects/, on: :compiled) do
      tick = timer :tick, per_second: 120
      @ball = RoomedBall.new(0)
      k = 0
      game_loop do
        k += 1
        @ball.move(1)
        @ball = RoomedBall.new(k) if k.odd?
        tick.on_tick { @ball = RoomedBall.new(1) }
      end
    end
  end
end
