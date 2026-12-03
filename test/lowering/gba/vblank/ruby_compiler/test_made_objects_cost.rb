# frozen_string_literal: true

require "test_helper"

# A small value a game makes as it plays.
CostVec = Struct.new(:x, :y) do
  def +(other) = CostVec.new(x + other.x, y + other.y)
end

# A part a game makes as it plays and changes after, through a method of its own.
class CostCounter
  def initialize(start) = @count = start
  attr_reader :count

  def bump = @count += 1
end

# A ball a game keeps past the pass and moves, given a new one now and then.
class CostBall
  def initialize(x) = @x = x
  attr_reader :x

  def move(by) = @x += by
end

# What a ship leaves behind it, held in a field of the ship.
class CostTrail
  def initialize(x) = @x = x
  attr_accessor :x

  def move(by) = @x += by
end

# A ship that holds its trail: an object that changes, held by another.
class CostShip
  def initialize(x, trail)
    @x = x
    @trail = trail
  end

  attr_accessor :x, :trail
end

# What an object kept by value costs on the Advance: the ARM the GBA lowering emits for a game that
# makes one each pass, against the same game written with a number for each field, as a game
# writes it by hand today. A straight run of instructions, so its size is its cost
# (.claude/testing/costs.md). The design's bar (docs/plain-ruby-compiler.md, "Fast paths come from
# what games write"): a game's own small value Struct costs what the same arithmetic by hand costs.
class TestMadeObjectsCost < Minitest::Test
  def test_a_sum_of_two_structs_costs_what_the_sums_by_hand_cost
    made = emitted_size do
      pos = CostVec.new(1, 2)
      vel = CostVec.new(3, -1)
      game_loop { pos = pos + vel }
    end
    by_hand = emitted_size do
      px = 1
      py = 2
      vx = 3
      vy = -1
      game_loop do
        px = px + vx
        py = py + vy
      end
    end

    assert_operator made, :<=, by_hand, "pos = pos + vel emits more than px = px + vx; py = py + vy"
  end

  def test_a_struct_made_from_its_own_fields_crossed_costs_what_a_swap_by_hand_costs
    made = emitted_size do
      pos = CostVec.new(1, 2)
      game_loop { pos = CostVec.new(pos.y, pos.x) }
    end
    by_hand = emitted_size do
      px = 1
      py = 2
      game_loop { px, py = py, px }
    end

    assert_operator made, :<=, by_hand, "pos = CostVec.new(pos.y, pos.x) emits more than px, py = py, px"
  end

  def test_a_struct_in_a_local_of_the_pass_costs_what_its_numbers_by_hand_cost
    made = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = CostVec.new(k, 2)
        m = v.x + v.y
      end
    end
    by_hand = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        vx = k
        vy = 2
        m = vx + vy
      end
    end

    assert_operator made, :<=, by_hand, "v = CostVec.new(k, 2) emits more than its two numbers by hand"
  end

  # The bytes a slot of a room costs past the same game by hand, measured on this file's games: a
  # gap to mend rather than the console's limit.
  #
  # A field made from a number written in the game is set where the object is made, three
  # instructions, where a number by hand stays known to the build until it is first written.
  # Mending it means keeping a slot's known fields known, as the walk keeps a local of the pass.
  #
  # By hand, the local given `k` after it was known keeps no copy of `k`, which its one read comes before `k` can
  # change (IR::UnneededCopies); the slot's field is written twice and keeps its word, two instructions more.
  KNOWN_FIELD_SET = 20

  # An object changed after it is made is a slot of its site's room: a variable for each field,
  # which the change writes, as a number of the game's own is.
  def test_a_struct_changed_after_it_is_made_costs_what_its_numbers_by_hand_cost
    made = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = CostVec.new(k, k)
        v.x += 3
        v.y = k
        m = v.x + v.y
      end
    end
    by_hand = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        vx = k
        vy = k
        vx += 3
        vy = k
        m = vx + vy
      end
    end

    assert_operator made, :<=, by_hand, "v.x += 3 on a CostVec made this pass emits more than vx += 3 by hand"
  end

  def test_a_struct_changed_after_it_is_made_from_a_number_written_in_the_game
    made = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        v = CostVec.new(k, 2)
        v.x += 3
        v.y = k
        m = v.x + v.y
      end
    end
    by_hand = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        vx = k
        vy = 2
        vx += 3
        vy = k
        m = vx + vy
      end
    end

    assert_operator made, :<=, by_hand + KNOWN_FIELD_SET, "CostVec.new(k, 2) changed after emits more than its known field's set past vx, vy by hand"
  end

  def test_a_part_whose_method_changes_it_after_it_is_made_costs_what_a_number_by_hand_costs
    made = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        counter = CostCounter.new(k)
        counter.bump
        m = counter.count
      end
    end
    by_hand = emitted_size do
      k = 0
      m = 0
      game_loop do
        k += 1
        count = k
        count += 1
        m = count
      end
    end

    # The parameter's copy is left out where `initialize` reads it before what it was given from
    # can change (IR::UnneededCopies), so the field takes the number as a number by hand does.
    assert_operator made, :<=, by_hand, "counter.bump on a CostCounter made this pass emits more than count += 1 by hand"
  end

  # A ball kept past the pass lives in its class's room (RubyCompiler::ObjectRoom): its field is a
  # list's item at the slot's number. The same job by hand keeps the balls in a list of numbers and
  # the one in play as a number of its own.
  def test_a_kept_object_s_field_costs_what_a_list_by_hand_costs
    once = kept_ball_size(moves: 1)
    twice = kept_ball_size(moves: 2)
    by_hand_once = ball_list_size(moves: 1)
    by_hand_twice = ball_list_size(moves: 2)

    assert_operator twice - once, :<=, by_hand_twice - by_hand_once, "@ball.move(1) emits more than xs[cur] = xs[cur] + 1 by hand"
  end

  # What the room costs past a list by hand, in a game with one place that keeps a ball and one line
  # that makes a new one, measured on these games: the search for a free slot where the ball is
  # made (a loop over the slots, two list reads a slot), the stop where none is free
  # (its words are not in these bytes), the holder counts the place keeps as it is given the new ball
  # (the first set to one, since a free slot holds nothing), and the room's lists and
  # the starting ball's slot set before the game starts. A list by hand takes the next item, and
  # never knows whether something still holds it. Ruby frees an object nothing holds, and a game
  # whose room is a ring would give a ball a slot another name still reads, so this is the cost of
  # Ruby's answer, paid where a ball is made. Each pass costs one addition more, the pass number.
  KEPT_OBJECT_ROOM = 664

  def test_a_kept_object_made_again_costs_its_room_past_a_list_by_hand
    made = kept_ball_size(moves: 1)
    by_hand = ball_list_size(moves: 1)

    assert_operator made, :<=, by_hand + KEPT_OBJECT_ROOM, "a ball kept and made again emits more than its room past a list by hand"
  end

  # A ship's trail is the number of a slot, in a list of the ship's room. By hand the ships keep the
  # place of their trail in a list, and the trails are a list: the same two reads of a list for the
  # place, and the read and the write of the number in it.
  def test_a_held_object_s_field_changed_through_its_holder_costs_what_lists_by_hand_cost
    by_hand = trail_list_size(:change) - trail_list_size(:nothing)

    assert_operator ship_size(:change) - ship_size(:nothing), :<=, by_hand,
                    "@ship.trail.x += 1 emits more than xs[trail[cur]] = xs[trail[cur]] + 1 by hand"
    assert_operator ship_size(:change_by_method) - ship_size(:nothing), :<=, by_hand,
                    "@ship.trail.move(1) emits more than xs[trail[cur]] = xs[trail[cur]] + 1 by hand"
  end

  def test_a_held_object_s_field_read_through_its_holder_costs_what_lists_by_hand_cost
    assert_operator ship_size(:read) - ship_size(:nothing), :<=, trail_list_size(:read) - trail_list_size(:nothing),
                    "k = @ship.trail.x emits more than k = xs[trail[cur]] by hand"
  end

  # What a field given another object costs past the same write of a list by hand, measured on these
  # games: the new object held once more and the old one once less (a read and a write of the
  # holders list each, at a worked-out place), the old one's slot copied first, and the pass it was
  # let go of in. By hand nothing knows whether something still holds the old trail.
  HELD_FIELD_COUNTS = 200

  def test_a_field_given_another_object_costs_its_counts_past_a_list_by_hand
    made = ship_size(:give) - ship_size(:nothing)
    by_hand = trail_list_size(:give) - trail_list_size(:nothing)

    assert_operator made, :<=, by_hand + HELD_FIELD_COUNTS, "@ship.trail = @trail emits more than its counts past trail[cur] = t by hand"
  end

  # What making an object that holds another costs past the next item of a list taken by hand, a
  # place keeping each: the search for a free slot, the stop where there is none, what the
  # slot's last object held let go of, and the counts of the trail, of the ship made and of the one
  # it takes the place of.
  HOLDER_MADE = 612

  def test_an_object_made_holding_another_costs_its_room_past_a_list_by_hand
    made = ship_size(:make) - ship_size(:nothing)
    by_hand = trail_list_size(:make) - trail_list_size(:nothing)

    assert_operator made, :<=, by_hand + HOLDER_MADE, "@ship = CostShip.new(k, @trail) emits more than its room past a list by hand"
  end

  private

  # A game keeping a ship that holds its trail, and another trail, which does +work+ as well.
  def ship_size(work)
    emitted_size do
      @ship = CostShip.new(10, CostTrail.new(5))
      @trail = CostTrail.new(6)
      k = 0
      game_loop do
        k += 1
        @ship.x += 1
        @ship.trail.x += 1
        @ship = CostShip.new(k, CostTrail.new(k)) if k == 60
        @trail = CostTrail.new(k) if k == 80
        @ship.trail.x += 1 if work == :change
        @ship.trail.move(1) if work == :change_by_method
        k = @ship.trail.x if work == :read
        @ship.trail = @trail if work == :give
        @ship = CostShip.new(k, @trail) if work == :make
      end
    end
  end

  # The same game by hand: the ships' numbers and their trails' places in lists of eight, the
  # trails in another.
  def trail_list_size(work)
    emitted_size do
      xs = list :xs, capacity: 8, full_of: 0
      ships = list :ships, capacity: 8, full_of: 0
      trail = list :trail, capacity: 8, full_of: 0
      cur = 0
      t = 1
      k = 0
      game_loop do
        k += 1
        ships[cur] = ships[cur] + 1
        xs[trail[cur]] = xs[trail[cur]] + 1
        cur = (cur + 1) & 7 if k == 60
        t = (t + 1) & 7 if k == 80
        xs[trail[cur]] = xs[trail[cur]] + 1 if work == :change
        k = xs[trail[cur]] if work == :read
        trail[cur] = t if work == :give
        if work == :make
          cur = (cur + 1) & 7
          ships[cur] = k
          trail[cur] = t
        end
      end
    end
  end

  # A game keeping a ball in `@ball`, moving it +moves+ times a pass and giving it a new one once.
  def kept_ball_size(moves:)
    emitted_size do
      @ball = CostBall.new(10)
      k = 0
      game_loop do
        k += 1
        @ball.move(1)
        @ball = CostBall.new(k) if k == 60
        @ball.move(1) if moves > 1
      end
    end
  end

  # The same game by hand: the balls' places in a list of eight, the one in play a number.
  def ball_list_size(moves:)
    emitted_size do
      xs = list :xs, capacity: 8, full_of: 0
      xs[0] = 10
      cur = 0
      k = 0
      game_loop do
        k += 1
        xs[cur] = xs[cur] + 1
        if k == 60
          cur = (cur + 1) & 7
          xs[cur] = k
        end
        xs[cur] = xs[cur] + 1 if moves > 1
      end
    end
  end

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
