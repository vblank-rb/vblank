# frozen_string_literal: true

require "test_helper"

# A foe a game aims at, or at nothing.
class CostFoe
  def initialize(x) = @x = x
  attr_reader :x

  def move(by) = @x += by
end

# What nil costs on the Advance, in the bytes of ARM the GBA lowering emits for a line, against the
# same line with a number of the game's own for "none", as games write it by hand today. A straight
# run of instructions, so its size is its cost (.claude/testing/costs.md).
class TestNilPlacesCost < Minitest::Test
  NONE = 0xFF

  # --- tests ---

  def test_a_test_of_a_place_for_nil_costs_what_a_test_of_the_number_by_hand_costs
    by_hand = number_by_hand(:test) - number_by_hand(:nothing)

    assert_operator number_or_nil(:test) - number_or_nil(:nothing), :<=, by_hand, "if n, n a number or nil, emits more than if n != NONE"
    assert_operator state_or_nil(:test) - state_or_nil(:nothing), :<=, by_hand, "if st, st a Symbol or nil, emits more than if n != NONE"
    assert_operator flag_or_nil(:test) - flag_or_nil(:nothing), :<=, by_hand, "if f, f true, false or nil, emits more than if n != NONE"
    assert_operator object_or_nil(:test) - object_or_nil(:nothing), :<=, by_hand, "if @target, an object or nil, emits more than if n != NONE"
  end

  # A use of what `if` tested is a use of the plain value: nothing tests it again.
  def test_a_use_inside_its_own_test_costs_what_the_use_by_hand_costs
    assert_operator number_or_nil(:use) - number_or_nil(:nothing), :<=, number_by_hand(:use) - number_by_hand(:nothing),
                    "m += n if n emits more than m += n if n != NONE"
    assert_operator object_or_nil(:use) - object_or_nil(:nothing), :<=, list_by_hand(:use) - list_by_hand(:nothing),
                    "@target.move(1) if @target emits more than xs[cur] = xs[cur] + 1 if cur != NONE"
  end

  # A sprite is no number on the console, so a byte says whether its line has run.
  def test_a_test_of_a_sprite_another_func_makes_costs_what_a_flag_by_hand_costs
    assert_operator sprite_or_nil(:test) - sprite_or_nil(:nothing), :<=, sprite_and_flag_by_hand(:test) - sprite_and_flag_by_hand(:nothing),
                    "if me, me a sprite or nil, emits more than if made == 0"
  end

  # Two bodies each give the place a sprite of their own. A call that cannot reach the other body
  # changes nothing the place holds, so the read after it is of the sprite given above it.
  def test_a_read_after_a_call_that_leaves_the_place_alone_costs_a_read_of_the_sprite
    assert_operator sprite_read_after_a_call(:place), :<=, sprite_read_after_a_call(:sprite),
                    "seen += me.x after me = near and an unrelated call emits more than seen += near.x"
  end

  # A line in a loop makes a sprite in each round, and no line asks which of them a name holds: the
  # loop is the cartridge of its rounds written out, and a field that nobody reads adds nothing.
  def test_a_loop_that_makes_sprites_costs_what_its_rounds_written_out_cost
    written_out = sprites_made(:written_out)

    assert_equal written_out, sprites_made(:in_rounds), "3.times { sprite ... } emits other than the three lines"
    assert_equal written_out, sprites_made(:in_rounds_for_a_field), "3.times { @last = sprite ... }, with @last never read, emits other than the three lines"
  end

  # --- writes ---

  # A number has no number to spare for nil, so a variable beside it says whether it is there: a
  # second store where it is given a number, which a sentinel does not need. Mending it means a
  # number whose range the build proves, whose nil is a number past it.
  NUMBER_PRESENT_STORE = 8

  # A place that keeps an object lets go of the one it held, if it held one: a test of the slot, its
  # holders less one, and the pass it was let go of in. By hand nothing counts who holds a foe.
  OBJECT_LET_GO = 120

  # The same of the one it held, and the new one held: its holders one more, read and written.
  OBJECT_GIVEN = 132

  def test_nil_given_costs_one_store
    by_hand = number_by_hand(:clear) - number_by_hand(:nothing)

    assert_operator number_or_nil(:clear) - number_or_nil(:nothing), :<=, by_hand, "n = nil emits more than n = NONE"
    assert_operator state_or_nil(:clear) - state_or_nil(:nothing), :<=, by_hand, "st = nil emits more than n = NONE"
    assert_operator flag_or_nil(:clear) - flag_or_nil(:nothing), :<=, by_hand, "f = nil emits more than n = NONE"
    assert_operator object_or_nil(:clear) - object_or_nil(:nothing), :<=, by_hand + OBJECT_LET_GO,
                    "@target = nil emits more than its let-go past n = NONE"
  end

  def test_a_value_given_costs_its_store_and_what_says_it_is_there
    by_hand = number_by_hand(:give) - number_by_hand(:nothing)

    assert_operator number_or_nil(:give) - number_or_nil(:nothing), :<=, by_hand + NUMBER_PRESENT_STORE, "n = k emits more than its flag's store past n = k by hand"
    assert_operator state_or_nil(:give) - state_or_nil(:nothing), :<=, by_hand, "st = :run emits more than n = k"
    assert_operator object_or_nil(:give) - object_or_nil(:nothing), :<=, by_hand + OBJECT_GIVEN,
                    "@target = @foe emits more than its counts past cur = k"
  end

  private

  def number_by_hand(work)
    emitted_size do
      n = NONE
      k = 0
      m = 0
      game_loop do
        k += 1
        n = k if k == 60
        n = NONE if k == 80
        m += 1 if n != NONE
        m += 5 if n != NONE && work == :test
        m += n if work == :use && n != NONE
        n = NONE if work == :clear
        n = k if work == :give
      end
    end
  end

  def number_or_nil(work)
    emitted_size do
      n = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        n = k if k == 60
        n = nil if k == 80
        m += 1 if n
        m += 5 if n && work == :test
        m += n if work == :use && n
        n = nil if work == :clear
        n = k if work == :give
      end
    end
  end

  def state_or_nil(work)
    emitted_size do
      st = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        st = :run if k == 60
        st = nil if k == 80
        m += 1 if st
        m += 5 if st && work == :test
        st = nil if work == :clear
        st = :run if work == :give
      end
    end
  end

  def flag_or_nil(work)
    emitted_size do
      f = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        f = k > 70 if k == 60
        f = nil if k == 80
        m += 1 if f
        m += 5 if f && work == :test
        f = nil if work == :clear
      end
    end
  end

  def object_or_nil(work)
    emitted_size do
      @target = nil
      @foe = CostFoe.new(4)
      k = 0
      m = 0
      game_loop do
        k += 1
        @foe.move(1)
        @target = CostFoe.new(k) if k == 60
        @target = nil if k == 80
        # Changed by this name, so its class is in a room whatever the line costed does.
        @target.move(1) if k == 90 && @target
        m += 1 if @target
        m += 5 if @target && work == :test
        @target.move(1) if work == :use && @target
        @target = nil if work == :clear
        @target = @foe if work == :give
      end
    end
  end

  def sprite_or_nil(work)
    emitted_size(screen: :tiled) do
      image(:dot, "#" => :white) { "########\n" * 8 }
      me = nil
      k = 0
      m = 0
      func(:make) { me = sprite :dot, at: [3, 4] }
      func :look do
        m += 1 if me
        m += 5 if me && work == :test
      end
      game_loop do
        k += 1
        call :look
        call :make if k == 60
      end
    end
  end

  # The sprite is made when the game is set up, and a number says whether the game has one yet.
  # `look` gives `me` a sprite, calls a routine that gives `me` nothing, and reads +read+.
  def sprite_read_after_a_call(read)
    emitted_size(screen: :tiled) do
      image(:dot, "#" => :white) { "########\n" * 8 }
      near = sprite :dot, at: [40, 20]
      far = sprite :dot, at: [90, 60]
      pass = seen = beats = 0
      me = nil
      func(:beat) { beats += 1 }
      func :look do
        me = near
        call :beat
        seen += read == :place ? me.x : near.x
      end
      func :peek do
        me = far
        call :beat
        seen += read == :place ? me.x : far.x
      end
      game_loop do
        pass += 1
        call :look
        call :peek if pass.even?
      end
    end
  end

  def sprites_made(how)
    emitted_size(screen: :tiled) do
      image(:dot, "#" => :white) { "########\n" * 8 }
      pass = 0
      @last = nil
      func :make do
        case how
        when :in_rounds then 3.times { |at| sprite :dot, at: [at * 20, 90] }
        when :in_rounds_for_a_field then 3.times { |at| @last = sprite :dot, at: [at * 20, 90] }
        else
          sprite :dot, at: [0, 90]
          sprite :dot, at: [20, 90]
          sprite :dot, at: [40, 90]
        end
      end
      game_loop do
        pass += 1
        call :make if pass == 3
      end
    end
  end

  def sprite_and_flag_by_hand(work)
    emitted_size(screen: :tiled) do
      image(:dot, "#" => :white) { "########\n" * 8 }
      me = sprite :dot, at: [3, 4]
      made = 1
      k = 0
      m = 0
      func :make do
        me.x = 3
        me.y = 4
        made = 0
      end
      func :look do
        m += 1 if made == 0
        m += 5 if made == 0 && work == :test
      end
      game_loop do
        k += 1
        call :look
        call :make if k == 60
      end
    end
  end

  # The foes' places in a list, and the one aimed at a place in it, or NONE.
  def list_by_hand(work)
    emitted_size do
      xs = list :xs, capacity: 8, full_of: 0
      cur = NONE
      k = 0
      m = 0
      game_loop do
        k += 1
        xs[0] = xs[0] + 1
        cur = 1 if k == 60
        cur = NONE if k == 80
        m += 1 if cur != NONE
        xs[cur] = xs[cur] + 1 if work == :use && cur != NONE
      end
    end
  end

  def emitted_size(screen: :bitmap, &game)
    kind = screen
    built = VBlank.game("COST", consoles: %i[gba]) do
      screen kind
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
