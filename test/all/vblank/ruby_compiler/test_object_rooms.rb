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

  def test_an_object_kept_in_a_field_of_one_in_a_room_is_refused_for_now
    refused("@link.other = RoomedLink.new(k, 0)", /RoomedLink made as the game plays, kept in a field of another/, on: :compiled) do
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

  # Every name for an object setup made reaches its one slot, a name the game never changes too.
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
  # them do not fit a room of eight.
  def test_more_setup_objects_than_the_room_holds_is_refused_naming_the_setting
    refused("nine balls setup made, each moved", /rooms: \{ RoomedBall => 16 \}/, on: :compiled) do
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
  # stopped was about to take. The walk refuses a block given to `on_tick` today; when it builds
  # one, making an object of a room there must stay refused.
  def test_an_object_of_a_room_made_in_a_timer_s_handler_is_refused
    refused("tick.on_tick { @ball = RoomedBall.new(1) }", /A block given to `on_tick`/, on: :compiled) do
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

  # The top of each pass of a `game_loop` is where the rooms' pass number goes up. A game with two
  # has two such places, and which pass a slot was let go of in is no longer one count. (A
  # `game_loop` inside per-frame code, as in a routine, is refused by the walk already.)
  def test_a_second_game_loop_in_a_game_with_a_room_is_refused
    refused("two game_loops in a game with a room", /second `game_loop`/, on: :compiled) do
      @ball = RoomedBall.new(0)
      k = 0
      game_loop do
        k += 1
        @ball = RoomedBall.new(k)
        @ball.move(1)
      end
      game_loop do
        @ball.move(1)
      end
    end
  end
end
