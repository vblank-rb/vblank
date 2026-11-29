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

  # The bytes a slot of a room costs past the same game by hand, each measured on this file's
  # games, and each a gap to mend rather than the console's limit.
  #
  # A field made from a number written in the game is set where the object is made, three
  # instructions, where a number by hand stays known to the build until it is first written.
  # Mending it means keeping a slot's known fields known, as the walk keeps a local of the pass.
  KNOWN_FIELD_SET = 12

  # A game's `initialize` is walked with its parameter copied into a variable of the method's own,
  # and the slot's field copies that again: two instructions more than the number by hand.
  # Mending it means the field taking the parameter's variable over when `initialize` returns.
  PARAMETER_COPY = 8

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

    assert_operator made, :<=, by_hand + PARAMETER_COPY, "counter.bump on a CostCounter made this pass emits more than its parameter's copy past count += 1 by hand"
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
  # made (a loop over the slots, two list reads a slot), the stop with its words where none is
  # free, the holder counts the place keeps as it is given the new ball, and the room's lists and
  # the starting ball's slot set before the game starts. A list by hand takes the next item, and
  # never knows whether something still holds it. Ruby frees an object nothing holds, and a game
  # whose room is a ring would give a ball a slot another name still reads, so this is the cost of
  # Ruby's answer, paid where a ball is made. Each pass costs one addition more, the pass number.
  KEPT_OBJECT_ROOM = 696

  def test_a_kept_object_made_again_costs_its_room_past_a_list_by_hand
    made = kept_ball_size(moves: 1)
    by_hand = ball_list_size(moves: 1)

    assert_operator made, :<=, by_hand + KEPT_OBJECT_ROOM, "a ball kept and made again emits more than its room past a list by hand"
  end

  private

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
