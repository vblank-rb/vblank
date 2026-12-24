# frozen_string_literal: true

require "test_helper"

# Two screens of a game, one of which it plays.
class CostMenu
  def initialize(game)
    @game = game
    @steps = 0
  end

  attr_reader :steps

  def step(by) = @steps += by
end

class CostPlay
  def initialize(game)
    @game = game
    @steps = 0
  end

  attr_reader :steps

  def step(by) = @steps += by * 3
end

# Two classes of foe the game makes as it plays.
class CostBat
  def initialize(x) = @x = x
  attr_reader :x

  def move(by) = @x += by
end

class CostCrab
  def initialize(x) = @x = x
  attr_reader :x

  def move(by) = @x -= by
end

# A part that only another holds.
CostHolder = Struct.new(:bat)

# A small value that may be nil.
CostSpot = Struct.new(:x, :y)

# What one of several objects in a place costs on the Advance, in the bytes of ARM the GBA lowering emits for a line,
# against the same line with numbers of the game's own. A straight run of instructions, so its size is its cost
# (.claude/testing/costs.md).
class TestChoicesCost < Minitest::Test
  # --- one of two parts ---

  def test_a_call_on_one_of_two_parts_costs_what_if_and_else_by_hand_cost
    assert_operator parts(:call), :<=, parts_by_hand(:call), "@scene.step(2) emits more than if now == 0 ... else ... end"
  end

  # Each side gave it the one part, so it is that one after.
  def test_a_call_after_each_side_gave_one_part_costs_the_call
    assert_operator parts(:given_call), :<=, parts_by_hand(:given_call), "a call after if k > 3 ... @scene = @play on each side emits more than its sum"
  end

  def test_an_answer_of_one_of_two_parts_costs_what_if_and_else_by_hand_cost
    assert_operator parts(:answer), :<=, parts_by_hand(:answer), "m += @scene.steps emits more than m += now == 0 ? menu : play"
  end

  def test_a_test_of_which_part_it_is_costs_a_test_of_a_number
    by_hand = parts_by_hand(:test)
    assert_operator parts(:test), :<=, by_hand, "if @scene == @menu emits more than if now == 0"
    assert_operator parts(:class_test), :<=, by_hand, "if @scene.is_a?(CostMenu) emits more than if now == 0"
  end

  def test_a_part_given_costs_one_store
    assert_operator parts(:give), :<=, parts_by_hand(:give), "@scene = @play emits more than now = 1"
  end

  # A make-once of a part setup made is that part.
  def test_a_make_once_of_a_part_setup_made_costs_nothing
    assert_operator twin_size(true), :<=, twin_size(false), "@twin ||= holder.bat; @twin.move(1) emits more than holder.bat.move(1)"
  end

  # --- objects of two classes ---

  # A place of objects of two classes lets go of the one it held: a test of which class it was and the holders of its
  # room less one, for each. The new one is held once. By hand nothing counts who holds a foe, and which foe it is and
  # its class are two numbers.
  FOE_GIVEN = 124

  def test_a_test_of_its_class_costs_a_test_of_a_number
    assert_operator foes(:test), :<=, foes_by_hand(:test), "if @foe.is_a?(CostBat) emits more than if kind == 0"
  end

  def test_a_call_costs_what_if_and_else_by_hand_cost
    assert_operator foes(:call), :<=, foes_by_hand(:call), "@foe.move(1) emits more than if kind == 0 ... else ... end on lists"
  end

  def test_an_object_given_costs_its_counts
    assert_operator foes(:give), :<=, foes_by_hand(:give) + FOE_GIVEN, "@foe = @bat emits more than its counts past kind = 0; cur = 1"
  end

  # --- a small value or nil ---

  def test_a_small_value_or_nil_costs_what_its_numbers_and_a_flag_by_hand_cost
    %i[test use clear give].each do |work|
      assert_operator spot(work), :<=, spot_by_hand(work), "#{work} of a CostSpot or nil emits more than its numbers and a flag by hand"
    end
  end

  # --- one table ---

  # The only table a local is ever given is that table: no number says which, and no test of one.
  def test_a_local_given_one_table_costs_what_reading_the_table_costs
    assert_operator one_table_size(true), :<=, one_table_size(false),
                    "string = tables.fetch(:a); m += string[k & 3] emits more than m += tables.fetch(:a)[k & 3]"
  end

  private

  # What +work+ adds to a game.
  def parts(work) = parts_size(work) - parts_size(:nothing)
  def parts_by_hand(work) = parts_by_hand_size(work) - parts_by_hand_size(:nothing)
  def foes(work) = foes_size(work) - foes_size(:nothing)
  def foes_by_hand(work) = foes_by_hand_size(work) - foes_by_hand_size(:nothing)
  def spot(work) = spot_size(work) - spot_size(:nothing)
  def spot_by_hand(work) = spot_by_hand_size(work) - spot_by_hand_size(:nothing)

  def parts_size(work)
    emitted_size do
      @menu = CostMenu.new(self)
      @play = CostPlay.new(self)
      @scene = @menu
      k = 0
      m = 0
      game_loop do
        k += 1
        @scene = @play if k == 60
        @scene = @menu if k == 80
        @menu.step(1)
        @play.step(1)
        @scene.step(2) if work == :call
        m += @scene.steps if work == :answer
        m += 5 if work == :test && @scene == @menu
        m += 5 if work == :class_test && @scene.is_a?(CostMenu)
        @scene = @play if work == :give
        if work == :given_call
          if k > 3
            m += 2
            @scene = @play
          else
            @scene = @play
          end
          @scene.step(1)
        end
        m += 1
      end
    end
  end

  def parts_by_hand_size(work)
    emitted_size do
      menu = 0
      play = 0
      now = 0
      k = 0
      m = 0
      game_loop do
        k += 1
        now = 1 if k == 60
        now = 0 if k == 80
        menu += 1
        play += 3
        if work == :call
          if now == 0
            menu += 2
          else
            play += 6
          end
        end
        m += now == 0 ? menu : play if work == :answer
        m += 5 if work == :test && now == 0
        now = 1 if work == :give
        if work == :given_call
          if k > 3
            m += 2
            now = 1
          else
            now = 1
          end
          play += 3
        end
        m += 1
      end
    end
  end

  def one_table_size(through_local)
    emitted_size do
      tables = { a: table(:ta, [1, 2, 3, 4]), b: table(:tb, [3, 4, 5]) }
      m = k = 0
      game_loop do
        k += 1
        if through_local
          string = tables.fetch(:a)
          m += string[k & 3]
        else
          m += tables.fetch(:a)[k & 3]
        end
      end
    end
  end

  def twin_size(once)
    emitted_size do
      holder = CostHolder.new(CostBat.new(2))
      m = 0
      game_loop do
        if once
          @twin ||= holder.bat
          @twin.move(1)
          m += @twin.x
        else
          holder.bat.move(1)
          m += holder.bat.x
        end
        m += holder.bat.x
      end
    end
  end

  def foes_size(work)
    emitted_size do
      @bat = CostBat.new(4)
      @crab = CostCrab.new(4)
      @foe = @bat
      k = 0
      m = 0
      game_loop do
        k += 1
        @foe = @bat if k == 60
        @foe = CostCrab.new(k) if k == 80
        @bat.move(1) if k == 90
        @crab.move(1) if k == 90
        m += 5 if work == :test && @foe.is_a?(CostBat)
        @foe.move(1) if work == :call
        @foe = @bat if work == :give
        m += 1
      end
    end
  end

  def foes_by_hand_size(work)
    emitted_size do
      bats = list :bats, capacity: 8, full_of: 0
      crabs = list :crabs, capacity: 8, full_of: 0
      kind = 0
      cur = 0
      k = 0
      m = 0
      game_loop do
        k += 1
        if k == 60
          kind = 0
          cur = 1
        end
        if k == 80
          kind = 1
          cur = 2
        end
        m += 5 if work == :test && kind == 0
        if work == :call
          if kind == 0
            bats[cur] = bats[cur] + 1
          else
            crabs[cur] = crabs[cur] - 1
          end
        end
        if work == :give
          kind = 0
          cur = 1
        end
        m += 1
      end
    end
  end

  def spot_size(work)
    emitted_size do
      @spot = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        @spot = CostSpot.new(k, 2) if k == 60
        @spot = nil if k == 80
        m += 1 if @spot
        m += 5 if work == :test && @spot
        m += @spot.x if work == :use && @spot
        @spot = nil if work == :clear
        @spot = CostSpot.new(k, 1) if work == :give
        m += 1 if k == 90
      end
    end
  end

  def spot_by_hand_size(work)
    emitted_size do
      x = 0
      y = 0
      # `var`: the test is about a kept width.
      none = var(:none, 1, width: :byte)
      k = 0
      m = 0
      game_loop do
        k += 1
        if k == 60
          x = k
          y = 2
          none = 0
        end
        none = 1 if k == 80
        m += 1 if none == 0
        m += 5 if work == :test && none == 0
        m += x if work == :use && none == 0
        none = 1 if work == :clear
        if work == :give
          x = k
          y = 1
          none = 0
        end
        m += y if k == 90
      end
    end
  end

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba]) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
